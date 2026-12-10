# Prebuilt development container

The reference image is `ghcr.io/paolo-santucci/shard-dev:latest` (Fedora 44,
Linux x86-64). It is a development toolchain, not a Shard application
distribution. It runs as `developer` (UID/GID 1000), with Flutter 3.38.5 and
its bundled Dart, the exact Flutter commit used by Fedora CI, the Linux engine
cache, native compiler/build tools, GTK/WebKitGTK, SQLite/FTS5, Secret Service,
media spike libraries, Xvfb, Vim, Git, GitHub CLI (gh), git-filter-repo,
ripgrep (rg), Python, ShellCheck and OpenJDK 25.
Pub dependencies are pre-fetched from workspace manifests. No application
source, account credentials, Android SDK, proprietary IDE or iOS SDK is baked
into the image.

## Publication and access

The [Dev Container workflow](../.github/workflows/dev-container.yml) builds on
changes to the image, SDK version, dependency manifests or bootstrap/check
scripts on main; it can also be started manually in the Actions tab on main.
The existing Fedora Linux workflow is independent. The container workflow
checks Vim, gh, Git, git-filter-repo and ripgrep by executing their version
commands as the developer account. It also checks native modules, FTS5,
non-root execution, the pinned SDK, argument
and consent gates, offline Pub resolution, repeated bootstrap, workspace
analysis/tests and a Linux release build before publishing the same image.
No real provider accounts or mobile builds/tests are used.

GitHub Actions authenticates with its scoped GITHUB_TOKEN (contents: read,
packages: write). A successful run publishes `sha-<full commit SHA>` and
`latest` tags. For exact immutable selection use the image digest printed by
Docker after a push, not a tag (a manual rebuild may refresh Fedora packages).
The Fedora tag and RPM/Pub repositories are not digest/lockfile pinned, so
rebuilding is not guaranteed byte-identical. Inspect the package visibility
in GitHub; keep it private, and ensure the repository has Actions access.
If GHCR rejects publishing, check package access and repository Actions
permissions. Do not change the repository or package to public to fix access.

See [GitHub registry documentation](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry).

## Prerequisites on the host

- A Linux x86-64 host with Docker Engine or a compatible Podman installation;
  other host architectures and mobile platforms are not validated.
- Git, access to the private Shard repository and to its GHCR package.
- VS Code plus the Dev Containers extension (optional). No host Flutter,
  Dart, Java or Android Studio is required.
- Sufficient disk space for the SDK, image, checkout and build cache. Network
  access is needed for pulling, changed dependencies and optional downloads.

For a private package create a GitHub personal access token (classic) with
`read:packages` and package read access. Authenticate on the host, not in the
image or a committed environment file. In Bash:

```bash
read -rsp 'GHCR read token: ' GHCR_TOKEN; echo
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u YOUR_GITHUB_LOGIN --password-stdin
unset GHCR_TOKEN
docker pull ghcr.io/paolo-santucci/shard-dev:latest
git clone https://github.com/paolo-santucci/shard.git
cd shard
```

Authenticate Git separately using your usual host credential helper or SSH.
If the first image has not yet been published, use the local-build instructions
below. No PAT needs to be added to repository Actions secrets for publishing.

## VS Code / Dev Containers

1. Open the cloned repository folder in VS Code.
2. Install the Dev Containers extension on the host. Run **Dev Containers:
   Reopen in Container** from the Command Palette.
3. VS Code pulls the image, mounts the checkout and installs the Dart/Flutter
   editor extensions in the container. The post-create command runs
   `bash scripts/bootstrap-dev-container.sh` (Linux runner generation, Pub
   resolution, Drift generation, localization and recovery assets).
4. Open an integrated terminal in the container and run:

```bash
flutter --version
bash scripts/check.sh
```

The Dev Containers tooling normally updates the developer UID/GID to match
the Linux host. The SDK and Pub cache are deliberately under the developer
home for this purpose. If a custom mount is not writable, fix its ownership
or use a correctly mapped user; do not run Flutter as root. To update the
toolchain, pull the new image on the host and use **Dev Containers: Rebuild
Container**. Pulling an image alone does not update an existing container.

## Docker CLI (without an IDE)

On a host where the checkout is writable by UID/GID 1000:

```bash
docker run --rm -it --init \
  --mount "type=bind,source=$PWD,target=/workspaces/shard" \
  -w /workspaces/shard ghcr.io/paolo-santucci/shard-dev:latest
```

Inside the container:

```bash
bash scripts/bootstrap-dev-container.sh
bash scripts/check.sh
cd apps/reader
flutter build linux --release
```

The bundle is in `apps/reader/build/linux/x64/release/bundle/`. The project
mount preserves the checkout, generated files and build outputs. The image
contains the original cache, but changes to the container's writable layer
are lost with `--rm`. For a long-lived CLI environment omit `--rm`, give it
`--name shard-dev`, exit and resume with `docker start -ai shard-dev`.
Do not mount an empty home over /home/developer: that hides the preinstalled SDK.

For rootless Podman use `podman login` and `podman pull` instead. For a
UID/GID 1000 host account:

```bash
podman run --rm -it --userns=keep-id --init \
  -v "$PWD:/workspaces/shard:Z" \
  -w /workspaces/shard ghcr.io/paolo-santucci/shard-dev:latest
```

