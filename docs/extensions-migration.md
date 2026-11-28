# Extensions migration: status and handoff

Living handoff for moving Senpwai's source integrations out of the app into
separately distributed extensions. Read this before touching `lib/extensions/`,
`lib/sources/`, or the browser transport.

## End goal

Keep the main repo free of anything a DMCA takedown could target, while users
can still add sources:

- The app ships **zero source code, no source hostnames, and no default
  extension repository URL**. Users paste a repository URL themselves (the
  Mihon model; Tachiyomi died because its maintainers ran the official
  extension repo).
- Extensions live in a **separate repository under a separate org/identity**.
  That repo may be taken down; the app must not be.
- Extensions are **JS bundles run on an embedded QuickJS runtime** (Flutter
  cannot load Dart code at runtime, and iOS forbids it). The app exposes only
  primitives: HTTP, HTML/selector parsing done in Dart, the WebView challenge
  solver, and crypto helpers. A declarative YAML format was rejected because
  AnimePahe/Kwik link decoding needs real code.
- Extensions run in a **dedicated isolate**, not the UI or download isolate.
- Compliance cleanup in the main repo: remove site names, icons and marketing
  from `README.md` and `website/` (e.g. `WhatSenpwaiDoes.astro`, the
  animeheaven/animepahe icons), keep site names out of tests and fixtures, and
  decide whether to rewrite git history (`lib/sources`, the old PyQt sources,
  the icons) or start a fresh repo before announcing.

Performance and size budget, agreed up front: QuickJS adds about 1 MB per
platform/ABI (measured 1.0 MB on macOS arm64). QuickJS is used on Apple
platforms too, so every platform runs the same engine. JS only resolves
links, never moves bytes. Keep the bridge coarse: Dart parses HTML and JS
receives batched `{text, attrs, fields}` results.

## Done: step 1, extension isolate with Dart sources inside it

Commits `6157f10` (isolate move) and `b37d2f2` (HTTPS upgrade fix) on
`master`.

### Isolate architecture now

```
UI isolate:   UI · settings · AniList/filler/update Dio (GlobalDio, no browser)
              BrowserTransportService (WebViews in the widget tree)
              IsolateExtensionHost ──calls/settings/cancel──▶
                  ◀──results/progress/browser requests/offline── 
Extension isolate (lib/extensions/extension_worker.dart):
              LocalExtensionHost → existing lib/sources + planners/resolvers
              own GlobalDio + cookie jar + cache (network/extensions/…)
              RemoteBrowserTransport → forwards WebView work to the UI isolate
Download isolate (desktop) / Android foreground-service engine:
              transfers + libtorrent; expired links → HttpRefreshBridge →
              UI isolate → ExtensionHost.instance.refreshHttp
```

### Key pieces (`lib/extensions/`)

- `extension_host.dart`: the `ExtensionHost` boundary. It covers resolveSource,
  resolveAll, plan, the two Nyaa manual-search calls, refreshHttp,
  clearHttpCache and clearNetworkSession. It is set as `ExtensionHost.instance`
  in `AppPersistence.initialize`. This is roughly the surface JS extensions
  will implement.
- `isolate_extension_host.dart`: the UI side.
  - Lazily spawns the worker and restarts it on the next call after it dies.
  - Sends a fresh `ExtensionWorkerSettings` snapshot (SourceDirectory,
    SourcePreferences, cache TTLs) with every call; maintenance calls skip it.
  - Forwards progress, and cancels worker calls from the caller's zone
    `CancelToken` (`currentRequestCancelToken()`).
  - Cancellations that start in the worker (the user closing browser
    verification) cancel the caller's token too.
  - Uses `errorsAreFatal: false`, so stray async errors don't kill the worker.
- `extension_protocol.dart`: typed messages. The worker shares the UI isolate's
  group, so objects are sent directly with no JSON codecs.
- `remote_browser_transport.dart`:
  - `RemoteBrowserTransport` (worker) and `BrowserTransportServer` (UI) handle
    `send`, cancel, the user-cancel callback, and Kwik form-session batches.
  - Batches a dead worker leaves open are released.
  - With no browser available, requests fail with the retryable
    `BrowserUnavailableException`.
