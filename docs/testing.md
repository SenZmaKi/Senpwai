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
service can only be checked on a device. The single-engine model and adb tips
for those checks are in
[android-single-engine.md](android-single-engine.md#device-testing-tips).
