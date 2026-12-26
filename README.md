# Shard

Local-first, read-only multimedia feed reader. Fedora Linux exploratory prototype; EN/IT interface. Android and iOS are deferred until the Linux prototype is validated.

## Development container

A private Fedora 44 image, `ghcr.io/paolo-santucci/shard`, has the whole Linux toolchain: Flutter at the commit CI verifies, the GTK/WebKitGTK/SQLite/media libraries, Xvfb, `git`, `gh`, `git-filter-repo`, `vim`, `ripgrep` and `just`; its common parts come from the `container/common` submodule ([common-container](https://github.com/paolo-santucci/common-container)). It runs with rootless Podman (SELinux on), [airtight-box](https://github.com/paolo-santucci/airtight-box) or Docker, without an IDE:

```bash
podman run -it --rm --userns=keep-id:uid=1000,gid=1000 \
    -v "$PWD":/workspace:Z -v shard-home:/home/dev \
    ghcr.io/paolo-santucci/shard:latest
shard-bootstrap
```

`shard-bootstrap` sets up git, GitHub CLI, caches and the checkout; `shard-smoke-test` checks the environment. Registry login, Podman and airtight-box options, the smoke-test levels, desktop UI and secure storage: **[CONTAINER.md](CONTAINER.md)**.

## Native Fedora bootstrap

```bash
bash scripts/setup-fedora-dev.sh --flutter-version "$(cat .flutter-version)"
# Open a new shell or source the environment printed by setup.
bash scripts/bootstrap.sh
bash scripts/check.sh
cd apps/reader
flutter run -d linux
```

The current build is an integrated Linux prototype in development, not a fully validated release. It supports public RSS/Atom and YouTube channel-ID feeds, local search and organization, Obsidian export with templates and authorized attachments, configurable foreground refresh and retention, offline backup/restore and an opt-in experimental public RSS WebDAV workspace. Instagram is experimental and opt-in: with your own Meta token it reads your posts and stories, or public professional profiles; otherwise profiles are bookmarks. Neither provider has been tested live yet: see the [test guide](docs/PROVIDER_TESTING.md). YouTube transcripts remain unavailable. See [implementation status](docs/IMPLEMENTATION_STATUS.md), [recovery instructions](docs/BACKUP.md) and [provider gate report](docs/PROVIDER_GATES.md) for precise limitations. No backend, background service or telemetry.

## Documentation

- [Specification](docs/SPECIFICATION.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Sync protocol](docs/SYNC_PROTOCOL.md)
- [Database](docs/DATABASE.md)
- [Spike plan](docs/SPIKES.md)
- [Backlog](docs/BACKLOG.md)
- [Decision log](docs/adr/README.md)
- [Open issues](docs/OPEN_ISSUES.md)
- [Testing YouTube and Instagram](docs/PROVIDER_TESTING.md)
- [Agent instructions](AGENTS.md)
- [References](docs/REFERENCES.md)

User-approved requirements are normative. Experimental integration is gated by authorization and evidence. Performance numbers are targets until measured.

License: GNU Affero General Public License v3.0 only. Copyright (c) 2026 Shard contributors.
