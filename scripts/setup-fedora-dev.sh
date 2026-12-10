#!/usr/bin/env bash
# Fedora Linux-first development bootstrap. Run inside the development container.
# Project dependencies belong in each package's pubspec.yaml, not globally.
set -Eeuo pipefail

usage() {
  cat <<'HELP'
Usage: bash setup-fedora-dev.sh [options]
  --user NAME           Existing non-root developer account (root invocation only).
                        When run as root without SUDO_USER, this is required.
  --flutter-version X.Y.Z  Install a specific stable Flutter release tag.
                        Default: stable branch at first installation; no auto-update.
  --sdk-dir PATH        Absolute SDK path owned by the developer.
                        Default: ~/.local/share/reader-dev/flutter
  --no-media            Skip experimental WebKitGTK/mpv/GStreamer native packages.
  --skip-smoke          Skip temporary Flutter app test and release build.
  --no-shell-config     Do not edit Bash startup files; still create env.sh.
  -h, --help            Show help.

Examples:
  bash setup-fedora-dev.sh
  bash setup-fedora-dev.sh --user developer    # from root in a fresh container
  bash setup-fedora-dev.sh --flutter-version X.Y.Z

Uses existing Fedora repositories only. No full system upgrade, mobile SDKs,
external application services, GitHub login, or project repository creation.
HELP
}
log() { printf '\n[reader-dev] %s\n' "$*"; }
warn() { printf '[reader-dev] WARNING: %s\n' "$*" >&2; }
die() { printf '[reader-dev] ERROR: %s\n' "$*" >&2; exit 1; }
trap 'printf "[reader-dev] Failed at line %s (exit %s). Fix the error and rerun.\n" "$LINENO" "$?" >&2' ERR

dev_user=''; sdk_dir=''; flutter_version=''; media=1; smoke=1; shell_config=1
while (($#)); do
  case "$1" in
    --user|--sdk-dir|--flutter-version)
      (($# >= 2)) || die "Missing value for $1"
      case "$1" in
        --user) dev_user=$2;;
        --sdk-dir) sdk_dir=$2;;
        --flutter-version) flutter_version=$2;;
      esac
      shift 2;;
    --no-media) media=0; shift;;
    --skip-smoke) smoke=0; shift;;
    --no-shell-config) shell_config=0; shift;;
    -h|--help) usage; exit 0;;
    *) die "Unknown option: $1 (see --help)";;
  esac
