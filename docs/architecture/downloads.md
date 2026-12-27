# Download recovery

The download worker owns the durable queue and transfer state. The UI owns
source resolution, including browser-backed requests. Neither saved UI byte
counts nor payload length authorize byte reuse.

## Storage and lifecycle

- `state/downloads.json`: versioned jobs, stable item/batch IDs, queue order,
  user pause intent, retry budgets, refresh intent, and seeding accounting.
- `state/download_recovery/`: per-job native resume data and HTTP checkpoints.
  Filenames use SHA-256 of the job ID rather than untrusted source names.
- HTTP payloads use `<destination>.senpwai-part` until completion. Checkpoints
  describe ranges and SHA-256 blocks, never progress inferred from allocation.
- JSON saves are serialized, flushed to a temporary file, and renamed over the
  destination. A prior snapshot is retained as `.bak`. Malformed JSON is
  quarantined. Rejected queue records preserve a separate original snapshot.
- An exclusive queue file lock prevents another process owning its state.
- Checkpoints run every five seconds and on pause/shutdown. HTTP commits flush
  payload writes before recording their byte ranges. Lost uncommitted writes
  are downloaded again. Completed HTTP checkpoints precede final publication,
  allowing recovery across the rename/queue-save crash window.
- Normal desktop exits await worker shutdown. On Android the download isolate
  keeps running in the long-lived engine after the Activity closes (see
  [android.md](android.md)) and restores saved network settings before native
  startup. Updating the app checkpoints downloads instead of cancelling them.

## HTTP transport

The download worker uses the native HTTP/1.1 client for episode files and app
updates. The shared API client prefers HTTP/2 for ordinary requests and uses
HTTP/1.1 for stream and byte responses, including file probes and torrent
metadata. In live four-part downloads, HTTP/1.1 completed a 24.3 MB GitHub file
in 3.87 seconds versus 46.12 seconds over HTTP/2, and a 10.5 MB OVH file in 2.91
seconds versus 41.00 seconds. The transfer and recovery machinery is shared
across both transports.

## Recovery policy

User-paused, completed, cancelled, failed, and needs-attention jobs preserve
that intent. Other unfinished jobs return to the scheduler with their stable
IDs and destination paths. Only the active batch consumes download slots;
user-paused and needs-attention jobs do not prevent later batches progressing.

Torrent jobs restore native resume data with metadata, file selection and
renames. Rejected resume data falls back to native checking of retained files.
Native duplicate-torrent rejection prevents independent jobs fighting over
one handle's priorities. Torrent seeding time and upload accounting persist.

HTTP jobs first try cached access. They reuse committed bytes only if the probe
returns the same final resource URI, size, and strong ETag with range support,
and all local block checksums verify. ETags from different resource URIs do not
establish identity. Otherwise the transfer starts at zero with an explanation.
Without a strong validator a transfer uses one connection; it cannot safely
reuse bytes after reconnecting. `206`, range bounds, representation identity,
encoding and body length are checked before treating a response as valid.

Expired access requests trigger a bounded refresh of the exact saved source
selection: the extension that planned the job lists the same anime and
episode again and must return the same link id, with unchanged audio and
quality, and the probed file must keep its original name. Refresh never reruns current user
preferences or silently picks a different release. Refreshed access may resume
the job while restarting its bytes if representation identity is insufficient.

Automatic HTTP retries use 4/8/16-second backoff and a persisted three-retry
budget. Source requests have bounded cancellation; network transfers have
connect/receive timeouts. Exhaustion, missing selections or required source
interaction produce “Needs attention”, preserve partial data, and expose Retry.
Pause/cancel invalidate stale refresh attempts. Failed callbacks cannot restart
cancelled jobs. Cancellation is saved before deleting owned partial data.

## Limitations

Some refreshed HTTP links require restarting bytes even when they serve the
same episode. Sources that need the in-app browser can't refresh without a UI:
on Android such a job is parked as `waitingForApp` and resumes when the app is
opened.
