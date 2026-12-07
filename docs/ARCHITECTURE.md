# Software architecture

Version 1.0.0 | Implementation design baseline

## Boundaries

Use a modular monolith. Every installation is autonomous. The domain and application packages are pure Dart; they do not depend on Flutter widgets, OS APIs, Dio, SQLite, or specific providers. Concrete adapters implement inward-facing ports. The Flutter composition root wires implementations via Riverpod. Avoid unnecessary abstractions and create modules only as tasks require them.

```mermaid
flowchart TD
  UI[Flutter adaptive UI / Riverpod] --> APP[Application use cases]
  APP --> DOMAIN[Pure Dart domain and ports]
  ROOT[Composition root] --> UI
  ROOT --> ADAPTERS[Concrete adapters]
  ADAPTERS --> DOMAIN
  ADAPTERS --> SQLITE[SQLite / Drift]
  ADAPTERS --> SOURCES[RSS / YouTube / Instagram]
  ADAPTERS --> DAV[WebDAV]
  ADAPTERS --> VAULT[Local vault]
  ADAPTERS --> OS[Secrets / filesystem / WebView / media]
```

## Workspace

```
apps/reader/               Flutter application, linux/; future android/, ios/
packages/core/             entities, ports, use cases, failure types
packages/networking/       Dio, scheduling, conditional requests, policy
packages/persistence/      Drift tables, repositories, migrations, outbox
packages/source_rss/       parser, discovery, source normalization
packages/source_youtube/   Atom feed, metadata and transcript providers
packages/source_instagram/ authorized provider, mock, normalization
packages/content_processing/ HTML extraction, sanitizer, conversion
packages/content_export/   templates, export bundle, destination port
packages/media/            cache policy and playback contracts
packages/sync/             protocol codec, merge, outbox orchestration
packages/sync_webdav/      passive storage implementation
packages/platform_services/ filesystem, keyring, launcher, WebView adapters
spikes/                   independent experiments and reports
fixtures/                 synthetic / permitted test payloads
scripts/                  bootstrap and check scripts
.github/workflows/         Fedora-oriented CI
```

Dropbox will implement the same storage port in a later milestone. No need for Melos initially. Use Dart Pub Workspaces and commit the workspace lockfile. Pin Flutter stable to an exact SDK version at bootstrap and document the Fedora version, architecture and installed native dependencies. Proposed native tools: Clang, CMake, Ninja, GTK, WebKitGTK where required, libsecret/keyring, libmpv where required; confirm packages on the chosen Fedora release instead of copying Ubuntu commands.

## Domain contracts (illustrative Dart)

```dart
abstract interface class FeedSource {
  SourceType get type;
  Set<SourceCapability> get capabilities;
  Future<SubscriptionInfo> resolve(Uri url);
  Future<FeedPage> fetchItems(Subscription subscription, RefreshContext context);
}
abstract interface class ArticleProvider {
  Future<ArticleContent> fetchArticle(FeedItem item);
}
abstract interface class TranscriptProvider {
  Future<Transcript> fetchTranscript(FeedItem item, {String? language});
}
abstract interface class StoriesProvider {
  Future<List<FeedItem>> fetchStories(Subscription subscription);
}
abstract interface class MediaProvider {
  Future<PlaybackDescriptor> resolveMedia(MediaAsset asset);
}
```

Do not return unsupported capabilities as empty successful responses. Capability availability is dynamic per provider, account and content; distinguish unavailable, denied, unsupported and transient failure. The original-language requirement is enforced by the transcript use case; `language` is not a user translation selector. RefreshContext carries cancellation, conditional validators and bounded pagination policy. Model `FeedPage` with items, next cursor if supported, response validators and outcome (including unchanged). Normal refresh must not traverse the complete historical archive.

Additional ports: SubscriptionRepository, ItemRepository, UserStateRepository, SearchRepository, TransactionRunner, OutboxRepository, SyncStorage, Clock, IdGenerator, SecretStorage, FileAccess, VaultWriter, ExternalLauncher, EmbeddedBrowser, VideoPlayer, AppLifecycle, ConnectivityHint, Logger, ContentAuthorizationPolicy. Keep infrastructure exceptions inside adapters; return typed failures to use cases. A repository update and outbox write share the same transaction.

## Model

