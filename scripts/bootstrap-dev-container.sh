#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: bash scripts/bootstrap-dev-container.sh
       bash scripts/bootstrap-dev-container.sh --android ZIP_OR_GOOGLE_URL SHA256 [SDK_PACKAGE ...]
Default: prepare the Linux checkout using the preinstalled toolchain.
Android: explicitly install official command-line tools and requested packages
into ANDROID_HOME (default: ~/.local/share/shard-dev/android-sdk).
If no packages are specified, install platform-tools only. No mobile build,
emulator, NDK, system image, or automatic license acceptance.
HELP
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') ;;
  --android) ;;
  *) usage >&2; exit 2 ;;
esac
if (( EUID == 0 )); then
  echo 'Run as the non-root developer account.' >&2
  exit 1
fi

if (( $# == 0 )); then
  exec bash "$(dirname "$0")/bootstrap.sh"
fi

if (( $# < 3 )) || [[ ! $3 =~ ^[[:xdigit:]]{64}$ ]]; then
  usage >&2
  exit 2
fi
archive=$2
checksum=${3,,}
shift 3
if (( $# == 0 )); then set -- platform-tools; fi
# Reject sdkmanager flags; arguments must be explicit package identifiers.
for package in "$@"; do
  if [[ ! $package =~ ^[[:alnum:]_][[:alnum:]_.\;-]*$ ]]; then
    echo "Invalid SDK package identifier: $package" >&2
    exit 2
  fi
done
if [[ ! -t 0 || ! -t 1 ]]; then
  echo 'Android installation requires an interactive terminal for license review.' >&2
  exit 1
fi
sdk=${ANDROID_HOME:-"$HOME/.local/share/shard-dev/android-sdk"}
if [[ $sdk != /* || $sdk == / || $sdk == "$HOME" ]]; then
  echo 'ANDROID_HOME must be a dedicated absolute SDK directory.' >&2
  exit 2
fi
mkdir -p "$sdk/cmdline-tools"
manager="$sdk/cmdline-tools/latest/bin/sdkmanager"
if [[ ! -x $manager ]]; then
  if [[ -e "$sdk/cmdline-tools/latest" ]]; then
    echo 'Incomplete command-line tools installation; inspect it before retrying.' >&2
    exit 1
  fi
  # Stage on the destination filesystem so the verified tools can be renamed.
  scratch=$(mktemp -d "$sdk/cmdline-tools/.bootstrap.XXXXXXXX")
  trap 'rm -rf -- "$scratch"' EXIT
  if [[ $archive =~ ^https://dl\.google\.com/android/repository/commandlinetools-linux-[0-9]+_latest\.zip$ ]]; then
    curl --fail --silent --show-error --proto '=https' --tlsv1.2 "$archive" -o "$scratch/tools.zip"
  elif [[ -f $archive ]]; then
    cp -- "$archive" "$scratch/tools.zip"
  else
    echo 'Supply an official Google Linux command-line tools URL or a local ZIP.' >&2
    exit 2
  fi
  printf '%s  %s\n' "$checksum" "$scratch/tools.zip" | sha256sum --check --status
  unzip -q "$scratch/tools.zip" -d "$scratch/unpacked"
  test -x "$scratch/unpacked/cmdline-tools/bin/sdkmanager"
  mv -T -- "$scratch/unpacked/cmdline-tools" "$sdk/cmdline-tools/latest"
else
  echo 'Reusing existing command-line tools; no implicit upgrade.'
fi

# The developer, not CI or this script, decides whether to accept licenses.
"$manager" --sdk_root="$sdk" --licenses
"$manager" --sdk_root="$sdk" --install "$@"
flutter config --android-sdk "$sdk"
printf 'Android SDK prepared at %s. Mobile build/test validation remains deferred.\n' "$sdk"
