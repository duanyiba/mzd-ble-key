#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Paste import UI tests require macOS, Xcode 26+ and an installed iOS 26+ runtime." >&2
    exit 1
fi
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
results_root="$project_root/build/ImportUITests"
mkdir -p "$results_root"
run_dir="$(mktemp -d "$results_root/run.XXXXXX")"
xcodebuild -version > "$run_dir/xcode-version.txt"
xcrun simctl list devicetypes --json > "$run_dir/device-types.json"
xcrun simctl list runtimes --json > "$run_dir/runtimes.json"

device_type="$(python3 - "$run_dir" <<'PY'
import json
import re
import sys
from pathlib import Path

folder = Path(sys.argv[1])
types = json.loads((folder / 'device-types.json').read_text())['devicetypes']
matching = [item for item in types if item['name'] == 'iPhone Air']
if not matching:
    raise SystemExit('Selected Xcode does not provide the iPhone Air device type.')
runtimes = json.loads((folder / 'runtimes.json').read_text())['runtimes']
available = [item for item in runtimes if item.get('isAvailable')
             and '.SimRuntime.iOS-' in item['identifier']
             and int(item['version'].split('.')[0]) >= 26]
if not available:
    raise SystemExit('An available iOS 26+ runtime is required; no fallback device is used.')
runtime = max(available, key=lambda item: tuple(int(n) for n in re.findall(r'\d+', item['version'])))
(folder / 'selection.json').write_text(json.dumps({
    'deviceType': matching[0]['identifier'], 'runtime': runtime['identifier'],
    'testScope': 'Synthetic JSON paste import; not real Files-provider selection',
}, indent=2) + '\n')
print(matching[0]['identifier'])
PY
)"
runtime_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["runtime"])' "$run_dir/selection.json")"
simulator_name="VehicleBLE Air paste test $(basename "$run_dir")"
simulator_id=''
cleanup() {
    if [[ -n "$simulator_id" ]]; then
        xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true
        xcrun simctl delete "$simulator_id" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

# Use an isolated device so no user's app data or Keychain is read or overwritten.
simulator_id="$(xcrun simctl create "$simulator_name" "$device_type" "$runtime_id")"
xcrun simctl list devices available --json > "$run_dir/devices.json"
matched_id="$(python3 - "$run_dir/devices.json" "$simulator_name" <<'PY'
import json
import sys
devices = json.load(open(sys.argv[1]))['devices']
matches = [item['udid'] for group in devices.values() for item in group
           if item.get('isAvailable') and item['name'] == sys.argv[2]]
if len(matches) != 1:
    raise SystemExit('Could not uniquely match the temporary iPhone Air by name.')
print(matches[0])
PY
)"
[[ "$matched_id" == "$simulator_id" ]]
xcodebuild -project "$project_root/VehicleBLE.xcodeproj" -scheme VehicleBLE \
    -showdestinations > "$run_dir/destinations.txt" 2>&1
if ! /usr/bin/grep -Fq "$simulator_id" "$run_dir/destinations.txt"; then
    echo "Selected Xcode cannot test on this iPhone Air runtime. Select installed Xcode 26+ first." >&2
    cat "$run_dir/destinations.txt" >&2
    exit 1
fi
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b

xcodebuild \
    -project "$project_root/VehicleBLE.xcodeproj" \
    -scheme VehicleBLE \
    -configuration Debug \
    -sdk iphonesimulator \
    -destination "platform=iOS Simulator,id=$simulator_id" \
    -destination-timeout 60 \
    -parallel-testing-enabled NO \
    -maximum-concurrent-test-simulator-destinations 1 \
    -only-testing:VehicleBLEUITests/BindingImportUITests/testPasteBindingImportsAndPersists \
    -derivedDataPath "$project_root/build/SimulatorDerivedData" \
    -resultBundlePath "$run_dir/BindingImport.xcresult" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    test

echo "PASS: synthetic JSON paste import, success alert and persisted binding UI on iPhone Air."
echo "This does not verify selecting a real file from an iPhone Files provider."
