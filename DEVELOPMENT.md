# Development checkpoint and progress measurement

## Measurement rule (2026-12-09)

The normative backlog is docs/BACKLOG.md: 30 Linux tasks (M0–M8), excluding POST-01. Use equally weighted backlog tasks for overall/phase completion only after a task-by-task acceptance audit: count a task as implemented only when every stated implementation acceptance criterion has code/documentation evidence; count it as validated only when all required checks (including runtime/provider gates where applicable) have evidence. Partial work does not count as complete. Do not treat green build CI as proof of provider or graphical acceptance. Until that audit is recorded, overall and each phase percentage are N/D. Do not infer completion from elapsed time or commit count.

A narrower, directly countable metric for M6-01 is the number of source types with a committed exact full-note golden fixture out of the three named by its acceptance criterion. Validated means the corresponding fixture actually passed in CI. This is coverage of that criterion, not the percentage of M6 or the project.

| Scope | Initial HEAD implementation | New commit implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall and M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 0/3 (0%) | 3/3 (100%) | 0/3 (0%) | N/D (pending) |

Initial HEAD: 19b29d1f51a33cc73a3d6242d5d81f4bffd1be31. Fedora CI run 48173047313 passed analysis, tests and Linux release build. At authoring no local Dart/Flutter executable is available. The next checkpoint must inspect the new HEAD CI and update the validated baseline from actual results. The golden fixtures are synthetic and do not establish authorized provider acquisition or whole-phase acceptance.

## Increment

- M6-01 / EXP-03: complete full-note golden coverage for the three source templates and prevent provider title line breaks/control characters from becoming Markdown heading blocks. Preserve the original YAML value.
- Next: verify Fedora CI; continue remaining export acceptance (e.g. explicit missing-asset behavior and collision recovery) or correct CI failures first.


## Checkpoint: concurrent explicit vault copies (2026-12-09)

Initial HEAD: 25a39c756b3e03c09577ac5a05d5df9bdfc5f1c3. Fedora run 48184058613 passed all job steps; its actual job log confirms the three full-note goldens and title-injection test passed. This resolves the prior pending golden baseline to 3/3 validated at the initial HEAD.

M6-02 / EXP-02, EXP-06: when an explicitly requested copy loses a filename race during atomic hard-link publication, retry the next bounded suffix. Refuse non-regular destinations and unrelated publication failures; never change refusal mode to overwrite. Added concurrent eight-copy and symlink-suffix regression tests. No change to source authorization, note content or explicit overwrite behavior.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage is unchanged (0 percentage points). Previous validation is evidence for the initial HEAD only. No Dart/Flutter executable available locally; new regression tests require CI. The task acceptance audit remains outstanding; no full phase or project completion is inferred from this increment. Next: verify Fedora CI, then continue explicit missing-asset warning/text-only confirmation and remaining vault-history acceptance.

## Checkpoint: explicit missing-image export choice (2026-12-09)

Initial HEAD: 7664d7b691b98eced2e50b768d5365e17a800f72. Fedora run 48186084137 completed successfully; job logs confirm the three full-note goldens, concurrent explicit-copy and symlink collision tests, and Linux release build.

M6-03 / EXP-07: when copying cached images is explicitly requested and referenced images are unavailable, warn before vault publication and offer cancellation, text-only export, or export with available authorized images (if any). No download or permission expansion. Text-only quick export remains an explicit separate action. Added EN/IT labels and a regression fixture covering distinct missing URLs, complete/empty availability and actual link-only export without attachment directory creation.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points. Acceptance audit is still outstanding. The new missing-image workflow is not whole-task acceptance; no graphical interaction test was run. Local environment has no Dart/Flutter executable; CI must validate analysis, tests and build. Next: verify Fedora CI and continue moved/changed-note history detection under EXP-06.

## Checkpoint: inspect local export history (2026-12-09)

Initial HEAD: 086f9aaf568b4c8de34f19d193055ed9c4d82f4f. Fedora run 48234719575 passed analysis, tests and Linux release build. Its job log confirms all three full-note goldens, concurrent explicit copies and missing-image detection passed.

