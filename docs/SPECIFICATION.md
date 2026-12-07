# Technical specification — exploratory reader prototype

Version 1.0.0 | 2026-12-03 | Fedora Linux first | Project name TBD

**Status:** confirmed functional baseline; implementation and feasibility not yet validated. MUST denotes a requirement; SHOULD denotes a proposed default subject to validation; MAY denotes optional behavior. Conditional source features MUST only be enabled when their access, use and retention are permitted. A negative spike result is a valid outcome, not grounds to circumvent a restriction.

## 0. Scope and constraints

| ID | Requirement |
|---|---|
| SYS-01 | Client-only, local-first application with no required application backend, RSSHub instance, proxy, SaaS, external transcription or proprietary account. Direct source and optional WebDAV connections are permitted. Dropbox is deferred. |
| SYS-02 | Fedora Linux desktop is the only implementation/validation target during the prototype; Android and iOS are future targets, Windows/macOS optional later. No mobile builds or smoke tests until the Linux prototype is complete. Shared infrastructure must avoid Linux-only dependencies. |
| SYS-03 | Flutter/Dart, Riverpod, SQLite/Drift; modular monolith and hexagonal dependency boundaries. Open-source dependencies where possible. Private GitHub repository, GitHub Actions from bootstrap; project license AGPL-3.0. |
| SYS-04 | English code, comments and documentation; UI English and Italian with i18n from bootstrap. Name TBD. |
| SYS-05 | Foreground-only execution; no OS background work or periodic refresh timer. Cached content remains usable while requests execute asynchronously. |
| SYS-06 | Personal, chronological, read-only aggregation, not a social interaction client. No app-added advertising, recommendations, engagement metrics, or autoplay. Official embeds may contain provider-controlled UI, ads and suggestions that must not be tampered with. |
| SYS-07 | Spike-first development; isolate uncertain integrations behind replaceable interfaces and feature flags. Offline operation does not require remote accounts or storage. |

## 1. UI and navigation

| ID | Requirement |
|---|---|
| UI-01 | Both unified chronological feed and source-specific sections; configurable home. Default proposed: unified feed. Stories separate from ordinary feeds. |
| UI-02 | Navigate by source type, individual subscription, thematic folder, all items, unread, saved and stories. Read items remain visible and visually distinguished. |
| UI-03 | Adaptive shared Flutter UI: desktop navigation/list/detail, medium list/detail with drawer, narrow sequential screens; proposed breakpoints 600 and 1200 logical pixels. Resize on Linux to test layouts, not as proof of mobile compatibility. Resizable/collapsible panels and full-screen detail. |
| UI-04 | Compact and card modes; advanced photo gallery deferred. Proposed defaults: compact for RSS/unified/saved, cards for YouTube and Instagram. Preserve selection and scroll on resize. |
| UI-05 | Dedicated renderer per content capability: RSS formatted text, YouTube official embed and transcript, Instagram images/carousels/videos/stories where supported. Explicit playback; manual stories and carousel navigation. |
| UI-06 | Independent read, saved, exported and local-availability indicators. Mark read upon opening detail; manual reversal. Saved is local reader state, not a social bookmark. |
| UI-07 | Refresh progress by source, cancellation, per-source errors, last successful refresh, sync state. New-content indicator while scrolled away from top; immediate insertion at top without losing selection. |
| UI-08 | Light/dark/system themes; keyboard navigation and accessible labels/focus. Proposed keys: Ctrl+R refresh, Ctrl+F search, Ctrl+N add, J/K next/previous, Enter open, M read toggle, S save, Ctrl+E export, Ctrl+B sidebar, F11 fullscreen, Esc back. Never intercept typing in fields. |

## 2. Subscriptions

| ID | Requirement |
|---|---|
| SUB-01 | Single add-source flow with URL recognition, resolve stable identity, accessibility check, preview, optional folder assignment and first refresh. RSS HTML feed autodiscovery; YouTube channel URL/handle with manual channel ID fallback; Instagram profile URL/username where supported. |
| SUB-02 | Multiple thematic folders per subscription, one level only. Source grouping and thematic grouping coexist; one subscription is refreshed once. |
| SUB-03 | Add, rename, delete, pause/resume, refresh individually, mark all read, assign folders and reorder. Pausing preserves items. |
| SUB-04 | First refresh imports all items normally returned by the source, not historical pagination; new items initially unread. |
| SUB-05 | Deletion prompts whether to keep or remove associated items. Saved items and content shared with another subscription are protected; no silent cascade. |
| SUB-06 | Documented versioned JSON subscription backup in prototype; OPML import/export in MVP. No secrets in backup. |
| SUB-07 | One Instagram session per installation. Source configuration separate from secure session storage. |

