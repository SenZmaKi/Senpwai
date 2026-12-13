# Signing keys

Senpwai uses a separate key for each trust domain below. Never reuse a private
key across them.

| Trust domain | GitHub Actions secret | Embedded public-key location | Local recovery entry |
| --- | --- | --- | --- |
| Android, Windows, and Linux update manifest | `UPDATE_MANIFEST_PRIVATE_KEY` | `updateManifestPublicKeyBase64` in `lib/shared/signed_envelope.dart` | `com.senzmaki.senpwai.signing.update-manifest` |
| macOS Sparkle archives | `SPARKLE_PRIVATE_KEY` | `SUPublicEDKey` in `macos/Runner/Info.plist` | `com.senzmaki.senpwai.signing.sparkle` |

The private values are base64-encoded 32-byte Ed25519 seeds. They are stored as
encrypted GitHub Actions secrets in `SenZmaKi/Senpwai` and as generic-password
entries in the maintainer's macOS login Keychain. Private values must never be
committed, pasted into logs, or included in release artifacts.

The public keys trusted by v3 clients are:

| Trust domain | Public key |
| --- | --- |
| Update manifest | `/k0TtLWNnHf6fSg+X3QyZx1IUDcGb4f0ZMmjvHVK0hg=` |
| Sparkle | `uyqccdZCY2282RUX1vyQzbOKsVNsxbM2O0N4vMk0MPg=` |

## Workflow ownership

- `deploy-pages.yml` is the sole Pages owner. It signs the release-derived
  `update-manifest.json` with the update-manifest key.
- `release.yml` publishes an unsigned `update-entry.json` describing the
  checksummed Android, Linux, and Windows artifacts. It also signs the macOS ZIP
  referenced by the stable or prerelease Sparkle appcast with the Sparkle key.
- `announce-release.yml` verifies that the published release appears in the
  signed live manifest before independently announcing to Discord and Reddit.
- GitHub's workflow token publishes Pages and Releases. It is not an artifact
  signing key.
- macOS bundles are signed with a self-signed `Senpwai Code Signing`
  certificate (SHA-1 `1C73EA9A8B70D0441D6369EE07A9C410809AD29E`, valid until
  2046). Its designated requirement, `identifier … and certificate leaf =
  H"…"`, stays the same across releases, so keychain items stay readable
  after updates; an ad-hoc cdhash changes every build and makes macOS ask for
  keychain access again. Actions secrets are
  `MACOS_CODESIGN_CERTIFICATE_BASE64` (the PKCS#12) and
  `MACOS_CODESIGN_CERTIFICATE_PASSWORD`, with Keychain recovery entries named
  `com.senzmaki.senpwai.signing.` plus the lowercase secret name. The PKCS#12,
  certificate and password are in `My Drive/Senpwai/macos-codesign/`, mode 600.
  Never regenerate it: a new certificate changes the identity once more. It is
  not an Apple identity, so Gatekeeper still treats the app as unidentified. The
  Sparkle key separately authenticates the downloaded update archive.

## Recovery

GitHub does not allow an Actions secret to be read back. The Keychain entries
are the recovery copies. A maintainer can confirm that an entry exists without
printing its value:

```sh
security find-generic-password \
  -a Senpwai \
  -s com.senzmaki.senpwai.signing.sparkle
```

Use the corresponding service name from the table for the other keys. Passing
`-w` prints the private value and should only be done when immediately restoring
a missing Actions secret in a private terminal.

## Generate and provision a replacement

Generate each replacement into a protected temporary location:

```sh
cd update-manifest/signer
dart run bin/sign.dart \
  --generate-key \
  --private-key-output /secure/path/senpwai-signing.key
chmod 600 /secure/path/senpwai-signing.key
```

The command prints only the public key. Update the appropriate embedded public
key, provision the private value, and then securely remove the temporary file:

```sh
gh secret set SPARKLE_PRIVATE_KEY \
  --repo SenZmaKi/Senpwai \
  < /secure/path/senpwai-signing.key
```

Replace the secret name for the relevant trust domain. Store a new recovery
copy before removing the temporary file.

## Rotation

Published releases already contain installed trust roots. Do not replace an
embedded public key and immediately start signing with its private half:
existing clients would reject the new signature.

For a release-key rotation:

1. Create a transition release signed by the old private key.
2. Embed the new public key in that transition release.
3. Sign subsequent releases with the new private key.
4. Retain the retired key offline until the supported upgrade window closes.

If any private key may have been exposed, stop the affected publishing workflow,
rotate that trust domain, and treat every artifact signed after the suspected
exposure time as untrusted until reviewed.
