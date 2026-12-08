# Linux AppImage packaging

`bundle-appimage.sh APPDIR ARCHITECTURE` runs after the release workflow has
assembled the Flutter bundle, AppRun, desktop file, icon and optional WPE runtime.
It supports `x86_64` and `aarch64` Linux builders.

The script scans every ELF file, including Dart native assets and WPE helper
processes. It rejects missing dependencies, then uses a version- and
checksum-pinned linuxdeploy to collect the resolved shared libraries and their
copyright files. Explicit library inputs override desktop assumptions in
linuxdeploy's default exclusion list, including mpv's audio dependencies.

Flutter's `usr/bin/lib` becomes a symlink to `usr/lib`, so Flutter and linuxdeploy
share one physical library directory. Packaging also includes GLib schemas, GIO
modules (including TLS), GDK image loaders, MIME data and the hicolor theme index.
These modules are copied before scanning, so their native dependencies are also
collected. AppRun selects the bundled resources without forcing a display backend.

The host still provides glibc, the C++ runtime and the graphics stack (X11/Wayland client libraries,
OpenGL/EGL and GPU drivers). Release builds use Ubuntu 22.04 containers and the matching WPE SDK/runtime
release (`wpe-sdk-2.50.4-ubuntu22.04`). Clang 18 and CMake 3.31.6 satisfy the
webview plugin's build-tool requirements while targeting glibc 2.35. The WPE
runtime is installed alongside the SDK so its link-time dependencies resolve.
The clean verification environment is also Ubuntu 22.04.

Keeping `libstdc++` and `libgcc_s` on the host also lets newer Mesa/LLVM drivers
use their matching runtime. Bundling Jammy's older C++ runtime can otherwise
hide a newer host runtime and break EGL with a `GLIBCXX_3.4.32` version error.

For browser-access and native-display Docker images, see
[Docker packaging](../../docs/docker/README.md).

## Clean, offline startup check

Build the verification image independently of the app's build environment:

```sh
docker build --platform linux/amd64 -f tool/linux/Dockerfile.smoke -t appimage-smoke .
```

It installs a virtual display, D-Bus and Mesa drivers, but deliberately omits GTK,
libsecret, mpv, Ayatana, WPE and libtorrent. Extract the finished AppImage on Linux
with `--appimage-extract`, then mount its `squashfs-root` read-only:

```sh
mkdir -p build/appimage-smoke
docker run --rm --platform linux/amd64 --network none \
  --user "$(id -u):$(id -g)" \
  -v "$PWD/tool/linux:/tools:ro" \
  -v "$PWD/squashfs-root:/app:ro" \
  -v "$PWD/build/appimage-smoke:/output" \
  appimage-smoke /app APP_BINARY /output
```

Replace `APP_BINARY` with `senpwai` or `sentorr`. Use a matching architecture for
the image and AppImage; Docker's `--platform linux/amd64` can emulate x64 on an
ARM Mac. Some AppImage runtime binaries cannot execute under that emulation;
extracting their SquashFS payload with `unsquashfs -o OFFSET` avoids that launcher
limitation. The offset must be read from the artifact, not assumed constant.

The check resolves every bundled ELF's dependencies, runs AppRun offline under
Xvfb, and requires the process and an application window to remain present after
25 seconds. It rejects a baseline containing the key application libraries and
writes dependency/startup/window logs, a package inventory and `screen.xwd`.

Passing establishes dependency resolution and GUI startup in that environment.
It does not verify playback, torrent transfer, browser navigation, a desktop tray
host, GPU acceleration, or all libraries loaded dynamically after startup.
