#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Exercise argument and consent gates without downloading or installing Android.
set -euo pipefail
cd "$(dirname "$0")/.."
script=scripts/bootstrap-dev-container.sh
bash -n "$script"
bash "$script" --help >/dev/null
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export ANDROID_HOME="$scratch/android"
if bash "$script" --unknown >/dev/null 2>&1; then
  echo 'Unknown option was accepted' >&2; exit 1
fi
if bash "$script" --android archive.zip not-a-sha >/dev/null 2>&1; then
  echo 'Invalid checksum was accepted' >&2; exit 1
fi
if bash "$script" --android archive.zip "$(printf '%064d' 0)" --update >/dev/null 2>&1; then
  echo 'SDK manager option injection was accepted' >&2; exit 1
fi
if bash "$script" --android archive.zip "$(printf '%064d' 0)" </dev/null >/dev/null 2>&1; then
  echo 'Noninteractive Android installation was accepted' >&2; exit 1
fi
test ! -e "$ANDROID_HOME"
