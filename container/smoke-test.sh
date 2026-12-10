#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only

# The *_works helpers below are called indirectly through check(); shellcheck
# cannot see that and reports them as unreachable (SC2317) or never invoked
# (SC2329, newer releases).
# shellcheck disable=SC2317,SC2329
#
# container/smoke-test.sh — health checks for the Shard development
# container. Installed in the image as `shard-smoke-test`.
#
# Levels, each one including the previous:
#
#   (default)   image: user, locale, required tools (exercised, not just found
#               on PATH), Flutter at the commit CI verifies, Dart, the Linux
#               engine, the native toolchain and libraries of the desktop
#               build (a GTK program is compiled and linked), SQLite FTS5,
#               Xvfb, D-Bus, the media libraries, the pub cache seed, and what
#               the host passed in (display, GPU render node, session bus).
#               No repository, no network.
#   --project   also the checkout in the current directory (or --repo DIR):
#               git can read it, its .flutter-version matches the image,
#               dependencies resolve, packages/core analyses and passes its
#               tests, and the Linux app builds in debug mode.
#   --full      also scripts/check.sh, what Fedora CI runs: the backup
#               script tests, analysis and tests of every package, the
#               reader's widget tests under Xvfb and the release build.
#
# Exit status: 0 when every check passed (warnings allowed), 1 otherwise.
# Every failing check prints what is wrong; the run does not stop at the first
# failure, so one invocation reports everything that needs fixing.

set -uo pipefail

LEVEL="image"
REPO_DIR=""

usage() {
    cat <<'USAGE'
Usage: shard-smoke-test [--project | --full] [--repo DIR]

  (no flag)    check the image and what the host passed in (display, GPU, bus)
  --project    also check the repository and build the Linux app (debug)
  --full       also run scripts/check.sh (what Fedora CI runs)
  --repo DIR   repository to check (default: the git top level of the current
               directory)
  -h, --help   show this help
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --project)  LEVEL="project" ;;
        --full)     LEVEL="full" ;;
        --repo)     [[ $# -ge 2 ]] || { echo "--repo needs a directory" >&2; exit 2; }
                    REPO_DIR="$2"; shift ;;
        --repo=*)   REPO_DIR="${1#*=}" ;;
        -h|--help)  usage; exit 0 ;;
        *)          echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

# ---------------------------------------------------------------------------
# Environment defaults. The image sets most of these with ENV, but `su -`, SSH
# and some terminal integrations can drop them. Record which ones the calling
# shell lacked (reported below), then load the image's defaults so the rest
# of the checks test the installation rather than the entry point.
# ---------------------------------------------------------------------------
MISSING_ENV=()
for v in FLUTTER_ROOT SHARD_FLUTTER_COMMIT; do
    [[ -n "${!v:-}" ]] || MISSING_ENV+=("$v")
done
PROFILE=/etc/profile.d/10-shard.sh
[[ -r "$PROFILE" ]] || PROFILE="$(dirname "$(readlink -f "$0")")/profile.sh"
# shellcheck source-path=SCRIPTDIR source=profile.sh
[[ -r "$PROFILE" ]] && . "$PROFILE"

# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------
PASS=0
FAIL=0
WARN=0
FAILED_CHECKS=()

if [[ -t 1 ]]; then
    C_OK=$'\e[32m'; C_FAIL=$'\e[31m'; C_WARN=$'\e[33m'; C_HEAD=$'\e[1m'; C_OFF=$'\e[0m'
else
    C_OK=""; C_FAIL=""; C_WARN=""; C_HEAD=""; C_OFF=""
fi

section() { printf '\n%s== %s ==%s\n' "$C_HEAD" "$*" "$C_OFF"; }
ok()      { PASS=$((PASS + 1)); printf '  %sPASS%s  %s\n' "$C_OK" "$C_OFF" "$*"; }
warn()    { WARN=$((WARN + 1)); printf '  %sWARN%s  %s\n' "$C_WARN" "$C_OFF" "$*"; }
# bad <check name> [explanation]: the explanation, when given, is what is printed.
bad()     { FAIL=$((FAIL + 1)); FAILED_CHECKS+=("[$1]"); printf '  %sFAIL%s  %s\n' "$C_FAIL" "$C_OFF" "${2:-$1}"; }