The :Z flag relabels the dedicated checkout for SELinux; use only on a
directory you own and intend to dedicate to this container. Do not relabel
system sockets or disable SELinux. For a different UID use a Dev Containers
UID-adjusted image or build an appropriately mapped local derivative.
Podman/SELinux behavior requires host-side validation.

## Desktop UI and media

Headless widget tests use Xvfb via check.sh. A separate virtual-display
session can exercise Linux startup:

```bash
cd apps/reader
xvfb-run -a flutter run -d linux
```

This does not show a window on the host. For interactive testing, provide
a host-authorized X11/XWayland display (DISPLAY, the matching socket under
/tmp/.X11-unix, and an Xauthority cookie file mounted read-only and readable
by the container user). A native Wayland setup needs WAYLAND_DISPLAY,
XDG_RUNTIME_DIR and the matching socket/permissions. These mappings are
intentionally not enabled by default because they grant host-session access.
Do not use xhost +, --privileged, disable WebKit sandboxing or disable SELinux
to work around display problems. Optional GPU render devices and audio
sockets require host-specific permissions. A session D-Bus and unlocked
Secret Service are needed for meaningful secure-storage tests. The image
includes relevant native tools but does not automatically connect to your
host keyring. Follow the host's supported container/desktop integration or
run a separate Fedora graphical session. Actual display, audio, video,
WebKit and keyring behavior remain runtime acceptance tests.

## Optional Android SDK (developer-local only)

Android/iOS builds and tests remain out of scope until the Linux prototype
has been validated. Android preparation is available only on explicit
request in an interactive terminal; it is not part of post-create or CI.
Fedora 44's OpenJDK 25 is included; its compatibility with future Android
Gradle and SDK versions is not yet validated. If required, use a separately
installed compatible JDK by setting JAVA_HOME before optional SDK setup.
Google's command-line tools and SDK
packages are not redistributed. Read and accept the applicable licenses
yourself if you agree. No license acceptance is scripted.

1. Go to [Android Studio downloads](https://developer.android.com/studio#command-line-tools-only).
   Select **Command line tools only** for Linux, review the terms, and obtain
   the official ZIP URL and SHA-256 checksum (or download the ZIP yourself).
2. In the container, from the checkout root, use the actual official URL or
   a path to the downloaded ZIP and the published checksum:

```bash
bash scripts/bootstrap-dev-container.sh --android \
  '/path/to/commandlinetools-linux-..._latest.zip' \
  'REPLACE_WITH_OFFICIAL_64_HEX_SHA256'
```

   The script also accepts the exact official
   https://dl.google.com/android/repository/commandlinetools-linux-..._latest.zip
   URL. It verifies the archive SHA-256 before extraction and installs the
   tools in the official cmdline-tools/latest layout. Default installation
   requests platform-tools only. To prepare further SDK components, pass
   explicit SDK Manager package IDs after the checksum, such as
   `'platforms;android-35' 'build-tools;35.0.0' platform-tools`; these are
   examples, not an approved mobile target. No emulator, NDK or system image
   is installed unless expressly requested.
3. Review the license prompts. The script configures Flutter's SDK location
   only after the SDK Manager commands succeed. Re-running reuses existing
   command-line tools rather than replacing them; use a separate SDK root or
   the official manager for deliberate upgrades.

The default SDK root is
`/home/developer/.local/share/shard-dev/android-sdk`. To retain it across
container rebuilds, mount a dedicated writable host directory there (e.g.
Docker `--mount type=bind,source=/absolute/path/android-sdk,target=/home/developer/.local/share/shard-dev/android-sdk`
or Dev Containers' local mount configuration); initialize the directory on
the host and ensure the mapped developer owns it. Treat its contents and
license state as local, not repository files. A custom ANDROID_HOME must
also be reflected in PATH for direct sdkmanager/adb commands. No mobile
validation is implied by installing SDK files. iOS requires macOS and Xcode
and cannot be prepared in this Fedora image.

## Build locally / maintenance

If registry access is unavailable, build the same recipe from the repository
root with BuildKit enabled:

```bash
docker build --pull --platform linux/amd64 -f .devcontainer/Dockerfile \
  -t ghcr.io/paolo-santucci/shard-dev:local .
```

Use the :local tag in the CLI commands (or change the image in a local,
uncommitted devcontainer configuration). Podman can build the same recipe
if its build engine supports RUN bind mounts; otherwise use Docker BuildKit.
The native package list follows the existing Fedora setup and CI; update
all relevant recipes together when dependencies change. When the Flutter
version changes, update the verified commit in the Dockerfile and both
workflows. If the checkout version differs from the image, bootstrap fails
rather than silently upgrading Flutter. Rebuild/pull the corresponding image.

The existing [native Fedora setup](../scripts/setup-fedora-dev.sh) remains
available for a development environment not using this image. Bootstrap
still resolves dependencies from the current checkout; a warm cache is not
a promise that an arbitrary future revision works offline. If Pub resolution
fails, check network access and manifest changes. For runtime issues, use
`flutter doctor -v` and inspect the Linux section; absent mobile/browser
SDKs are expected. Never commit credentials, private data, SDK downloads or
local databases. On a shared host, use `docker logout ghcr.io` when done.
