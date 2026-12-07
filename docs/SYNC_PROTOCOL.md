# Synchronization protocol — proposed wire format v1

Status: approved event-log architecture; details below are implementation defaults requiring validation and ADR review before production data. Provider: WebDAV only; Dropbox future. No server business logic, no E2EE in prototype. Use authorized non-sensitive test data until privacy deletion is addressed.

## Invariants

- Each device has a unique writer ID and monotonically increasing sequence; never reuse an event identity for different bytes.
- Remote event batches are immutable under normal operation. Each writer owns its namespace. Retries are idempotent and do not silently overwrite.
- Local user mutation, field versions and eligible outbox event commit together. Incoming application never emits echo events. Non-syncable entities never enter outbox/staging, including their derived state.
- Contiguous per-writer checkpoint advances only after entire batch validated and committed. Missing sequences block that writer only. No lost acknowledged edits in defined crash/concurrency tests.
- Same valid event set converges independent of receipt order (subject to explicitly local retention, settings and authorization). No clock-time-based LWW.

## Layout

```
reader-sync/workspace.json
reader-sync/devices/<writer-id>.json
reader-sync/events/<writer-id>/<first>-<last>.json.gz
reader-sync/blobs/<hash-prefix>/<sha256>.json.gz
```

`workspace.json`: workspaceId, protocolVersion, codecVersion, encryptionMode (`none` only in v1), createdAt. Immutable initialization via conditional create. Device descriptor: writerId, displayName, protocol version, createdAt (no sensitive hostname required). Optional status is advisory, never used for deletion. Batch filename uses zero-padded inclusive sequence range; immutable bytes recorded locally prior to upload. Hash is over exact canonical uncompressed blob bytes; verification after bounded decompression. No shared mutable manifest. Listings require pagination/complete traversal where necessary.

Batch JSON envelope: `schemaVersion`, `workspaceId`, `writerId`, `firstSequence`, `lastSequence`, `events` (ordered array). Validate uniqueness, contiguous sequences, bounds and namespace. Example event:

```json
{
  "schemaVersion": 1,
  "eventId": "writer-a:124",
  "deviceId": "writer-a",
  "sequence": 124,
  "logicalClock": 857,
  "timestamp": "2026-12-03T17:30:00Z",
  "entityType": "feedItemState",
  "entityId": "item-a8f2",
  "operation": "patch",
  "payload": {"read": true}
}
```

Proposed operations: `create`, `patch`, `delete`, `link`, `unlink`, `exportSucceeded`, `alias`. Validate typed payloads. Version stamp is tuple `(logicalClock, deviceId, sequence)`, compared lexicographically with specified bytewise ID ordering. Persist Lamport clock; on receiving a validated remote event set local clock to max(local, remote); before generating next local event increment. Store field versions independently. Timestamp is informational only. Unknown protocol/schema version stops affected sync safely; no partial apply. Define canonical JSON ordering/UTF-8 and numeric handling in codec tests. Suggested bounded batches: max 200 events or 1 MiB uncompressed envelope, configurable internal constants; large content in blobs.

## Storage contract

```dart
abstract interface class SyncStorage {
  Future<void> connect();
  Future<List<RemoteObject>> list(String prefix);
  Future<Uint8List> download(String path);
  Future<void> putIfAbsent(String path, Uint8List data);
  Future<RemoteObject?> stat(String path);
}
```

Production contract must support paginated enumeration, cancellation, typed conflict/transient errors and collection initialization. WebDAV: PROPFIND Depth 1 (traverse directories), MKCOL, GET, PUT with If-None-Match: *. Require HTTPS and validated TLS. Test actual server semantics, including no overwrite on existing resource. If precondition fails, verify existing bytes/hash; identical is success, different is writer collision/integrity error and suspend sync. After ambiguous timeout, GET/stat and verify before retry. Never rely on ETag being a content hash. No unsafe fallback to unconditional PUT. Validate server directory confinement and href normalization; handle 207 per-resource statuses. Dropbox later: PKCE, listing cursor, add without autorename, conflict validation; not implemented in v1.

## Publication and application

1. Prepare immutable staged batch from consecutive pending events in durable local transaction; do not mutate a staged batch after a failed attempt. Revalidate source permission before publication. Publish referenced permitted blobs before batch. Do not publish dangling references. On withdrawal of authorization, stop publication and handle sequence gaps via approved protocol revision/skip design; never upload private data just to maintain continuity.
2. Conditional PUT batch, verify ambiguous outcome. Mark acknowledged only after verified remote existence. Keep sequence state across restarts. Orphan blobs from interrupted uploads are acceptable in prototype; privacy-sensitive blobs must never be staged remotely.
3. Pull enumerate writers and ranges, process from checkpoint+1; if overlap, verify consistency and idempotently skip applied event IDs, if gap defer later ranges. Fetch/validate blobs before committing referencing events. Hold incomplete downloads in staging, not operational data. Unknown dependencies may require pending relations; never discard valid events just because entity not yet present.
4. Apply merge, field versions, tombstones and checkpoint in one DB transaction; prevent sync echoes. Persist clock and sequence as needed. Retry unrelated writers independently. Push can proceed even if some remote writer unavailable unless integrity or permission failure affects workspace.
5. On suspension cancel I/O, leave outbox/staging durable. On next eligible trigger recover staging, revalidate, retry. No background scheduling. Debounce 5 seconds for local changes only when active; coalesce with in-flight sync. WebDAV timeout never prevents ordinary source refresh indefinitely.