M6-02 / EXP-06: query the latest item-scoped local export record before quick or configured publication, inspect the recorded vault-relative path and compare bounded SHA-256 content. Warn on edited, missing or unverifiable notes, allow opening only a verified exact match (rechecked before launch), explicit copy, export under current filename with existing collision confirmation, or cancellation. Reject traversal and symlink components in history inspection. No history paths or hashes are synchronized. Added adapter and persistence regression fixtures and EN/IT labels. This intentionally does not scan the vault for relocated notes, enumerate older records, or bind historical records to a destination ID; those remain follow-ups. No graphical interaction test or local Dart/Flutter execution is available.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points. Acceptance audit is still outstanding. Next: verify Fedora CI; add bounded exact-hash moved-note discovery or correct CI failures first.

## Checkpoint: restore export history compilation (2026-12-09)

Initial HEAD: 54c3479e21df43864b054b058670f89ea2246856. Fedora run 48236938538, job 148074244478, failed in Format diagnostics: unterminated string literal at shard_content_export.dart:165:31, exit code 123. Analysis, tests and Linux release build were skipped. The previous green baseline is 086f9aaf568b4c8de34f19d193055ed9c4d82f4f (run 48234719575).

M6-02 / EXP-06: remove the accidental duplicate writer body embedded in the SHA-256 regular expression and restore the complete history inspection method. Require exactly 64 lowercase hex characters; add malformed-hash regression coverage including a trailing newline and verify the original note remains untouched. Existing history fixtures are retained. The corrected writer and helper suffix was compared byte-for-byte against the preceding green commit; it is unchanged. No CI checks disabled. Dart/Flutter checks not executed locally; new CI required.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | N/D (tests skipped) | N/D (pending) |

Golden coverage delta: 0 percentage points; last successful validation 3/3 on the preceding green HEAD, not on the broken HEAD. This corrective increment does not complete another backlog task. Next: verify Fedora CI; if green, resume bounded exact-hash relocation discovery.

## Checkpoint: bounded exact-hash relocation search (2026-12-09)

Initial HEAD: 253851889c7cfc6a048a6a3f0ae77b30fab6b8b8. Fedora run 48253651296, job 148129925694, completed successfully. Job logs confirm all three full-note goldens, history inspection and malformed-hash regression tests passed; the Linux release bundle was built.

M6-02 / EXP-06: add an explicit read-only vault adapter operation to find a uniquely matching relocated Markdown note by recorded SHA-256. Bound traversal to 2,000 entries and candidate reads to 64 MiB total (16 MiB per note); skip hidden entries, symlinks and oversized/empty notes. Refuse ambiguous, incomplete and invalid-hash searches. Preserve existing inspection behavior and do not write files, update history, or automatically scan on export. Three regression fixtures cover nested renaming, ambiguity, entry/byte limits, invalid hashes, and hidden/symlink exclusion. The UI trigger, revalidation before opening, and destination identity remain follow-ups. Like existing history inspection, this is not a filesystem snapshot against concurrent external mutations.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points. The task acceptance audit remains outstanding. Local environment has no Dart/Flutter executable; new tests and build require CI. Next: verify Fedora CI and integrate an explicit relocation action into the history dialog, preserving the existing collision confirmation and exact-match recheck.


## Checkpoint: explicit matching-note discovery in export UI (2026-12-09)

Initial HEAD: 3f06cc2d96c8b71190c07d9aec197784e281c968. Fedora run 48255509831, job 148136113705, completed successfully. Job logs confirm all three full-note goldens, the relocation fixtures, static analysis and the Linux release bundle.

M6-02 / EXP-06: offer an explicit bounded matching-note search when local export history cannot be verified. Show the candidate path and require separate confirmation to open it. Repeat the bounded search before launch and require the identical unique path; ambiguity, edits, renaming or search exhaustion refuse launch. Search and opening do not publish notes, modify history or grant overwrite permission. Added EN/IT labels and a regression fixture covering unchanged, duplicate, renamed and edited candidates. An exact match does not establish that the note was moved rather than copied. Destination identity and older history enumeration remain open.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points. ARB files parsed and exact edit anchors checked during authoring; Dart/Flutter analysis, tests and graphical interaction were not executed locally. New Fedora CI required. Next: verify Fedora CI; continue local destination identity and history acceptance without widening synchronization.

## Checkpoint: recover from unresolved matching-note search (2026-12-09)