- `transferable_error.dart`: rebuilds `DioException`, `SourceException` and
  `DownloadUserError` with only sendable fields. Anything that can't cross
  becomes an `ExtensionHostException`.
- `source_extension_runtime.dart`: the worker bootstrap (paths, logging to
  `extensions.log`, Dio stack, offline forwarding), `applySourceNetworkSettings`
  (per-host limits and browser origins), and `LocalExtensionHost`.

### Supporting changes

- **Browser transport:** a `BrowserTransport` interface was added, and
  `BrowserTransportService` implements it.
- **`GlobalDio`:** `initialize` takes explicit directories plus an optional
  `browserTransport`, and only that isolate's browser gets routed hosts. The UI
  isolate's Dio has no browser routing now.
- **`NetConfig`:** takes a cache directory and a User-Agent. The worker reuses
  the UI isolate's User-Agent so download links stay valid.
- **Source selection:** `SourceSelection`, in `downloads/source_resolver.dart`,
  is the pure source-selection logic used on the UI side.
- **AnimePahe:** the Kwik navigation policy captures only a string, so it can
  cross isolates.
- **HTTPS upgrade:** `BrowserHttpClientAdapter` upgrades `http://` browser
  requests to `https://` before choosing the session. AnimePahe's
  `http://pahe.win/...` links (seen on Jujutsu Kaisen) failed with WebKit
  "Load failed", because an HTTPS page can't fetch plain HTTP.
- **Storage usage and clear actions** cover both network stacks.

### Verification so far

- **Static and tests:** `flutter analyze` is clean. `flutter test` passed 236
  tests with 26 skipped; the skips are opt-in tags `browser`, `network` and
  `local-http`, defined in `dart_test.yaml`.
- **Extension tests:** `test/extensions/` spawns real worker isolates with a
  scripted bootstrap.
- **Codex audit:** a read-only audit found 7 items. 6 were fixed with tests.
  The 7th, that direct-source tests use native HTTP, is not a real issue
  because those suites are skipped `browser` tests that can't run under
  `flutter test`.
- **Manual:** the user ran an AnimePahe download end to end on macOS, and it
  works, including JJK after the HTTPS fix.

## Done: step 2, JS runtime and extension API

Commit `e623c90` on `master`.

The API reference for extension authors is `docs/extension-api.md`, with
TypeScript declarations in `docs/extension-api.d.ts`. Keep both in sync with
`js_prelude.dart`.

### Engine: `packages/quickjs/`

- A path package that vendors the quickjs-ng v0.18.0 amalgam
  (`third_party/quickjs-ng/`, see `UPSTREAM`).
- A build hook (`hook/build.dart`, `native_toolchain_c`) compiles it from
  source for every platform. Nothing prebuilt is published.
- **C shim** (`src/quickjs_shim.c`):
  - Dart never touches a `JSValue`, whose layout differs on 32-bit, and
    never needs the `static inline` API.
  - Six exports: `sq_new`, `sq_free`, `sq_eval`, `sq_call`,
    `sq_take_outbox`, `sq_free_string`.
  - Scripts post JSON strings to an outbox through `__post`.
  - Every entry runs the job queue to completion before returning.
  - There are no C→Dart callbacks.
- **Limits:**
  - The interrupt handler enforces a CPU deadline per entry (1 s).
  - Memory is capped at 64 MB and the stack at 256 KB.
  - `JS_UpdateStackTop` runs on every entry because a Dart isolate can
    resume on another thread.
- `QuickJsEngine` (`lib/quickjs.dart`) is the Dart wrapper. It throws
  `JsError`, whose `interrupted` flag marks a slice timeout.

### App side: `lib/extensions/js/`

- `js_prelude.dart`:
  - The JS half of the API: `registerExtension`, `SourceError`, `UserError`
    and the per-call `ctx`.
  - The message protocol: invoke, settle and cancel go in; `host`,
    `result`, `log` and `registered` messages come out.
  - Host requests carry their call id, which scopes cancellation.
