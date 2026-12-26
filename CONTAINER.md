# Development container

One image has the whole toolchain of the Fedora Linux prototype: Flutter at
the commit Fedora CI verifies, the native libraries of the Linux desktop
build, the media spike libraries, Xvfb and D-Bus for headless tests, and the
command-line tools. It is a development toolchain, not a Shard application
distribution. Your personal state (git identity, GitHub login, caches) lives
in your home directory, not in the image, and a bootstrap script sets it up.

The image is published as **`ghcr.io/paolo-santucci/shard`** (private, like
the repository), built from
[`container/Containerfile`](container/Containerfile) following the
[common container rules](container/common/RULES.md). Nothing mobile is in it:
no Android or iOS work until the Linux prototype is complete (`AGENTS.md`).

- [What is in the image](#what-is-in-the-image)
- [Get the image](#get-the-image)
- [Use it with airtight-box](#use-it-with-airtight-box) (recommended for agents)
- [Use it with Podman](#use-it-with-podman)
- [Use it with Docker](#use-it-with-docker)
- [Cloud](#cloud) (Claude Code cloud sessions)
- [Bootstrap](#bootstrap)
- [Smoke tests](#smoke-tests)
- [Desktop UI, media and secure storage](#desktop-ui-media-and-secure-storage)
- [Build the image locally](#build-the-image-locally)
- [How CI builds and publishes the image](#how-ci-builds-and-publishes-the-image)
- [What the image does not contain](#what-the-image-does-not-contain)
- [Troubleshooting](#troubleshooting)
- [Changes: common container parts](#changes-common-container-parts)
- [Changes from the old dev container](#changes-from-the-old-dev-container)

## What is in the image

| Component | Details |
| --- | --- |
| Base | Fedora 44, `linux/amd64` (the agreed x86-64 prototype target) |
| Flutter | The tag in `.flutter-version`, refused at build time unless it is the commit Fedora CI verifies (`linux.yml`), in `/opt/flutter`, with its Dart and the Linux engine precached. Analytics off, Linux desktop on |
| Desktop build | `clang`, `cmake`, `ninja-build`, `gcc-c++`, `pkgconf`, GTK 3, WebKitGTK 4.1, `libsecret` + `gnome-keyring`, SQLite with FTS5, libcurl, OpenSSL, jsoncpp, Mesa (EGL/GL) |
| Media spikes | `mpv` (+ `mpv-devel`), GStreamer with the base, good, bad-free and libav plugins |
| Headless | Xvfb (`xvfb-run`), D-Bus (`dbus-run-session`), `wayland-info`, DejaVu fonts |
| Tools | `git`, `git-filter-repo`, `gh`, `vim`, `ripgrep` (`rg`), `just`, `shellcheck`, `jq`, `python3` (+ pip), `curl`, `zip`/`unzip`, `openssh-clients`, `bash-completion` |
| Seed | A pub cache for the workspace manifests (`/opt/pub-cache-seed`); the bootstrap copies it into `~/.pub-cache` |
| User | `dev`, uid/gid 1000, **no sudo** |
| Helpers | `shard-bootstrap`, `shard-smoke-test` |

Environment: `FLUTTER_ROOT`, `SHARD_FLUTTER_COMMIT`,
`FLUTTER_SUPPRESS_ANALYTICS` and `DART_SUPPRESS_ANALYTICS` are set, and `PATH`
has Flutter and Dart. Shells that do not inherit the image environment (`su
-`, SSH, some terminal integrations) get the same values from
`/etc/profile.d/10-shard.sh`.

## Get the image

The package is private. Create a GitHub personal access token (classic) with
`read:packages` and log in on the host, never in the image or in a committed
file:

```bash
read -rsp 'GHCR read token: ' GHCR_TOKEN; echo
printf '%s' "$GHCR_TOKEN" | podman login ghcr.io -u YOUR_GITHUB_LOGIN --password-stdin
unset GHCR_TOKEN
podman pull ghcr.io/paolo-santucci/shard:latest
```

Tags: `latest` (default branch), `sha-<commit>` (every published build) and
`YYYYMMDD` (weekly rebuild). Fedora packages and pub dependencies are not
digest- or lock-pinned, so a rebuild is not byte-identical: for an exact
image use the digest. To build the image yourself, see
[Build the image locally](#build-the-image-locally).

## Use it with airtight-box

[airtight-box](https://github.com/paolo-santucci/airtight-box) runs the image
as a persistent rootless Podman container with its own home, no access to
your real home, and SELinux enforcing. It is the recommended way to let coding
agents work on Shard.

```bash
airtight-box shard --image ghcr.io/paolo-santucci/shard:latest \
    --home-mode shared --gpu auto --gui wayland \
    --pids 4096 --memory 8g

airtight-box --enter shard
gh auth login && gh auth setup-git   # the repository is private
shard-bootstrap --clone              # clones into ~/shard, then sets everything up
cd ~/shard
bash scripts/check.sh
```

- **Home:** `/home/shard` inside the container, `~/airtight-home/shard` on the
  host. With `--home-mode shared` you can open the checkout from the host as
  your own files. The image's `dev` account is renamed after the box
  (`shard`), like its home.
- **GUI:** `--gui wayland` lets `flutter run -d linux` open the reader on your
  desktop. It needs the airtight-box SELinux domain, installed once (see the
  airtight-box README). Without it, use `--gui none`: builds and tests run
  headless.
- **Root:** there is no sudo. Run administrative commands from the host with
  `airtight-box --root-run shard COMMAND` (create the box with `--packages`
  if you need `dnf`).
- **Updating the image:** pull the new image, remove the container and create
  it again with the same command. The home is kept; run `shard-bootstrap`
  again, it only changes what is missing.

## Use it with Podman

Rootless Podman, with your checkout on the host mounted into the container:

```bash
cd ~/src/shard                           # your checkout on the host
podman run -d --name shard \
    --userns=keep-id:uid=1000,gid=1000 \
    -v "$PWD":/workspace:Z \
    -v shard-home:/home/dev \
    --memory 8g --pids-limit 4096 \
    ghcr.io/paolo-santucci/shard:latest sleep infinity

podman exec -it shard bash -l
shard-bootstrap
```

What each option does:

| Option | Why |
| --- | --- |
| `--userns=keep-id:uid=1000,gid=1000` | Maps your host user onto `dev`, whatever your host uid, so the checkout is writable and new files belong to you |
| `-v "$PWD":/workspace:Z` | The checkout. `:Z` gives it a private SELinux label for this container, so SELinux stays on (do not use `--security-opt label=disable`). Use `:Z` only on your own project directories, never on your home |
| `-v shard-home:/home/dev` | A named volume for the home: pub cache, git configuration, GitHub login and Flutter settings survive a new container |
| `--memory`, `--pids-limit` | Flutter builds and the analyzer need room; the pids limit counts threads |

For GPU rendering add `--device /dev/dri`. For a one-off shell instead of a
long-running container:

```bash
podman run -it --rm --userns=keep-id:uid=1000,gid=1000 \
    -v "$PWD":/workspace:Z -v shard-home:/home/dev \
    ghcr.io/paolo-santucci/shard:latest
```

Root commands: `podman exec --user root shard dnf -y install PACKAGE`.
Changes made this way stay in that container only; add lasting packages to
the Containerfile (and to `linux.yml` and `scripts/setup-fedora-dev.sh`).

## Use it with Docker

The image works with Docker as well, on Linux:

```bash
docker run -it --rm -v "$PWD":/workspace -v shard-home:/home/dev \
    ghcr.io/paolo-santucci/shard:latest
```

The development user is uid 1000: the checkout must be writable by uid 1000
(or pass `--user "$(id -u):$(id -g)"`; Flutter itself stays usable because
`/etc/gitconfig` marks `/opt/flutter` safe). Building the image needs BuildKit
(`docker buildx`).

## Cloud

How to run the image in a Claude Code cloud session: an ephemeral Ubuntu
machine where the agent is root, Docker is the engine and HTTPS leaves through
a proxy that allows only listed hosts. The [Docker](#use-it-with-docker)
command alone is not enough there.

**Once per cloud environment:** allow `pkg-containers.githubusercontent.com`
in its network settings. `ghcr.io` serves the manifest, but the layers come
from that host.

**Once per session**, from the checkout, as root:

```bash
image=ghcr.io/paolo-santucci/shard:latest

docker info >/dev/null 2>&1 || { (dockerd >/tmp/dockerd.log 2>&1 &); sleep 5; }

# The Docker daemon does not use the session proxy, so `docker pull` cannot
# reach the layers. skopeo does use it.
if ! docker image inspect "$image" >/dev/null 2>&1; then
    command -v skopeo >/dev/null || { apt-get update && apt-get install -y skopeo; }
    archive=$(mktemp -d)/shard.tar
    skopeo copy "docker://$image" "docker-archive:$archive:$image"
    docker load -i "$archive"
    rm "$archive"
fi

git config --global --add safe.directory "$PWD"   # root still uses git here
chown -R 1000:1000 "$PWD"                         # dev must be able to write

docker run -d --init --name shard --network host \
    --memory 12g --pids-limit 4096 \
    -v "$PWD":/workspace -v shard-home:/home/dev \
    -v /root/.ccr/agent-proxy-ca.crt:/etc/pki/ca-trust/source/anchors/cloud-proxy-ca.crt:ro \
    -e HTTPS_PROXY -e https_proxy -e NO_PROXY -e no_proxy \
    "$image" sleep infinity
docker exec --user root shard update-ca-trust

docker exec -w /workspace shard bash -lc 'shard-bootstrap --non-interactive --skip-smoke-test'
docker exec -w /workspace shard bash -lc 'shard-smoke-test --full'
```

| Option | Why |
| --- | --- |
| `--init` | Reaps the processes that builds and tests leave behind; `sleep` does not |
| `--network host` | The proxy listens on the session's `127.0.0.1` |
| `-e HTTPS_PROXY ...` | Passes the session's values by name, so no address is written down |
| `agent-proxy-ca.crt` + `update-ca-trust` | The proxy re-signs TLS: Fedora's trust store must know its certificate. Never disable TLS verification instead |

- Run Flutter, Dart and the project scripts through
  `docker exec -w /workspace shard bash -lc '...'`. Files that root creates or
  edits in the checkout from outside may belong to root: repeat the `chown`
  if `dev` gets `Permission denied`.
- The bootstrap leaves the git identity and the GitHub login as `TODO`, and
  the smoke test warns about `gh`, the display, the GPU and the session bus.
  This is expected: commit and push from the session, outside the container.
- The container, its home volume and the image are lost with the session.
- Reference run (4 CPUs, 15 GB of RAM): image download and load 45 s,
  bootstrap 30 s, full smoke test 1 min 54 s, 0 failures.

## Bootstrap

`shard-bootstrap` sets up what an image cannot carry, because it is personal
or belongs to one checkout. It never needs root and every step checks before
it changes anything, so you can run it again at any time.

| Step | What it does |
| --- | --- |
| git identity | Asks for `user.name` and `user.email` if they are missing; sets `init.defaultBranch=main` and `core.editor=vim` only when unset |
| GitHub CLI | Uses `GH_TOKEN`/`GITHUB_TOKEN` if set, otherwise runs `gh auth login` and `gh auth setup-git` (needed to clone the private repository) |
| Checkout | Finds the checkout (current directory, `/workspace`, `~/shard`) or clones it with `--clone[=DIR]` |
| safe.directory | Marks the checkout safe only if git refuses it (owned by another uid) |
| Flutter settings | Analytics off, Linux desktop on: Flutter keeps these in your home, so they are set per user |
| Pub cache | Copies the image's seed into `~/.pub-cache` |
| Project | Runs `scripts/bootstrap.sh`: checks the Flutter pin, generates `apps/reader/linux` if missing, `flutter pub get`, `build_runner`, `flutter gen-l10n` |
| Smoke test | Runs `shard-smoke-test` at the level you choose |

```text
shard-bootstrap [options]
  --non-interactive    never prompt; steps that need input are reported instead
  --interactive        prompt even when stdin does not look like a terminal
  --repo DIR           the checkout
  --clone[=DIR]        clone the repository into DIR (default ~/shard)
  --skip-project-setup skip Shard's steps (Flutter settings, pub cache,
                       scripts/bootstrap.sh)
  --skip-smoke-test    do not run the smoke test at the end
  --smoke-level LEVEL  image | project | full  (default: image)
```

It ends with a summary of what is still to do by hand and exits with status 1
if anything failed.

## Smoke tests

`shard-smoke-test` checks that the environment is healthy. It runs every
check and reports all problems at once; warnings do not fail the run.

| Level | Checks |
| --- | --- |
| *(default)* image | Non-root user, writable home, image environment, UTF-8 locale. `git`, `gh`, `git-filter-repo`, `vim`, `rg`, `just`, `curl`, `zip`/`unzip`, `jq`, `shellcheck`, `python3`, `sqlite3`, `clang`, `cmake`, `ninja`, `pkg-config`, `xvfb-run`, `dbus-run-session`, `mpv`, `flutter`, `dart`, each one found and the main ones exercised (commit, history rewrite, search, headless edit, a recipe, lint). Flutter at the verified commit, Dart runs a program, the Linux engine is precached, analytics are suppressed. `pkg-config` finds GTK 3, GLib, libsecret, SQLite, WebKitGTK 4.1, mpv, libcurl, OpenSSL, jsoncpp, EGL and GL; `clang++` compiles and links a GTK 3 program; SQLite has FTS5; Xvfb and a private D-Bus start; gnome-keyring, GStreamer `playbin` and mpv are present. Host: display, GPU render node, session bus (warnings when missing). The pub seed and its copy in your home |
| `--project` | Also: the checkout is readable by git and writable; `.flutter-version` matches the image; `apps/reader/linux` exists; the workspace resolves; `packages/core` passes `dart analyze` and `dart test`; `flutter build linux --debug` produces the bundle |
| `--full` | Also `scripts/check.sh`, what Fedora CI runs: the backup script tests, analysis and tests of every package, the reader's widget tests under Xvfb and the release build |

```bash
shard-smoke-test              # the image, in seconds, offline
shard-smoke-test --project    # plus core tests and a debug build
shard-smoke-test --full       # plus scripts/check.sh
```

## Desktop UI, media and secure storage

Headless widget tests use Xvfb through `scripts/check.sh`. To start the reader
without a window:

```bash
cd apps/reader
xvfb-run -a flutter run -d linux
```

To see it on your desktop, give the container access to your Wayland session:
airtight-box `--gui wayland` does it with a dedicated SELinux label for the
socket, so SELinux stays enforcing. Plain Podman cannot connect to the session
socket while SELinux is on; do not use `xhost +`, `--privileged`, disabled
WebKit sandboxing or `label=disable` to work around it.

Secure storage (libsecret) needs a session D-Bus with an unlocked Secret
Service. The container does not reach your host keyring. For tests, start a
private bus and keyring:

```bash
dbus-run-session -- bash -c '
  printf "test" | gnome-keyring-daemon --unlock --components=secrets >/dev/null
  cd apps/reader && xvfb-run -a flutter test'
```

GPU render nodes (`--device /dev/dri`, airtight-box `--gpu`) and audio are
optional. Actual display, audio, video, WebKit and keyring behaviour remain
runtime acceptance tests on a Fedora desktop.

## Build the image locally

The build context is the repository root, and the common parts come from the
`container/common` submodule; the recipe uses a `RUN` bind mount, so it
needs BuildKit (`docker buildx`) or Buildah/Podman:

```bash
git submodule update --init
podman build -f container/Containerfile -t shard .
```

Then use `localhost/shard` instead of `ghcr.io/paolo-santucci/shard:latest` in
the commands above. Build arguments:

| Argument | Default |
| --- | --- |
| `FLUTTER_COMMIT` | `f6ff1529fd6d8af5f706051d9251ac9231c83407`, the commit of the `.flutter-version` tag (keep in step with `linux.yml`) |

Only `.flutter-version`, the workspace `pubspec` manifests, the files in
`container/` and the common parts are sent to the build (`.dockerignore`,
which Podman reads too).

When the Flutter version changes, update `.flutter-version`, the verified
commit in the Containerfile and in `linux.yml` together. When a native
dependency changes, update the Containerfile, `linux.yml` and
`scripts/setup-fedora-dev.sh` together.

## How CI builds and publishes the image

`.github/workflows/container.yml`:

| Trigger | Builds and tests | Publishes |
| --- | --- | --- |
| Push to `main` touching `container/**`, `.dockerignore`, `.gitmodules`, `.flutter-version` or the workflow | yes | `latest`, `sha-<commit>` |
| Pull request to `main` touching the same paths | yes | no |
| Weekly schedule (Monday 05:17 UTC): Fedora updates | yes | `latest`, `sha-<commit>`, `YYYYMMDD` |
| Manual run (**Actions → Container image → Run workflow**) | yes | when run on `main` |

The image is the environment, not the application: a change to the sources,
to a `pubspec.yaml`, `pubspec.lock` or the scripts in `scripts/`, or to any other file outside the paths above does not
rebuild it. The seeds catch up at the weekly rebuild; until then the
bootstrap and the package manager fetch what is missing.

Every run lints the scripts in `container/` with shellcheck (following the
common frameworks), executes the
image smoke test, then the bootstrap and the `--project` smoke test against the
checkout. A manual run can also tick *full_check* (`scripts/check.sh` inside
the image). Nothing is published unless every step passes. GitHub Actions
publishes with its scoped `GITHUB_TOKEN`; keep the package private and give
the repository Actions access in the package settings. Dependabot
(`.github/dependabot.yml`) opens a pull request when `container/common`
changes; the same workflow tests it.

## What the image does not contain

- **Mobile toolchains:** no Android SDK, JDK or iOS tools until the Linux
  prototype is complete.
- **Application sources and data:** only dependency manifests enter the
  build; no checkout, database, backup or vault file.
- **Anything personal:** git identity, GitHub login, tokens and caches are
  created in your home by the bootstrap.
- **sudo:** the development user cannot become root. Root work goes through
  the host (`podman exec --user root`, `airtight-box --root-run`), so an agent
  working as the development user cannot either.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `denied` / `unauthorized` pulling the image | Log in to `ghcr.io` with a `read:packages` token (see [Get the image](#get-the-image)) |
| `Permission denied` on `/workspace` | Rootless Podman: use `--userns=keep-id:uid=1000,gid=1000` and mount with `:Z` |
| `git` refuses the checkout (`dubious ownership`) | Run `shard-bootstrap` (marks it safe) |
| `could not clone` | The repository is private: `gh auth login && gh auth setup-git`, then `shard-bootstrap --clone` |
| `the checkout pins Flutter X but the image has Y` | Pull a newer image (or build one from the checkout) and recreate the container |
| `apps/reader/linux is missing` | Run `shard-bootstrap` (runs `scripts/bootstrap.sh`) |
| Secure-storage tests fail with D-Bus or Secret Service errors | Run them under `dbus-run-session` with an unlocked keyring (see [Desktop UI, media and secure storage](#desktop-ui-media-and-secure-storage)) |
| `Wayland display reachable` fails | airtight-box: `airtight-box --gui-status shard`; after a new login, `airtight-box --restart shard` |
| `podman build` fails on `container/common/...` | The submodule is not checked out: `git submodule update --init` |
| `this shell lacked FLUTTER_ROOT ...` | You entered without the image environment; open a login shell (`bash -l`) |

## Changes: common container parts

The scripts are now built on
[common-container](https://github.com/paolo-santucci/common-container),
included as the `container/common` submodule: the common packages (now with
`just`), the user, the profile installation, the bootstrap and smoke-test
frameworks and the Flutter stack are shared by every project.

- `--skip-project-setup` now skips all of Shard's steps, the Flutter settings
  and the pub cache included (it used to skip only `scripts/bootstrap.sh`).
- The bootstrap no longer reports the display, the GPU and the session bus:
  the smoke test does, as warnings.
- The `USERNAME`, `USER_UID` and `USER_GID` build arguments are gone: the
  user is always `dev`, uid/gid 1000.

## Changes from the old dev container

The VS Code dev container configuration (`.devcontainer/`,
`docs/DEV_CONTAINER.md`, `.github/workflows/dev-container.yml`,
`scripts/bootstrap-dev-container.sh` and its test) was replaced by this setup:

- The image is now `ghcr.io/paolo-santucci/shard`; `shard-dev` is no longer
  updated.
- The user is `dev` instead of `developer`, without sudo, and the checkout is
  mounted at `/workspace` instead of `/workspaces`. Flutter lives in
  `/opt/flutter` instead of `~/flutter`, so it survives a home volume.
- `shard-bootstrap` and `shard-smoke-test` are installed in the image; the
  bootstrap still runs `scripts/bootstrap.sh` for the checkout.
- The optional Android SDK preparation and OpenJDK 25 were removed: mobile
  builds and tests are out of scope until the Linux prototype is complete.
- Pull requests now build and test the image too (without publishing), and a
  weekly rebuild picks up Fedora updates.
- The Podman instructions keep SELinux on (`:Z`) instead of disabling labels.
