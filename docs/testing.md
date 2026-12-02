# Testing

Run the deterministic test suite with:

```shell
flutter analyze
flutter test
```

Senpwai ships no content sources, so its tests use fixture extensions (see
`test/extensions/support/`) and fakes. Tests for real extensions live with the
extensions, in their own repository, and run through Senpwai's runtime there.
[senpwai-extension-template](https://github.com/SenZmaKi/senpwai-extension-template)
sets up that harness.

AniList and other live checks carry the `network` tag and are skipped by
default because remote availability and rate limits are outside the app's
control. Run them explicitly with:

```shell
flutter test --tags network --run-skipped
```

Tests that need an initialized WebView carry the `browser` tag and are skipped
the same way:

```shell
flutter test --tags browser --run-skipped
```

Loopback HTTP integration tests carry the `local-http` tag. They run normally
in Linux CI but are skipped on Windows hosts where localhost traffic is
intercepted before Dart's test server receives it.

## Android background work

Downloads with the app closed, scheduled tracker checks and the download
service can only be checked on a device. See
[architecture/android.md](architecture/android.md) for the model.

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
  `downloads.log` (download isolate).
- Tracked anime: `files/SenpwaiData/settings/tracked_anime.json`.
  Notifications: `dumpsys notification --noredact`.
- Toggle the battery exemption with `dumpsys deviceidle whitelist
  +com.senpwai.app` / `-com.senpwai.app`.
- Some vendors (ColorOS) block `pm grant` over adb; grant permissions on the
  device.
- A concurrent `flutter run` force-stops and reinstalls the app mid-test.
