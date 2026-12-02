# Extension API v1

Reference for writing Senpwai extensions. The implementation lives in
`lib/extensions/js/`; the prelude that defines everything below is
`lib/extensions/js/js_prelude.dart`. For a working starting point, see
[senpwai-extension-template](https://github.com/SenZmaKi/senpwai-extension-template).

TypeScript declarations for everything below are in
[extension-api.d.ts](extension-api.d.ts).
Copy it into an extension project, then either write TypeScript or add
`// @ts-check` and `/// <reference path="./extension-api.d.ts" />` to
`index.js` to get completion and type errors.

An extension is a directory named after its id holding two files:

- `manifest.json` is read without running code.
- `index.js` is a plain script (not an ES module) that calls `registerExtension`
  once. Bundle dependencies into it.

The script runs on QuickJS (ES2023). There is no DOM, no `fetch`, no
`setTimeout`, and no Node APIs. Use the `ctx` primitives instead.

## manifest.json

```json
{
  "id": "example",
  "name": "Example",
  "version": "1.0.0",
  "apiVersion": 1,
  "hosts": ["example.com", "*.cdn.example.com"],
  "browserHosts": ["example.com"],
  "hostConcurrency": { "example.com": 5 },
  "sources": [
    {
      "id": "example",
      "name": "Example",
      "capabilities": [],
      "maxConcurrentEpisodes": 5,
      "priority": 0
    }
  ],
  "settings": [
    { "key": "mirror", "type": "select", "label": "Mirror", "default": "main",
      "options": { "main": "Main", "backup": "Backup" } }
  ]
}
```

| Field | Meaning |
|---|---|
| `id` | Lowercase `[a-z0-9_.-]`. Must equal the directory name. |
| `apiVersion` | Must be `1`. Other versions are refused. |
| `hosts` | Hosts the extension may request. `*.x.com` matches subdomains of `x.com`, not `x.com` itself. Everything else is refused. |
| `browserHosts` | Hosts whose requests go through the in-app WebView session, for sites behind browser challenges. Each one must also be in `hosts`. |
| `hostConcurrency` | Maximum concurrent requests per exact host. |
| `sources[].maxConcurrentEpisodes` | Episodes resolved at once while planning. Defaults to 5. |
| `sources[].priority` | Integer, defaults to 0. Sources the user hasn't ordered under Source Priority are tried highest first, ties by `<extension>/<source>` id. |
| `sources[].capabilities` | Feature flags. `torrentSearch` makes the source a torrent index (see below). |
| `settings` | `toggle` (bool), `text` (string) or `select` (one of `options`), each with a `key`, `label`, `default` and optional `description`. Users edit them from the extension's settings button on the Extensions page; values arrive in `ctx.settings`, falling back to `default`. |

## index.js

```js
registerExtension({
  sources: {
    example: {
      async search(query, ctx) {},           // required
      async details(anime, ctx) {},          // optional
      async episodes(anime, range, ctx) {},  // required
      async links(anime, episode, ctx) {},   // required
      async resolveLink(link, ctx) {},       // optional
    },
  },
});
```

Every source in the manifest must be registered with the three required
operations, and nothing undeclared may be registered.

### Torrent sources

A source with the `torrentSearch` capability implements only
`searchTorrents(query, ctx)`:

```js
registerExtension({
  sources: {
    example: {
      async searchTorrents(query, ctx) {}, // required
    },
  },
});
```

It returns the first page of results as
`{ title, torrentUrl, magnet?, sizeBytes, publishedAt, seeders, leechers, downloads? }`.

- `title` is the release name. The app parses it for title, episode,
  quality and audio.
- `torrentUrl` must be a downloadable URL. The app fetches the `.torrent`
  file to see which files it holds, and the URL identifies the result.
- `publishedAt` is in milliseconds since the epoch.

The app builds the queries from the anime's titles, scores and filters the
results, picks season packs or episode files, and runs the manual review. The
extension only searches.

### Data shapes

- **Anime** `{ id, title, altTitles?, year?, season?, data? }`
  - `year` and `season` (`winter`, `spring`, `summer`, `fall`) rank matches
    whose titles score alike, such as a remake and its original.
  - `id` must be stable across sessions. Refreshing an expired download
    calls `episodes` and `links` again with only `{ id, title }`, so the id
    must be enough on its own.
- **Episode** `{ number, id, data? }`
  - Fractional numbers are treated as recaps and ignored.
- **Link** `{ id, url?, fileName?, resolution?, audio?, sizeBytes?, headers?, data? }`
  - `resolution` is a height: 144, 240, 360, 480, 720, 1080, 1440, 2160 or
    4320.
  - `audio` is `'ja'` or `'en'`.
  - Leave out what you don't know. The app reads the quality from the probed
    file name, and an unknown audio track counts as a fallback.
  - `id` must identify the same variant on a later call; it is saved for
    refreshes.
  - A link without `url` goes through `resolveLink`.
- **Resolved link** `{ url, headers? }`
  - These headers are merged over the link's own headers and sent with the
    download.
- **Download URLs** (a link's `url` or a resolved `url`) may point at any
  public host, since file CDNs are unpredictable.
  - Local and private-network addresses (`localhost`, loopback, RFC 1918,
    link-local, unique-local) are refused unless declared in `hosts`.
  - Only hostnames written as IP addresses are checked. A hostname that
    resolves to a private address is not caught.

`data` is any JSON. It comes back unchanged within a session, but is not
saved.

### Operations

| Operation | Returns |
|---|---|
| `search(query)` | Anime[]. Called once per AniList title. Scoring stays in the app. |
| `details(anime)` | `{ altTitles }`. Only called when no search result title matches exactly. |
| `episodes(anime, { from, to })` | Episode[]. The range is a hint; returning more is fine. |
| `links(anime, episode)` | Link[], one per variant. The app picks the variant from the user's preferences. |
| `resolveLink(link)` | Resolved link. Do expensive decoding here; it only runs for the chosen variant. |

## ctx

Every operation gets a `ctx` as its last argument.

### `ctx.http`

`ctx.http.request(options)`, `ctx.http.get(url, options)` and
`ctx.http.post(url, options)` take these options:

| Option | Meaning |
|---|---|
| `method`, `headers`, `query` | Standard request fields. |
| `body` | A string. |
| `form` | An object, sent URL-encoded. |
| `json` | Any value, sent as JSON. |
| `responseType` | `'text'` (default) or `'json'`. |
| `cache` | `'none'` (default), `'liveSearch'`, `'catalogue'` or `'reference'`. Each maps to a cache TTL the user configures. |
| `cookies` | `false` skips the app's cookie jar. Requests to `browserHosts` always use the WebView session's cookies. |
| `allowErrorStatus` | `true` returns non-2xx responses instead of throwing. |
| `browserMode` | Browser hosts only. `'navigate'` loads the URL as a page (GET) and returns its HTML. `'submitForm'` posts `form` as a real form submission (POST). Defaults to `'fetch'`. |
| `captureNavigation` | Required with `'submitForm'`. A regular expression for the URL the form navigates to. A match comes back as a 302 whose `location` header is that URL, and the navigation is stopped. Any other destination rejects the request. |

Form submissions run in pooled browser sessions of their own, which close a
few seconds after the extension's last call ends.

It resolves to `{ status, ok, url, headers, body }`.

Requests go through the app's network stack, so cookies, per-host limits, the
connectivity wait and WebView routing all apply.

Redirects:
- **Native requests** are followed by the app, up to 5 hops, and every hop
  must be a declared host.
- **WebView requests** (`browserHosts`) are followed by the WebView, which
  can't expose them, so only the final URL is checked.
- A disallowed host or scheme rejects the request.

### `ctx.html`

`await ctx.html.parse(text)` returns a document. Parsing happens in the app.

- `await node.select(selector, { fields, html })` returns elements, and
  `selectFirst` returns the first element or `null`.
- Each element has `text` (trimmed), `attrs` and `fields`. It has `html` only
  when `html: true` is passed. You can call `select` on an element again.
- `fields` maps names to specs, all evaluated in one round trip:

| Spec | Value |
|---|---|
| `'sel'` | Text of the first match. |
| `'@attr'` | The element's own attribute. |
| `'sel@attr'` | Attribute of the first match. |
| `'@text'`, `'@html'`, `'sel@html'` | Text or outer HTML. |

A spec with no match gives `null`. Prefer `fields` over a `select` per
element, since every `select` is a round trip.

### Other primitives

- **Crypto**
  - `ctx.crypto.digest(algorithm, text)` takes `md5`, `sha1`, `sha256` or
    `sha512` and returns hex.
  - `ctx.crypto.aesDecrypt({ mode, key, iv, data })` takes `cbc`, `ctr` or
    `gcm`, with base64 inputs. A GCM tag is the last 16 bytes of `data`. It
    returns UTF-8 text.
- **File names**
  - `ctx.media.parseFileNames(names)` parses release file names with the
    app's own parser, so the extension and the planner agree. It returns one
    `{ title, season, episode, resolution, audio }` per name, with `null`
    for anything a name doesn't reveal. Batch the names; each call is one
    round trip.
- **Built-ins:** `atob` and `btoa` are available.
- **`ctx.sleep(ms)`** waits, and is cancelled with the call.
- **`ctx.settings`** holds the user's values for the manifest's settings.
- **`ctx.cancelled`** turns true once the user cancels. Later `ctx` calls
  reject.
- **`ctx.log.fine`, `info` and `warning`** take `(message, metadata)` and
  write to `extensions.log`.

## Errors

- `throw new UserError(title, description)` shows the user a message, for
  example "not available in your region".
- `throw new SourceError(message, metadata)` reports a scraping failure. It's
  what any other thrown value becomes too.
- A rejected `ctx` call throws a `HostError`. If you let it propagate, the app
  sees the original failure, which keeps retry and offline handling working.

## Limits

- **CPU:** each time the app enters the engine (a call starting, or a `ctx`
  request settling), the script runs until it is waiting on a `ctx` request
  again. That includes every promise callback queued in between, so awaiting
  an already-resolved promise does not end the slice. A slice may run for
  about 1 s. A slow slice stops the extension's engine and fails its pending
  calls; the next call starts a fresh engine.
- **A call that waits on nothing fails.** There are no timers, so if no
  `ctx` request is pending, a promise that never settles can't progress, and
  the call fails with `SourceError`.
- **Memory:** 64 MB of JS heap per extension. Outside the heap:
  - Messages to the app are capped at 32 MB per slice.
  - One call may hold 100,000 HTML nodes.
  - One engine may have 1,000 pending `ctx` requests.
  - HTTP response bodies are not capped.
- **Stack:** 256 KB.
