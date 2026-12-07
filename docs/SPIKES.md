# Experimental validation plan

Run before committing to uncertain providers. Fedora only until Linux prototype complete. For every spike record date, Fedora release, hardware, Flutter/Dart/plugin versions, license, inputs, authorized scope, steps, sanitized logs, timing p50/p95 when meaningful, known failures, recommendation and reproducible test artifacts. Use synthetic fixtures in CI; live testing opt-in only after terms/authorization review. No access-control evasion. No backend. A negative result is acceptable.

| ID | Hypothesis and experiment | Acceptance / fallback |
|---|---|---|
| SP-01 | Flutter WebView candidates webview_core/webview_all render on Fedora; test original HTML navigation, Wayland/X11, resize, bridge origin restrictions, lifecycle. | Release build, no privileged bridge on arbitrary pages; choose adapter or external browser fallback. |
| SP-02 | Official YouTube IFrame works embedded without hosted backend. Test 10 embeddable videos, play/pause/seek/speed/fullscreen, errors incl. 153/client identity, restricted videos and minimize. | GO if official compliant embedding and controls work; otherwise manual external browser and document unmet embedded requirement. |
| SP-03 | media_kit handles authorized direct media (local fixtures and allowed HTTPS files), mixed orientations and formats. | Play/pause/seek/fullscreen, cleanup and no persistent video download. Assess Fedora packages/codecs/licensing; alternative native adapter or unavailable. |
| SP-04 | Instagram permitted access to target profiles. Compare official APIs and publicly documented RSSHub/Instaloader capabilities, license, auth scope and terms; no live automated calls without authorization. If allowed test 10 accessible profiles, public/private distinguished, session expiry/logout, post/caption identity and chronology. | GO only if authorization and reproducibility established; conditional GO for supported subset; otherwise mock plus manual profile navigation. Never infer authorization from a successful call. |
| SP-05 | Instagram ordered mixed carousels and Reel playback via permitted direct media or official embed. Validate expiry and unavailable URLs using fixtures; live only if SP-04 gate permits. | Separate verdict for images/carousels/Reels, no credentials leaked. Embed/manual fallback. |
| SP-06 | Instagram stories can be acquired on refresh and presented manually until expiry. Simulate expiry/withdrawal and missed refresh. | Separate GO/NO-GO; no story persistence beyond expiry, export, remote sync or background collection. |
| SP-07 | YouTube public Atom channel feeds parse and resolve identifiers. Use 20 public channels; test deduplication, updated videos, Shorts evidence and unknown classification, no live/premiere feature. | Stable IDs, chronological normalization; manual channel ID fallback. |
| SP-08 | Original-language transcripts accessible through authorized method. Evaluate youtube_explode_dart documentation/license/terms before live tests. If permitted use 30 videos with known captions, manual/auto, Italian/English, absent and ambiguous language. | Report actual success rate and timing, no minimum invented. Correct segments, seeking, export both modes, explicit unavailable if not authorized/available. No translation/import/Whisper. |
| SP-09 | Local Readability-style extraction and html2md preserve content. Use licensed/synthetic HTML with partial/full feed, tables, code, math, images, relative links and malformed/adversarial markup. | Measure extraction fidelity and sanitizer safety; feed fallback, explicit partial status, no paywall bypass. |
| SP-10 | WebDAV implements conditional immutable writes and enumeration. Use configured test endpoint (test service only, not runtime backend) and test double. Simulate concurrent clients, timeouts/412, reordering and corruption. | No overwrites, idempotence, convergence; if server lacks primitives, refuse connection or redesign protocol. |
| SP-11 | Drift/SQLite release on Fedora has FTS5, migration/backup support and acceptable performance. Verify native packaging/keyring and filesystem. | 100k fixture benchmark; record actual results. |

## Verdict template

```
Spike: SP-xx
Status: GO | CONDITIONAL GO | NO-GO | BLOCKED
Environment / versions:
Permission and license evidence:
Hypothesis:
Reproduction steps:
Observed results (not expected results):
Failures / limitations:
Decision and impact on requirements:
Follow-up ADR / backlog:
```

Conditional GO is not a waiver of authorization: it means a permitted subset with feature flags or known limitations. NO-GO for stories does not imply NO-GO for posts. No provider failure blocks unrelated core work. After SP-01–08 decide which features may enter the integrated app; publish report even if blocked.