- `js_extension.dart` (`JsExtension`), one engine per extension:
  - The engine starts lazily, and registration is validated against the
    manifest.
  - Every host request runs in its call's `CancelToken` zone. Cancelling a
    call completes it immediately and tells JS to reject later `ctx` calls.
  - A host failure that JS rethrows unchanged comes back as the original
    Dart error (it's looked up by `ref`).
  - Error mapping: `UserError` becomes `DownloadUserError`; anything else
    becomes `SourceException` with the JS stack.
  - Any `JsError` (timeout, out of memory, our own bug) disposes the engine
    and fails the pending calls. The next call restarts it.
- `js_host_api.dart` (`JsHostApi`), the host primitives:
  - HTTP through the worker's Dio, limited to the manifest's hosts.
  - HTML handles per call.
  - Crypto: digest and AES-CBC/CTR/GCM.
  - Sleep.
- `extension_manifest.dart` validates `manifest.json`: hosts, browser
  hosts, host concurrency, sources and the settings schema.
- `extension_source.dart` (`ExtensionSourceClient`) is the typed facade over
  a source, with models that validate whatever the extension returns.
- `extension_registry.dart` loads `<appData>/extensions/<id>/` and skips
  broken extensions with a log entry.
- **Worker wiring** (`source_extension_runtime.dart`):
  - The bootstrap loads the registry into `LocalExtensionHost.extensions`.
  - `applySourceNetworkSettings` merges the manifests' host limits and
    browser origins. Built-in sources win on conflicts.
- **New `AppPaths` field:** `extensionsDirectory` (`<root>/extensions`).

### Dart-side policy (generic)

- `downloads/source_resolver/extension.dart` (`ExtensionSourceResolver`):
  - The AnimeHeaven matcher, generalized.
  - Fuzzy scoring stays in the app.
  - `details` is only called when no search result title matches exactly.
- `downloads/planners/extension.dart` (`ExtensionDownloadPlanner`):
  - **Episodes:** fractional numbers are dropped.
  - **Link choice:** the requested audio first, then the closest quality,
    using the existing fallback notices.
  - **Undeclared quality:** read from the probed file name after the
    download is probed.
  - **Recovery recipe:** `animeLocator` is the anime id and `linkLocator` is
    the link id.
  - `refresh(job)` re-resolves exactly that link. It fails if the file name
    changed.

### Verification so far

- **Static:** `flutter analyze` and `dart analyze packages/quickjs` are clean.
- **Tests:** they pass.
  - The quickjs package suite: 9 tests.
  - `test/extensions/js_extension_test.dart`: 24 tests, run 3 times.
  - `test/extensions/extension_planner_test.dart`: 8 tests, tagged
    `local-http`, against a loopback server.
  - Full `flutter test`: 260 passed, 27 skipped by tag.
  - The build hook compiled the engine under `dart test` and `flutter test`
    on macOS. Android, iOS, Windows and Linux builds are not verified.
  - The fixture extension is in `test/extensions/support/`.
- **Codex audit:** it found 12 items.
  - Fixed, with tests:
    - error description can no longer escape the CPU limit
    - every native redirect hop is checked against `hosts`
    - local and private download URLs are refused
    - outbox, HTML-handle and pending-request caps
    - malformed or unreadable errors are handled
    - a call that waits on nothing fails
    - stopping a call or engine cancels its host work, and host-originated
      cancels still reach the caller
    - planning tries later undeclared-quality links
    - refresh rejects a link whose declared audio or quality changed
  - Documented as limits instead:
    - WebView redirects (only the final URL can be checked)
    - `cookies: false` on browser hosts
    - HTTP response size
    - DNS names that resolve to private addresses
- **TypeScript declarations:** `docs/extension-api.d.ts` type-checks a sample
  extension under `tsc --strict --checkJs`, and rejects wrong id, resolution
  and audio types.

## Step 3: porting sources to JS

AnimeHeaven: commit `0887e78` (app) and `df682b1` (extensions repo).
TokyoInsider: commit `97c6c21` (app) and `3163363` (extensions repo).
AnimePahe: commit `52ba07e` (app) and `fdbb61a` (extensions repo).
Nyaa: committed with torrent sources.

### Extension repository (local for now)

- `../senpwai-extensions/` is a separate git repo with no remote yet. It holds
  `animeheaven/` (`manifest.json` and `index.js`), a copy of
  `extension-api.d.ts`, and `install.sh`.
- `install.sh` copies extensions into the sandboxed macOS app's data folder:
  `~/Library/Containers/com.senpwai.app/.../SenpwaiData/extensions/`. The
  `SENPWAI_DATA` variable overrides the target. Restart the app after
  installing.
- **Plan agreed with the user:** port every source first, then do the
  final migration commit that removes all source code and names from this
  repo, including the per-source tests, which move to the extensions repo.
- AnimeHeaven: the extension's ids are anime `anime.php?<id>` queries and episode gate
  keys. It has one link per episode (`id: 'sub'`, `audio: 'ja'`, quality left
  undeclared), and it retries the gate request up to 3 times on a
  `HostError`.
- TokyoInsider:
  - It's browser-routed (Cloudflare refuses native requests with a 403).
  - `search` returns the whole `/anime/list` catalogue (about 6,000
    entries, `reference` cache). It's memoized in the engine for a day, with
    one shared load across parallel searches.
  - Anime ids are paths under `/anime/`, and episode ids are absolute
    episode URLs. Encoded links are decoded in JS with
    reverse + rot13 + base64 + XOR.
  - Link ids are file names. Quality and audio come from
    `ctx.media.parseFileNames`.
- Nyaa:
  - A torrent source (`capabilities: ["torrentSearch"]`) that implements
    only `searchTorrents`. It reads the first page sorted by seeders and
    keeps only "Anime - English-translated" rows.
  - Each search takes two batched round trips: the rows with field specs,
    then every row's cells in parallel. `:nth-child` is unreliable in Dart's
    `html` package, so it isn't used.
- AnimePahe:
  - `animepahe.pw`, `pahe.win` and `kwik.cx` are all browser hosts.
  - Anime ids are AnimePahe's numeric ids, because sessions rotate. The
    current session travels in `data`, is memoized per engine, and is found
    again by searching the title (up to 5 pages) when a saved download is
    refreshed.
  - Episode numbers are made relative to the first listed episode, because
    sequels can continue the previous season's numbering. The extension reads
    one release page either side of the estimate for the requested range.
  - Link ids are the option labels with the size estimate stripped. Links
    are sorted smallest first, so equal qualities prefer the smaller file.
  - `resolveLink` goes from pahe.win to the Kwik page. It decodes the packed
    form in JS, then submits it with `browserMode: 'submitForm'` and a
    `captureNavigation` regex that accepts only a non-Kwik HTTPS file URL.
    The result is a direct URL plus a Kwik `Referer`.

### App routing

- `_extensionSlots` in `source_extension_runtime.dart` maps built-in slots to
  extension source keys (`<extension>/<source>`): `animeheaven/animeheaven`,
  `animepahe/animepahe`, `tokyoinsider/tokyoinsider` and `nyaa/nyaa`.
- `LocalExtensionHost` passes the installed ones as `extensionSources` to
  `DownloadSourceResolver` (which uses `ExtensionSourceResolver`) and to
  `AnimeDownloadCoordinator` (which uses `ExtensionDownloadPlanner`).
  Without the extension, the built-in Dart source still runs.
- `AnimeheavenSourceMatch`, `AnimepaheSourceMatch` and
  `TokyoinsiderSourceMatch` are
  `SourceMatch<Object>`. The match's type picks the planner: `ExtensionAnime`
  means the extension, anything else means the Dart source.
- `HttpRecoveryRecipe.extensionSource` records the source key that planned a
  job. `HttpLinkRefresh.refresh(job, extensions:)` gives those jobs to that
  extension's `ExtensionDownloadPlanner.refresh`. Built-in TokyoInsider jobs
  also set `linkLocator`, so `linkLocator` alone can't tell them apart.
- **Browser modes:** `browserMode: 'navigate' | 'submitForm'`, plus a
  `captureNavigation` regex on `ctx.http` (browser hosts only). The regex
  becomes a `BrowserNavigationPolicy` closure that captures only the pattern
  string, so it can cross to the UI isolate.
  - A captured navigation answers 302 with `location`. Its URL skips the
    `hosts` check, and comes back as a download URL that `allowsDownloadUri`
    checks.
  - `JsHostApi` opens a form-session batch per host on first use and closes
    it 5 s after the extension's last call ends (`busy` and `idle` come from
    `JsExtension`). This replaces the Dart planner's `kwikBatch`.
