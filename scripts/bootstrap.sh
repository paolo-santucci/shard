#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
expected=$(cat .flutter-version)
flutter --version >/dev/null
actual=$(flutter --version --machine | python3 -c 'import json,sys; s=sys.stdin.read(); print(json.loads(s[s.index("{"):])["frameworkVersion"])')
if [[ "$actual" != "$expected" ]]; then
  printf 'Expected Flutter %s, found %s\n' "$expected" "$actual" >&2
  exit 1
fi
flutter config --no-analytics --enable-linux-desktop
dart --disable-analytics
flutter precache --linux
if [[ ! -f apps/reader/linux/CMakeLists.txt ]]; then
  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  flutter create --no-pub --platforms=linux --project-name=shard_reader \
    --org=org.shard "$temp/reader"
  if [[ -e apps/reader/linux ]]; then
    echo "Incomplete Linux host exists; inspect it before regenerating." >&2
    exit 1
  fi
  cp -a "$temp/reader/linux" apps/reader/
fi
# Keep the desktop app identifier stable for the official YouTube player.
sed -i -E 's/^set\(APPLICATION_ID "[^"]+"\)/set(APPLICATION_ID "org.shard.reader")/' apps/reader/linux/CMakeLists.txt
mkdir -p apps/reader/assets/recovery
install -m 0644 scripts/backup.py apps/reader/assets/recovery/backup.py
(cd apps/reader && flutter pub get)
(cd packages/persistence && dart run build_runner build --delete-conflicting-outputs)
(cd apps/reader && flutter gen-l10n)
