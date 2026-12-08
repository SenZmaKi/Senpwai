#!/usr/bin/env bash
# Run on Linux after assembling the Flutter bundle and any WPE runtime.
set -euo pipefail

app_dir=$(realpath "${1:?Usage: bundle-appimage.sh APPDIR ARCHITECTURE}")
architecture=${2:?Missing AppImage architecture}
case "$architecture" in
  x86_64) checksum=c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d ;;
  aarch64) checksum=620095110d693282b8ebeb244a95b5e911cf8f65f76c88b4b47d16ae6346fcff ;;
  *) echo "Unsupported architecture: $architecture" >&2; exit 1 ;;
esac

# Flutter expects bin/lib; linuxdeploy expects usr/lib. Keep one physical copy.
if [[ ! -L "$app_dir/usr/bin/lib" ]]; then
  test ! -e "$app_dir/usr/lib"
  mv "$app_dir/usr/bin/lib" "$app_dir/usr/lib"
  ln -s ../lib "$app_dir/usr/bin/lib"
fi
export LD_LIBRARY_PATH="$app_dir/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
if [[ -z "${LINUXDEPLOY:-}" ]]; then
  LINUXDEPLOY="$work_dir/linuxdeploy.AppImage"
  curl --fail --location --retry 4 --retry-all-errors \
    "https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-$architecture.AppImage" \
    --output "$LINUXDEPLOY"
  printf '%s  %s\n' "$checksum" "$LINUXDEPLOY" | sha256sum --check
  chmod 755 "$LINUXDEPLOY"
fi

# GTK detects image types through shared MIME data; GDK/GIO load modules
# dynamically, so copy those modules BEFORE collecting their ELF dependencies.
gdk_library=$(ldconfig -p | awk '$1 == "libgdk_pixbuf-2.0.so.0" && !found { print $NF; found=1 }')
system_lib_dir=$(dirname "$(realpath "$gdk_library")")
gdk_modules="$system_lib_dir/gdk-pixbuf-2.0/2.10.0"
mkdir -p "$app_dir/usr/lib/gdk-pixbuf-2.0" "$app_dir/usr/lib/gio" \
  "$app_dir/usr/share/glib-2.0" "$app_dir/usr/share/icons/hicolor"
cp -a "$gdk_modules" "$app_dir/usr/lib/gdk-pixbuf-2.0/"
cp -a "$system_lib_dir/gio/modules" "$app_dir/usr/lib/gio/"
cp -a /usr/share/mime "$app_dir/usr/share/"
cp -a /usr/share/glib-2.0/schemas "$app_dir/usr/share/glib-2.0/"
cp /usr/share/icons/hicolor/index.theme "$app_dir/usr/share/icons/hicolor/"
# Relative module names resolve through AppRun's LD_LIBRARY_PATH. This is the
# relocation scheme used by linuxdeploy's GTK plugin, without forcing X11.
sed -i "s|$gdk_modules/loaders/||g" \
  "$app_dir/usr/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache"
for module in "$app_dir/usr/lib/gdk-pixbuf-2.0/2.10.0/loaders/"*.so; do
  ln -sf "gdk-pixbuf-2.0/2.10.0/loaders/$(basename "$module")" \
    "$app_dir/usr/lib/$(basename "$module")"
done

# linuxdeploy's default exclusion list assumes a desktop installation. Explicitly
# deploy all resolved dependencies except glibc and the host graphics stack.
# Scan every ELF, including native assets and helper processes, not just the app.
while IFS= read -r -d '' file; do
  [[ $(od -An -tx1 -N4 "$file" | tr -d ' \n') == 7f454c46 ]] || continue
  if ! dependencies=$(ldd "$file" 2>&1); then
    if [[ "$dependencies" == *'not a dynamic executable'* ]]; then
      continue
    fi
    printf 'Cannot resolve dependencies of %s:\n%s\n' "$file" "$dependencies" >&2
    exit 1
  fi
  if [[ "$dependencies" == *'not found'* ]]; then
    printf 'Unresolved dependencies of %s:\n%s\n' "$file" "$dependencies" >&2
    exit 1
  fi
  awk '$2 == "=>" && $3 ~ /^\// { print $3 }' <<< "$dependencies"
done < <(find "$app_dir/usr" -type f -print0) > "$work_dir/dependencies"

libraries=()
while IFS= read -r library; do
  case "$(basename "$library")" in
    ld-linux*|libc.so.*|libm.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libresolv.so.*|libutil.so.*|libanl.so.*|libnss_*.so.*) continue ;;
    libstdc++.so.*|libgcc_s.so.*) continue ;;
    libGL.so.*|libGLES*.so.*|libEGL.so.*|libGLX.so.*|libGLdispatch.so.*|libOpenGL.so.*|libglapi.so.*|libgbm.so.*|libdrm*.so.*|libvulkan.so.*|libwayland-client.so.*|libX11*.so.*|libxcb.so.*) continue ;;
  esac
  # Files already in usr/lib are handled by --deploy-deps-only.
  [[ $(realpath "$library") == "$app_dir/"* ]] && continue
  libraries+=(--library "$library")
done < <(sort -u "$work_dir/dependencies")

desktop_files=("$app_dir"/*.desktop)
test "${#desktop_files[@]}" -eq 1
icons=("$app_dir/usr/bin/share/icons/hicolor/512x512/apps/"*.png)
test "${#icons[@]}" -eq 1
NO_STRIP=1 APPIMAGE_EXTRACT_AND_RUN=1 "$LINUXDEPLOY" \
  --appdir "$app_dir" --deploy-deps-only "$app_dir/usr" \
  --desktop-file "${desktop_files[0]}" --icon-file "${icons[0]}" \
  --icon-filename "$(basename "${desktop_files[0]}" .desktop)" "${libraries[@]}"
