# Android: one long-lived engine

Status: implemented. Read with `AGENTS.md`, [extensions.md](extensions.md)
and [testing.md](testing.md).

## Model

Android runs exactly one Flutter engine per process, like desktop. The
engine belongs to the process, not the Activity:

```
Process
├─ Main engine (SenpwaiEngine.kt, created by whoever needs it first)
│   UI isolate ─▶ Extension isolate
│              └▶ Download isolate ── refresh ──▶ UI isolate ─▶ Extension isolate
│   AppCore: downloads, tracking, their notifications
├─ MainActivity     shows the engine; destroying it leaves the engine running
├─ DownloadService  Kotlin only: keeps the process alive while downloads run,
│                   draws the progress notification, forwards its buttons
└─ TrackerWorker    Kotlin only: starts the engine if needed, asks it to check,
                    waits (WorkManager's 10 minute limit)
```

- `lib/main.dart` starts `AppCore` (`lib/app_core.dart`) in a
  `ProviderContainer`, then connects to the native side
  (`lib/shared/android_engine.dart`). The UI is built with `runApp` only once
  an Activity attaches, so a scheduled check on a dead process never builds
  it.
- Android uses the desktop download runtime (`lib/downloads/isolate_runtime.dart`).
  Starting the download isolate resumes the saved queue, so on Android it
  starts only once an Activity shows the app or the download service runs.
  `lib/downloads/android_download_service.dart` makes that call, keeps the
  service in the foreground while there are batches or an update download,
  and renders its notification.
- The download service and tracker job have no Dart of their own. Plugins
  that start a background engine (`flutter_foreground_task`, `workmanager`,
  `flutter_local_notifications` action buttons) aren't used for this.
- Starting the service from the background needs the battery optimization
  exemption on Android 12+. A background tracker check also needs the
  "Download in background" setting
  (`AppSettings.anilist.backgroundDownloads`); otherwise it only notifies,
  and the episodes are queued when the app is next opened
  (`TrackingEventKind.deferred`).
- WebViews need an Activity. Without one, browser-routed requests fail as
  retryable (`BrowserUnavailableException`) and open browser sessions close.
  A link refresh that hits this parks the download as `waitingForApp`: it
  doesn't hold the download service, a notification asks to open Senpwai,
  and `DownloadManagerNotifier` resumes it once the browser host attaches.
- After the Activity is destroyed, the UI isolate keeps its widget tree. It
  isn't torn down: Flutter already empties the image cache under memory
  pressure, and memory hasn't been measured to need more.

## Prototype findings

A throwaway app (not in the repo) checked the native glue on an Android 16
ColorOS device before the migration:

1. The engine survives the Activity: after `am stack remove`, timers, a
   spawned isolate and isolate-to-isolate link refreshes kept running in the
   same process. A notification tap attached a new Activity to it.
2. A Kotlin `dataSync` service drives the notification: progress, and
   pause/cancel buttons that round-trip through the engine.
3. After a SIGKILL, a `CoroutineWorker` started the process, created the
   engine, waited for Dart to be ready and ran the check in about 4 seconds.
4. `main()` runs with no Activity; gating `runApp` on attach works, and the
   UI built later shows state the headless run produced.
5. Without the exemption, starting the service from the job fails with
   `mAllowStartForeground false`; with it, the job starts the service and
   downloads with no UI.

## Differences from the original plan

- `HttpRefreshBridge` stays. It carries refreshes from the download isolate
  to the UI isolate, which owns the extension host; both now live in the same
  engine, so the hop is never down. Talking to the extension isolate
  directly would duplicate the host's protocol.
- Tracker checks merge instead of overlapping: `TrackingService.checkNow`
  joins a check already running, so the startup check and a scheduled one
  share one run.
- The legacy `senpwai.tracking` WorkManager job (registered by the removed
  plugin) is cancelled when the schedule is next configured, which happens
  on the next app start.

## Device testing tips

- `adb shell cmd jobscheduler run -f -n androidx.work.systemjobscheduler
  com.senpwai.app <id>` starts the job, but WorkManager finishes periodic
  work that isn't due without running it. To trigger a check on demand,
  temporarily enqueue a `OneTimeWorkRequest` for `TrackerWorker` with a short
  initial delay, and remove it before committing.
- Simulate a swipe-away with `adb shell am stack remove <taskId>` (task id
  from `dumpsys activity recents`). Simulate the low-memory killer with
  `adb shell run-as com.senpwai.app kill -9 <pid>`; `am kill` refuses while
  the app is the previous app, and `am force-stop` cancels WorkManager jobs.
- Logs: `adb shell "run-as com.senpwai.app cat
  files/SenpwaiData/logs/<file>"` with `senpwai.log` (main isolate,
  appended across starts, including starts with no Activity) and
  `downloads.log` (download isolate). `downloads-foreground.log` and
  `tracking-worker.log` are left over from the multi-engine design.
- Tracked anime: `files/SenpwaiData/settings/tracked_anime.json`.
  Notifications: `dumpsys notification --noredact`.
- Toggle the battery exemption with `dumpsys deviceidle whitelist
  +com.senpwai.app` / `-com.senpwai.app`.
- Some vendors (ColorOS) block `pm grant` over adb; grant permissions on the
  device.
- A concurrent `flutter run` force-stops and reinstalls the app mid-test.
