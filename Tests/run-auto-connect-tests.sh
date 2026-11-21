#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Auto-connect policy tests require macOS with Xcode's Swift compiler." >&2
    exit 1
fi
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/vehicle-auto-connect-tests.XXXXXX")"
trap 'rm -f "$build_dir/auto-connect-tests"; rmdir "$build_dir"' EXIT

# Compile the real policy alone, without UIKit, CoreBluetooth, Keychain or app UI.
xcrun swiftc \
    "$project_dir/VehicleBLE/ForegroundAutoConnectPolicy.swift" \
    "$test_dir/AutoConnect/main.swift" \
    -o "$build_dir/auto-connect-tests"
"$build_dir/auto-connect-tests"
