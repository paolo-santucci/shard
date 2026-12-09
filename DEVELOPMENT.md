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
