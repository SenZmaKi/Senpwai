# Update feeds

`update-manifest/update_manifest.payload.json` is the repository seed for
Android, Windows, and Linux updates. Every published v3 release carries an
`update-entry.json` asset. The Pages workflow combines the seed with all
published release entries, then signs and publishes the result as
`update-manifest.json`. The workflow uses the `UPDATE_MANIFEST_PRIVATE_KEY`
Actions secret, and the app verifies the envelope with
`updateManifestPublicKeyBase64`. The manifest accepts only HTTPS GitHub
release URLs.

macOS uses Sparkle's `appcast.xml` from the latest stable GitHub release
(`appcast-prerelease.xml` and `appcast-nightly.xml` for the other channels).
Release enclosures must point to the packaged macOS archive and include its byte
length and `sparkle:edSignature`. Sparkle signatures use the independent
`SPARKLE_PRIVATE_KEY` Actions secret; its public half is stored in the macOS
`SUPublicEDKey` setting. Pages copies the stable Sparkle feed to
`appcast-prerelease.xml` when its build supersedes the latest prerelease, so
installed prereleases discover stable without a bridge release.

The cross-platform manifest and the Sparkle archive deliberately use separate
keys. See [signing-keys.md](signing-keys.md).

## Artifact requirements

- Android: release-signed ABI-specific APK (`android`, with `arm64`, `arm`, or
  `x64` architecture).
- Windows: unsigned Inno Setup installers (`windows`, `x64` and `arm64`).
- Linux: AppImage (`linux`, architecture matching the runner).
- macOS: universal arm64/x86_64 self-signed ZIP referenced by the appcast and
  signed with Sparkle's Ed25519 key. Developer ID/notarization remain optional
  if that policy changes.

The DMG is the human-facing macOS installer. The ZIP is Sparkle's update
payload. Both contain the same self-signed app, so Gatekeeper approval remains
required only for the first installation.

## macOS signature check

For the current unpaid macOS distribution path, Xcode ad-hoc signs the app,
the `Seal Nested Helpers` phase repairs LaunchAtLogin's post-signature bundle-ID
rewrite, and release CI re-signs the bundle with the self-signed certificate
(`macos/scripts/sign_app.sh`). Every release build must pass the structural signature check before it
is archived:

```sh
sh macos/scripts/verify_app_signature.sh \
  build/macos/Build/Products/Release/senpwai.app
```

This prevents Gatekeeper's genuinely malformed-signature failure. It does not
make a self-signed signature trusted or notarized; first-time users still need to
approve Senpwai through macOS Privacy & Security.

## Docker notifications

Container runs reuse the signed Linux feed for version/channel selection, then
check the selected release's `docker-images.json` availability marker. Native
assets can publish before the Docker images, so the marker gates notifications.
The navbar update action opens Docker instructions instead of downloading an
AppImage. Automatic downloads and prepared AppImage installation stay disabled.
`SENPWAI_DOCKER_VARIANT` identifies the image variant for the instructions.
