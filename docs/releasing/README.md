# Releases

All application platforms are published by `.github/workflows/release.yml`.
A version tag starts a stable or prerelease build; scheduled and manually
dispatched runs build nightlies (see [nightly.md](nightly.md)).

- [update-feeds.md](update-feeds.md): the signed update manifest, Sparkle
  appcasts and per-platform artifact requirements.
- [signing-keys.md](signing-keys.md): signing keys, recovery and rotation.
- [nightly.md](nightly.md): nightly builds, branding and channels.
- [error-reports.md](error-reports.md): the in-app Discord error report
  webhook.
- [Docker images](../docker/README.md): browser and native-display
  variants, local builds, persistent storage and publishing.

## Versioning

- Stable example: `version: 3.1.0+10` with tag `v3.1.0`.
- Prerelease example: `version: 3.1.0-rc.1+9` with tag `v3.1.0-rc.1`.
- Build numbers must be positive and increase between releases. The workflow
  rejects a non-nightly build that doesn't exceed the builds in previously
  published non-nightly update entries.

Merge the version change and `release-notes/<version>.md` into `master`
before tagging its current commit. The release workflow rejects mismatched tags,
missing notes, and tags outside the current `master` commit.

## Publishing a release

1. Bump `pubspec.yaml` to the new version and a higher build number.
2. Write `release-notes/<version>.md`. Its first-line `# ` heading becomes the
   GitHub release title, and the whole file becomes the release body.
3. Merge both changes into `master`.
4. Tag the current `master` commit `v<version>` and push that tag. The tag
   starts the release workflow; merging into `master` does not publish a
   release.
5. Check all platform jobs, the published release assets, Pages update feeds,
   and Discord and Reddit announcement jobs. A failed announcement can be
   retried separately, but first check whether a post was already created.

An in-place upgrade on each platform is still needed to verify installer
behavior and preserved settings.

## Orchestration

After the shared Flutter CI quality checks pass, the workflow builds these
artifacts in parallel:

- signed Android APKs for ARM, ARM64, and x64;
- Linux AppImages for x64 and ARM64;
- an ad-hoc-signed universal macOS app, DMG, Sparkle ZIP, and appcast
  (macOS 15 runner, Xcode 26.3);
- unsigned Windows Inno Setup installers for x64 and ARM64.

After every build succeeds, the workflow creates a draft GitHub release with
the checked-in notes, an `update-entry.json`, and all platform assets. It then
publishes the release and dispatches `.github/workflows/deploy-pages.yml`.
A prerelease version is published with GitHub's prerelease flag.

The Pages workflow is the only workflow allowed to replace `senpwai.com`. It
combines repository content with the update entries and appcasts stored on
published GitHub Releases, signs the complete metadata, and deploys one atomic
Pages artifact. It never reads the existing live site as an input.

After the native release is published, `release-docker.yml` builds browser and
native-display images from its checksummed AppImages and publishes x86_64/ARM64
manifests to GHCR. Docker availability is added to the release only after both
variants support anonymous pulls. On first publication, set the GHCR package
visibility to public before rerunning the availability step. This workflow can
also be dispatched manually for a published release containing the Docker
recipes. Local image builds do not dispatch it.

After a release-related Pages deployment succeeds, it dispatches
`.github/workflows/announce-release.yml`. Discord and Reddit are independent
jobs, so GitHub's **Re-run failed jobs** action retries only the failed
destination. The announcement workflow can also be started manually with a
specific published release tag and either all destinations or one selected
destination.

Stable clients only consume stable manifest entries. Prerelease clients consume
both prerelease and stable entries so they automatically graduate to the final
stable release. macOS uses `appcast-prerelease.xml` for the same behavior.

The website's Stable tab selects published releases without GitHub's prerelease
flag. Nightlies have their own tab; betas do not replace stable downloads.

Keep the app and signer `pubspec.lock` files in Git; CI enforces them so
scheduled builds do not silently select new dependency versions.

## Offline preset fonts

The built-in theme fonts are bundled in `assets/fonts/` so a fresh offline
installation can render without downloading fonts or raising error toasts.
`manifest.json` records the variants, source URLs, sizes and SHA-256 hashes from
the locked `google_fonts` metadata; each family includes its OFL license.
Custom Google Fonts selected by a user continue to use the existing fetch/cache
behavior. Refresh the bundled variants when changing the theme presets.

## Linux packaging

See [AppImage packaging and clean Linux startup checks](../../tool/linux/README.md)
for dependency collection, the graphics/glibc boundary and offline Docker checks.

## Secrets

- Signing: see [signing-keys.md](signing-keys.md).
- Android: `SENPWAI_ANDROID_KEYSTORE_BASE64` (base64-encoded release
  keystore), `SENPWAI_ANDROID_KEYSTORE_PASSWORD`, `SENPWAI_ANDROID_KEY_ALIAS`
  and `SENPWAI_ANDROID_KEY_PASSWORD`. Use the same keystore for every release:
  Android rejects updates signed by a different key.
- Announcements: `DISCORD_BOT_TOKEN`, `REDDIT_CLIENT_ID`,
  `REDDIT_CLIENT_SECRET`, `REDDIT_USERNAME`, and `REDDIT_PASSWORD`.
- Error reports: `DISCORD_REPORT_WEBHOOK_URL` (see
  [error-reports.md](error-reports.md)).

The Reddit account must have permission to submit to r/Senpwai. Successful OAuth
authentication alone does not establish posting access. If Reddit rejects a
submission, check the authenticated account, community restrictions, and the
response body; an HTTP 403 may also be a network security block. The script's
post approval step runs only after submission succeeds.