## 3. RSS and Atom

| ID | Requirement |
|---|---|
| RSS-01 | Public RSS 2.0, 0.91/0.92, RSS 1.0/RDF, Atom 1.0 and Media RSS. Authenticated feeds and JSON Feed deferred. Tolerate malformed individual entries safely; preserve prior data on fatal parse errors. |
| RSS-02 | During refresh acquire feed content only. On opening detail resolve full text from feed or retrieve original HTML if incomplete; do not prefetch whole articles. Extract locally and sanitize. No paywall bypass. |
| RSS-03 | Three modes: Reader (default), feed-provided content, original page via embedded WebView with external browser option. Fallback to feed content if extraction fails, clearly marked partial. |
| RSS-04 | Preserve headings, text, inline images, links, lists, quotations, tables, code and math where representable. Support text selection/copy, in-article search, text size/width, image zoom, code highlighting and reading-time estimate. Math and embedded media subject to validation. |
| RSS-05 | Download images on first display and cache locally. No image synchronization. |
| RSS-06 | Deduplicate cross-feed articles by verified canonical URL, keeping all associations. Fallback scoped feed GUID. Update changed content while preserving read/saved/export state. Disappearance from a feed is not deletion. |
| RSS-07 | Keep feed representation and extracted representation separately; Markdown generated on demand. Do not overwrite an Obsidian note when source content changes. |

## 4. YouTube

| ID | Requirement |
|---|---|
| YT-01 | Public channel Atom feed (`https://www.youtube.com/xml/feeds/videos.xml?channel_id=CHANNEL_ID`); local subscription, no actual YouTube subscription. Prefer no Google login or Data API key for feed access. Channel handle resolution to be validated. |
| YT-02 | Standard videos and Shorts; per-subscription Shorts filter, explicit unknown classification if evidence insufficient. Live/premiere support deferred; do not assume Atom reliably identifies them. |
| YT-03 | Official IFrame Player API in embedded WebView; play, pause, seek, speed, fullscreen. Do not extract raw YouTube streams or alter provider controls/ads. If unavailable, open original externally. |
| YT-04 | Transcript acquisition only by explicit user action, original language only; no automatic translation. Evaluate youtube_explode_dart in isolated spike subject to terms and authorization. Official captions API is not a general third-party transcript service. |
| YT-05 | If original-language transcript unavailable or original language cannot be established, show unavailability; no manual import or Whisper in prototype. |
| YT-06 | Timed and continuous views, segment seeking, current-segment highlight, optional auto-scroll, search/copy. Export timed links or continuous text. Store authorized transcript for offline use and sync where permitted. |
| YT-07 | Local playback position, not synchronized. No permanent video downloads. Additional metadata and thumbnails on demand. |

## 5. Instagram (conditional on spike)

| ID | Requirement |
|---|---|
| IG-01 | Local chronological subscriptions to selected public and private profiles normally accessible to the user's account, only where authorized. No access-control evasion. Evaluate official APIs and study RSSHub/Instaloader in isolation; no deployed intermediary or embedded Python dependency in production core. |
| IG-02 | One local session; permitted authentication flow, preferably provider UI. No session/token synchronization, logging, export or backup. Handle expiry, logout, rate limiting, access denial and manual challenge. Never automate challenge resolution. |
| IG-03 | Photos, mixed carousels in source order, video and Reels; per-subscription Reel filter. Preserve captions, dates, aspect ratios and stable media/profile IDs; usernames are mutable display data. No likes, comments, follower/view counts or messages. |
| IG-04 | Native player for authorized direct media, official embed fallback where supported; otherwise manual original profile via WebView or external browser. Media URL expiry must not change item identity. |
| IG-05 | Stories updated with ordinary refresh, dedicated section grouped by profile, manual navigation. Proposed order: profiles by most recent story, stories oldest first. Temporary cache until actual expiry/removal (normally 24h); no permanent archive, export or story sync. Missed stories are acceptable without background processing. |
| IG-06 | Local metadata and on-demand media only where permitted; export captions, allowed metadata and authorized images; videos link to original. No media or credential synchronization. Only permitted public metadata, subscriptions and user state may sync; private data and derivatives excluded from prototype remote sync. |
| IG-07 | Mock provider/fixtures support all renderers; experimental provider feature flag disabled unless explicitly enabled after authorization gate. Failure cannot block RSS/YouTube. |

