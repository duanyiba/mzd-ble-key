#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Widget route tests require macOS with Xcode's Swift compiler." >&2
    exit 1
fi
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/vehicle-widget-route-tests.XXXXXX")"
trap 'rm -f "$build_dir/widget-route-tests"; rmdir "$build_dir"' EXIT

# Only Foundation navigation types: no UIKit, WidgetKit, BLEController or codec.
xcrun swiftc \
    "$project_dir/VehicleBLE/VehicleWidgetRoute.swift" \
    "$test_dir/WidgetRoute/main.swift" \
    -o "$build_dir/widget-route-tests"
"$build_dir/widget-route-tests"
