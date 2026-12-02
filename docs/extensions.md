# Extensions: architecture and handoff

Senpwai ships with no content sources, no source hostnames and no default
extension repository. Every source comes from an extension the user installs
from a repository they add. Read this before touching `lib/extensions/`,
`lib/downloads/planners/`, `lib/downloads/source_resolver*` or the browser
transport.

- Writing extensions: [extension-api.md](extension-api.md), with TypeScript
  declarations in [extension-api.d.ts](extension-api.d.ts). Keep both in sync
  with `lib/extensions/js/js_prelude.dart`.
- Publishing them: [extension-repositories.md](extension-repositories.md).
- Starting a repository:
  [senpwai-extension-template](https://github.com/SenZmaKi/senpwai-extension-template),
  a template with example extensions and the extension test harness, which
  depends on this repo through a path dependency. It holds no real sources.

## Why

The app must survive takedowns aimed at sources, so it holds nothing a
takedown could target. Repositories are run by others, under their own
identities (the Mihon model). Extensions are JavaScript on an embedded QuickJS
engine, because Flutter can't load Dart at runtime and iOS forbids it. A
declarative format was rejected: real sites need code (form decoding,
encoded links).

## Isolates

```
UI isolate:   UI · settings · AniList and update networking (no browser routing)
              SourceCatalog (manifests only, no extension code)
              ExtensionsNotifier → ExtensionInstaller (repositories, installs)
              BrowserTransportService (WebViews in the widget tree)
              IsolateExtensionHost ──calls/settings/cancel──▶
                  ◀──results/progress/browser requests/offline──
Extension isolate (extension_worker.dart):
              LocalExtensionHost → JsExtensionRegistry (one QuickJS engine
              per extension) → resolvers and planners
              own GlobalDio, cookie jar and cache (network/extensions/…)
              RemoteBrowserTransport → WebView work on the UI isolate
Download isolate (desktop) / Android foreground-service engine:
              transfers and libtorrent; expired links → HttpRefreshBridge →
              UI isolate → ExtensionHost.refreshHttp
Android WorkManager engine (tracking/worker.dart), per scheduled check:
              hands the check to the UI engine when it is alive; otherwise
              runs it with its own extension isolate (no browser) and queues
              downloads in the service through DownloadServiceChannel
```

On Android these are separate Flutter engines, so isolates can't be shared
between them; [android-single-engine.md](android-single-engine.md) proposes
collapsing them into one.

- `IsolateExtensionHost` spawns the worker lazily, restarts it after it dies,
  and sends a fresh `ExtensionWorkerSettings` snapshot with every call.
  `reloadExtensions()` retires the worker: calls in flight finish on the old
  extensions (for up to a minute), and new calls wait for them before a new
  worker loads the current extensions, so two workers never share the
  cookie jar and caches.
- The worker shares the UI isolate's group, so messages carry objects
  directly. Closures sent across (browser navigation policies) capture only
  sendable values.
- `transferable_error.dart` rebuilds errors with sendable fields only.

## Engine: `packages/quickjs/`

- Vendors the quickjs-ng amalgam and compiles it from source in a build hook
  for every platform. About 1 MB per platform/ABI.
- A C shim keeps `JSValue` out of Dart. Scripts post JSON to an outbox. Every
  entry drains the job queue. There are no C→Dart callbacks.
- Limits: 1 s CPU per entry, 64 MB heap and 256 KB stack.

## App side of the extension API (`lib/extensions/js/`)

- `js_prelude.dart`: `registerExtension`, errors, `ctx`, and the message
  protocol.
- `js_extension.dart`: one engine per extension.
  - Calls run in their `CancelToken` zone.
  - Error mapping: `UserError` becomes `DownloadUserError`, everything else
    becomes `SourceException`.
  - A `JsError` restarts the engine.
  - It tells the host API when the extension goes busy or idle.
- `js_host_api.dart`: the host primitives.
  - HTTP through the worker's Dio, limited to the manifest's hosts and with
    every redirect hop checked.
  - Browser modes (`navigate`, and `submitForm` with a `captureNavigation`
    regex).
  - HTML handles, crypto, sleep, and `media.parseFileNames` (the app's
    anitomy).
  - Form sessions are pooled per host while the extension is busy and close
    5 s after its last call.
- `extension_manifest.dart`: validates the manifest, including the `icon` and
  `color` the app shows. The `torrentSearch` capability changes which
  operations a source must implement.
- `extension_source.dart`: the typed facades `ExtensionSourceClient` and
  `ExtensionTorrentSearch`. Every value an extension returns is validated
  here, and download and torrent URLs must be downloadable (public, or
  declared).

## Sources in the app

- **Identity:** `SourceId` (an extension type) is `<extension>/<source>`. The
  queue, tracker and settings store it, so a source keeps its identity when
  its extension is uninstalled, and the UI shows the raw id. Extension ids
  are unique on disk (folder name = manifest id); source ids only within
  their extension. Display names aren't unique: the catalog adds the
  extension's name (or id, if those clash too) to sources sharing a name.
- **Catalog:** `SourceCatalog` reads the installed manifests on the UI
  isolate, giving name, kind (episodes or torrents), icon path, colour,
  browser use and the default limit. `AppPersistence.sources` holds the
  current one, and `ExtensionsNotifier` exposes it to widgets.
- **Settings** (`SourcePreferences`):
  - `disabledSources`: new installs start enabled.
  - `priority`: unlisted installed sources follow in install order.
  - `requestConcurrency`: per-source overrides of the manifest's host and
    episode limits.
  - `extensionSettings`: values for the settings manifests declare, by
    extension id. Only values that differ from the default are stored. The
    worker applies them to each `JsExtension.settings` with every settings
    snapshot, so they reach `ctx.settings` on the next call. The settings
    button on an installed extension's tile edits them.
  - Torrent review defaults.
- **Matching:** `DownloadSourceResolver` resolves every installed, enabled
  source.
  - Episode sources go through `ExtensionSourceResolver`, which scores in the
    app, fetches details when no exact title appears, and ranks by
    year/season.
  - Torrent indexes go through `TorrentDownloadSourceResolver`.
  - `ResolvedSourceMatches` maps `SourceId` to match state, and
    `SourceSelection` picks a source.
- **Planning:** `AnimeDownloadCoordinator` picks the planner by kind.
  - `ExtensionDownloadPlanner`: episodes, then links (audio first, then the
    closest quality), then `resolveLink`, then a probe.
  - `TorrentDownloadPlanner`: app-built queries, scoring, `.torrent`
    inspection with libtorrent, season packs, movies and manual review.
- **Refresh:** `HttpLinkRefresh` asks the job's own source to relist the
  saved anime and episode. The link must have the same id, unchanged audio
  and quality, and the same probed file name.

## Repositories (`lib/extensions/extension_repositories.dart`)

- `GitHubRepository` reads `raw.githubusercontent.com/<owner>/<repo>/HEAD/`.
  `UrlRepository` takes an index URL or the folder that holds one.
- `ExtensionInstaller`:
  - Checks every file against the index SHA-256, and caps sizes.
  - Validates the manifest against the index entry.
  - Stages into `.staging-*` and swaps through `.backup-*`, so a failed update
    keeps the old version.
  - Writes `.install.json` (repository key and version) and refuses
    overwrites from a different repository.
- `ExtensionRepositoryStore` saves the list to
  `state/extension_repositories.json`.
- UI: Settings → Sources & Search → Manage Extensions
  (`lib/ui/pages/extensions_page/`). The add-repository control offers GitHub
  (the default) or URL. Each repository lists install, update and uninstall,
  and removing a repository uninstalls what came from it.
- **Auto-update:** `ExtensionsNotifier` updates installed extensions without
  asking, and `ExtensionUpdateToast` reports what changed. It checks every
  repository at launch, and an extension's repository again when its site
  looks moved or down, at most once an hour per repository. `JsHostApi`
  raises that signal on connection failures with a working connection, on
  CDN "site down" statuses (502, 504, 521–523, 530), and on redirects to a
  host the manifest doesn't declare. It travels as
  `WorkerSourceUnreachableMessage` to `AppPersistence.unreachableExtensions`.

## Known gaps

- **No signatures yet:** indexes aren't signed. Trust is the user's choice of
  repository, plus per-file hashes. `lib/shared/signed_envelope.dart` could
  back trust-on-first-use keys.
- **Torrent sources** must be written against our API. A Hayase or Seanime
  torrent-extension adapter could sit behind `TorrentSearch`. Streaming-only
  ecosystems (HLS) don't fit a downloader.
- **Link refresh without a UI engine:** refreshing an expired link goes
  through the UI engine. If Android destroyed the Activity, or a background
  tracker check queued the download, the refresh fails as retryable after 2
  minutes and the download waits until the app is opened. Would be fixed by
  [android-single-engine.md](android-single-engine.md).
- **Local network downloads:** download URLs may only point at local or
  private addresses the manifest declares, but this is checked on the URL
  before connecting. A public hostname that resolves to a private address, or
  a redirect to one, gets through. A real guard would have to check each
  socket as it connects, and the HTTP/2 download adapter has no hook for
  that. The risk is blind GETs to LAN devices by an extension the user
  installed, so this was accepted.
- **No migration:** settings, queue entries and tracked anime saved before
  sources became extensions don't carry over their old source choices. That
  was accepted.
- **History, releases, screenshots:** see
  [dmca-hardening.md](dmca-hardening.md) for what's left before announcing.

## Working notes

- Run the static analyzers first, and run tests only when asked. Format with
  `dart format`.
- WebView paths can't run under `flutter test`; verify them in the app.
- `codex exec` needs `< /dev/null` or it hangs on stdin.
