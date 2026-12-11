#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# shellcheck disable=SC2317,SC2329 # hooks are called by the framework
#
# container/bootstrap.sh — installed as `shard-bootstrap`. Sets up what the
# image cannot carry (container/common/RULES.md, section 6). The common steps
# (git identity, GitHub CLI, checkout or --clone, safe.directory, smoke test,
# summary) come from container/common/lib/bootstrap.sh; this file adds
# Shard's:
#
#   - Flutter settings, which Flutter keeps in the user's home: analytics
#     off, Linux desktop on
#   - the pub cache, copied from the image's seed into ~/.pub-cache
#   - the checkout's own bootstrap, scripts/bootstrap.sh: Flutter pin check,
#     the Linux host, dependencies, generated code and l10n
#
# The repository is private: --clone needs a GitHub login with access to it
# (the GitHub CLI step comes first). Credentials, private payloads and vault
# files are NEVER set up here or stored in the image.
#
# Idempotent: every step checks before it changes anything. It never needs
# root.

CC_PROJECT=shard
CC_REPO_URL="${SHARD_REPO_URL:-https://github.com/paolo-santucci/shard.git}"
CC_REPO_BRANCH=""
CC_ROOT="${CC_ROOT:-/usr/local/lib/common-container}"

cc_is_checkout() {
    [[ -n "$1" && -f "$1/pubspec.yaml" && -f "$1/scripts/bootstrap.sh" ]] \
        && grep -q '^name: shard_workspace$' "$1/pubspec.yaml"
}

# shellcheck source=lib/bootstrap.sh
. "$CC_ROOT/lib/bootstrap.sh"
# shellcheck source=stacks/flutter/bootstrap.sh
. "$CC_ROOT/stacks/flutter/bootstrap.sh"

shard_checkout_step() {
    local out
    cc_step "Project set-up (scripts/bootstrap.sh)"
    if [[ -z "$CC_REPO_DIR" ]]; then
        cc_info "skipped (no checkout)"
    elif out=$(bash "$CC_REPO_DIR/scripts/bootstrap.sh" 2>&1); then
        cc_info "Flutter pin verified, Linux host present, dependencies resolved, code and l10n generated"
    else
        cc_error "scripts/bootstrap.sh failed:"
        cc_show_tail "$out"
    fi
}

cc_project_steps() {
    cc_flutter_settings_step --enable-linux-desktop
    cc_pub_seed_step
    shard_checkout_step
}

cc_bootstrap_main "$@"