- Subscription: instance UUID, stable source key, URL, display name, enabled, view/filter settings, retention override, configuration (no secrets).
- Folder and FolderMembership: one-level many-to-many; no repeated polling for multiple memberships.
- FeedItem: stable item ID, source identity, content kind, canonical/permalink URL, title/author, published/fetched timestamps, optional expiresAt, source-specific metadata. Many-to-many source associations.
- ItemContent: feed content vs extracted sanitized representation, completeness, revision and extractor version. Preserve original feed representation as data, never execute it.
- MediaAsset: type, order, dimensions, duration, stable media reference, optional ephemeral playback descriptor. No permanent raw YouTube media URLs. Do not serialize credentials or private signed URLs remotely.
- Transcript: item ID, original language, origin (automatic/manual/unknown; imported/ASR reserved), acquired timestamp, ordered text segments, optional start/end and speaker. No fabricated timings or language.
- UserItemState: read, saved, exported logical status independent; playback position separate local-only.
- ExportRecord: successful logical export ID and local destination/path/hash/template version; remote event excludes path and hash of local file.

## Platform services and deferred mobile work

| Port | Fedora | Future Android | Future iOS |
|---|---|---|---|
| SecretStorage | libsecret/keyring | OS-backed secure storage | Keychain |
| FileAccess / VaultWriter | XDG + filesystem | SAF directory access | document picker/security-scoped access |
| EmbeddedBrowser | validated WebKitGTK adapter | WebView | WKWebView |
| VideoPlayer | media_kit candidate | native plugin | native plugin |
| ExternalLauncher | desktop launcher | intents | URL schemes |
| Lifecycle | Flutter lifecycle | Flutter lifecycle | Flutter lifecycle |

These are architectural mappings, not verified support. Do not assume a mobile vault is accessible. No mobile builds/tests until Linux prototype complete. On Fedora, verify Wayland and record display backend; Xvfb CI may exercise X11 only. Explicitly handle absent keyring; never store secrets in plaintext as fallback.

## UI composition

`AdaptiveShell` arranges reusable navigation, feed-list and detail components at width breakpoints. Controllers own navigation selection, filters, read/saved state and refresh status. Renderers use capability registry; they never perform raw HTTP. One playback session at a time; no automatic start or next video. Preserve scroll position on updates. Localized labels/errors via ARB or equivalent Flutter localization; metadata property names remain English. Separate official embed from sanitized article renderer and manual web navigation; do not inject privileged bridges into arbitrary pages. Validate origin and messages for player bridge; external navigation requires user action.

## Runtime flows

1. Open database and show cached feed, then schedule eligible pull/refresh/push. Failures are isolated per source.
2. Source adapters resolve identifiers, fetch page, normalize and apply deduplication in a transaction. Persist per-source validators only when content commit succeeds. Notify UI progressively.
3. Opening detail marks read and loads full RSS content if needed. YouTube transcript requires explicit action. Media/thumbnail fetches occur on demand.
4. Export resolves authorized assets, builds a deterministic Markdown bundle, stages and commits to vault. No unprompted overwrite; update export record only on success. Use path confinement, safe filenames, escaping, no arbitrary template execution. File system transaction is not globally atomic: stage and recover, write note last, reconcile interrupted exports.
5. Local mutations produce durable sync events when policy permits. Pull applies remote events without emitting echoes. See sync protocol for failure semantics.
6. On minimize/hidden/suspend stop new requests and cancel cancellable app work; pause embedded playback. Persist confirmed local state. On resume/reconnect evaluate eligibility, not periodic polling.

## Dependencies

Baseline: Flutter stable, Riverpod, Drift/SQLite with FTS5, Dio, xml, html, json_serializable, flutter_secure_storage, path_provider. Candidates: html2md, Readability port, media_kit, webview_core/webview_all, official YouTube IFrame API, experimental youtube_explode_dart. Select exact versions only after license review and Fedora spike. No dependency is approved to bypass provider access constraints. Native dependencies and distribution obligations, especially media codecs and AGPL compatibility, must be recorded before release.

## Cross-cutting security

Treat feed XML/HTML, remote events, backups, filenames, URLs and provider payloads as untrusted. Disable external XML entities/DTD fetching; bound response, decompression, parsing and file sizes; sanitize HTML and URLs; validate TLS; restrict redirect credential propagation; never log auth headers or private identifiers; prevent vault traversal/symlink escapes; validate restored archives against zip slip and resource limits. Use synthetic fixtures for CI, no live credentials. Access restrictions override retention, sync and export settings.
