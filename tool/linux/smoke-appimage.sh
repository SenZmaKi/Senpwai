#!/usr/bin/env bash
# Run in the minimal graphical container, with an extracted AppImage mounted read-only.
set -euo pipefail
app_dir=$(realpath "${1:?Usage: smoke-appimage.sh APPDIR BINARY OUTPUT_DIRECTORY}")
binary=${2:?Missing app binary name}
output_dir=$(realpath -m "${3:?Missing output directory}")
mkdir -p "$output_dir"
export APPDIR="$app_dir"
export LD_LIBRARY_PATH="$app_dir/usr/bin/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Refuse a contaminated baseline that could hide missing application libraries.
dpkg-query -W > "$output_dir/system-packages.txt"
for library in libgtk-3.so.0 libsecret-1.so.0 libmpv.so.2 \
  libayatana-appindicator3.so.1 libWPEWebKit-2.0.so.1 libtorrent-rasterbar.so; do
  if find /usr/lib /usr/local/lib -name "$library" -print -quit | grep -q .; then
    echo "Unexpected application library in verification OS: $library" >&2
    exit 1
  fi
done

failed=0
while IFS= read -r -d '' file; do
  [[ $(od -An -tx1 -N4 "$file" | tr -d ' \n') == 7f454c46 ]] || continue
  if ! dependencies=$(ldd "$file" 2>&1); then
    if [[ "$dependencies" == *'not a dynamic executable'* ]]; then
      continue
    fi
    failed=1
  fi
  printf '\nELF %s\n%s\n' "$file" "$dependencies"
  if [[ "$dependencies" == *'not found'* ]]; then failed=1; fi
done < <(find "$app_dir/usr" -type f -print0) > "$output_dir/dependencies.log"
if (( failed )); then
  echo "Dependency scan failed; see $output_dir/dependencies.log" >&2
  exit 1
fi

export HOME="${HOME:-/tmp/appimage-home}"
XDG_RUNTIME_DIR=$(mktemp -d)
export XDG_RUNTIME_DIR
trap 'rm -rf "$XDG_RUNTIME_DIR"' EXIT
mkdir -p "$HOME"
chmod 700 "$XDG_RUNTIME_DIR"
export LIBGL_ALWAYS_SOFTWARE=1
export APPIMAGE_SMOKE_OUTPUT="$output_dir"
export APPIMAGE_SMOKE_BINARY="$binary"
dbus-run-session -- xvfb-run -a -s "-screen 0 1280x800x24 -fbdir $XDG_RUNTIME_DIR" bash -s <<'RUN'
  set -euo pipefail
  "$APPDIR/AppRun" > "$APPIMAGE_SMOKE_OUTPUT/startup.log" 2>&1 &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true' EXIT
  sleep 25
  kill -0 "$pid"
  xwininfo -root -tree > "$APPIMAGE_SMOKE_OUTPUT/windows.log"
  # xwininfo lists client windows with their X11 application class.
  window_found=0
  while IFS= read -r id; do
    xwininfo -id "$id" > "$APPIMAGE_SMOKE_OUTPUT/window-$id.log"
    if grep -q 'Map State: IsViewable' "$APPIMAGE_SMOKE_OUTPUT/window-$id.log"; then
      window_found=1
    fi
  done < <(awk -v app="$APPIMAGE_SMOKE_BINARY" 'tolower($0) ~ app { print $1 }' "$APPIMAGE_SMOKE_OUTPUT/windows.log")
  test "$window_found" -eq 1
  cp "$XDG_RUNTIME_DIR/Xvfb_screen0" "$APPIMAGE_SMOKE_OUTPUT/screen.xwd"
RUN
echo "PASS: all ELF dependencies resolved and $binary kept a window open for 25 seconds."