- **Year and season:** `ExtensionAnime` has optional `year` and `season`.
  `ExtensionSourceResolver` ranks title-eligible matches by same year, then
  same season, then score, then title length, which ports the AnimePahe
  matcher's ordering.
- **Torrent sources:**
  - `lib/downloads/torrent_search.dart` defines `TorrentResult` (title,
    torrentUrl, magnetUrl?, sizeBytes, publishedAt, seeders, leechers,
    downloads?) and the `TorrentSearch` interface. The built-in `nyaa.Source`
    and `ExtensionTorrentSearch` implement it, and `nyaa.AnimeResult` and
    `Pagination` are gone from the Nyaa path.
  - `NyaaMatcher`, `NyaaDownloadSourceResolver` and `NyaaDownloadPlanner`
    take a `TorrentSearch`. Search terms, scoring, `.torrent` inspection,
    season packs, movies and the manual review stay in the app.
  - Duplicates are now dropped by `torrentUrl` instead of the magnet, which
    is optional.
  - The torrent capability decides the required operations
    (`ExtensionSourceManifest.requiredOperations`).
  - A torrent source only fills the torrent slot (`nyaa/nyaa`), and episode
    sources only fill the others. Torrent sources never get an
    `ExtensionDownloadPlanner`.
- **New host primitive:** `ctx.media.parseFileNames(names)` runs the app's
  anitomy parser, plus `parseResolution`, in one round trip. It returns
  title, season, episode, resolution and audio.
