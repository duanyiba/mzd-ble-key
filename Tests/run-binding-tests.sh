#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Binding parser tests require macOS with Xcode (Foundation and Security)." >&2
    exit 1
fi
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/vehicle-binding-tests.XXXXXX")"
trap 'rm -f "$build_dir/binding-tests"; rmdir "$build_dir"' EXIT

# Compile the real parser. The test never creates a BindingStore or calls Keychain.
xcrun swiftc \
    "$project_dir/VehicleBLE/BindingStore.swift" \
    "$test_dir/BindingImport/main.swift" \
    -o "$build_dir/binding-tests"
"$build_dir/binding-tests"
