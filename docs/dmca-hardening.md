# DMCA hardening: status and next steps

Handoff for making the Senpwai repository resilient to takedowns. Read
[extensions.md](extensions.md) first for how sources work now. This is risk
reduction, not legal advice.

## Goal

The app repository holds nothing a takedown could target: no content, no
links to content, no source code for any site, no site names, and no default
or recommended extension repository. Sources live in third-party extension
repositories that users add themselves. Those repositories may be taken down;
the app must not be.

## Current state

The tree is clean: no tracked file names a source site. That covers code,
tests, docs, the README, the website, release notes and assets. Keep it that
way:

- Never add site names, site URLs, site icons or site-specific fixtures to
  this repo, including tests and comments. Tests use fixture extensions under
  `test/extensions/support/`.
- The reference extension repository (and its tests) is a separate repo. The
  app must never link to it, recommend it or prefill it.
- Describe the embedded browser neutrally ("for sites that require a
  browser"), never as bypassing or circumventing anything.

Before announcing anything, these remain:

## 1. Git history (highest priority)

History still contains the removed site sources, site names, site icons and
release notes that name sites. GitHub acts on whole repositories, so a
complaint can cite any old commit.

Options:

- **Fresh public repository (recommended).** Push a single squashed commit of
  the current tree to a new repo and archive or delete the old one. It's the
  simplest and leaves nothing behind. You lose public history, stars and
  issue links unless you migrate them.
- **Rewrite history** with `git filter-repo`:
  1. Build the path list from history, not from memory. The tree just before
     the final migration commit still has every site-specific file:
     `git show --stat <final-migration-commit>` lists the deletions, and
     `git log --all --name-only --format= | sort -u` lists every path that
     ever existed.
  2. Remove those paths: per-site source, planner, matcher and resolver files,
     site icons in `assets/` and `website/`, the remote source-directory
     payload, per-site tests and tools, and the old Python app if it
     contained site code.
  3. Also replace text in surviving files. Site names appear in older
     versions of README, release notes, docs and code. Use
     `--replace-text` with a local expressions file that is kept outside the
     repo, so the names never get committed again.
  4. Rewriting changes every commit hash. Tags and releases have to be
     recreated, existing forks keep the old history, and GitHub may cache old
     objects until support purges them.

Either way, coordinate with the user first. This is destructive and
irreversible for collaborators.

## 2. Releases and tags

- GitHub Releases still offers builds with sources compiled in (3.0.1 and
  earlier, plus nightlies). These binaries are the most concrete target.
  Delete them or replace them with builds from the clean tree.
- Edit release notes on GitHub too. The repo copies under `release-notes/`
  are scrubbed, but published release bodies are separate.
- Check the update manifest (`lib/updates/`, `docs/releasing.md`) so the
  updater can't point to old builds.
- Delete or recreate tags that point at pre-migration commits.

## 3. Screenshots

The website and README screenshots in `website/src/assets/screenshots/` were
captured with the old built-in sources, and some show site names. On desktop,
the download page shows source names on queue items and the settings page
shows the old sources subtitle; the mobile download and settings captures
likely match. Retake them all with neutral data:

- a fixture or example extension whose name is not a real site
- generic queue items
- the new "Extensions, priority & torrent filters" settings subtitle

Then update any marketing copy that refers to them.

## 4. Separation of identities

- Publish extension repositories from an account or organization unrelated
  to the app's maintainer. The local reference repo currently assumes the
  same owner; its CI defaults to checking out the app repo, which is fine
  because that dependency only points one way.
- The app, its website, Discord and Reddit should never link to, recommend
  or answer "which repo do I add" for extension repositories. Moderation
  guidance for community spaces should say so.
- Bug reports about a specific site belong with the extension maintainers.
  Add an issue template that redirects them.

## 5. Ongoing safeguards

- Add a CI check that fails on site names: a denylist kept as a CI secret or
  repository variable, not committed, so the list itself never lands in the
  repo.
- Keep logs and crash reports free of hardcoded site hosts. Extension hosts
  only appear at runtime.
- Review PRs for fixtures, comments or screenshots that reintroduce names.
- Don't add features whose only purpose is one specific site. If an
  extension needs something, add a generic primitive to the extension API
  instead (see `docs/extension-api.md`).

## 6. Product follow-ups that help

- **Index signatures** with trust-on-first-use keys
  (`lib/shared/signed_envelope.dart`). This makes repositories accountable to
  their own publishers.
- **Extension settings UI**, so extensions can expose a mirror or domain
  setting. That way, a site moving domains doesn't need an app release.
- **Optional adapter** for other ecosystems' torrent extensions behind
  `TorrentSearch`. This reduces how much anyone has to maintain in a single
  place.