- **Behaviour change:** with an extension installed, the source's
  request-concurrency setting only caps per-host requests. Episode
  concurrency comes from the manifest's `maxConcurrentEpisodes`.

### Verification

- **Static:** `flutter analyze` is clean, and the extension type-checks under
  `tsc --strict --checkJs`.
- **End-to-end test:** `test/extensions/installed_extension_test.dart` is
  tagged `network` and needs `SENPWAI_EXTENSIONS`. It runs the extension
  through the production `IsolateExtensionHost` worker against the live site.
  4/4 passed:
  - It matches the same anime as the Dart source.
  - It plans the same files, sizes and source file names as the Dart source.
  - It refuses English audio when audio fallback is off.
  - It refreshes a job to the same file.
- **Mirrors:** the gate page picks a different mirror subdomain on every
  request, so the test compares file keys, not URLs.
- **Full suite:** `flutter test` passed 260 tests with 28 skipped.
- **Not yet verified:** a download from inside the running app.
- **TokyoInsider:** `integration_test/browser_extension_test.dart` runs with
  `flutter test ... -d macos` and real WebViews. It copies the extension from
  the app's data folder (install it with `install.sh` first), then compares
  it with the built-in source running in a second worker. The macOS run
  doesn't forward the app's output, so progress and failures go to
  `integration_test.log` in the app's support folder.
- **Nyaa:** `installed_extension_test.dart` installs `nyaa` too. Against the
  live site through the production worker, the extension produced:
  - a match for Frieren
  - the same manual-review candidates (titles, URLs, sizes and smart scores)
  - the same planned torrents, sizes and episode files as the built-in index
  The planners run one after the other, because together they draw a 429
  from Nyaa. 7/7 passed.
- **Downloads aren't part of these tests.** Planning already probes each
  resolved URL (size and file name), and the download layer has its own
  tests, so the e2e tests stop once the direct link resolves and refreshes.