## Merge rules

| Entity/field | Rule |
|---|---|
| Read/unread, saved/unsaved | LWW per field by version tuple; boolean false is explicit. |
| Subscription name, enabled, filters, settings | LWW per independently editable property. |
| Folder name and membership | LWW per name and per `(folderId, subscriptionId)` membership; parent tombstones suppress links. |
| Subscription deletion | Terminal tombstone for instance UUID; all later or concurrent patches ignored. Intentional re-subscribe creates a new UUID. |
| Source identity duplicate subscriptions | Proposed deterministic active representative based on stable source key and lexicographic UUID; merge memberships/config by field versions and preserve aliases, not an irreversible user deletion. Validate concurrent delete vs alias semantics before implementation. |
| Content identity | Source-scoped stable keys; RSS verified canonical alias. Retain source associations and state when merging aliases. |
| Content revisions | Compare trusted source revision/updated time where available, then version tuple; separate feed and extracted variants. An excerpt must not overwrite a full representation. |
| Export success | Grow-only set of successful export IDs; logical indicator true if nonempty, never claims local note exists. |
| Explicit global deletion | Tombstone, scope defined by entity type; do not cascade into saved/shared content blindly. |
| Local retention | Eviction marker, not remote deletion event; replay of historical events must not rehydrate by default. |

Subscription deletion carries explicit keep/remove intent; removing association must not destroy independently saved items or items still linked elsewhere. Proposed safety default: keep content if saved on any observed device; retain sufficient metadata/pending references to recover when save arrives later. To ensure order-independent result, materialize deletions/visibility from merged state and keep recoverable allowed payload until causal rules validated. Do not irreversibly purge concurrent saved content. The exact cross-device concurrent delete/save rule and dedup alias algorithm require property tests before claiming convergence.

Local eviction records per-item content revision and state. Reevaluate on explicit user retrieval or remote save/unread transition; a mere replay does not restore content. Keep minimal user state/identity needed for deduplication where permitted; provider-required removal supersedes normal retention.

## Enrollment, recovery and privacy

Create workspace only in empty remote root, from existing local install via initial eligible state events. Join only from empty install, use fresh writer ID; merge populated installs deferred. Restore backup as a new writer identity (do not reuse old pending sequence IDs); keep recovered outbox separate until reconcile/re-emit semantics reviewed. Prototype safe fallback: restore offline with sync disconnected, then export subscription configuration or use fresh empty join; no automatic populated merge. A restored clone must not connect using old writer credentials/ID.

No tokens/cookies, private Instagram identifiers, captions, media references, folder associations or derived state, story data, raw URLs containing secrets, paths or playback positions. Public Instagram data may still be sensitive or prohibited: classification must be positive, not inferred from absence of a private flag. Apply eligibility at ingestion, outbox creation and push. Sanitize logical settings and any templates that embed local paths/secrets. WebDAV plaintext data is readable by provider; explicit user warning. Transport TLS does not equal E2EE. Keep codec/storage seam for authenticated encryption and key management in MVP; no homegrown cryptography.

A public-to-private or provider-mandated deletion transition can invalidate historical remote immutable batches. This is a blocking design issue for real data subject to removal obligations; until a verified remote purge/rekey/migration design exists, restrict test workspace and disable syncing data whose retention cannot be assured. E2EE alone does not solve deletion. Normal compaction is deferred. Do not promise storage deletion from backups outside app control.

## Test matrix

- Two/three Fedora instances, separate databases and IDs; new join, duplicate refresh, different/same-field edits, folder link/unlink, delete vs rename/save, concurrent re-subscribe, alias collision.
- Random permutation, duplication, delayed/missing ranges and future dependency arrival; compare shared logical state not SQLite bytes. Clock skew and ties.
- Crash before/after local transaction, before/after blob/batch upload, ambiguous timeout, partial download, invalid hash/JSON, 412, 429/5xx, credential expiry, disk full, storage offline and protocol mismatch.
- Restore/clone, 30-day simulated offline catch-up, local retention replay, export state, private eligibility transition, no leaked sensitive data. Test at least actual configured WebDAV and deterministic test double.
- Measure batch counts, bytes, p50/p95 and eventual convergence; no claim of correctness before these pass.
