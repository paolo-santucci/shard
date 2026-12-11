#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# shellcheck disable=SC2317,SC2329 # hooks and helpers are called by the framework
#
# container/smoke-test.sh — installed as `shard-smoke-test`. The common
# checks (user, environment, git, gh, git-filter-repo, vim, ripgrep and just
# exercised, host integration, the checkout) come from
# container/common/lib/smoke.sh; this file adds Shard's. Levels, each one
# including the previous:
#
#   (default)   image: Flutter at the commit CI verifies, Dart, the Linux
#               engine, the native toolchain and libraries of the desktop
#               build (a GTK program is compiled and linked), SQLite FTS5,
#               Xvfb, D-Bus, the media libraries, the pub cache seed. No
#               repository, no network.
#   --project   also the checkout: its .flutter-version matches the image,
#               dependencies resolve, packages/core analyses and passes its
#               tests, and the Linux app builds in debug mode.
#   --full      also scripts/check.sh, what Fedora CI runs: the backup
#               script tests, analysis and tests of every package, the
#               reader's widget tests under Xvfb and the release build.
#
# Exit status: 0 when every check passed (warnings allowed), 1 otherwise.

CC_PROJECT=shard
CC_ENV_VARS=(FLUTTER_ROOT SHARD_FLUTTER_COMMIT)
CC_EXTRA_TOOLS=(curl unzip zip jq shellcheck python3 sqlite3 clang cmake ninja pkg-config xvfb-run dbus-run-session mpv bash flutter dart)
CC_ROOT="${CC_ROOT:-/usr/local/lib/common-container}"

cc_is_checkout() {
    [[ -n "$1" && -f "$1/pubspec.yaml" && -f "$1/scripts/bootstrap.sh" ]] \
        && grep -q '^name: shard_workspace$' "$1/pubspec.yaml"
}

# shellcheck source=lib/smoke.sh
. "$CC_ROOT/lib/smoke.sh"
# shellcheck source=stacks/flutter/smoke.sh
. "$CC_ROOT/stacks/flutter/smoke.sh"

shellcheck_works() {
    printf '#!/usr/bin/env bash\necho "ok"\n' > "$CC_WORK/s.sh" && shellcheck "$CC_WORK/s.sh"
}

# The Flutter Linux runner is C++ against GTK 3: compile and link one.
gtk_compiles() {
    local -a gtk_flags
    printf '#include <gtk/gtk.h>\nint main(void) { return gtk_get_major_version() == 3 ? 0 : 1; }\n' > "$CC_WORK/gtk.cc" \
        && read -r -a gtk_flags <<<"$(pkg-config --cflags --libs gtk+-3.0)" \
        && clang++ -o "$CC_WORK/gtk" "$CC_WORK/gtk.cc" "${gtk_flags[@]}" \
        && "$CC_WORK/gtk"
}

fts5_works() {
    [[ "$(sqlite3 :memory: "CREATE VIRTUAL TABLE docs USING fts5(body); INSERT INTO docs VALUES ('needle in a haystack'); SELECT count(*) FROM docs WHERE docs MATCH 'needle';")" == 1 ]]
}

cc_smoke_image() {
    local commit pc
    cc_check "shellcheck lints a script" shellcheck_works

    # Flutter at the image's pin, the Linux engine precached, the pub seed.
    cc_flutter_smoke linux-x64
    commit=$(git -C "${FLUTTER_ROOT:-/opt/flutter}" rev-parse HEAD 2>/dev/null || true)
    if [[ "$commit" == "${SHARD_FLUTTER_COMMIT:-}" ]]; then
        cc_ok "Flutter is at the commit Fedora CI verifies (${commit:0:12})"
    else
        cc_bad "Flutter commit" "Flutter is at '${commit:-?}', expected ${SHARD_FLUTTER_COMMIT:-?} (did someone run 'flutter upgrade'?)"
    fi

    cc_section "Linux desktop toolchain and native libraries"
    for pc in gtk+-3.0 glib-2.0 libsecret-1 sqlite3 webkit2gtk-4.1 mpv libcurl openssl jsoncpp egl gl; do
        if pkg-config --exists "$pc"; then
            cc_ok "pkg-config finds $pc $(pkg-config --modversion "$pc")"
        else
            cc_bad "pkg-config $pc" "pkg-config cannot find $pc"
        fi
    done
    cc_check "clang++ compiles and links a GTK 3 program" gtk_compiles
    cc_check "SQLite has FTS5" fts5_works
    # shellcheck disable=SC2016 # expanded by the inner shell, on purpose
    cc_check "Xvfb starts a display (xvfb-run)" xvfb-run -a sh -c 'test -n "$DISPLAY"'
    # shellcheck disable=SC2016 # expanded by the inner shell, on purpose
    cc_check "a private session D-Bus starts (dbus-run-session)" dbus-run-session -- sh -c 'test -n "$DBUS_SESSION_BUS_ADDRESS"'
    if command -v gnome-keyring-daemon >/dev/null 2>&1; then
        cc_ok "gnome-keyring-daemon installed (Secret Service for libsecret)"
    else
        cc_bad "gnome-keyring" "gnome-keyring-daemon not found"
    fi
    if command -v gst-inspect-1.0 >/dev/null 2>&1; then
        cc_check "GStreamer has playbin" gst-inspect-1.0 playbin
    else
        cc_warn "gst-inspect-1.0 not found: GStreamer plugins not checked"
    fi
    cc_check "mpv runs" mpv --version
}

# --project and --full, run inside the checkout.
cc_smoke_project() {
    cc_section "Shard checkout"
    cc_flutter_project_smoke "$(cat .flutter-version 2>/dev/null)"
    if [[ -f apps/reader/linux/CMakeLists.txt ]]; then
        cc_ok "the reader's Linux host exists (apps/reader/linux)"
    else
        cc_bad "Linux host" "apps/reader/linux is missing: run 'shard-bootstrap' (scripts/bootstrap.sh generates it)"
    fi
    if (cd apps/reader && flutter pub get --offline) >/dev/null 2>&1; then
        cc_ok "flutter pub get resolves the workspace offline"
    else
        cc_check "flutter pub get (network)" bash -c 'cd apps/reader && flutter pub get'
    fi

    cc_section "Build"
    cc_check "packages/core: dart analyze" bash -c 'cd packages/core && dart analyze'
    cc_check "packages/core: dart test" bash -c 'cd packages/core && dart test'
    cc_check "apps/reader: flutter build linux --debug" bash -c 'cd apps/reader && flutter build linux --debug'
    cc_check "debug bundle produced" test -x apps/reader/build/linux/x64/debug/bundle/shard_reader

    if cc_level_at_least full; then
        cc_section "Full verification (what Fedora CI runs)"
        cc_check "scripts/check.sh" bash scripts/check.sh
        cc_check "release bundle produced" test -x apps/reader/build/linux/x64/release/bundle/shard_reader
    fi
}

cc_smoke_main "$@"
