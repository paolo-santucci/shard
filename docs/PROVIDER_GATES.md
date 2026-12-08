# Provider gates: December 8, 2026

This is a documentation review and implementation checkpoint, not a successful live provider spike. No social account credentials, private endpoints, media scraping, CAPTCHA bypass, or live requests to restricted content were used. The approved authorization requirements remain normative.

| Spike | Current verdict | Evidence and consequence |
|---|---|---|
| SP-01 WebView | BLOCKED for runtime acceptance | Fedora build passes with webview_all 1.5.5; graphical navigation, lifecycle, origin restrictions and desktop display tests remain. |
| SP-02 official YouTube player | CONDITIONAL implementation | Official IFrame integration and external browser fallback exist. No actual 10-video graphical test or error-153 result has been recorded. |
| SP-03 direct media | BLOCKED | No licensed/authorized direct video playback runtime result; native provider not accepted. |
| SP-04 Instagram accounts/posts | NO-GO for automatic arbitrary-profile access in this revision | An authorized general personal-profile feed API path has not been demonstrated. A profile URL may be saved locally and opened in the external browser. No automatic scraping or credential capture. |
| SP-05 Instagram carousel/Reels | BLOCKED | No authorized acquisition path and no live renderer validation. Independent from SP-06. |
| SP-06 Instagram stories | NO-GO for automatic retrieval in this revision | No authorized general story retrieval path demonstrated. No automatic fetch, export, persistence or sync. |
| SP-07 public YouTube Atom | CONDITIONAL implementation | Parser and channel-ID feed URL tests exist; required 20-channel live evaluation and Shorts classification/filtering still open. |
| SP-08 transcripts | NO-GO for general third-party automatic download | Official captions.download requires permission to edit the video's captions. No authorization demonstrated for alternative acquisition. Show explicit unavailable state; no translation, import, Whisper or scraping. |
| SP-09 RSS extraction | CONDITIONAL implementation | Synthetic tests and conservative extraction exist; full fidelity benchmark remains open. |
| SP-10 WebDAV | CONDITIONAL implementation | Codec, journal, blob exchange and test doubles validated in CI. Test-workspace enrollment checks conditional immutable writes before accepting credentials; no actual remote server validation recorded. |
| SP-11 SQLite | CONDITIONAL implementation | Schema v3, FTS5, unit/widget tests, offline recovery and Fedora release build; no 100k benchmark or real graphical keyring/recovery validation. |

## Documentation reviewed

- https://developers.google.com/youtube/data/reference/rest/v3/captions/download (caption edit permission)
- https://developers.google.com/youtube/terms/developer-policies (scraping restrictions)
- https://developers.facebook.com/docs/instagram-platform/ (official platform scope; account and app permissions must be demonstrated)
- https://developers.facebook.com/documentation/meta-content-library/content-library-api/overview (separate restricted research access, not an ordinary personal reader solution)

These verdicts are specific to the current prototype and evidence, not a categorical assertion that the providers can never be supported. A later authorized, reproducible provider can be evaluated under the existing spike acceptance criteria.
