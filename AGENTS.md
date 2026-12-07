# Coding agent instructions

## Scope

Implement only the requested milestone/task. Read `README.md`, `docs/SPECIFICATION.md`, relevant architecture/protocol/database documents, ADRs and open issues first. The approved requirements take precedence. Propose an ADR for substantive changes; do not silently expand scope. This is a Fedora Linux exploratory prototype, not a production or mobile release. No mobile builds/tests until Linux prototype is complete.

## Engineering guardrails

- Flutter stable pinned at bootstrap; Dart Pub Workspaces, Riverpod, SQLite/Drift and FTS5. Keep code, comments and documentation in English. UI labels via EN/IT localization, not hardcoded strings. Respect AGPL-3.0 and inventory dependency/native codec licenses. Keep repo private unless explicitly instructed otherwise.
- Pure Dart domain/application core, inward dependencies and replaceable adapters. No Flutter or Linux-specific imports in core; platform differences confined to adapters/composition root. Avoid speculative packages and excessive abstractions.
- No backend, remote analytics, mandatory SaaS, external transcription or OS background services. No periodic refresh timer. Stop app network work when hidden/minimized/suspended; local confirmed writes durable. No automatic playback.
- Only permitted provider access. Do not bypass paywalls, restrictions, CAPTCHA, authentication or rate limits. No extraction of raw YouTube streams. Official YouTube embed; experimental Instagram/transcript code stays isolated and disabled by default until documented authorization and GO decision. Use synthetic fixtures; no real credentials or private content in repository, tests or logs.
- Credentials in secure storage only; no plaintext fallback. Exclude private Instagram data and derivatives from remote events; never sync media, story data, secrets, vault paths, playback position or logs. Fail closed on unknown permissions.
- Never sync SQLite file. Transactional outbox, immutable batches, conditional writes, typed failures, deterministic merge, replay/idempotence. No unsafe overwrite fallback or compaction. Treat restore/clone and privacy deletion as explicit gates.
- Export only to configured vault, with source directories, source-title filenames, common attachment directory and wikilinks; no automatic overwrite. Validate paths and templates, stage writes, update state only after success. No cache cleanup may affect vault.
- Treat remote XML/HTML/JSON, backups and paths as untrusted. Bound inputs, sanitize, validate TLS and safe redirects, redact logs. No hidden or destructive operations on user data.

## Workflow

1. Identify task, requirement IDs, dependencies and applicable risks; confirm unresolved gates before live testing.
2. Implement smallest coherent change and tests. Run workspace formatting, static analysis, relevant unit/contract/widget/integration tests and Fedora release build where available. CI from M0; use documented runner, not assumed Ubuntu native package commands.
3. Record commands actually run, failures, version changes, limitations and remaining work. Never claim tests were run if not. Update ADR/spike report or backlog as applicable. Keep user changes intact.

Prefer deterministic tests, mocked time, fixtures and test doubles. Real source tests are opt-in, permission-gated and never default CI. Property-test sync convergence and failure recovery. Do not commit credentials, private payloads, local databases, cache, generated backups or vault files. Add appropriate .gitignore during bootstrap.
