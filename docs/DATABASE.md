# Database and local storage

Version 1.0.0 | Logical schema proposal, not SQL migrations

SQLite via Drift; WAL, foreign keys enabled for every connection, explicit transactions, migration tests and database isolate while foreground. FTS5 availability must be checked in release builds. UTC timestamps, keyset pagination by `(published_at, id)` descending, deterministic fallback to first acquisition time for missing publication date. Retain original timestamps when known. All IDs are strings unless stated; foreign keys and uniqueness enforced. Table names are proposed.

## Tables

| Table | Key / essential fields | Constraints and purpose |
|---|---|---|
| subscriptions | id UUID; source_type, stable_source_key, source_url, display_name, description, icon_ref, enabled, view_mode, refresh_policy, retention_override, source_config_json, created_at, order_key | one active logical subscription per source after alias reconciliation; no credentials |
| folders | id UUID; name, order_key | one level |
| folder_subscriptions | folder_id, subscription_id | composite PK; indexed reverse direction |
| refresh_states | subscription_id, capability | etag, last_modified, last_attempt, last_success, consecutive_failures, cooldown_until, failure_code; local only |
| feed_items | id; source_type, external_id, canonical_url, content_type, title, author, published_at, fetched_at, updated_at, expires_at, source_metadata_json, access_class | identity independent of source memberships; index `(published_at,id)`, expiry, source type |
| feed_item_sources | item_id, subscription_id; external_guid | composite PK; indexed subscription and item; support retained orphan items |
| item_aliases | alias_key, item_id | deterministic identity reconciliation; no URL guessing |
| item_contents | item_id, representation | composite PK; sanitized_html, plain_text, base_url, content_status, content_hash, fetched_at, source_revision, extractor_version; feed vs extracted independently |
| media_assets | id; item_id, ordinal, kind, mime_type, stable_ref, width, height, duration_ms, expires_at | ordered media; ephemeral signed URLs local only, preferably memory |
| transcripts | id; item_id, language, origin, acquired_at, revision | original language only; nullable unknown language means unavailable until resolved |
| transcript_segments | transcript_id, ordinal; start_ms, end_ms, text, speaker | ordered; optional timestamps, nonnegative valid intervals |
| item_states | item_id; is_read, read_at, saved, saved_at | independent flags; missing row defaults unread/unsaved; logical export state separate |
| playback_positions | item_id; position_ms, updated_at | local-only |
| export_records | export_id; item_id, destination_id, relative_path, file_hash, template_version, exported_at | local path metadata never synced; logical success set separate |
| export_successes | export_id; item_id, exported_at | grow-only logical successful exports; no file location |
| cached_assets | cache_id; media_ref, relative_path, sha256, size_bytes, mime_type, last_access, expires_at | LRU index; binary data in filesystem |
| local_evictions | item_id; evicted_revision, reason, evicted_at | suppress historical replay; not syncable |
| sync_outbox | writer_id, sequence; immutable event bytes, status, staged_batch_id | unique identity; mutation atomic with local state |
| sync_batches | writer_id, first_sequence, last_sequence; path, hash, status | durable staging / retry bookkeeping |
| sync_checkpoints | writer_id; highest_contiguous_sequence | applied atomically with merge |
| sync_devices | writer_id; display_name, last_seen | no secret |
| sync_tombstones | entity_type, entity_id; version, deletion_intent | terminal instance deletion |
| sync_field_versions | entity_type, entity_id, field_key; logical_clock, writer_id, sequence | deterministic per-field merge |
| sync_pending | event/dependency key; validated payload | deferred associations/aliases if dependency missing |
| settings | key; typed value, scope | explicit local/shared allowlist |
| export_templates | id; source_type, version, template_text | three defaults, shared settings; no local absolute paths |

Use a local FTS5 virtual table and row mapping covering title, author, subscription name, normalized text and permitted captions/transcripts. Proposed unicode61 tokenizer; test Italian and English accents and safe query quoting. Update index in the same logical transaction or via durable repair queue; rebuildable and not synchronized. Index deleted/expired content must be removed immediately. Search results can link to transcript timestamps when available.

## Identity rules

YouTube video ID and Instagram media/story ID are namespaced; subscription instance UUID is distinct from stable source identity. RSS verified canonical URL preferred, scoped feed GUID fallback. Normalize conservatively (scheme/host case, fragment removal where appropriate, no arbitrary query stripping). Treat canonical links as hints requiring validation; avoid merging unrelated pages. Store aliases, reconcile merges with existing user state and source links, test independent acquisitions. Missing stable identifiers require a documented deterministic fallback or skip with diagnostic, not random duplication.

## Data layout

Use XDG base directories on Fedora through platform services; examples use provisional `personal-reader` directory name. `$XDG_DATA_HOME` for database and durable staging; `$XDG_CONFIG_HOME` for bootstrap config; `$XDG_CACHE_HOME` for disposable binary assets. Defaults are `~/.local/share`, `~/.config`, `~/.cache`. Resolve paths at runtime. Separate database from cache, exported vault and remote storage. Keyring stores credentials/session; no plaintext fallback. Temporary staging of uncommitted downloads is bounded and cleaned after crash.

## Retention algorithm

Proposed default: age from publication timestamp, fallback first acquisition. At 90 days (configurable), read + unsaved eligible content can be locally evicted. Unread or saved protects; export alone does not. For multiple associations, use the longest applicable retention (including unlimited) to avoid deleting a still-retained item. Explicit global policy override and exact retention clock are design defaults, not separately approved. Story/provider expiry and mandatory removal override protection. For unlinked content, use global policy. Retention does not emit deletion events. Preserve minimal identity/state/eviction marker if allowed; remote save/unread transition may rehydrate from allowed blob or source. Never erase vault files as part of retention. Ordinary cleanup removes search entries, content and eligible cached assets, not unrelated source associations. Run while foreground, bounded batches.

LRU cache default 500 MB decimal, configurable. Evict expired/unusable assets first then least recently used, excluding in-use files; warn if pinned resources exceed limit. Media on demand, no permanent video storage. Filesystem writes stage then atomic rename within same filesystem; DB/file consistency repair handles crashes. Do not trust MIME types or unbounded asset sizes. Cache clearing preserves persistent text, transcript, configuration, outbox, vault attachments and user state.

## Backup and restore

Versioned ZIP: `manifest.json` (format/schema version, created time, app version), consistent `reader.sqlite` snapshot, `checksums.json`. Use SQLite backup API or VACUUM INTO under appropriate coordination; not raw copying live WAL DB. Exclude secrets, media cache, vault, logs, transient staging; inspect snapshot for sensitive session fields. Private content may exist in local backups only where allowed: plaintext warning and user-selected private destination. No automatic upload.

Validate manifest, compatibility, checksums, zip paths, sizes and DB integrity before replacing current data; stage restore and preserve prior database until successful. Restore offline with fresh writer ID and disconnected sync; preserve recovered pending edits for review, never blindly replay under an existing remote writer. Joining populated workspace from restore remains out of scope until reconciliation design. JSON subscription backup uses versioned schema and stable source keys, folders and non-secret settings; import/restore requires validation and duplicate handling. OPML deferred.

## Acceptance

Seed 100k synthetic items, measure startup/first page/search and index rebuild. Test transactional outbox with forced termination, schema migrations, retention with multi-folder/multi-source associations, story expiry, LRU with pinned resources, cache repair, disk full, backup integrity and clone recovery. Validate query plans and foreign key behavior, and ensure credentials never appear in SQLite or backups. No exact SQL or performance guarantees until M4/M8.
