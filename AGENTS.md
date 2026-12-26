# AGENTS.md

This file defines repository-specific instructions for coding agents working in this tree. The core principle, modularity, helper, lifetime, error-handling, style, validation and performance rules below supersede conflicting older engineering conventions. Project-specific scope, security, provider authorization and platform gates remain binding.

## Scope

Implement only the requested milestone/task. Read `README.md`, `docs/SPECIFICATION.md`, relevant architecture/protocol/database documents, ADRs and open issues first. The approved requirements take precedence. Propose an ADR for substantive changes; do not silently expand scope. This is a Fedora Linux exploratory prototype, not a production or mobile release. No mobile builds/tests until Linux prototype is complete.

## Core principle

Prefer explicit code at the call site over helper indirection when the code controls behavior, ownership, resource lifetime or synchronization.

Document public APIs and non-obvious design decisions using Dart documentation comments (`///`, compatible with dartdoc). Explain why a design was chosen, what a loop traverses, what it is looking for and when it stops whenever this is not obvious. Comments must explain intent rather than mechanically restate code.

The Markdown files under `docs/`, including architecture, specifications, protocol and ADRs, record the original design intent. Implementation descriptions may lag behind the code; the documented intent prevails when interpreting ambiguous code or resolving disagreements between APIs. Update the relevant design documents in the same commit when a change alters the documented module boundaries or responsibilities. Explicitly approved requirements and these engineering rules take precedence over conflicting legacy conventions.

## Modularity

Features are split into self-contained modules communicating with the application core through published interfaces. A feature module is unaware of other feature modules and of the concrete core implementation; it receives only the inputs, dependencies and state it needs to produce its output. The core orchestrates interactions through ports, and the composition root wires implementations. Feature modules do not call each other directly; shared capabilities are accessed through core-owned contracts or independent lower-level libraries.

**A new job gets a new module.** When a change introduces a distinct responsibility, such as enumerating directories, scheduling eligible foreground work or maintaining cache consistency, ask who owns that job rather than where the code happens to fit. If no module owns it, create a focused Dart library with a minimal published interface. Do not teach an unrelated file a new job merely because it is the first caller. A separate library within the existing package is sufficient unless package separation is independently justified.

Two signs that a file has acquired an unrelated job:

- Its dependency list grows to include packages or libraries unrelated to its existing responsibility.
- Its halves cease to share meaningful state or dependencies, yet their imports and implementations remain coupled in one library.

Apply the second-caller test: if the next caller would need to copy the implementation rather than invoke an existing capability, the responsibility needs a module. Search the tree for existing implementations before concluding there is none.

This does not contradict the helper policy: a self-contained algorithm or distinct module has a meaningful responsibility and can answer a question without knowing who asks it. The distinction is responsibility, not size. Split at the point where a new job appears, and update the relevant design plan in the same commit.

## Helper policy

Do not introduce or retain helpers whose main effect is to conceal:

- fallback selection;
- lock acquisition/release, transaction boundaries or async synchronization;
- ownership or transfer of resources, subscriptions, buffers or isolate messages;
- buffer/source selection;
- cleanup ordering;
- early returns or failure routing.

Prefer local duplication over abstraction when it preserves these decisions at the call site. Never wrap an API in a function that does nothing except forward the call. Do not create helpers solely to extract code used at one location.

Helpers are appropriate for reusable math or geometry transforms, format conversions, data-structure utilities, self-contained algorithms without hidden resource lifetimes, heavily reused blocks and complex branching whose extraction makes the flow easier to understand without concealing important behavior. A distinct module implementing its own responsibility is not a trivial helper. Preserve necessary platform adapters and ports, which isolate dependencies and provide meaningful contracts.

## Synchronization and resource lifetime

Keep synchronization and lifetime visible at the call site, including across `await` boundaries.

- Acquire a lock, start a transaction or reserve a resource in the same function that begins using it; use a clearly scoped transaction callback or `try/finally` for paired teardown.
- Release locks and close, cancel or dispose owned resources on every exit path, or in one explicitly paired lifecycle method. Await asynchronous teardown when the API requires it.
- Do not return from helpers with locks still held or resources silently transferred unless the user explicitly requests that contract.
- Do not hide lock transitions, transaction ownership, async ordering or cancellation behind convenience wrappers.
- Use isolate message passing for CPU parallelism; Dart isolates do not share ordinary mutable objects. Within an isolate, asynchronous interleaving still requires correct ordering and protection of shared state. Keep foreground cancellation, lifecycle rules and transaction invariants intact.
- Prefer code that passes Dart static analysis and applicable lints without suppression. Do not suppress concurrency, discarded-future or resource-lifetime diagnostics to excuse a design that can be expressed more explicitly.

