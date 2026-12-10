#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only

# container/bootstrap.sh — per-user, per-checkout set-up for the Shard
# development container. Installed in the image as `shard-bootstrap`.
#
# The image carries the whole toolchain. This script covers what an image
# must not or cannot carry, because it is personal or belongs to one
# checkout:
#
#   1. git identity (user.name / user.email)       personal data
#   2. GitHub CLI login                             a personal secret
#   3. the checkout: found, or cloned with --clone (the repository is private)
#   4. git safe.directory, only when git refuses a checkout owned by another uid
#   5. Flutter settings, which Flutter keeps in the user's home: analytics
#      off, Linux desktop on
#   6. the pub cache, copied from the image's seed into ~/.pub-cache
#   7. the checkout: scripts/bootstrap.sh (pinned Flutter check, Linux host
#      generation, pub get, build_runner, gen-l10n)
#   8. a report on what the host passed in: a display, a GPU render node, a
#      session D-Bus with a Secret Service
#   9. a final smoke test (shard-smoke-test)
#
# Nothing mobile is set up: no Android or iOS work until the Linux prototype
# is complete (AGENTS.md). No credentials are stored in the image.
#
# Idempotent: every step checks before it changes anything, so it is safe to
# run again at any time. It never needs root.

set -uo pipefail

INTERACTIVE="auto"
SKIP_PROJECT=0
SKIP_SMOKE=0
SMOKE_LEVEL=""
REPO_DIR=""
CLONE_DIR=""
REPO_URL="${SHARD_REPO_URL:-https://github.com/paolo-santucci/shard.git}"
PUB_SEED=/opt/pub-cache-seed

usage() {
    cat <<USAGE
Usage: shard-bootstrap [options]

  --non-interactive    never prompt; steps that need input are reported instead
  --interactive        prompt even when stdin does not look like a terminal
  --repo DIR           the checkout (default: git top level of the current
                       directory, then /workspace, then ~/shard)
  --clone[=DIR]        clone the repository into DIR (default ~/shard) when no
                       checkout is found; needs access to the private repository
  --skip-project-setup do not run scripts/bootstrap.sh
  --skip-smoke-test    do not run shard-smoke-test at the end
  --smoke-level LEVEL  image | project | full  (default: image)
  -h, --help           show this help
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) INTERACTIVE=0 ;;
        --interactive)     INTERACTIVE=1 ;;
        --skip-project-setup) SKIP_PROJECT=1 ;;
        --skip-smoke-test) SKIP_SMOKE=1 ;;
        --smoke-level)     [[ $# -ge 2 ]] || { echo "--smoke-level needs a value" >&2; exit 2; }
                           SMOKE_LEVEL="$2"; shift ;;
        --smoke-level=*)   SMOKE_LEVEL="${1#*=}" ;;
        --repo)            [[ $# -ge 2 ]] || { echo "--repo needs a directory" >&2; exit 2; }
                           REPO_DIR="$2"; shift ;;
        --repo=*)          REPO_DIR="${1#*=}" ;;
        --clone)           CLONE_DIR="$HOME/shard" ;;
        --clone=*)         CLONE_DIR="${1#*=}" ;;
        -h|--help)         usage; exit 0 ;;
        *)                 echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

case "$SMOKE_LEVEL" in
    ""|image)  SMOKE_FLAG="" ;;
    project)   SMOKE_FLAG="--project" ;;
    full)      SMOKE_FLAG="--full" ;;
    *)         echo "--smoke-level must be image, project or full" >&2; exit 2 ;;
esac

