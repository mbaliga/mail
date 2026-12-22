#!/usr/bin/env bash
# Everything that can run on a Linux box with no phone: the core's tests, the QML's, and the app itself.
# Needs: cargo, cmake, g++, the Qt 5 packages named in .github/workflows/ubuntu-touch.yml, libsqlite3-dev.
# With MAIL_DOVECOT (see scripts/dovecot-test-server.sh in the repository's root) the core also talks to a real server.
set -euo pipefail
cd "$(dirname "$0")/.."
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software LANG=C.UTF-8 LC_ALL=C.UTF-8
echo "== core"; cargo test --locked --manifest-path core/Cargo.toml
echo "== qmllint"; for f in qml/*.qml tests/*.qml; do qmllint "$f"; done
echo "== pages"; qmltestrunner -input tests -import qml -o -,txt
echo "== app"
B="${UT_BUILD_DIR:-$(mktemp -d)}"
cmake -S . -B "$B" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$B" -j"$(nproc)"
XDG_DATA_HOME="$B/data" XDG_CACHE_HOME="$B/cache" "$B/youvegotmail" --selftest
echo "ALL OK"
