#!/bin/bash
set -euo pipefail
test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$test_dir/.." && pwd)"
if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc is required. Run this script on the Mac with Xcode installed." >&2
  exit 1
fi
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/tbox-codec-tests.XXXXXX")"
trap 'rm -f "$build_dir/codec-tests"; rmdir "$build_dir"' EXIT
swiftc "$project_dir/VehicleBLE/Models.swift" "$project_dir/VehicleBLE/TBoxCodec.swift" "$test_dir/main.swift" -o "$build_dir/codec-tests"
"$build_dir/codec-tests" "$test_dir/codec-fixtures.json"