## Error handling and contracts

Assume validated upstream contracts are valid. Do not repeat argument and state checks already guaranteed by callers. Use non-nullable types for required inputs, validate nullable critical inputs at the highest appropriate caller and promote them before invoking downstream code. Use idiomatic `== null` / `!= null` checks where necessary; do not scatter null checks, forced unwraps or assertions to conceal programming errors.

Validate at trust boundaries: remote payloads, user input, filesystem paths, backups, native/FFI data and provider permissions remain untrusted. Keep checks for failures owned by the local subsystem, such as I/O errors, cache misses, unavailable platform state or failed native operations.

- Collapse equivalent fallback paths into one visible path near the start of the function when practical.
- For operations that report recoverable failure, prefer explicit typed results, enums or sealed success/failure variants (including `Future` results for asynchronous operations), consistent with existing domain contracts. Use a typed exception where required by the existing API and translate infrastructure exceptions at the adapter boundary. Do not substitute opaque integer status codes for meaningful Dart types; reserve integer codes for external protocols or native interfaces that require them.
- Callers must inspect or handle failures and propagate them to the layer responsible for reporting or recovery. Stop the affected control flow immediately on failure; continue only through an explicitly permitted recovery or fallback path. Never silently swallow errors or report success after a failed operation.
- Keep programmer errors visible; avoid blanket catch-and-ignore, repeated defensive checks and unnecessary nullable parameters.

## Editing and coding style

- Prefer editing existing code over adding abstraction layers. Minimize symbols, cross-file entry points, data structures and code. Inline helpers that only forward a call or guard against null.
- Group many related parameters into a cohesive immutable typed object or record; use named parameters where they are clearer and avoid structures with no meaningful responsibility.
- For equality across many fields, use Dart record structural equality or a value type with consistent `operator ==` and `hashCode`. Use appropriate content equality for collections and typed buffers (not identity equality or raw object-memory comparison); do not introduce byte serialization merely to compare fields.
- Prefer linear control flow, guard clauses and exhaustive pattern matching where appropriate. Aim for at most two or three `if` statements per function where practical. More than three levels of nested `if` or `switch` constructs are forbidden; refactor without concealing resource or failure control flow.
- A single source file must not exceed an aggregate cyclomatic complexity of 500. Split by responsibility before reaching the limit. Use a consistent metric when measuring; do not move unrelated code or add superficial wrappers simply to reduce the score.
- Keep the public API minimal. Dart library-private identifiers begin with `_`; expose contracts through focused libraries and intentional exports. Use abstract classes, `abstract interface class`, typed callbacks and composition where suitable rather than preprocessor macros, header/implementation pairs or unnecessary inheritance. Depend on parent abstractions, not concrete child implementations; avoid cycles.
- Reuse and extend existing APIs where appropriate instead of duplicating self-contained algorithms. Prefer explicit local duplication only for the control-flow cases described in the helper policy.
- Do not add dummy reads or no-op statements for unused parameters. Omit unused private parameters; retain required interface/override parameters and use idiomatic wildcard names where the signature and pinned Dart version permit.
- Keep SQL and Drift queries in the persistence/data adapter behind reusable typed repository APIs. Do not embed SQL in Flutter widgets or unrelated feature modules.
- Dart garbage collection manages ordinary object memory. Explicitly close files, streams, subscriptions, controllers, database connections and other owned resources. Pair native allocations with the matching allocator's release operation at the FFI boundary; never free Dart-managed memory manually or rely on finalizers for timely cleanup.

## Parallelism, typed buffers and native interop

