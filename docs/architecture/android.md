# Android: one long-lived engine

How Android runs downloads and tracker checks while the app is closed. Read
with [extensions.md](extensions.md); device testing tips are in
[testing.md](../testing.md#android-background-work).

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
- `HttpRefreshBridge` carries link refreshes from the download isolate to the
  UI isolate, which owns the extension host. Both live in the same engine, so
  the hop is never down.
- Tracker checks merge instead of overlapping: `TrackingService.checkNow`
  joins a check already running, so the startup check and a scheduled one
  share one run.
