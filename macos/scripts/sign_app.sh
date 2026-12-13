#!/bin/sh
# Flutter may refresh native frameworks during incremental builds. Seal the
# containing bundle after all embedding has completed, then verify the result.
# Releases sign with the certificate from import_signing_certificate.sh; without
# one the bundle is ad-hoc signed and its identity changes with every build.
set -eu
if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
  echo "Usage: $0 /path/to/Senpwai.app" >&2
  exit 64
fi
identity="${MACOS_CODESIGN_IDENTITY:--}"
if [ "$identity" = "-" ]; then
  codesign --force --sign - \
    --preserve-metadata=entitlements,requirements,flags,runtime "$1"
else
  codesign --force --sign "$identity" --keychain "${MACOS_CODESIGN_KEYCHAIN:?}" \
    --preserve-metadata=entitlements,requirements,flags,runtime "$1"
  # A cdhash requirement would make keychain items unreadable after updates.
  codesign -d -r - "$1" 2>&1 | grep -q 'certificate leaf = H"'
fi
codesign --verify --deep --strict "$1"
