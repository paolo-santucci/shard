# Shard

Local-first, read-only multimedia feed reader. Fedora Linux exploratory prototype; EN/IT interface. Android and iOS are deferred until the Linux prototype is validated.

## Prebuilt development container

Use the [Dev Container guide](docs/DEV_CONTAINER.md) for the prebuilt Fedora/Flutter image on GHCR, VS Code or CLI setup, and optional local Android SDK preparation.

## Native Fedora bootstrap

```bash
bash scripts/setup-fedora-dev.sh --flutter-version "$(cat .flutter-version)"
# Open a new shell or source the environment printed by setup.
bash scripts/bootstrap.sh
bash scripts/check.sh
cd apps/reader
flutter run -d linux
```

The current build is an integrated Linux prototype in development, not a fully validated release. It supports public RSS/Atom and YouTube channel-ID feeds, local search and organization, Obsidian export with templates and authorized attachments, configurable foreground refresh and retention, offline backup/restore and an opt-in experimental public RSS WebDAV workspace. Instagram profile bookmarks open manually in the browser; automated Instagram acquisition and YouTube transcript retrieval remain unavailable. See [implementation status](docs/IMPLEMENTATION_STATUS.md), [recovery instructions](docs/BACKUP.md) and [provider gate report](docs/PROVIDER_GATES.md) for precise limitations. No backend, background service or telemetry.

## Documentation

- [Specification](docs/SPECIFICATION.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Sync protocol](docs/SYNC_PROTOCOL.md)
- [Database](docs/DATABASE.md)
- [Spike plan](docs/SPIKES.md)
- [Backlog](docs/BACKLOG.md)
- [Decision log](docs/adr/README.md)
- [Open issues](docs/OPEN_ISSUES.md)
- [Agent instructions](AGENTS.md)
- [References](docs/REFERENCES.md)

User-approved requirements are normative. Experimental integration is gated by authorization and evidence. Performance numbers are targets until measured.

License: GNU Affero General Public License v3.0 only. Copyright (c) 2026 Shard contributors.