# check <description> <command...>: PASS when the command exits 0. On failure
# the last lines of its output are shown so the cause is visible.
check() {
    local desc="$1"; shift
    local out
    if out=$("$@" 2>&1); then
        ok "$desc"
    else
        bad "$desc"
        printf '%s\n' "$out" | tail -n 15 | sed 's/^/        | /'
    fi
}

# tool_version <tool>: the first output line that carries a version number.
tool_version() {
    local flag="--version"
    case "$1" in zip|unzip) flag="-v" ;; dbus-run-session|xvfb-run) echo "(present)"; return ;; esac
    local out line
    out=$("$1" "$flag" 2>&1)
    # Capture first: grep -m 1 on a pipe could SIGPIPE the tool under pipefail.
    line=$(grep -m 1 -E '[0-9]+\.[0-9]+|[0-9a-f]{12}' <<<"$out")
    echo "${line:-(no version output)}"
}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/shard-smoke.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------------------
# 1. User and shell environment
# ---------------------------------------------------------------------------
section "User and environment"

if [[ "$(id -u)" -ne 0 ]]; then
    ok "running as non-root user '$(id -un)' (uid $(id -u))"
else
    bad "non-root user" "running as root: start the container as the development user (uid 1000)"
fi

if [[ -n "${HOME:-}" && -d "$HOME" && -w "$HOME" ]]; then
    ok "HOME ($HOME) exists and is writable"
else
    bad "writable HOME" "HOME '${HOME:-<unset>}' is missing or not writable"
fi