Reconciled HEAD: d145f8ab81d8f4ccc88dcae30304b6ae430bcf31. Its Fedora run 48273514687 was in progress at inspection; preceding HEAD 3f06cc2d96c8b71190c07d9aec197784e281c968 passed run 48255509831, including all three goldens and relocation fixtures. The earlier independently prepared commit was not published because the branch advanced concurrently.

M6-02 / EXP-06: retain explicit copy, current-filename export and cancellation after an unresolved bounded search instead of terminating the export. Isolate the history dialog so widget regressions can exercise the existing search and exact-match recheck with a fake adapter; preserve the new adapter recheck and existing collision confirmation. Four widget fixtures cover explicit search and confirmation, rejected changed/ambiguous matches, unresolved copy and cancellation without scanning. No automatic scan, write or history mutation. The same-path check also applies to the original recorded note. Existing EN/IT labels reused. Local Dart/Flutter checks and desktop acceptance not performed; new CI required.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | N/D (running) | N/D (pending) |

Golden coverage delta: 0 percentage points; last confirmed CI validation 3/3 on 3f06cc2d. Whole-task acceptance audit still outstanding. Next: verify Fedora CI; continue local destination identity and older history enumeration.


## Checkpoint: bounded selection of older local exports (2026-12-09)

Initial HEAD: 99987506aef391b7328daf786cf5c6f6c666f13c. Fedora run 48274719370, job 148201376632, completed successfully; actual logs confirm all three full-note goldens and the Linux release bundle. Preserved the user's latest AGENTS.md changes.

M6-02 / EXP-06: enumerate up to twenty item-scoped local export records, newest first with deterministic path tie-breaking. When multiple records exist, require explicit selection of a recorded path before invoking the existing hash inspection, relocation search, and open/copy/current-filename/cancel decisions. Selection itself never scans, writes or opens a note. Retain the single-record flow and separate collision confirmation. Added a database regression for bounded ordering and item isolation, a widget regression for older selection/cancel, and EN/IT labels. Destination identity and access beyond the recent twenty remain open. No schema or wire change; no additional local path metadata is synchronized.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. ARB JSON parsed and edit anchors checked. Local command lookup found no Dart/Flutter executables; the new tests and Linux build require Fedora CI. Next: verify Fedora CI; continue local destination identity and remaining history acceptance.

## Checkpoint: paged local export history (2026-12-09)

Initial HEAD: ec1b5329abf2e0b9ad90a8132eb8fd84a52f1e8d. Fedora run 48279745389, job 148218832493, completed successfully. Logs confirm analysis, the history selection and database fixtures, all three full-note goldens, and Linux release build.

M6-02 / EXP-06: remove the twenty-record history visibility cutoff through explicit older-page navigation. Fetch twenty visible records plus one lookahead row, with a timestamp/path keyset cursor and item isolation. Selection after navigation remains explicit, even on a single-record older page. Paging is read-only and does not alter hash verification, relocation, collision or overwrite decisions. Added regression assertions for same-time records spanning pages, timestamp boundaries, exact page exhaustion, item isolation and the distinct widget navigation/cancel decisions. Updated EN/IT labels and ADR-012. Pages are live, not a cross-query snapshot; cancel and restart to return to newest. Destination identity remains open. ARB JSON parsed and exact edit anchors checked; Dart/Flutter executables unavailable locally, so tests, analysis and build of the new code require CI.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Next: verify Fedora CI; continue local destination identity without widening synchronization.

## Checkpoint: pin the configured export destination (2026-12-09)

Initial HEAD: dc03a5a519e443c4f33c0795b75fc92b8aa74da2. Fedora run 48331982771, job 148402668443, completed successfully; logs confirm analysis, the paged-history database fixtures, all three full-note goldens, and Linux release build.

M6-02 / EXP-06: capture the canonical configured vault path before presenting export choices. History inspection, explicit relocation search and publication reject a retargeted configured alias instead of operating on the newly resolved directory. The collision-open path checks the destination again; optional post-publication opening uses a fresh hash inspection, not the mutable configured alias. Added a filesystem regression with identical note bytes in two different vaults and an alias retarget, exercising refusal of inspection/search/copy/overwrite. This is operation-scoped path pinning, not a persisted destination ID, inode identity, filesystem snapshot or defense against all concurrent filesystem changes. No schema or synchronization change. Exact edit anchors checked; local command lookup found no Dart/Flutter executables, so new tests, analysis and Linux build require Fedora CI.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Next: verify Fedora CI; design persistent local destination IDs with legacy history and backup migration handled conservatively.


