# Shard

Version 1.0.0 · 2026-12-03 · Project name TBD

This is the approved requirements baseline for an exploratory Fedora Linux prototype of a local-first, read-only multimedia feed reader. It is not an implemented application or a claim that Instagram access or YouTube transcripts are available. English is the language of code and technical documentation; the UI is localized in English and Italian.

## Start here

- [Specification](docs/SPECIFICATION.md): normative scope, requirements, exclusions and acceptance.
- [Architecture](docs/ARCHITECTURE.md): shared Dart core, adapters and dependency boundaries.
- [Sync protocol](docs/SYNC_PROTOCOL.md): proposed version 1 wire protocol, invariants and test cases.
- [Database](docs/DATABASE.md): logical schema and retention.
- [Spike plan](docs/SPIKES.md): experimental gates and evidence to collect.
- [Backlog](docs/BACKLOG.md): ordered implementation tasks, acceptance and dependencies.
- [Decision log](docs/adr/README.md): 19 ADRs, including status and consequences.
- [Open issues](docs/OPEN_ISSUES.md): design defaults, unresolved risks and future work.
- [Agent instructions](AGENTS.md): implementation guardrails.
- [References](docs/REFERENCES.md): documentation entry points for verification.

## Status and precedence

User-approved requirements are normative. Technical details not explicitly approved are proposed implementation defaults, to be validated through ADRs/spikes. SPECIFICATION governs product behavior; SYNC_PROTOCOL and DATABASE refine it. Where a conflict is detected, stop and record it rather than silently changing a requirement. All performance numbers are targets, not measurements. No runtime code, actual repository or CI workflow has been created by this documentation delivery.

Project license selection: GNU Affero General Public License v3.0 (AGPL-3.0). Before the first code commit, add the official license text, copyright notice, and dependency license inventory. Whether to use `AGPL-3.0-only` or `AGPL-3.0-or-later` is not explicitly decided; the proposed conservative default is `AGPL-3.0-only`. Keep the initial repository private.