if [[ ${#MISSING_ENV[@]} -eq 0 ]]; then
    ok "image environment variables present in this shell"
elif [[ -r /etc/profile.d/10-shard.sh ]]; then
    warn "this shell lacked ${MISSING_ENV[*]} (entered without the image's ENV: su -, SSH, a terminal integration?). Defaults loaded for this run; open a login shell (bash -l) to get them in your shell"
else
    bad "image environment" "this shell lacks ${MISSING_ENV[*]} and the image has no /etc/profile.d/10-shard.sh: pull a newer image"
fi

charmap=$(locale charmap 2>/dev/null || true)
if [[ "$charmap" == "UTF-8" ]]; then
    ok "locale charmap is UTF-8 (LANG=${LANG:-unset})"
else
    bad "UTF-8 locale" "locale charmap is '$charmap', expected UTF-8"
fi

# ---------------------------------------------------------------------------
# 2. Command-line tools: each one is exercised, not only located.
# ---------------------------------------------------------------------------
section "Command-line tools"

for tool in git gh git-filter-repo vim rg curl unzip zip jq shellcheck python3 sqlite3 clang cmake ninja pkg-config xvfb-run dbus-run-session mpv bash; do
    if command -v "$tool" >/dev/null 2>&1; then
        ok "$tool on PATH: $(tool_version "$tool")"
    elif [[ "$tool" == git-filter-repo ]] && git filter-repo --version >/dev/null 2>&1; then
        # Fedora installs it in git's exec path, not on PATH.
        ok "git-filter-repo in git's exec path: $(git filter-repo --version 2>&1)"
    else
        bad "$tool installed" "$tool not found on PATH"
    fi
done

# git: create a repository and a commit.
git_works() {
    local r="$WORK/git-basic"
    git init -q -b main "$r" \
        && printf 'hello\n' > "$r/a.txt" \
        && git -C "$r" add a.txt \
        && git -C "$r" -c user.name=smoke -c user.email=smoke@example.invalid commit -q -m init \
        && [[ "$(git -C "$r" rev-list --count HEAD)" == 1 ]]
}
check "git can init, add and commit" git_works

# git-filter-repo: rewrite history to drop a path and confirm it is gone.
filter_repo_works() {
    local r="$WORK/git-filter"
    git init -q -b main "$r" || return 1
    printf 'keep\n' > "$r/keep.txt"
    printf 'secret\n' > "$r/secret.txt"
    git -C "$r" add . || return 1
    git -C "$r" -c user.name=smoke -c user.email=smoke@example.invalid commit -q -m init || return 1
    git -C "$r" filter-repo --force --quiet --invert-paths --path secret.txt || return 1
    [[ -z "$(git -C "$r" log --all --format= --name-only -- secret.txt)" ]] \
        && [[ -n "$(git -C "$r" ls-files keep.txt)" ]]
}
check "git filter-repo rewrites history (drops a path)" filter_repo_works

# ripgrep: find a known line, and only that line.
rg_works() {
    local d="$WORK/rg"
    mkdir -p "$d" \
        && printf 'alpha\nneedle 42\nomega\n' > "$d/f.txt" \
        && [[ "$(rg --no-filename --no-line-number 'needle \d+' "$d")" == "needle 42" ]]
}
check "ripgrep finds a pattern" rg_works

# vim: edit a file headlessly (Ex mode, no user vimrc) and check the result.
vim_works() {
    local f="$WORK/vim.txt"
    printf 'one\n' > "$f" \
        && vim -N -u NONE -i NONE -es -c 'normal! Gotwo' -c 'wq' "$f" </dev/null \
        && [[ "$(cat "$f")" == $'one\ntwo' ]]
}
check "vim edits a file in Ex mode" vim_works

# gh: the binary works offline; authentication is the bootstrap script's job.
check "gh runs (help, no network)" gh help
if gh auth status >/dev/null 2>&1 || [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
    ok "gh is authenticated (or a GH_TOKEN/GITHUB_TOKEN is set)"
else
    warn "gh is not authenticated: run 'shard-bootstrap' (or 'gh auth login') when you need GitHub"
fi

shellcheck_works() {
    printf '#!/usr/bin/env bash\necho "ok"\n' > "$WORK/s.sh" && shellcheck "$WORK/s.sh"
}
check "shellcheck lints a script" shellcheck_works

# ---------------------------------------------------------------------------
# 3. Flutter and Dart
# ---------------------------------------------------------------------------
section "Flutter and Dart"

if command -v flutter >/dev/null 2>&1; then
    fv=$(flutter --version --machine 2>/dev/null | jq -r '.frameworkVersion // empty' 2>/dev/null)
    if [[ -n "$fv" ]]; then
        ok "Flutter $fv"
    else
        bad "flutter" "flutter --version failed"
    fi
else
    bad "flutter" "flutter not on PATH (expected \$FLUTTER_ROOT/bin)"
fi

commit=$(git -C "${FLUTTER_ROOT:-/opt/flutter}" rev-parse HEAD 2>/dev/null || true)
if [[ -z "${SHARD_FLUTTER_COMMIT:-}" ]]; then
    warn "SHARD_FLUTTER_COMMIT is not set: the Flutter commit cannot be compared"
elif [[ "$commit" == "$SHARD_FLUTTER_COMMIT" ]]; then
    ok "Flutter is at the commit Fedora CI verifies (${commit:0:12})"
else
    bad "Flutter commit" "Flutter is at '${commit:-?}', expected $SHARD_FLUTTER_COMMIT (did someone run 'flutter upgrade'?)"
fi

dart_works() {
    printf 'void main() { print([1, 2, 3].fold<int>(0, (a, b) => a + b)); }\n' > "$WORK/hello.dart" \
        && [[ "$(cd "$WORK" && dart run hello.dart)" == "6" ]]
}
check "dart runs a program" dart_works

if [[ -d "${FLUTTER_ROOT:-/opt/flutter}/bin/cache/artifacts/engine/linux-x64" ]]; then
    ok "Flutter Linux engine precached"
else
    bad "Linux engine" "no Linux engine in \$FLUTTER_ROOT/bin/cache: the first build would download it"
fi

if [[ "${FLUTTER_SUPPRESS_ANALYTICS:-}" == "true" && "${DART_SUPPRESS_ANALYTICS:-}" == "true" ]]; then
    ok "Flutter and Dart analytics suppressed"
else
    bad "analytics" "FLUTTER_SUPPRESS_ANALYTICS / DART_SUPPRESS_ANALYTICS are not 'true'"
fi

if [[ -w "${FLUTTER_ROOT:-/opt/flutter}/bin/cache" ]]; then
    ok "the Flutter cache is writable by $(id -un) (the tool can refresh its snapshot)"
else
    warn "the Flutter cache is not writable by $(id -un) (uid $(id -u)): run the container as uid 1000"
fi

# ---------------------------------------------------------------------------
# 4. Linux desktop toolchain and native libraries
# ---------------------------------------------------------------------------
section "Linux desktop toolchain and native libraries"

for pc in gtk+-3.0 glib-2.0 libsecret-1 sqlite3 webkit2gtk-4.1 mpv libcurl openssl jsoncpp egl gl; do
    if pkg-config --exists "$pc"; then
        ok "pkg-config finds $pc $(pkg-config --modversion "$pc")"
    else
        bad "pkg-config $pc" "pkg-config cannot find $pc"
    fi
done

# The Flutter Linux runner is C++ against GTK 3: compile and link one.
gtk_compiles() {
    printf '#include <gtk/gtk.h>\nint main(void) { return gtk_get_major_version() == 3 ? 0 : 1; }\n' > "$WORK/gtk.cc" \
        && read -r -a gtk_flags <<<"$(pkg-config --cflags --libs gtk+-3.0)" \
        && clang++ -o "$WORK/gtk" "$WORK/gtk.cc" "${gtk_flags[@]}" \
        && "$WORK/gtk"
}
check "clang++ compiles and links a GTK 3 program" gtk_compiles

fts5_works() {
    [[ "$(sqlite3 :memory: "CREATE VIRTUAL TABLE docs USING fts5(body); INSERT INTO docs VALUES ('needle in a haystack'); SELECT count(*) FROM docs WHERE docs MATCH 'needle';")" == 1 ]]
}
check "SQLite has FTS5" fts5_works

# shellcheck disable=SC2016 # expanded by the inner shell, on purpose
check "Xvfb starts a display (xvfb-run)" xvfb-run -a sh -c 'test -n "$DISPLAY"'
# shellcheck disable=SC2016 # expanded by the inner shell, on purpose
check "a private session D-Bus starts (dbus-run-session)" dbus-run-session -- sh -c 'test -n "$DBUS_SESSION_BUS_ADDRESS"'
if command -v gnome-keyring-daemon >/dev/null 2>&1; then
    ok "gnome-keyring-daemon installed (Secret Service for libsecret)"
else
    bad "gnome-keyring" "gnome-keyring-daemon not found"
fi
if command -v gst-inspect-1.0 >/dev/null 2>&1; then
    check "GStreamer has playbin" gst-inspect-1.0 playbin
else
    warn "gst-inspect-1.0 not found: GStreamer plugins not checked"
fi
check "mpv runs" mpv --version

# ---------------------------------------------------------------------------
# 5. What the host passed in: display, GPU, session bus. All optional:
#    builds and tests run headless.
# ---------------------------------------------------------------------------
section "Host integration"

if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    check "Wayland display reachable (wayland-info)" wayland-info
elif [[ -n "${DISPLAY:-}" ]]; then
    ok "X11 display set (DISPLAY=$DISPLAY)"
else
    warn "no display: the app can only run headless (xvfb-run); tests do not need one"
fi

if compgen -G '/dev/dri/renderD*' >/dev/null; then
    ok "GPU render node present ($(compgen -G '/dev/dri/renderD*' | head -n 1))"
else
    warn "no GPU render node: GTK and WebKitGTK render in software"
fi

if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    ok "session D-Bus available"
else
    warn "no session D-Bus: run secure-storage code under dbus-run-session (see CONTAINER.md)"
fi

# ---------------------------------------------------------------------------
# 6. Pub cache seeded in the image and copied into the home by the bootstrap
# ---------------------------------------------------------------------------
section "Pub cache"

PUB_DIR="${PUB_CACHE:-$HOME/.pub-cache}"
if compgen -G "/opt/pub-cache-seed/hosted/*/*" >/dev/null; then
    ok "pub cache seeded in the image ($(compgen -G '/opt/pub-cache-seed/hosted/*/*' | wc -l) packages)"
    if compgen -G "$PUB_DIR/hosted/*/*" >/dev/null; then
        ok "pub cache present in $PUB_DIR"
    else
        warn "$PUB_DIR is empty: run 'shard-bootstrap' (copies the seed) or the first pub get downloads everything"
    fi
else
    bad "pub seed" "no pub cache under /opt/pub-cache-seed: rebuild or pull the image"
fi

# ---------------------------------------------------------------------------
# 7. Repository (--project / --full)
# ---------------------------------------------------------------------------
if [[ "$LEVEL" != "image" ]]; then
    section "Repository"

    if [[ -z "$REPO_DIR" ]]; then
        REPO_DIR=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    fi

    if [[ ! -f "$REPO_DIR/pubspec.yaml" ]] || ! grep -q '^name: shard_workspace$' "$REPO_DIR/pubspec.yaml"; then
        bad "repository" "'$REPO_DIR' is not a Shard checkout: run 'shard-bootstrap --clone' or pass --repo DIR"
        REPO_DIR=""
    fi
fi

if [[ -n "$REPO_DIR" && "$LEVEL" != "image" ]]; then
    ok "Shard checkout found at $REPO_DIR"
    cd "$REPO_DIR" || exit 1

    if git status --porcelain >/dev/null 2>&1; then
        ok "git can read the checkout"
    else
        bad "git safe.directory" "git refuses the checkout: run 'shard-bootstrap' (adds it to safe.directory)"
    fi

    if [[ -w "$REPO_DIR" ]]; then
        ok "checkout is writable by $(id -un)"
    else
        bad "writable checkout" "$REPO_DIR is not writable by $(id -un): with rootless Podman use --userns=keep-id:uid=1000,gid=1000 (see CONTAINER.md)"
    fi

    want=$(cat .flutter-version 2>/dev/null)
    if [[ -n "$want" && "$want" == "${fv:-}" ]]; then
        ok "the checkout pins Flutter $want (.flutter-version), as the image"
    else
        bad "Flutter pin" "the checkout pins Flutter '${want:-?}' but the image has '${fv:-?}': pull a newer image (or build one from this checkout)"
    fi

    if [[ -f apps/reader/linux/CMakeLists.txt ]]; then
        ok "the reader's Linux host exists (apps/reader/linux)"
    else
        bad "Linux host" "apps/reader/linux is missing: run 'shard-bootstrap' (scripts/bootstrap.sh generates it)"
    fi

    if (cd apps/reader && flutter pub get --offline) >/dev/null 2>&1; then
        ok "flutter pub get resolves the workspace offline"
    else
        check "flutter pub get (network)" bash -c 'cd apps/reader && flutter pub get'
    fi

    section "Build"
    check "packages/core: dart analyze" bash -c 'cd packages/core && dart analyze'
    check "packages/core: dart test" bash -c 'cd packages/core && dart test'
    check "apps/reader: flutter build linux --debug" bash -c 'cd apps/reader && flutter build linux --debug'
    check "debug bundle produced" test -x apps/reader/build/linux/x64/debug/bundle/shard_reader

    if [[ "$LEVEL" == "full" ]]; then
        section "Full verification (what Fedora CI runs)"
        check "scripts/check.sh" bash scripts/check.sh
        check "release bundle produced" test -x apps/reader/build/linux/x64/release/bundle/shard_reader
    fi
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
printf '\n%sSummary (%s level):%s %d passed, %d warnings, %d failed\n' \
    "$C_HEAD" "$LEVEL" "$C_OFF" "$PASS" "$WARN" "$FAIL"
if [[ "$FAIL" -gt 0 ]]; then
    printf '%sFailed:%s %s\n' "$C_FAIL" "$C_OFF" "${FAILED_CHECKS[*]}"
    exit 1
fi
echo "The development environment is healthy."
exit 0
