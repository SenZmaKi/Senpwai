# syntax=docker/dockerfile:1
ARG BROWSER_BASE=ghcr.io/linuxserver/baseimage-selkies:ubuntunoble@sha256:7cab02f9222937ad1e704cd904534d69a2300b2406af466241817be0ce1d0493

FROM ubuntu:22.04 AS payload
ARG TARGETARCH
ARG VERSION
ARG APPIMAGE_DIR=build/release/linux
RUN apt-get update && apt-get install --yes --no-install-recommends python3 squashfs-tools
COPY ${APPIMAGE_DIR}/ /release-assets/
COPY tool/docker/extract-appimage.py /extract-appimage.py
RUN set -eu; \
    case "$TARGETARCH" in amd64) arch=x86_64 ;; arm64) arch=aarch64 ;; esac; \
    name="Senpwai-${VERSION}-${arch}.AppImage"; \
    cd /release-assets; sha256sum --check "$name.sha256"; \
    python3 /extract-appimage.py "$name" /opt/senpwai "$TARGETARCH" "$VERSION"

FROM ubuntu:22.04 AS desktop
ARG VERSION
LABEL org.opencontainers.image.title="Senpwai — native desktop" \
      org.opencontainers.image.source="https://github.com/SenZmaKi/Senpwai" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.licenses="GPL-3.0-only"
RUN apt-get update && apt-get install --yes --no-install-recommends \
      ca-certificates dbus-x11 gnome-keyring gosu tini procps xdg-utils xauth at-spi2-core \
      libegl1 libgles2 libgl1-mesa-dri libgl1 libx11-6 libxcb1 libwayland-client0 \
    && apt-get clean && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 1000 --user-group --home-dir /config senpwai
COPY --from=payload /opt/senpwai /opt/senpwai
COPY --chmod=755 tool/docker/senpwai-session tool/docker/senpwai-start tool/docker/desktop-entrypoint /usr/local/bin/
ENV SENPWAI_DOCKER_VARIANT=desktop
ENV HOME=/config PUID=1000 PGID=1000 SENPWAI_CONTAINER=1 LIBGL_ALWAYS_SOFTWARE=1
VOLUME ["/config", "/downloads"]
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/desktop-entrypoint"]

FROM ${BROWSER_BASE} AS browser
ARG VERSION
LABEL org.opencontainers.image.title="Senpwai — browser desktop" \
      org.opencontainers.image.source="https://github.com/SenZmaKi/Senpwai" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.licenses="GPL-3.0-only"
RUN apt-get update && apt-get install --yes --no-install-recommends gnome-keyring at-spi2-core \
    && apt-get clean && rm -rf /var/lib/apt/lists/*
COPY --from=payload /opt/senpwai /opt/senpwai
COPY --chmod=755 tool/docker/senpwai-session tool/docker/senpwai-start /usr/local/bin/
COPY --chmod=755 tool/docker/browser-autostart /defaults/autostart
COPY --chmod=755 tool/docker/browser-autostart /defaults/autostart_wayland
COPY --chmod=755 tool/docker/browser-init /custom-cont-init.d/10-senpwai
COPY website/public/favicon.png /usr/share/selkies/www/icon.png
ENV SENPWAI_DOCKER_VARIANT=browser
ENV TITLE=Senpwai SENPWAI_CONTAINER=1 \
    PIXELFLUX_WAYLAND=false AUTO_GPU=false START_DOCKER=false NO_GAMEPAD=true NO_WEBCAM=true \
    LIBGL_ALWAYS_SOFTWARE=1
EXPOSE 3001
VOLUME ["/config", "/downloads"]
