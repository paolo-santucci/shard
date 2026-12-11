# shellcheck shell=sh
# SPDX-License-Identifier: AGPL-3.0-only
#
# container/profile.sh — installed as /etc/profile.d/10-shard.sh. Login
# shells read it, and Fedora's /etc/bashrc reads it for interactive
# non-login shells.
#
# The image sets these variables with ENV, but not every way of entering a
# container keeps that environment: `su -`, SSH, some terminal integrations
# and `exec` wrappers start from a clean or host environment. This file gives
# every shell the same defaults. A value that is already set is never
# overridden.
#
# POSIX sh: /etc/profile is read by sh as well as bash.

export LANG="${LANG:-C.UTF-8}"
export FLUTTER_ROOT="${FLUTTER_ROOT:-/opt/flutter}"
# No remote analytics (AGENTS.md).
export FLUTTER_SUPPRESS_ANALYTICS="${FLUTTER_SUPPRESS_ANALYTICS:-true}"
export DART_SUPPRESS_ANALYTICS="${DART_SUPPRESS_ANALYTICS:-true}"

case ":${PATH}:" in
    *":${FLUTTER_ROOT}/bin:"*) ;;
    *) PATH="${FLUTTER_ROOT}/bin:${FLUTTER_ROOT}/bin/cache/dart-sdk/bin:${HOME}/.pub-cache/bin:${PATH}" ;;
esac
export PATH

# Marker so the helper scripts can tell that these defaults are loaded.
export SHARD_DEV_PROFILE=1