## Checkpoint: explicit consent for unbound export history (2026-12-10)

Initial HEAD: ad298702d85389fb929c71df25e9b974b6ff8cd8. Fedora run 48420568286, job 148720380129, completed successfully; logs confirm all three full-note goldens, the pinned-vault retarget regression and the Linux release bundle.

M6-02 / EXP-06: existing local history does not identify the original vault. Before inspecting any recorded note or scanning for a matching hash, show the pinned canonical current vault and relative path and require an explicit inspection choice. Cancellation and explicit copy/current-filename choices do not read history; the normal collision safeguards remain in place. Added two widget regressions for cancel and copy without inspection and strengthened existing fixtures to verify that inspection starts only after consent. Added EN/IT labels and documented the interim safeguard in ADR-012. No permanent binding, destination ID, schema change, backup migration or synchronization change is claimed. All records remain unbound until the destination identity migration is implemented. ARB JSON parsed and exact edit anchors checked; local command lookup found no Dart/Flutter executables. New tests and Linux build require Fedora CI.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Next: verify Fedora CI; introduce persistent destination-scoped history and conservative legacy/backup migration in coherent increments.

## Checkpoint: local export destination registration (2026-12-10)

Initial HEAD: 3f2be042ca93638e5745cc483a54fe62d297dc2e. Fedora run 48477921056, job 148917964894, completed successfully. Actual logs confirm static analysis, all three full-note goldens, unbound-history consent tests and Linux release build.

M6-02 / EXP-06: persist an opaque random destination ID and canonical root atomically with successful export history; reuse on the same root, rotate on root changes or invalid/missing identity. No synchronization of the settings, no vault marker, no migration of history rows. New snapshots omit identity and restore explicitly discards it even if present in a legacy archive. Added persistence/reopen/rotation and restore regression fixtures. History remains unbound; existing consent and collision safeguards are unchanged.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Exact edit anchors checked; Dart/Flutter executables unavailable locally. New tests and Fedora build require CI. Next: verify Fedora CI; introduce destination-scoped history rows with conservative legacy and backup migration.

Post-publication tree inspection detected an unintended loss of the executable bit on scripts/backup.py. Restored its original 100755 mode without changing the script bytes. The earlier workflow was running; the corrected HEAD requires its own CI result.

## Checkpoint: destination-scoped export evidence (2026-12-10)

Initial HEAD: 703431309a153a99fb46d380118cbf1d64274bd7. Fedora run 48484683326, job 148940520625, completed successfully. Logs confirm destination registration/restore regressions, all three full-note goldens, static analysis and Linux release build.

M6-02 / EXP-06: introduce additive schema v5 destination/item/path-keyed local export evidence; write it atomically with the existing history projection and logical success, retain distinct same-path records across vault rotations, and query only the current registered root. Existing v4 rows remain unbound; v3/v4 backup validation and additive restore use installed DDL. Scoped historical rows survive backups but active registration does not. Regression fixtures cover scope isolation, same-path replacement, invalid identity, v4 migration and older backup restore. The legacy projection and consent-based UI are intentionally unchanged; scoped paging/selection and older destination recovery remain open. No remote event change. Exact edit anchors verified; Dart/Flutter and Python suites not executed in this connector-only authoring session. New Fedora CI required.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Next: verify Fedora CI; integrate scoped keyset paging and explicit destination-aware history selection, preserving legacy consent and collision safeguards.

## Checkpoint: destination-scoped history pagination (2026-12-10)

Initial HEAD: 36d775c7f31f41d9da5ca8afdf1d9964453aa828. Fedora run 48492708801, job 148967291847, completed successfully. Actual logs confirm static analysis, all three full-note goldens, scoped export persistence and v4 migration tests, and Linux release build. The synthetic 100k benchmark and license evidence steps also succeeded.