## 6. Obsidian export

| ID | Requirement |
|---|---|
| EXP-01 | Direct vault write only, one vault per installation; no generic file/clipboard/URI-only export alternative in prototype. Optional opening of completed note via Obsidian URI. Linux filesystem adapter; future SAF/document-picker adapters. |
| EXP-02 | Configurable directories by source type (RSS incl. Atom, YouTube, Instagram); file name `Source - Title.md`. Sanitize portable names, limit length and handle collisions. Shared configurable attachment folder in vault; unique names and vault-relative Obsidian wikilinks. |
| EXP-03 | UTF-8 Markdown, YAML properties in English, three customizable templates (RSS, YouTube, Instagram), optional personal-notes section in template. Safe variable replacement, no arbitrary scripting. |
| EXP-04 | Tags derived from source type and thematic folders, editable before export. Properties as available: title, source, source_id, url, author, published, exported, language, tags, feed, content_status, channel, video_id, transcript_origin, profile, media_type. Omit unknown properties; stable source ID. |
| EXP-05 | Authorized images copied to vault, independent of app cache; SHA-256 deduplication, carousel order retained. YouTube and Instagram videos referenced by original URL; no story export. RSS partial content export allowed with explicit status. |
| EXP-06 | Quick export and configuration dialog, single item per operation, optional open Obsidian afterwards. If prior export exists, ask open existing, create copy, explicit overwrite, or cancel. No automatic overwrite. Detect changed/moved files where possible; warn if unresolved. |
| EXP-07 | Record successful export only after files committed. Keep local vault paths and hashes local; sync logical successful-export state only. Vault sync is outside app scope. Offline export possible with available text and media; warn about missing assets and allow explicit text-only export. |

Example (illustrative):

```markdown
---
title: "Example article"
source: rss
source_id: "rss:example"
url: "https://example.org/article"
content_status: full
tags:
  - rss
  - technology
---

# Example article

Article text.

![[Attachments/diagram-a8f2.png]]
```

For YouTube, timed export uses links to the original video with timestamp parameters; continuous export omits timing. For Instagram, use caption and ordered authorized image embeds with original permalink. If no title, derive a short display title without inventing content.

## 7. Synchronization

| ID | Requirement |
|---|---|
| SYN-01 | Optional WebDAV only; one workspace/provider per installation, Dropbox adapter deferred. Storage is passive; never sync SQLite directly. |
| SYN-02 | Incremental immutable per-device event batches and content-addressed blobs; transactional outbox, idempotent application, deterministic merge per property, deletion tombstones. No normal compaction during prototype. |
| SYN-03 | Sync subscriptions/folders/associations, read/saved/export state, permitted content metadata, RSS feed and extracted texts and YouTube transcripts where allowed, templates and logical settings. |
| SYN-04 | Do not sync media, story data, secrets, playback positions, local layout, vault paths, indices, logs or private Instagram data/derivatives. Fail closed if access/retention classification unknown. |
| SYN-05 | Trigger on opening, eligible foreground return, manual refresh and local changes after 5-second debounce; no suspended operation. Pull/merge, refresh, push; storage failure must not block source reading/refresh indefinitely. |
| SYN-06 | Create workspace from local install, join existing only from empty install. Merge pre-existing installs deferred. UUID per installation, stable sequence; protect against clone/restore collisions. |
| SYN-07 | HTTPS, secure credentials, E2EE architecture seam now; implementation deferred to MVP. Plaintext storage warning. Remote privacy deletion is a separate unresolved requirement, not normal compaction. |
| SYN-08 | Automatic deterministic per-field merge, protected saved items and no accidental resurrection. Detailed rules in SYNC_PROTOCOL. |

## 8. Persistence, cache, offline and backup

