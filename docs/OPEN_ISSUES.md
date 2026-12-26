# Open issues and implementation defaults

The functional decisions are confirmed; this file is the explicit record of choices not separately approved or not yet demonstrated. Do not equate document completion with feasibility.

| ID | Issue | Gate / proposed resolution |
|---|---|---|
| O-01 | Instagram personal and private profiles and other people's stories are not available from official APIs. Own account and public professional profiles are implemented but not tested live. | SP-04–06; ADR-028. No access outside the official API; manual bookmark fallback. |
| O-02 | Original-language third-party YouTube transcripts not guaranteed; original language and Shorts classification may be unknown. | SP-07/08; do not infer from duration or translate; unknown status and explicit unavailable. Proposed default: retain unknown items rather than wrongly filter. |
| O-03 | Fedora embedded WebView/official player, client identification and media decoders (H.264 is not installed by default). | SP-01–03; [PROVIDER_TESTING.md](PROVIDER_TESTING.md). External browser fallback does not satisfy embedded playback requirement. |
| O-04 | Immutable log vs public-to-private transition, withdrawal or deletion obligations. | Restrict sync to authorized non-sensitive data until purge/redesign validated; no private data anywhere in remote events, no reliance on later encryption. |
| O-05 | Restore of populated backup vs empty-only join and writer identity. | Restore offline with fresh ID; no automatic reconnect or replay of restored old writer. Initial reconciliation deferred. |
| O-06 | Concurrent delete/save and alias merges, local retention replay, permission change while a batch is staged. | Property-test deterministic semantics; keep recoverable allowed data; block affected remote publication if unresolved. Proposed batch format and sequence gap handling need finalization. |
| O-07 | Retention age and multi-source overrides. | Proposed publication date, acquisition fallback, longest applicable retention; confirm in M4 ADR refinement. |
| O-08 | Exact Fedora release, hardware, Flutter SDK, package versions, native display backend, CI runner. | M0 selects and records; no Ubuntu assumptions. Mobile verification only after Linux completion. |
| O-09 | AGPL exact SPDX variant and third-party obligations (RSSHub/Instaloader, media libraries, codecs). | Project AGPL-3.0 confirmed; proposed AGPL-3.0-only. Add official text and inventory at M0; review before reuse/distribution. |
| O-10 | Performance targets, storage estimates and development effort not measured. | M8 benchmark; 30s combined refresh depends on access and provider delays; no guarantees. |
| O-11 | No encryption of local database or WebDAV payload in prototype. | Explicit plaintext warnings; use non-sensitive test data. E2EE in MVP, local encryption later. |
| O-12 | Vault access on mobile and plugin availability. | Architecture ports only; validation after M8, iOS requires macOS/Xcode. |
| O-13 | Default home/layout breakpoints, keyboard bindings, refresh timeouts and batch sizes. | Proposed implementation defaults in specification and protocol, tune with Fedora evidence. |
| O-14 | Name, exact source directory names, template schema and filename collision suffix. | Name TBD; directory names configurable, stable short hash suffix proposed. |
| O-15 | HTML extraction, sanitizer, math and conversion fidelity. | SP-09; partial feed fallback and explicit export status. |
| O-16 | Subscription JSON backup/import format, exact SQL migrations and event wire codec. | Logical models provided, schemas and golden fixtures to be implemented/validated in M4/M7. |
| O-17 | Foreground-only rule vs player/browser internals and completion of local file commit. | Stop scheduling/cancel network, pause/dispose embeds where possible, finish or roll back already-started local atomic commits safely; verify on Fedora. |

## Reconciliations applied

- Fedora replaces Ubuntu. No Android/iOS builds or smoke tests during Linux milestones (including CI). Design for portability, do not claim it has been tested.
- Direct vault export only; URI can open the created note, not replace file writing. Shared attachment directory and wikilinks replace earlier per-note relative links. Source-title names replace date-title.
- OPML and Dropbox deferred, JSON subscription backup retained. RSS public only; JSON Feed deferred. No transcript import or translation; no live/premiere support.
- Exported content is not retention-protected unless independently unread/saved. Eviction is local, not an explicit synced delete. Source permission overrides all retention choices.
- No timer-based polling, but the approved 5-second debounce, bounded retries and in-use maintenance operate only in foreground. Performance figures are targets.