M6-02 / EXP-06: replace the newest-only scoped history query with twenty-row keyset pages and one lookahead. Validate cursor item and destination ID inside the same transaction as the active registration lookup; reject stale cursors after rotation even back to the same root. Added a deterministic regression for timestamp ties, older dates, exhaustion, item/root isolation and rotation. Existing scoped persistence tests updated for the page result. Legacy UI and explicit consent remain unchanged; no schema, backup or remote event change. No local Dart/Flutter test execution in this connector-only session; exact edit anchors checked, Fedora CI required.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; whole-task acceptance audit remains outstanding. Next: verify Fedora CI; integrate scoped page selection into the export workflow while preserving unbound consent and separate collision confirmation.


## Checkpoint: prebuilt Fedora development container (2026-12-10)

Initial HEAD: a844229188b0e3a02185722ef3e453f284810d99. Fedora run 48495021147, job 148975054783, reported all steps successful. Added a Fedora 44 amd64 image with the pinned Flutter commit, Linux engine and warm Pub cache, native development/media tools, non-root developer, and JDK. GHCR workflow builds and validates the exact image before publishing main tags; existing Fedora CI remains independent. Added Dev Containers configuration, optional interactive checksum-verified local Android SDK bootstrap and argument/consent regression checks, and README-linked operating guide. SYS-02 remains binding: no Android/iOS builds or tests. No SDK licenses, credentials or application source distributed in image. Docker build, runtime tests, GHCR publication and real host GUI behavior are not verified at authoring; the new workflow must provide evidence. Fedora package and Pub resolution are not fully locked. Next: inspect the Dev Container workflow, verify package visibility/pull and host integration.

Dev Container run 48510913107, job 149028640415, failed during DNF resolution because java-21-openjdk-devel is unavailable in Fedora 44. Replaced with the Fedora 44 OpenJDK 25 development package and added Java executable checks. Android SDK/Gradle compatibility remains unvalidated. Tightened manifest-only build context and explicit manifest copying. Publication was skipped on the failed run; the corrected run must pass before GHCR is available.


## Checkpoint: required developer CLI tools (2026-12-10)

Initial HEAD: 2e9939083f3f49f426529ad190c726ee1f7fd769. Fedora run 48511112684 succeeded. Dev Container run 48511112666, job 149029315957, built the image, passed the full container validation including Linux release build and authenticated to GHCR, but registry push failed with `error from registry: denied` before confirming either tag. Exact registry denial cause is unverified; package/repository write access requires inspection if repeated. Added Fedora vim-enhanced and git-filter-repo to the image and native setup; retained git, gh and ripgrep. The container publication gate now executes version commands for all five tools as the non-root user. Updated the manual. New image validation and GHCR push remain pending; no mobile validation or repository visibility change.

## Checkpoint: plain development container (2026-12-10)

Initial HEAD: 05b88324a66c971355cf699e8490ea6d8ccd8b13. Replaced the VS Code dev container with a plain image, `ghcr.io/paolo-santucci/shard`, built from `container/Containerfile` and usable with rootless Podman (keep-id, `:Z`, SELinux on), airtight-box or Docker. Fedora 44 amd64, Flutter `.flutter-version` tag verified against the CI commit in `/opt/flutter`, Linux engine precached, the same native/media package set as before, pub cache seed from manifests only, user `dev` (uid 1000) without sudo. `shard-bootstrap` (git identity, gh, checkout discovery or clone, safe.directory, Flutter settings, seed copy, `scripts/bootstrap.sh`, host report, smoke test) and `shard-smoke-test` (image, `--project` with core tests and a debug Linux build, `--full` with `scripts/check.sh`) are installed in the image. `.github/workflows/container.yml` replaces `dev-container.yml`: shellcheck, image smoke test, bootstrap plus project smoke test, optional full check, publication from main only; pull requests now build and test without publishing. `CONTAINER.md` replaces `docs/DEV_CONTAINER.md`. Removed the optional Android SDK preparation (`scripts/bootstrap-dev-container.sh` and its test) and OpenJDK 25: SYS-02 keeps mobile out of scope. Commands run at authoring: `bash -n` on the three scripts and an execution of both scripts outside the image (flow and option handling only; most checks fail there by design). Not run at authoring: shellcheck, image build, the smoke tests in the image, `scripts/check.sh`; the new workflow on the pull request must provide that evidence. `linux.yml` unchanged. No GHCR visibility change; the package stays private.

## Checkpoint: destination-aware history selection (2026-12-11)

