# Android: one long-lived engine

Status: proposed, not started. Read this, `AGENTS.md`,
[extensions.md](extensions.md) and [testing.md](testing.md) first.

## Problem

On Android, Senpwai runs up to three Flutter engines in one process. Dart
isolates belong to the engine that spawned them, and engines can only talk
through ports (`IsolateNameServer`) or plugin messaging.

```
UI engine (MainActivity)     Download service engine        WorkManager engine
 UI isolate                   (flutter_foreground_task)      (workmanager, per job)
 Extension isolate            transfers, libtorrent,         tracker check
 WebViews (browser)           notifications                  its own Extension isolate
```

Most of the cross-engine code exists only to stitch these back together:

- `lib/downloads/android_foreground_runtime.dart` (~1,500 lines): a second
  download runtime that lives in the service engine, plus the command and
  state protocol with the UI.
- `lib/downloads/download_service_channel.dart`: commands from other engines
  to the service.
- `lib/downloads/http_refresh_bridge.dart`: the service asks the UI to
  refresh expired links, because only the UI engine has an extension runtime
  during downloads. With no UI (the Activity was destroyed, or a background
  tracker check queued the downloads) the refresh times out after 2 minutes
  and the download stalls until the app is opened.
- `lib/tracking/coordinator.dart` and `lib/tracking/worker.dart`: decide
  whether the UI or the WorkManager engine runs a check, and keep them from
  overlapping.
- `lib/tracking/service.dart`: reloads and merges the tracked-anime file
  because two engines write it. `JsonFileStore` needs per-engine temp names
  for the same reason.

Desktop doesn't have any of this: the UI isolate spawns the extension and
download isolates in one group, and everything talks directly.

## Target

Make Android look like desktop. One Flutter engine, owned by the Android
`Application` instead of the Activity, runs for the life of the process.

```
┌────── Main engine (created by the Application, cached in FlutterEngineCache) ──────┐
│  UI isolate ──spawn──▶ Extension isolate                                            │
│      └─────spawn──▶ Download isolate ── refresh ──▶ Extension isolate (same group)  │
│  tracker checks run here                                                            │
└─────────────────────────────────────────────────────────────────────────────────────┘
MainActivity        attaches and detaches its view to the cached engine
Foreground service  Kotlin only: keeps the process alive and shows notifications
WorkManager job     ensures the main engine is running and tells it to check
```

- Android destroying the Activity no longer destroys the engine. The
  foreground service keeps the process alive while downloads run.
  `audio_service` uses the same pattern for background playback.
- Android uses the desktop download runtime (`lib/downloads/isolate_runtime.dart`).
- Refresh, tracking and downloads share one extension runtime, so nothing
  crosses engines.
- The WebView browser still needs an attached Activity. Without one, browser
  routed requests fail as retryable (`BrowserUnavailableException`), as they
  do in background checks today.

## Expected deletions

- `android_foreground_runtime.dart`, except whatever notification logic moves
  into the main engine (progress notification, pause/cancel actions, the
  idle/terminal notification states).
- `download_service_channel.dart`, `http_refresh_bridge.dart`, and the
  `refreshHttp`/`httpRefreshed` handling in `isolate_runtime.dart`.
- Most of `tracking/coordinator.dart` and `tracking/worker.dart`; the
  WorkManager job becomes "start the engine if needed, ask it to check, wait".
- The cross-engine reload/merge in `tracking/service.dart` (keep the merge
  that protects edits made during a running check) and the "Link refresh
  without a UI engine" limitation in `extensions.md`.

Per `AGENTS.md`, refactor aggressively and don't keep the old path around.

## Prototype first

The risk is in the native glue. Before touching Dart, build a throwaway
prototype that answers these on a real device (adb tips at the end):

1. **Engine survives the Activity.** Create the engine in a custom
   `Application`, register plugins on it, put it in `FlutterEngineCache`, and
   have `MainActivity` use it (`provideFlutterEngine` /
   `shouldDestroyEngineWithHost = false`). With a Kotlin foreground service
   running, destroy the Activity (back out, "Don't keep activities", swipe
   away) and confirm Dart timers and a spawned isolate keep running.
2. **Foreground service without a Dart task.** Decide between a small Kotlin
   service (data-sync type, already declared permissions in
   `AndroidManifest.xml`) driven by a method channel, or our fork of
   `flutter_foreground_task` (`flutter_foreground_task_progress`, owned by
   us) if it can run without its own TaskHandler engine. Notification
   progress and action buttons must keep working.
3. **WorkManager reaches the engine.** When the process is dead, WorkManager
   starts it; the Application then creates the main engine. Confirm the job
   can wait for it and trigger a check (method channel from a native
   `Worker`, or the `workmanager` plugin's Dart callback delegating through a
   port as `TrackingCoordinator.runInUi` does today). The job must finish
   within WorkManager's 10 minute limit.
4. **Headless `main()`.** When the engine starts with no Activity, `main()`
   runs without a view. Find what breaks (window manager, first-frame
   callbacks, plugins that need an Activity such as file pickers and
   permission prompts) and give startup a path that skips UI-only work.
5. **Battery exemption.** Starting the foreground service from a background
   job still needs the battery optimization exemption on Android 12+.
   Keep the current behaviour: the "Download in background" setting
   (`AppSettings.anilist.backgroundDownloads`) and the exemption both have
   to allow it, otherwise the check only notifies and queues on next open
   (`TrackingEventKind.deferred`).

Write up what the prototype found before the real change.

## Done when

- Android and desktop share the download runtime and extension host wiring.
- Expired links refresh while the app is closed (sources that need the
  browser excepted).
- Background tracker checks, notifications, pause/cancel from the
  notification, resume after process death, and the "Download in background"
  setting all still work, verified on a device.
- `extensions.md` (Isolates, Limits) and `testing.md` describe the new model.
- Analyzers are clean; tests run only when asked (see `AGENTS.md`).

## Device testing tips

- `adb shell cmd jobscheduler run -f -n androidx.work.systemjobscheduler
  com.senpwai.app <id>` starts the job, but WorkManager finishes periodic
  work that isn't due without running Dart. To trigger a check on demand,
  temporarily register a one-off task with a short `initialDelay`, and remove
  it before committing.
- Simulate a swipe-away with `adb shell am stack remove <taskId>` (task id
  from `dumpsys activity recents`).
- Logs: `adb shell "run-as com.senpwai.app cat
  files/SenpwaiData/logs/<file>"` with `senpwai.log` (UI, rewritten each
  launch), `tracking-worker.log` and `downloads-foreground.log`.
- Tracked anime: `files/SenpwaiData/settings/tracked_anime.json`.
  Notifications: `dumpsys notification --noredact`.
- Toggle the battery exemption with `dumpsys deviceidle whitelist
  +com.senpwai.app` / `-com.senpwai.app`.
- A concurrent `flutter run` force-stops and reinstalls the app mid-test.
