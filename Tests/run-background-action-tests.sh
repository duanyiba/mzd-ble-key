#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Background action policy tests require macOS with Xcode's Swift compiler." >&2
    exit 1
fi
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/vehicle-background-action-tests.XXXXXX")"
trap 'rm -f "$build_dir/background-action-tests"; rmdir "$build_dir"' EXIT

# Compile production policy and its allowlisted action type; no copied state
# machine, mocked controller, UIKit, CoreBluetooth, Keychain or real credentials.
xcrun swiftc \
    "$project_dir/VehicleBLE/VehicleWidgetRoute.swift" \
    "$project_dir/VehicleBLE/BackgroundVehicleAction.swift" \
    "$test_dir/BackgroundAction/main.swift" \
    -o "$build_dir/background-action-tests"
"$build_dir/background-action-tests"