| ID | Requirement |
|---|---|
| DAT-01 | SQLite/Drift database, binary cache on filesystem, credentials in OS secure storage. Linux XDG paths via platform adapter; no fixed absolute paths in core. |
| DAT-02 | Stable cross-device source item identity, canonical URL aliases, source associations, independent user state. SQLite foreign keys, transactional writes, WAL and versioned migrations. |
| DAT-03 | Read items retained 90 days by default, configurable globally/override per subscription. Unread and saved protected from automatic cleanup where permitted. Exported alone does not protect from retention. Stories expire independently. |
| DAT-04 | Retention is local only, no deletion events for local eviction. Avoid reimporting evicted items on replay; explicit deletion and provider-mandated removal distinct. |
| DAT-05 | 500 MB configurable media cache, LRU automatic and manual cleanup. Pin resources in use; no permanent videos. Never touch exported vault assets. |
| DAT-06 | Offline navigation, available text/transcripts/images, read/saved updates, search and vault export where data/path accessible. Remote playback/sync unavailable offline. |
| DAT-07 | Local FTS5 index of title, author, source, feed/extracted text, permitted captions/transcripts; rebuildable, not synced. Remove expired/deleted content from search. |
| DAT-08 | Full local ZIP backup with consistent SQLite snapshot, manifest and checksums; no credentials, cache or vault. Validate restore and assign safe installation identity. JSON subscriptions backup separately. |
| DAT-09 | Database encryption seam only; OS protections and private permissions in prototype. Backup plaintext warning; user controls storage. Storage UI shows usage, cache clear, retention cleanup, manual DB optimization and backup. |

## 9. Refresh, lifecycle and diagnostics

| ID | Requirement |
|---|---|
| REF-01 | Startup automatic with cached UI immediately; eligible resume after >=5 min; manual global/source refresh; reconnect resumes necessary work only while active. No periodic refresh timer. |
| REF-02 | Visible inactive window may finish existing work; minimizing/hiding, suspend and close stop app-initiated network work. Pause/dispose embedded media as necessary; persist confirmed state, never depend on close callback. |
| REF-03 | Configurable source minima (initial proposal RSS 5 min, YouTube 10 min, Instagram posts/stories 15 min). Manual may bypass freshness but not provider cooldown, rate limit or access rules. |
| REF-04 | Configurable per-provider concurrency (initial RSS 8, per host 2; YouTube 4; Instagram 1). Global bound and reserved interactive capacity. Avoid duplicate concurrent refreshes; cancellation preserves committed work. |
| REF-05 | Initial timeouts connection 5s, receive 15s, feed total 30s per attempt; bounded retries max 2 for transient safe operations, exponential jitter, respect Retry-After. No retries for challenges/access denial/rate-limit violations; persist cooldown. |
| REF-06 | Conditional HTTP where available; incremental persistence and per-source errors; no automatic deletion after 404. Repeated failure slows scheduling, not automatic subscription deletion. Prioritize user content requests over polling. |
| REF-07 | Local structured exportable logs, retention 7 days and max 20 MB with rotation, no remote telemetry. Redact secrets, URLs containing credentials, private identifiers and content. |
| REF-08 | Retention and LRU while active; expensive SQL maintenance manual only. No app-initiated tasks in background. |

## 10. Acceptance and exclusions

| ID | Target / acceptance |
|---|---|
| ACC-01 | Fedora release build and automated unit/contract/widget/integration/E2E tests; CI from bootstrap. English and Italian localization. No core imports of Flutter/OS-specific APIs. |
| ACC-02 | Cache startup <=2s; 100k synthetic items, first page <=200ms, representative search <=500ms. Targets, not guarantees. Record hardware/build/data and p50/p95. |
| ACC-03 | Reference refresh: 50 RSS + 20 YouTube within target 10s; with 20 authorized Instagram profiles/stories and WebDAV target 30s. Separate measurements, record failures/timeouts; unavailable integration is N/A, not fabricated success. |
| ACC-04 | Sync converges under replay, reordering, concurrent edits, connection loss, clock skew and deletion; no confirmed modification lost in defined tests. |
| ACC-05 | Export valid Markdown/YAML, correct links/attachments, no unprompted overwrite; cache clear cannot break exports. |
| ACC-06 | No required application service, no remote telemetry, no OS background scheduler; no secrets or excluded private data in remote storage/logs/backup. |
| ACC-07 | Document GO / conditional GO / NO-GO for each uncertain feature. No authorization means no live automated integration; mock and manual fallbacks remain. Mobile validation is postponed until after Linux completion, so compatibility remains unproven. |

Deferred: Dropbox, OPML, JSON Feed, authenticated RSS, live/premieres, transcript import/translation/Whisper, advanced gallery, multi-vault, bulk export, initial merge of populated installations, sync compaction, E2EE, local DB encryption, Windows/macOS, public distribution, polished mobile UI, annotations, TTS, AI features. The prototype is not a guarantee of all planned MVP capabilities.
