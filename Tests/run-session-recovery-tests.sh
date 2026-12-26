#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Controller session recovery tests require macOS with Xcode's Swift compiler." >&2
    exit 1
fi
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/vehicle-session-recovery.XXXXXX")"
trap 'rm -f "$build_dir/ControllerUnderTest.swift" "$build_dir/session-recovery-tests"; rmdir "$build_dir"' EXIT

# Keep every production statement; remove only unavailable platform imports.
# Appending the harness in this same temporary file permits private-state setup.
sed -E '/^import (Combine|CoreBluetooth|UIKit)$/d' \
    "$project_dir/VehicleBLE/BLEController.swift" > "$build_dir/ControllerUnderTest.swift"
cat "$test_dir/SessionRecovery/ControllerHarness.swift" >> "$build_dir/ControllerUnderTest.swift"

xcrun swiftc -swift-version 5 -parse-as-library \
    "$test_dir/SessionRecovery/PlatformStubs.swift" \
    "$project_dir/VehicleBLE/ForegroundAutoConnectPolicy.swift" \
    "$project_dir/VehicleBLE/Models.swift" \
    "$project_dir/VehicleBLE/BackgroundVehicleAction.swift" \
    "$project_dir/VehicleBLE/VehicleWidgetRoute.swift" \
    "$build_dir/ControllerUnderTest.swift" \
    -o "$build_dir/session-recovery-tests"
"$build_dir/session-recovery-tests"
