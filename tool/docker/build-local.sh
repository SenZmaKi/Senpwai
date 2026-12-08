#!/usr/bin/env bash
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo_dir"
appimage=${1:?Usage: build-local.sh PATH_TO_APPIMAGE}
[[ "$appimage" == "$repo_dir/"* ]] && appimage=${appimage#"$repo_dir/"}
test -f "$appimage"
test -f "$appimage.sha256"
name=$(basename "$appimage")
if [[ "$name" =~ ^Senpwai-(.+)-(x86_64|aarch64)\.AppImage$ ]]; then
  version=${BASH_REMATCH[1]}
  architecture=${BASH_REMATCH[2]}
else
  echo 'Expected a versioned Senpwai AppImage filename.' >&2
  exit 64
fi
platform=linux/amd64
[[ "$architecture" == aarch64 ]] && platform=linux/arm64
for variant in browser desktop; do
  docker build --platform "$platform" --file tool/docker/Dockerfile \
    --target "$variant" --build-arg "VERSION=$version" \
    --build-arg "APPIMAGE_DIR=$(dirname "$appimage")" \
    --tag "senpwai:$variant-local" .
done
printf 'Built senpwai:browser-local and senpwai:desktop-local (%s).\n' "$platform"
