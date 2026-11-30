# Extension repositories

Senpwai ships with no content sources. Users add an extension repository,
then install the extensions it lists. This page is the protocol a repository
must follow; [extension-api.md](extension-api.md) covers writing the
extensions themselves. To start one, use
[senpwai-extension-template](https://github.com/SenZmaKi/senpwai-extension-template),
which includes the index builder, example extensions and tests.

## Adding a repository

The Add Extensions card (Settings → Extensions) adds a repository and installs
every compatible extension it lists that isn't installed yet. A repository's
card offers "Install all" when it lists more than one extension that isn't
installed. Repositories come in two kinds:

- **GitHub** (default): the repository's owner and name. Senpwai reads files
  from the default branch through
  `https://raw.githubusercontent.com/<owner>/<repo>/HEAD/<path>`.
- **URL**: the address of an `index.json`, or of the folder that holds one.
  Files are resolved relative to the index.

Pasting a GitHub link into any field (a repository page, a clone URL, a raw
file URL, or `owner/repo`) fills in the owner and name and switches to GitHub
if needed. A link into a folder or a named branch (`…/tree/dev/sub`, a raw
URL under `main/`) becomes a URL repository for that folder's raw files,
since a GitHub repository always reads the root of the default branch.

Senpwai has no built-in repositories and no default URL. Trying to download
with no sources installed opens a short setup guide that links to
Extensions and to the Discord server, where community repositories are
shared.

## Layout

```
index.json
<extension id>/
  manifest.json
  index.js
  icon.png        optional, referenced by the manifest's "icon"
```

## index.json

```json
{
  "formatVersion": 1,
  "name": "Example Extensions",
  "extensions": [
    {
      "id": "example",
      "name": "Example",
      "version": "1.0.0",
      "apiVersion": 1,
      "path": "example",
      "files": {
        "manifest.json": "<sha256 hex>",
        "index.js": "<sha256 hex>",
        "icon.png": "<sha256 hex>"
      }
    }
  ]
}
```

| Field | Meaning |
|---|---|
| `formatVersion` | Must be `1`. |
| `name` | Shown in Senpwai's repository list. |
| `extensions[].id` | Must equal the `id` in that extension's `manifest.json`. |
| `extensions[].version`, `apiVersion` | Must equal the manifest's. Senpwai offers an update when `version` changes. |
| `extensions[].path` | Folder of the extension, relative to the index. |
| `extensions[].files` | Every file to install, with its SHA-256. `manifest.json` and `index.js` are required. |

## What Senpwai checks on install

- Every file's SHA-256 matches the index. Index files are capped at 1 MB
  and extension files at 5 MB.
- File names are plain names: no folders, no `..`.
- The manifest is valid (see the manifest section of the API reference), and its
  `id`, `version` and `apiVersion` match the index entry.
- An extension id installed from one repository, or copied into the
  extensions folder by hand, can't be overwritten by another repository;
  uninstall it first. Repositories are told apart by their GitHub owner and
  name or their index URL, never by the extensions they list.

Files are written to a temporary folder and swapped in only when everything
checks out, so a failed install or update leaves the previous version in
place. Extensions load when the extension worker next starts, which Senpwai
does right after an install, update or uninstall.

## Manifest fields used by the app

Besides the fields in the API reference, a manifest may set:

| Field | Meaning |
|---|---|
| `icon` | File name of a square PNG in the extension folder, listed in the index's `files`. |
| `color` | Accent colour for the extension's sources, as `#RRGGBB`. |

## Trust

Extensions run code from whoever publishes the repository. They run in a
sandboxed QuickJS engine that can only reach the hosts their manifest
declares, but they decide what is downloaded. Only add repositories you
trust. Index signatures are not checked yet.