if [[ "$INTERACTIVE" == "auto" ]]; then
    if [[ -t 0 && -t 1 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi
fi

# Same environment defaults as login shells get (see profile.sh): the
# container may have been entered without the image's ENV.
PROFILE=/etc/profile.d/10-shard.sh
[[ -r "$PROFILE" ]] || PROFILE="$(dirname "$(readlink -f "$0")")/profile.sh"
# shellcheck source-path=SCRIPTDIR source=profile.sh
[[ -r "$PROFILE" ]] && . "$PROFILE"

step()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info()  { printf '    %s\n' "$*"; }
todo()  { TODOS+=("$*"); printf '    \033[33mTODO\033[0m %s\n' "$*"; }
error() { ERRORS+=("$*"); printf '    \033[31mERROR\033[0m %s\n' "$*" >&2; }
TODOS=()
ERRORS=()

ask() { # ask <prompt> <var>: read a line from the terminal
    local _reply
    read -r -p "    $1" _reply </dev/tty || return 1
    printf -v "$2" '%s' "$_reply"
}

is_checkout() { [[ -n "$1" && -f "$1/pubspec.yaml" && -f "$1/scripts/bootstrap.sh" ]] && grep -q '^name: shard_workspace$' "$1/pubspec.yaml"; }

# seed_copy <seed dir> <target dir>: copy what the target lacks, never
# overwrite. Returns 0 when something was copied.
seed_copy() {
    local before after
    mkdir -p "$2" || return 2
    before=$(find "$2" -mindepth 1 -maxdepth 3 2>/dev/null | wc -l)
    cp -a --update=none "$1/." "$2/" || return 2
    after=$(find "$2" -mindepth 1 -maxdepth 3 2>/dev/null | wc -l)
    [[ "$after" -gt "$before" ]]
}

# ---------------------------------------------------------------------------
# 0. Where are we?
# ---------------------------------------------------------------------------
step "Environment"
if [[ -f /run/.containerenv || -f /.dockerenv ]]; then
    info "running inside a container ($(id -un), uid $(id -u), HOME=$HOME)"
else
    info "not inside a container: the script still works, but it is meant for the Shard image"
fi
if [[ "$(id -u)" -eq 0 ]]; then
    error "running as root: run the bootstrap as the development user"
fi
command -v flutter >/dev/null 2>&1 || error "flutter is not on PATH: this script expects the Shard image"

# ---------------------------------------------------------------------------
# 1. git identity
# ---------------------------------------------------------------------------
step "git: identity"
name=$(git config --global user.name 2>/dev/null || true)
email=$(git config --global user.email 2>/dev/null || true)
if [[ -n "$name" && -n "$email" ]]; then
    info "user.name / user.email already set ($name)"
elif [[ "$INTERACTIVE" == 1 ]]; then
    [[ -n "$name" ]]  || { ask "git user.name: " name  && [[ -n "$name" ]]  && git config --global user.name "$name"; }
    [[ -n "$email" ]] || { ask "git user.email: " email && [[ -n "$email" ]] && git config --global user.email "$email"; }
    if [[ -n "$(git config --global user.name)" && -n "$(git config --global user.email)" ]]; then
        info "git identity saved"
    else
        todo "git identity incomplete: git config --global user.name '...' ; git config --global user.email '...'"
    fi
else
    todo "set your git identity: git config --global user.name '...' ; git config --global user.email '...'"
fi

# Sensible defaults that do not override anything the user configured.
git config --global --get init.defaultBranch >/dev/null 2>&1 || git config --global init.defaultBranch main
git config --global --get core.editor       >/dev/null 2>&1 || git config --global core.editor vim

# ---------------------------------------------------------------------------
# 2. GitHub CLI
# ---------------------------------------------------------------------------
step "GitHub CLI"
gh_ready=0
if [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
    info "using the token from GH_TOKEN/GITHUB_TOKEN"
    gh_ready=1
elif gh auth status >/dev/null 2>&1; then
    info "already authenticated: $(gh auth status 2>&1 | grep -m1 -oE 'account [^ ]+' || echo ok)"
    gh_ready=1
elif [[ "$INTERACTIVE" == 1 ]]; then
    info "starting 'gh auth login' (choose GitHub.com, HTTPS, login with a web browser)"
    if gh auth login --hostname github.com --git-protocol https </dev/tty; then
        gh auth setup-git && info "gh is now git's credential helper for github.com"
        gh_ready=1
    else
        todo "GitHub CLI not authenticated: run 'gh auth login && gh auth setup-git'"
    fi
else
    todo "authenticate the GitHub CLI: gh auth login && gh auth setup-git"
fi

# ---------------------------------------------------------------------------
# 3. Checkout
# ---------------------------------------------------------------------------
step "Checkout"
if [[ -z "$REPO_DIR" ]]; then
    for candidate in \
        "$(git rev-parse --show-toplevel 2>/dev/null || true)" \
        "$(pwd)" \
        /workspace \
        "$HOME/shard"; do
        if is_checkout "$candidate"; then REPO_DIR="$candidate"; break; fi
    done
fi
if [[ -z "$REPO_DIR" && -n "$CLONE_DIR" ]]; then
    if [[ -e "$CLONE_DIR" ]] && ! is_checkout "$CLONE_DIR"; then
        error "$CLONE_DIR exists and is not a Shard checkout: choose another directory with --clone=DIR"
    elif is_checkout "$CLONE_DIR"; then
        REPO_DIR="$CLONE_DIR"
    else
        info "cloning $REPO_URL into $CLONE_DIR"
        if ((gh_ready)) && gh repo clone "$REPO_URL" "$CLONE_DIR" >/dev/null 2>&1; then
            REPO_DIR="$CLONE_DIR"
        elif git clone --quiet "$REPO_URL" "$CLONE_DIR"; then
            REPO_DIR="$CLONE_DIR"
        else
            error "could not clone $REPO_URL (the repository is private: authenticate gh first)"
        fi
    fi
fi
if is_checkout "$REPO_DIR"; then
    REPO_DIR=$(cd "$REPO_DIR" && pwd -P)
    info "checkout: $REPO_DIR"
else
    REPO_DIR=""
    todo "no Shard checkout found: run 'shard-bootstrap --clone' (clones into ~/shard) or pass --repo DIR"
fi

# ---------------------------------------------------------------------------
# 4. git safe.directory (only for a checkout owned by another uid)
# ---------------------------------------------------------------------------
step "git: safe.directory"
if [[ -n "$REPO_DIR" ]]; then
    if git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        info "git can read the checkout"
    else
        git config --global --add safe.directory "$REPO_DIR"
        info "marked safe: $REPO_DIR (it belongs to $(stat -c '%U' "$REPO_DIR"))"
    fi
else
    info "skipped (no checkout)"
fi

# ---------------------------------------------------------------------------
# 5. Flutter settings (kept in the user's home, so they are set per user)
# ---------------------------------------------------------------------------
step "Flutter settings"
if flutter config --no-analytics --no-cli-animations --enable-linux-desktop >/dev/null 2>&1 \
    && dart --disable-analytics >/dev/null 2>&1; then
    info "analytics off, Linux desktop on"
else
    error "flutter config failed (is $HOME writable?)"
fi

# ---------------------------------------------------------------------------
# 6. Pub cache from the image's seed
# ---------------------------------------------------------------------------
step "Pub cache"
PUB_DIR="${PUB_CACHE:-$HOME/.pub-cache}"
if [[ -d "$PUB_SEED/hosted" ]]; then
    seed_copy "$PUB_SEED" "$PUB_DIR"
    case $? in
        0) info "pub cache copied from the image into $PUB_DIR" ;;
        1) info "pub cache already in $PUB_DIR" ;;
        *) error "could not copy the pub cache into $PUB_DIR" ;;
    esac
