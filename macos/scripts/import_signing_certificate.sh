#!/bin/sh
# Imports the release code-signing certificate into a temporary keychain and
# exports MACOS_CODESIGN_IDENTITY/MACOS_CODESIGN_KEYCHAIN for sign_app.sh.
# A stable certificate keeps the app's designated requirement the same across
# releases, so keychain items it saved stay readable after an update.
set -eu
: "${MACOS_CODESIGN_CERTIFICATE_BASE64:?}"
: "${MACOS_CODESIGN_CERTIFICATE_PASSWORD:?}"
: "${RUNNER_TEMP:?}"
: "${GITHUB_ENV:?}"

keychain="$RUNNER_TEMP/codesign.keychain-db"
certificate="$RUNNER_TEMP/codesign.p12"
keychain_password="$(openssl rand -hex 24)"

printf '%s' "$MACOS_CODESIGN_CERTIFICATE_BASE64" | base64 --decode > "$certificate"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
# codesign also uses the user's search list to resolve the certificate chain,
# even when sign_app.sh supplies --keychain. Preserve the runner's keychains.
security list-keychains -d user | {
  set --
  while IFS= read -r entry; do
    entry="$(printf '%s' "$entry" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')"
    [ -z "$entry" ] || set -- "$@" "$entry"
  done
  security list-keychains -d user -s "$@" "$keychain"
}
security import "$certificate" -k "$keychain" \
  -P "$MACOS_CODESIGN_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s \
  -k "$keychain_password" "$keychain" > /dev/null
rm -f "$certificate"

# Self-signed, so codesign only finds it by hash; it is untrusted by design.
identity="$(security find-identity -p codesigning "$keychain" |
  awk '/^ *1\)/ { print $2; exit }')"
if [ -z "$identity" ]; then
  echo "No code-signing identity in the certificate" >&2
  exit 1
fi
# Fail before building Flutter if the imported private key cannot sign.
probe="$RUNNER_TEMP/codesign-probe"
cp /usr/bin/true "$probe"
codesign --force --sign "$identity" --keychain "$keychain" "$probe"
codesign --verify --strict "$probe"
rm -f "$probe"
echo "MACOS_CODESIGN_IDENTITY=$identity" >> "$GITHUB_ENV"
echo "MACOS_CODESIGN_KEYCHAIN=$keychain" >> "$GITHUB_ENV"
