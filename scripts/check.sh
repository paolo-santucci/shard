#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
(cd scripts && python3 -m unittest -v test_backup.py)
for package in packages/core packages/source_rss packages/source_instagram packages/persistence packages/content_processing packages/content_export packages/sync packages/sync_webdav packages/media; do
  (cd "$package" && dart analyze && dart test)
done
(cd apps/reader && flutter analyze && xvfb-run -a flutter test --timeout 1m && flutter build linux --release)