else
    info "no pub cache seed in this image: the first 'flutter pub get' downloads the packages"
fi

# ---------------------------------------------------------------------------
# 7. The checkout: the project's own bootstrap
# ---------------------------------------------------------------------------
step "Project set-up (scripts/bootstrap.sh)"
if [[ -z "$REPO_DIR" ]]; then
    info "skipped (no checkout)"
elif [[ "$SKIP_PROJECT" == 1 ]]; then
    info "skipped (--skip-project-setup)"
elif out=$(bash "$REPO_DIR/scripts/bootstrap.sh" 2>&1); then
    info "Flutter pin verified, Linux host present, dependencies resolved, code and l10n generated"
else
    error "scripts/bootstrap.sh failed:"
    printf '%s\n' "$out" | tail -n 15 | sed 's/^/        | /'
fi

# ---------------------------------------------------------------------------
# 8. What the host passed in
# ---------------------------------------------------------------------------
step "Host integration"
if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    info "Wayland display set: 'flutter run -d linux' opens a window on your desktop"
elif [[ -n "${DISPLAY:-}" ]]; then
    info "X11 display set: 'flutter run -d linux' opens a window on it"
else
    info "no display: widget tests and builds work (Xvfb); 'xvfb-run -a flutter run -d linux' starts the app headless"
fi
if compgen -G '/dev/dri/renderD*' >/dev/null; then
    info "GPU render node present: GTK and WebKitGTK can use hardware rendering"
else
    info "no GPU render node: rendering falls back to software (fine for tests)"
fi
if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    info "session D-Bus available: secure storage needs a Secret Service on it (gnome-keyring)"
else
    info "no session D-Bus: run secure-storage code under 'dbus-run-session' (see CONTAINER.md)"
fi

# ---------------------------------------------------------------------------
# 9. Smoke test
# ---------------------------------------------------------------------------
smoke_rc=0
if [[ "$SKIP_SMOKE" == 0 ]]; then
    step "Smoke test"
    smoke=$(command -v shard-smoke-test || echo "$(dirname "$(readlink -f "$0")")/smoke-test.sh")
    args=()
    [[ -n "$SMOKE_FLAG" ]] && args+=("$SMOKE_FLAG")
    [[ -n "$REPO_DIR" ]] && args+=(--repo "$REPO_DIR")
    bash "$smoke" "${args[@]}" || smoke_rc=$?
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
step "Bootstrap summary"
if [[ ${#TODOS[@]} -gt 0 ]]; then
    info "Still to do by hand:"
    for t in "${TODOS[@]}"; do info "  - $t"; done
fi
if [[ ${#ERRORS[@]} -gt 0 || "$smoke_rc" -ne 0 ]]; then
    for e in "${ERRORS[@]}"; do info "  ! $e"; done
    [[ "$smoke_rc" -ne 0 ]] && info "  ! the smoke test failed (see above)"
    exit 1
fi
info "Done. Run 'shard-bootstrap' again any time; it only changes what is missing."
exit 0
