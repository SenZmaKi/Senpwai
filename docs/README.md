# Docs

## Architecture

- [extensions.md](architecture/extensions.md): how sources work as
  user-installed JS extensions. Read before touching `lib/extensions/`,
  planners, source resolvers or the browser transport.
- [downloads.md](architecture/downloads.md): the download queue, persistence
  and recovery.
- [android.md](architecture/android.md): the single long-lived Android engine,
  background downloads and tracker checks.

## Writing extensions

- [api.md](extensions/api.md): the extension API, with TypeScript
  declarations in [extension-api.d.ts](extensions/extension-api.d.ts).
- [repositories.md](extensions/repositories.md): the repository format and
  what the app checks on install.

## Development

- [testing.md](testing.md): test tags and Android device testing.

## Docker

- [docker](docker/README.md): the browser and native desktop images, local
  builds, sign-in and updates.

## Releasing

- [releasing](releasing/README.md): versioning, the release workflow and
  secrets.
- [nightly.md](releasing/nightly.md), [update-feeds.md](releasing/update-feeds.md),
  [signing-keys.md](releasing/signing-keys.md),
  [error-reports.md](releasing/error-reports.md).

The website has its own [README](../website/README.md).
