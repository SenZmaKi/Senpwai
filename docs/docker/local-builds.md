# Build Docker images locally

Build a Senpwai AppImage first, or download one and its matching `.sha256` file.
Place both in `build/release/linux/`, then run from the repository root:

```sh
bash tool/docker/build-local.sh build/release/linux/Senpwai-VERSION-x86_64.AppImage
```

Use the `aarch64` AppImage filename for ARM64. The script reads the version and
architecture from the filename, verifies the checksum, validates the extracted
app's version and ELF architecture, and builds both local tags:

```text
senpwai:browser-local
senpwai:desktop-local
```

The AppImage's launcher is not executed during extraction, so FUSE is not
needed. On an ARM Mac, x86_64 images run through Docker's emulation.
The image uses its distribution's C++ and graphics runtimes; the AppImage must
be built with the current packaging policy so it does not shadow them with an
older `libstdc++`.

For normal installation, use the [prebuilt image guide](README.md).