Evaluate independent CPU-bound loops for parallel execution whenever measured work is sufficient to justify dispatch, copying and synchronization overhead. Use Dart isolates (or bounded workers) for eligible parallel workloads, not OpenMP or shared-memory assumptions in pure Dart. Async I/O concurrency is not CPU parallelism. Keep a sequential implementation or equivalent fallback and deterministic results; partition work so workers own separate outputs, bound concurrency and memory, avoid contention, false sharing in native code and needless transfers. Do not introduce background services or bypass the application's foreground lifecycle restrictions. Small loops should remain sequential when parallel overhead would dominate.

For suitable packed numeric or RGBA operations, prefer typed buffers such as `Uint8List`, `Float32List` or, where supported and measured useful, Dart SIMD types such as `Float32x4` / `Float32x4List`. Avoid per-pixel allocation and unnecessary conversion. Do not add a pixel-processing subsystem or native dependency solely to apply this rule.

Dart objects and views do not imply a native SIMD alignment guarantee. At FFI/native boundaries, use explicitly suitable allocation/layout contracts and verify alignment, element type, offsets, length and ownership before using aligned native loads or vector operations. Never promise alignment from incidental offsets or cast an unaligned buffer to an aligned native type. Use an unaligned-safe path when the contract cannot be proven. Native code must remain correct with SIMD or parallel optimizations disabled.

## Cross-platform numeric formatting

Use Dart string interpolation and type-aware formatting, such as `int.toString()`, `toRadixString()`, `double.toStringAsFixed()` or locale-aware number formatting for localized UI. Do not imitate C printf length modifiers or cast values simply to satisfy an existing format string.

Preserve exact widths, signedness and units at native, serialized and protocol boundaries; use fixed-width typed data and correct FFI types. Where an unsigned or wider value cannot be represented faithfully by the relevant Dart integer type, use an explicitly suitable representation, such as `BigInt` or bytes, with range checks at the boundary. Do not assume native pointer-sized integers or ABI layouts match across Linux, iOS and Android. If native printf-style formatting is unavoidable, use the format specifier and portable macro corresponding to the actual argument type, rather than a guessed length modifier. Cross-platform design does not authorize mobile builds before the Linux prototype is complete.

## Validation and performance

After non-trivial code changes, run the narrowest relevant build or test target that exercises the edited code, using the pinned toolchain and documented scripts. Then run the applicable broader workspace checks and Fedora build described below. Keep regression tests and static analysis enabled.

For performance work, measure a representative baseline and optimized version in profile or release mode; use Dart/Flutter profiling, allocation and timing evidence (including relevant frame or database measurements). Evaluate both general package/build optimization and targeted hot-path changes. For CPU hot paths, inspect optimized generated machine code where supported by the pinned Dart AOT toolchain and available disassembly tools; for native/FFI code, examine optimized compiler output/assembly for the relevant target when applicable. Do not infer optimization from source shape alone. Record commands, target, workload, results and any unavailable tooling; verify behavior and deterministic output, including sequential and optimized paths.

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

## Development container


The development environment is the image `ghcr.io/paolo-santucci/shard`
(`container/`, guide `CONTAINER.md`), built by the rules in
`container/common/RULES.md`. When you work inside it:

- Run `shard-bootstrap` once per container (idempotent; it never needs
  root) and `shard-smoke-test` when the environment seems broken. Use
  `--project` to include the checkout, `--full` for what CI runs.
- In a cloud session, start the container as described in `CONTAINER.md`,
  section [Cloud](CONTAINER.md#cloud), and run the toolchain inside it.
- There is **no sudo**. Never try to obtain root, add packages at run time or
  disable SELinux; if a package or tool is missing, change
  `container/Containerfile` and say so.
- Never accept a licence on the user's behalf (`--accept-…` flags): ask.
- Never store tokens, keys or personal data in the repository, the image or
  logs.

When you change the container:

- Follow `container/common/RULES.md`: names, layout, required packages,
  what goes in the image and what in the bootstrap.
- **Never edit `container/common/`**: it is a submodule. Common changes go to
  `paolo-santucci/common-container`, then the submodule is updated.
- Keep `CONTAINER.md` in sync in the same commit (sections and tables listed
  in `RULES.md`, section 12) and `README.md`'s container section.
- Before committing: `shellcheck container/*.sh`, `bash -n` on every
  changed script, and parse `.github/workflows/container.yml` as YAML.
- The `Container image` workflow is the proof: an image change is done when
  it is green on the pull request. Report the run; do not claim checks you
  did not run.
