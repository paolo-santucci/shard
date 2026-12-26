# Provider gates: December 26, 2026

This is a documentation review and implementation checkpoint, not a successful live provider spike. No social account credentials, private endpoints, media scraping, CAPTCHA bypass, or live requests to restricted content were used. The approved authorization requirements remain normative.

| Spike | Current verdict | Evidence and consequence |
|---|---|---|
| SP-01 WebView | BLOCKED for runtime acceptance | Fedora build passes with webview_all 1.5.5; graphical navigation, lifecycle, origin restrictions and desktop display tests remain. |
| SP-02 official YouTube player | CONDITIONAL implementation | Official IFrame integration, client identity, error messages, reload and external browser fallback exist. Exercised in the real application against a local imitation of YouTube only. No actual 10-video test or error-153 result has been recorded. |
| SP-03 direct media | CONDITIONAL implementation | Direct videos play in the WebView (local page, no autoplay); a synthetic VP9 file played on Fedora 44 WebKitGTK. The H.264 file did not: the image has no GStreamer H.264 decoder. No H.264 playback and no provider file verified. |
| SP-04 Instagram accounts/posts | CONDITIONAL implementation | Official API only, opt-in, with the user's own token (ADR-028): own account, or public professional profiles through Business Discovery. NO-GO remains for personal and private profiles. No live request made. |
| SP-05 Instagram carousel/Reels | CONDITIONAL implementation | Carousels, photos and Reels rendered from synthetic data in the real application. No live renderer validation. |
| SP-06 Instagram stories | CONDITIONAL for the connected account; NO-GO for others | The official endpoint covers only the connected account. Stories are kept in memory only, never exported, persisted or synchronized. No live request made. |
| SP-07 public YouTube Atom | CONDITIONAL implementation | Parser and channel-ID feed URL tests exist; required 20-channel live evaluation and Shorts classification/filtering still open. |
| SP-08 transcripts | NO-GO for general third-party automatic download | Official captions.download requires permission to edit the video's captions. No authorization demonstrated for alternative acquisition. Show explicit unavailable state; no translation, import, Whisper or scraping. |
| SP-09 RSS extraction | CONDITIONAL implementation | Synthetic tests and conservative extraction exist; full fidelity benchmark remains open. |
| SP-10 WebDAV | CONDITIONAL implementation | Codec, journal, blob exchange and test doubles validated in CI. Test-workspace enrollment checks conditional immutable writes before accepting credentials; no actual remote server validation recorded. |
| SP-11 SQLite | CONDITIONAL implementation | Schema v3, FTS5, unit/widget tests, offline recovery and Fedora release build; no 100k benchmark or real graphical keyring/recovery validation. |

## Documentation reviewed

- https://developers.google.com/youtube/data/reference/rest/v3/captions/download (caption edit permission)
- https://developers.google.com/youtube/terms/developer-policies (scraping restrictions)
- https://developers.facebook.com/docs/instagram-platform/ (official platform scope; account and app permissions must be demonstrated)
- Business Discovery, Instagram login and story endpoints (December 26): read through search summaries, not the official pages, which the development environment could not reach. Verify field names and permissions during the live test.
- https://developers.facebook.com/documentation/meta-content-library/content-library-api/overview (separate restricted research access, not an ordinary personal reader solution)

Manual test steps: [PROVIDER_TESTING.md](PROVIDER_TESTING.md).

These verdicts are specific to the current prototype and evidence, not a categorical assertion that the providers can never be supported. A later authorized, reproducible provider can be evaluated under the existing spike acceptance criteria.