- **AnimePahe live run:** `integration_test/browser_extension_test.dart
  --dart-define=SOURCE=animepahe` was run against the live site with real
  WebViews, using MHA Season 2, which AnimePahe numbers from 14. Results:
  - Both sources matched id 1719.
  - The plans were identical for episodes 24–25 (1080p, Japanese, file names
    and byte-exact sizes), which also exercises Kwik's `submitForm` capture.
  - Refresh returned the same file.
  - The built-in AnimePahe planner throws when the last requested episode
    doesn't exist, so that case keeps its range inside the season.
- **TokyoInsider live status: unverified.** In the harness, the request
  after verification timed out for the built-in source too. The user reports
  TokyoInsider is currently broken in the app as well, so the port has only
  been checked statically.

## Known gaps

- **Tracking on Android:** the tracker (`TrackingScheduler`, a
  `Timer.periodic` in the UI isolate) only runs while the UI engine is alive.
  On Android, checks effectively happen when the app is opened. The foreground
  service stops when the download queue empties.
- **Link refresh without a UI engine:** if Android destroys the Activity while
  downloads continue, `refreshHttp` has no UI isolate to answer it. It fails as
  retryable after 2 minutes.
- **Leftover data:** old source cookies and cached responses in the UI
  isolate's `network/cookies` and `network/dio_cache` are orphaned until the
  user clears them or the cache expires. This is harmless.
- **Session-level test:** no test covers `prepareDownloads`
  user-cancellation; the token behaviour is covered in the isolate tests.

- **JS sources aren't reachable from the UI yet.** `ExtensionHost` and the
  queue still identify sources with the `AnimeSource` enum.
  `ExtensionDownloadPlanner` takes a `jobSource` to borrow an enum slot until
  step 4 replaces the enum.
- **Extension settings:** only manifest defaults apply. Stored values and a
  settings UI come with step 4. `JsExtension.settings` is the hook for them.
- **Browser origins:** `AppPersistence` reconciles WebView sessions against
  the source directory's origins only. Once the directory stops listing
  sources, extension `browserHosts` must feed that reconcile, or a directory
  update will close their sessions.

## Next steps

Numbers match the step numbers used above.

3. **Port the sources to JS.** All four are done. A Hayase or Seanime
   torrent-extension adapter would sit beside the Nyaa extension, behind the
   same `TorrentSearch` interface.
   Then do the final migration commit: delete the Dart sources, planners,
   matchers, per-source tests, `Object` match dispatch and every source name,
   and move the tests to the extensions repo.
4. **Extension repository and trust.**
   - Repo index JSON listing id, version, apiVersion, sha256 and signature.
   - Reuse `lib/shared/signed_envelope.dart` for signatures; trust each
     repository's key the first time it's added.
   - Add an "Add repository" onboarding flow, with no default URL.
   - Install, update and uninstall extensions.
5. **Generalize source-specific UI and settings.**
   - Nyaa review (`ui/pages/anime_page/nyaa_review/`) becomes a generic
     torrent-candidate review keyed on a capability flag.
   - Concurrency settings and `SourceConcurrencyLimits` come from extension
     manifests.
   - `SourceDirectory` (`senpwai.com/source-directory.json`) and the
     `AnimeSource` enum become extension-provided.
6. **Port the remaining sources** to JS in the separate repo, then delete
   `lib/sources/`, `lib/downloads/planners/`, `lib/downloads/source_resolver/`
   and the Dart source tests.
7. **Move the tracker into the extension side**, and add Android background
   checks: a WorkManager job or the foreground-service engine. Browser-gated
   extensions would need `HeadlessInAppWebView` there, or should be skipped
   until the app opens.
8. **Compliance cleanup** of the repo, the website and git history (see End
   goal).

## Working notes for agents

- Work directly on `master`. Follow `AGENTS.md`:
  - Run the static analyzers first.
  - Run tests only when the user asks.
  - Commit messages are short, with no Co-Authored-By line.
  - Format with `dart format` before committing.
- To audit a change, use the `codex-audit` skill, which runs Codex read-only
  and then triages its findings. `codex exec` needs `< /dev/null` or it hangs
  on stdin.
- WebView paths can't run under `flutter test`. Verify them by having the user
  run the app. Never claim runtime success from analysis alone.
- `stash@{0}` holds a scrapped "combined ARM APK" release-packaging change.
  Don't apply it.
