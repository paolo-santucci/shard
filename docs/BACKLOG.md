# Implementation backlog

Version 1.0.0 | Priorities: P0 gate/core, P1 integrated prototype, P2 deferred. Dependencies refer to task or spike IDs. No tasks marked complete. Estimates are preliminary effort for one experienced developer, not delivery commitments; mobile work excluded.

| ID | Task | Dependencies | Acceptance |
|---|---|---|---|
| M0-01 | Initialize private GitHub repo, AGPL license text/notice, pinned Flutter stable, Fedora release and architecture documented | none | reproducible bootstrap, no credentials |
| M0-02 | Pub workspace, pure Dart core, Flutter app, localization EN/IT, Riverpod composition | M0-01 | Fedora release builds; basic adaptive shell |
| M0-03 | CI format, analyze, tests, Fedora build/Xvfb integration runner; dependency/license inventory | M0-02 | checks run on PR; no mobile jobs yet |
| M1-01 | SP-01 WebView, SP-02 official YouTube player | M0 | report, feature gate and fallback |
| M1-02 | SP-03 native media | M0 | report, tested permitted media |
| M2-01 | SP-04 access and session assessment | M0 | authorization gate documented; no unsafe live tests |
| M2-02 | SP-05/06 posts/carousel/Reel/stories | M2-01, M1 | independent verdicts, synthetic fixtures |
| M3-01 | SP-07 Atom feed, channel resolution | M0 | 20 channel test or documented limits |
| M3-02 | SP-08 transcripts | M3-01, M1-01 | original-language gate; report |
| M4-01 | Core entities, source capabilities, typed failures and ports | M0, spike outcomes | no Flutter/OS dependencies in core |
| M4-02 | Drift schema, migrations, identity, aliases, outbox transaction | M4-01, SP-11 | dedup and transaction tests |
| M4-03 | Subscription CRUD, folders, first refresh, JSON backup | M4-02 | SUB requirements; saved/shared protection |
| M4-04 | Cache manager, retention, FTS5, local playback position | M4-02 | LRU, expiry, no rehydration on replay, 100k fixture |
| M4-05 | Secure storage, filesystem, network lifecycle, structured logging | M4-01 | no secret leakage; cancellation while hidden |
| M5-01 | RSS parser/discovery, conditional fetch, malformed fixture tests | M4 | RSS-01/02/06 |
| M5-02 | SP-09 extraction/sanitization, Reader/feed/original views | M5-01, M1-01 | full/partial, safe HTML and original fallback |
| M5-03 | Adaptive shell, feed/filter/navigation, keyboard, themes | M4 | UI-01–08, preserve scroll/selection |
| M5-04 | YouTube renderer, transcript UI/export source model | M3, M5-03 | official playback where available; transcript conditional |
| M5-05 | Instagram mock and approved provider, renderer/story section | M2, M5-03 | IG requirements conditional; independent feature flags |
| M5-06 | Refresh coordinator, concurrency, retries, status and offline/reconnect | M4-05, M5-01 | REF requirements, independent failures |
| M6-01 | Markdown/YAML templates and wikilinks | M4, M5 | golden tests all three source types |
| M6-02 | Vault writer, asset dedup, path safety, export history and collision dialog | M6-01 | EXP requirements, no unprompted overwrite |
| M6-03 | Quick/config export UI and optional launch | M6-02 | offline and partial export behavior |
| M7-01 | SP-10 WebDAV semantics; protocol codec, eligibility and versioning | M4 | conditional write verified; private exclusions |
| M7-02 | Outbox, batches, blobs, checkpoints and deterministic merge | M7-01 | random reorder/replay property tests |
| M7-03 | Workspace create/join, pull/push triggers, error recovery | M7-02, M5-06 | two/three isolated instances converge |
| M7-04 | Deletion/save conflict, alias reconciliation, restore and privacy gate | M7-02 | explicit tests, block unsafe remote data if unresolved |
| M8-01 | Consistent ZIP backup/restore, storage settings, diagnostics | M4, M7 | no clone identity reuse, validation and crash tests |
| M8-02 | Integration/E2E, security and performance benchmarks | M5–M8-01 | ACC requirements, actual results and N/A cases |
| M8-03 | Final Fedora release bundle, documentation and feature verdicts | M8-02 | reproducible setup and MVP decision report |
| POST-01 | Android/iOS builds and smoke tests, native vault/keyring/player verification | M8-03 | separate follow-up, not a Linux milestone gate |

M0 means all M0 tasks, and similarly for other milestone references. Independent tasks may run in parallel. Initial effort range per milestone: M0 1–2, M1 3–5, M2 5–10, M3 2–4, M4 4–7, M5 5–8, M6 3–5, M7 5–10, M8 4–7 person-days (total 32–58; high uncertainty). Stop/redirect provider work after a NO-GO. Time estimates exclude resolving unknown provider authorization, full mobile clients and public packaging.

## Definition of done

- Requirement IDs linked; correct scope and dependency boundaries; tests relevant to risk; release build on Fedora.
- Error/cancellation/offline behavior verified; no sensitive data leakage, prohibited network access, required backend or OS background job.
- English code/documentation, localized UI, dependency versions/licenses recorded; fixtures safe to publish.
- ADR or spike report updated for new decisions; measured results distinguished from targets; no unverified mobile claim.

Deferred MVP backlog: Dropbox, OPML, JSON Feed, authenticated RSS, live/premiere, E2EE and remote log compaction/privacy migration, populated-workspace merge, mobile clients, advanced gallery, packaging (AppImage/Flatpak), potential local DB encryption and other features listed in SPECIFICATION. Priority and feasibility to be revisited after Linux results.