done
[[ -z $flutter_version || $flutter_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'Use a stable Flutter version such as X.Y.Z (numeric components).'
[[ -r /etc/os-release ]] || die 'Cannot identify operating system.'
# shellcheck disable=SC1091
source /etc/os-release
[[ ${ID:-} == fedora ]] || die 'Run this script inside Fedora, not on the host.'
[[ $(uname -m) == x86_64 ]] || die 'This bootstrap targets the agreed x86-64 prototype only.'
command -v dnf >/dev/null || die 'DNF is required (use a regular Fedora container image).'

if (( EUID == 0 )); then
  dev_user=${dev_user:-${SUDO_USER:-}}
  [[ -n $dev_user && $dev_user != root ]] || die 'Run as a normal user or create one (useradd -m -s /bin/bash developer) and pass --user developer.'
  id "$dev_user" >/dev/null 2>&1 || die "Developer account does not exist: $dev_user"
  [[ $(id -u "$dev_user") != 0 ]] || die 'Flutter must not run as root.'
  admin() { "$@"; }
else
  [[ -z $dev_user || $dev_user == "$(id -un)" ]] || die '--user may only select another account when running as root.'
  dev_user=$(id -un)
  command -v sudo >/dev/null || die 'sudo missing. Run as root with --user NAME instead.'
  admin() { sudo "$@"; }
fi
entry=$(getent passwd "$dev_user") || die 'Cannot resolve developer home.'
IFS=: read -r _ _ _ _ _ dev_home _ <<< "$entry"
[[ $dev_home == /* && -d $dev_home ]] || die "Developer home missing: $dev_home"
# Do not inherit root's HOME, XDG paths, credentials, or Git configuration.
run_dev() {
  if (( EUID == 0 )); then
    runuser -u "$dev_user" -- env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u SSH_AUTH_SOCK -u GH_TOKEN -u GITHUB_TOKEN -u PUB_CACHE HOME="$dev_home" USER="$dev_user" LOGNAME="$dev_user" "$@"
  else
    "$@"
  fi
}
# Keep a predictable container-local SDK path, even if XDG variables are set.
sdk_dir=${sdk_dir:-$dev_home/.local/share/reader-dev/flutter}
[[ $sdk_dir == /* && $sdk_dir != / && $sdk_dir != "$dev_home" && $sdk_dir != *$'\n'* && $sdk_dir != *:* ]] || die 'Invalid SDK path.'
config_dir="$dev_home/.config/reader-dev"
env_file="$config_dir/env.sh"

log "Fedora ${VERSION_ID:-unknown}; developer: $dev_user; SDK: $sdk_dir"
log 'Installing development toolchain and native dependencies'
base_packages=(
  git gh git-filter-repo vim-enhanced openssh-clients ca-certificates curl unzip zip tar xz gzip which file
  gcc gcc-c++ clang cmake ninja-build make pkgconf-pkg-config libstdc++-devel
  gtk3-devel glib2-devel libsecret-devel gnome-keyring dbus-daemon dbus-tools
  sqlite sqlite-devel libcurl-devel openssl openssl-devel
  mesa-libGLU mesa-libEGL mesa-libGL mesa-dri-drivers libglvnd-devel
  egl-utils glx-utils xorg-x11-server-Xvfb xorg-x11-xauth
  dejavu-sans-fonts fontconfig xdg-utils
  jq ripgrep python3 python3-pip ShellCheck
)
admin dnf -y install "${base_packages[@]}"
if ((media)); then
  log 'Installing experimental WebView and multimedia system libraries'
  admin dnf -y install webkit2gtk4.1-devel mpv mpv-libs mpv-devel \
    gstreamer1 gstreamer1-plugins-base gstreamer1-plugins-good \
    gstreamer1-plugins-bad-free gstreamer1-plugin-libav \
    gstreamer1-plugins-good-gtk
fi

log 'Installing or reusing Flutter SDK (as developer, never root)'
run_dev mkdir -p -- "$(dirname "$sdk_dir")" "$config_dir"
if run_dev test -e "$sdk_dir"; then
  run_dev test -x "$sdk_dir/bin/flutter" || die "Existing SDK path is not a Flutter installation: $sdk_dir"
  run_dev git -C "$sdk_dir" rev-parse --is-inside-work-tree >/dev/null || die 'Existing SDK is not a Git checkout.'
  if [[ -n $flutter_version ]]; then
    current_commit=$(run_dev git -C "$sdk_dir" rev-parse HEAD)
    requested_commit=$(run_dev git -C "$sdk_dir" rev-parse "refs/tags/$flutter_version^{commit}" 2>/dev/null) || die "Existing SDK does not have requested tag $flutter_version. Choose another --sdk-dir or switch manually."
    [[ $current_commit == "$requested_commit" ]] || die 'Existing SDK differs from requested version. Choose another --sdk-dir; no implicit upgrade.'
  fi
  log 'Reusing installed SDK; no implicit upgrade.'
else
  run_dev git clone --depth 1 --branch "${flutter_version:-stable}" https://github.com/flutter/flutter.git "$sdk_dir"
fi
run_dev test -w "$sdk_dir" || die 'SDK must be writable by the developer account.'

# Generate a sourceable Bash environment with properly quoted paths.
run_dev bash -c '
  set -e
  umask 077
  file=$1; sdk=$2
  tmp=$(mktemp "${file}.XXXXXX")
  {
    printf "# Managed by setup-fedora-dev.sh\n"
    printf "export FLUTTER_ROOT=%q\n" "$sdk"
    printf '\''case ":$PATH:" in\n  *":$FLUTTER_ROOT/bin:"*) ;;\n  *) export PATH="$FLUTTER_ROOT/bin:$PATH" ;;\nesac\n'\''
    printf "export FLUTTER_SUPPRESS_ANALYTICS=true\n"
  } > "$tmp"
  mv -f -- "$tmp" "$file"
' bash "$env_file" "$sdk_dir"
if ((shell_config)); then
  run_dev bash -c '
    set -e
    file=$1; home=$2
    printf -v line "source %q # reader-dev bootstrap" "$file"
    # Bash login reads only the first available profile. Configure that file
    # and .bashrc, without replacing existing startup configuration.
    login_file="$home/.bash_profile"
    for candidate in "$home/.bash_profile" "$home/.bash_login" "$home/.profile"; do
      if [[ -f $candidate ]]; then login_file=$candidate; break; fi
    done
    for rc in "$home/.bashrc" "$login_file"; do
      touch "$rc"
      if ! grep -Fxq -- "$line" "$rc"; then printf "\n%s\n" "$line" >> "$rc"; fi
    done
  ' bash "$env_file" "$dev_home"
fi

flutter_cmd() { run_dev env FLUTTER_SUPPRESS_ANALYTICS=true PATH="$sdk_dir/bin:$PATH" "$sdk_dir/bin/flutter" "$@"; }
dart_cmd() { run_dev env FLUTTER_SUPPRESS_ANALYTICS=true PATH="$sdk_dir/bin:$PATH" "$sdk_dir/bin/dart" "$@"; }
log 'Configuring Flutter Linux desktop and disabling SDK analytics'
flutter_cmd config --no-analytics --enable-linux-desktop
# Dart is bundled with Flutter; no separate SDK needed.
dart_cmd --disable-analytics
flutter_cmd precache --linux
flutter_cmd --version
flutter_cmd --version --machine | run_dev tee "$config_dir/flutter-version.json" >/dev/null
run_dev git -C "$sdk_dir" rev-parse HEAD | run_dev tee "$config_dir/flutter-commit.txt" >/dev/null

log 'Checking native dependencies and SQLite FTS5'
for pc in gtk+-3.0 libsecret-1 sqlite3; do
  pkg-config --modversion "$pc" || die "Missing pkg-config module: $pc"
done
if ((media)); then
  for pc in webkit2gtk-4.1 mpv; do
    pkg-config --modversion "$pc" || die "Missing multimedia pkg-config module: $pc"
  done
  log 'Available GStreamer decoders (missing codecs are warnings for M1)'
  for element in avdec_h264 avdec_aac vp9dec opusdec; do
    if gst-inspect-1.0 "$element" >/dev/null 2>&1; then printf '  OK: %s\n' "$element"; else warn "Decoder not available: $element"; fi
  done
fi
fts=$(sqlite3 :memory: "CREATE VIRTUAL TABLE docs USING fts5(body); INSERT INTO docs VALUES ('local first'); SELECT count(*) FROM docs WHERE docs MATCH 'local';")
[[ $fts == 1 ]] || die 'SQLite FTS5 smoke test failed.'
log 'SQLite FTS5 smoke test passed (system SQLite; bundled app SQLite must also be tested).'

log 'Flutter doctor (Android, Chrome and IDE warnings may be ignored)'
if ! flutter_cmd doctor -v; then warn 'Flutter doctor reported issues; inspect the Linux toolchain section.'; fi
flutter_cmd devices || warn 'Device discovery failed; a GUI display may not be connected.'

scratch=''
cleanup() { if [[ -n $scratch ]]; then run_dev rm -rf -- "$scratch"; fi; }
trap cleanup EXIT
if ((smoke)); then
  log 'Creating a temporary Linux Flutter project for a real compile/test smoke check'
  scratch=$(run_dev mktemp -d /tmp/reader-dev-smoke.XXXXXXXX)
  # Change directory as the developer, including when invoked from root-only cwd.
  run_dev env FLUTTER_SUPPRESS_ANALYTICS=true PATH="$sdk_dir/bin:$PATH" bash -c '
    set -Eeuo pipefail
    cd "$1"
    flutter create --platforms=linux --project-name=reader_smoke app
    cd app
    flutter analyze
    flutter test
    flutter build linux --release
  ' bash "$scratch"
  log 'Flutter analysis, widget tests and Linux release build passed.'
fi

log 'Environment ready'
printf 'Developer account: %s\nSDK: %s\nVersion record: %s/flutter-version.json\n' "$dev_user" "$sdk_dir" "$config_dir"
printf 'In a developer Bash shell, run:\n  source %q\n  flutter doctor -v\n  gh auth login\n' "$env_file"
cat <<'NOTES'
Container GUI requirements (not provisioned by this script):
  - X11/Wayland display and authorized socket access for flutter run -d linux.
  - GPU/render devices and audio sockets as appropriate for multimedia testing.
  - A session D-Bus and unlocked Secret Service for real secure-storage tests.
  - Xvfb can be used for headless GUI tests; it is not a media validation.
No host socket permissions, SELinux settings, or WebKit sandbox settings changed.
Persist the SDK, project, and Pub cache when recreating the container.
The script does not authenticate GitHub or create a repository. It installs no
Android/iOS SDKs and does not change the project's Dart dependencies.
NOTES