Initial HEAD: 05b88324a66c971355cf699e8490ea6d8ccd8b13. Fedora run 48523263564 (job 149071247546) and Dev Container run 48523263470 (job 149071247404) completed successfully. Fedora logs confirm all three complete-note goldens. Container logs confirm both GHCR tags published with digest sha256:b58daee554f555d8ec7167f3b966a7c0c383b965ed234414df6850f60342cf64. Host GUI and mobile validation were not performed.

M6-02 / EXP-06: integrate current-destination keyset pages and explicit scope choice, retaining the unbound compatibility projection, consent before all history inspection, bounded relocation and separate collision confirmation. Add EN/IT labels and widget regressions. A stale/empty next scoped page stops rather than falling back to legacy history. Older destination registrations and recovery after restore remain follow-ups. No database or synchronization change. Both ARB files parsed and edit anchors checked; no local Dart/Flutter execution. New Fedora CI required. docs/IMPLEMENTATION.md is absent (404); used docs/BACKLOG.md and docs/IMPLEMENTATION_STATUS.md instead.

| Scope | Initial implementation | New implementation | Initial CI validation | New CI validation at authoring |
|---|---:|---:|---:|---:|
| Overall / M0–M8 task acceptance | N/D | N/D | N/D | N/D (audit outstanding) |
| M6-01 full-note golden coverage | 3/3 (100%) | 3/3 (100%) | 3/3 (100%) | N/D (pending) |

Golden coverage delta: 0 percentage points; no new whole-task acceptance claimed. Next: verify Fedora CI; continue recovery for older destination registrations and audit backlog acceptance.

## Checkpoint: container on common-container (2026-12-11)

Initial HEAD: c0bd784. The container is rebuilt on `paolo-santucci/common-container`, included as the `container/common` submodule (common-container `main`, 0d76d46) and kept current by Dependabot (`gitsubmodule`). From the common parts: base packages (`install/base-fedora.sh`, which adds `just`), user `dev` without sudo (`install/user.sh`), profile installation, the bootstrap and smoke-test frameworks and the Flutter stack (`stacks/flutter/install.sh --git TAG COMMIT`). `container/bootstrap.sh` and `container/smoke-test.sh` keep only Shard's steps and checks (Flutter settings, pub seed, `scripts/bootstrap.sh`; Flutter commit, Linux toolchain and libraries, FTS5, Xvfb, D-Bus, media, the build and `scripts/check.sh`). `--skip-project-setup` now skips all of Shard's steps; the bootstrap's host report moved to the smoke test's warnings; the `USERNAME`/`USER_UID`/`USER_GID` build arguments are gone. The package set, the Flutter pin and the image name are unchanged; nothing mobile is added. Commands run at authoring: `bash -n` on the three container scripts and `shard-bootstrap --help` plus the image smoke test executed outside the image against the submodule (flow only; most checks fail there by design). Not run at authoring: shellcheck, the image build, the smoke tests in the image, `scripts/check.sh`; the Container image workflow on the pull request must provide that evidence.

## Checkpoint: YouTube review and official Instagram access (2026-12-26)

Initial HEAD: 2b033ae4394a26a88c1c3a3e12abb6bf06b05cdc. New package `packages/source_instagram` (API client, `social_content.dart` markup codec); reader files `player_pages.dart` (pages and message parser for both players), `instagram_controller.dart`, `instagram_settings.dart`, `social_media_view.dart`. Schema unchanged. Decisions in ADR-028, defects fixed in `docs/IMPLEMENTATION_STATUS.md`, manual steps in `docs/PROVIDER_TESTING.md`.

Run in the development container on Fedora 44: analysis and tests of every package and of the reader, `scripts/test_backup.py`, debug and release builds. The debug application was also driven under Xvfb against a local HTTPS server imitating YouTube and Instagram: adding sources, player identity (`Referer: https://org.shard.reader/`), saved position, embedding refusal, external links, connection with the token only in the keyring, carousel, VP9 video, stories, Reel filter, export and restart. Not run: any live provider request, H.264 playback (no decoder in the image), a real desktop session.

Known and unchanged: saving the playback position every five seconds re-runs the feed queries that watch `local_settings`. Keep `dart format` to the files being changed: the repository is not formatted as a whole.
