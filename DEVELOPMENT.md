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
