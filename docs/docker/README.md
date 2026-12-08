# Senpwai in Docker

Two images package the same Linux application. The Dockerfile, Compose files
and scripts live in [`tool/docker`](../../tool/docker).

- **Browser** (`browser`, the default): a LinuxServer Selkies desktop, opened
  at `https://localhost:3001`. Works with Docker Desktop, Linux servers and NAS
  devices. The browser displays the existing desktop app; this is not a web
  rewrite.
- **Desktop** (`desktop`): a smaller image that opens a window on an existing
  X11 or Wayland display. It does not start a web server or virtual desktop.

Both keep configuration in `/config` and downloads in `/downloads`. The
default Anime folder is `/downloads/Anime`. Use separate configuration volumes
when running the two variants at the same time.

## Prebuilt images

Install the images published by our release workflow on
[GitHub Container Registry](https://github.com/SenZmaKi/Senpwai/pkgs/container/senpwai).
No source checkout, Flutter toolchain or local build is required. Docker selects
x86_64 or ARM64 automatically.

| Channel | Browser access | Native desktop |
| --- | --- | --- |
| Stable | `ghcr.io/senzmaki/senpwai:browser` | `ghcr.io/senzmaki/senpwai:desktop` |
| Nightly | `ghcr.io/senzmaki/senpwai:browser-nightly` | `ghcr.io/senzmaki/senpwai:desktop-nightly` |

Images become available after the release's Docker workflow finishes. The
website enables its Compose download only after public image availability has
been verified. Versioned tags are also available for pinned deployments.

## Browser access

Create a setup folder and download the Compose file (or save it from the website):

```sh
mkdir -p senpwai-docker
cd senpwai-docker
curl --fail --location https://raw.githubusercontent.com/SenZmaKi/Senpwai/master/tool/docker/compose.yaml --output compose.yaml
export SENPWAI_PASSWORD='choose-a-browser-password'
export SENPWAI_DOWNLOADS="$HOME/Downloads/Senpwai"
mkdir -p "$SENPWAI_DOWNLOADS"
docker compose up -d --pull always
```

Open `https://localhost:3001`, accept the local self-signed certificate, and
sign in as `senpwai` with your chosen password. On Linux, set `PUID=$(id -u)`
and `PGID=$(id -g)` to match the owner of your download directory. Docker
Desktop handles host-file permission mapping on Mac/Windows.

The example binds the web port to localhost. To access a server from another
computer, publish it through your authenticated HTTPS reverse proxy or tunnel.
The streaming base includes desktop tools; treat access as access to the
container and its mounted files. No Docker socket or privileged mode is needed.
Application startup output is retained at `/config/logs/desktop.log`; streaming
service output is available through `docker compose logs`.

## Native X11 desktop

On a Linux X11 desktop (including an XWayland display):

```sh
mkdir -p senpwai-desktop
cd senpwai-desktop
curl --fail --location https://raw.githubusercontent.com/SenZmaKi/Senpwai/master/tool/docker/compose.desktop.yaml --output compose.yaml
export PUID=$(id -u) PGID=$(id -g)
export XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
export SENPWAI_DOWNLOADS="$HOME/Downloads/Senpwai"
test -f "$XAUTHORITY"
docker compose up -d --pull always
```

`DISPLAY` must identify the running display. The image copies the supplied
authentication cookies into a private container file with a hostname-neutral
address family. The host's Xauthority file and X11 socket directory stay
read-only. Do not use `xhost +`.

The Mac native variant requires an X server such as XQuartz, with network
clients enabled. Pass `DISPLAY=host.docker.internal:0` and mount an Xauthority
file containing that display's cookie. Docker Desktop alone cannot display a
native Mac window. The browser variant needs no XQuartz setup.

## Native Wayland desktop

Mount just the compositor socket, with user IDs matching your Linux session:

```sh
docker run --rm --name senpwai-desktop \
  -e PUID="$(id -u)" -e PGID="$(id -g)" \
  -e WAYLAND_DISPLAY="$WAYLAND_DISPLAY" -e XDG_RUNTIME_DIR=/tmp/wayland \
  -v "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY:/tmp/wayland/$WAYLAND_DISPLAY" \
  -v senpwai-desktop-config:/config \
  -v "$HOME/Downloads/Senpwai:/downloads" \
  --shm-size=1g ghcr.io/senzmaki/senpwai:desktop
```

The entrypoint checks that the socket exists before starting. GPU device
passthrough is optional; it is not required for the default software-rendered
desktop. To opt into GPU rendering, provide the matching GPU devices and set
`LIBGL_ALWAYS_SOFTWARE=0`. Native Wayland still requires a compatible host compositor.

## Credentials, sign-in and updates

Each image starts an isolated Secret Service session. A generated passphrase
and the keyring are retained in `/config` so restarts can unlock saved AniList
credentials. Protect and back up that volume: the passphrase is stored beside
the keyring, so this does not encrypt credentials against someone who can read
the entire volume. The passphrase is generated locally and is never logged.

AniList sign-in uses the bundled in-app browser in container runs. Its OAuth
callback stays inside the container rather than opening a host installation.
Container windows minimize normally instead of relying on the host's system
tray. Startup is controlled by Docker's restart policy, not a host login item.

Docker owns application updates. Container runs keep signed-feed update checks and the navbar update notification,
but never download or install AppImages. A notification is shown only after the
matching release has its Docker availability marker. Clicking it opens a dialog
with copyable Compose commands and the image version for the current variant.
The same instructions and a manual update check are available in Settings. For published images,
pull the selected channel tag and recreate the container; mounted data remains:

```sh
docker compose pull
docker compose up -d
```

To use nightlies, set `SENPWAI_IMAGE` to the corresponding `*-nightly` image
before starting Compose. For pinned deployments, update the `image:` version
in your Compose file first. Keep using the same setup folder and volumes.

## Release tags

The publishing workflow produces `VERSION-browser` and `VERSION-desktop` tags,
with multi-platform manifests for x86_64 and ARM64. Stable aliases are `browser`
and `desktop`; nightly aliases are `browser-nightly` and `desktop-nightly`.
Prereleases only receive versioned tags. GitHub Releases receives
`docker-images.json` only after both images have been published. The downloads
page uses that marker before enabling public Docker instructions. Local website development shows the same published image references.

## Development builds

Local compilation is only needed when developing Senpwai. See
[building images locally](local-builds.md) for the developer workflow.
