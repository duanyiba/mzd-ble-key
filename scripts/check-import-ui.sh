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
    local original_status=$?
    trap - EXIT
    # Keep the original test failure even if attachment export or cleanup fails.
    set +e
    if [[ -d "$run_dir/BindingImport.xcresult" ]]; then
        # Apple documents consulting the installed tool's help for this command.
        xcrun xcresulttool help export attachments > "$run_dir/xcresulttool-attachments-help.txt" 2>&1
        if /usr/bin/grep -Fq -- '--output-path' "$run_dir/xcresulttool-attachments-help.txt" && \
           /usr/bin/grep -Fq -- '--path' "$run_dir/xcresulttool-attachments-help.txt"; then
            mkdir -p "$run_dir/attachments"
            if ! xcrun xcresulttool export attachments \
                --path "$run_dir/BindingImport.xcresult" \
                --output-path "$run_dir/attachments" > "$run_dir/attachment-export.log" 2>&1; then
                echo "Warning: attachment export failed; the original xcresult bundle is retained." >&2
            fi
        else
            echo "Warning: installed xcresulttool attachment options were not recognized; see saved help." >&2
        fi
    fi
    if [[ -n "$simulator_id" ]]; then
        xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true
        xcrun simctl delete "$simulator_id" >/dev/null 2>&1 || true
    fi
    exit "$original_status"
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

# A public, synthetic namespace for this disposable simulator only. Let Xcode
# place simulated entitlements appropriately; do not manually re-sign binaries.
# No DEVELOPMENT_TEAM, certificate, account or production entitlement is changed.
simulator_entitlements="$run_dir/SimulatorTest.entitlements"
cat > "$simulator_entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>application-identifier</key>
    <string>SIMULATOR0.$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>keychain-access-groups</key>
    <array><string>SIMULATOR0.$(PRODUCT_BUNDLE_IDENTIFIER)</string></array>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$simulator_entitlements"
build_arguments=(
    -project "$project_root/VehicleBLE.xcodeproj"
    -scheme VehicleBLE
    -configuration Debug
    -sdk iphonesimulator
    -destination "platform=iOS Simulator,id=$simulator_id"
    -destination-timeout 60
    -parallel-testing-enabled NO
    -maximum-concurrent-test-simulator-destinations 1
    -only-testing:VehicleBLEUITests/BindingImportUITests/testPasteBindingImportsAndPersists
    -derivedDataPath "$project_root/build/SimulatorDerivedData"
    CODE_SIGNING_ALLOWED=YES
    CODE_SIGN_IDENTITY=-
    CODE_SIGN_STYLE=Manual
    "CODE_SIGN_ENTITLEMENTS=$simulator_entitlements"
)
xcodebuild "${build_arguments[@]}" build-for-testing

app_path="$project_root/build/SimulatorDerivedData/Build/Products/Debug-iphonesimulator/VehicleBLE.app"
# On Simulator the iOS entitlements may live in a Mach-O section, while the
# ad-hoc macOS code signature has different entitlements. Record both sources.
/usr/bin/codesign --display --verbose=2 "$app_path" > "$run_dir/codesign-summary.txt" 2>&1
/usr/bin/codesign --display --entitlements - --xml "$app_path" \
    > "$run_dir/signature-entitlements.plist" 2> "$run_dir/codesign-entitlements.log" || true
python3 - "$app_path" "$run_dir" <<'PY'
import json
import plistlib
import struct
import sys
from pathlib import Path

app, output = map(Path, sys.argv[1:])
info = plistlib.loads((app / 'Info.plist').read_bytes())
expected = 'SIMULATOR0.' + info['CFBundleIdentifier']
binary = (app / info['CFBundleExecutable']).read_bytes()
records = []

def record(source, data):
    try:
        values = plistlib.loads(data.rstrip(b'\0'))
    except Exception:
        return
    app_id = values.get('application-identifier')
    groups = values.get('keychain-access-groups', [])
    records.append({'source': source, 'application-identifier': app_id,
                    'keychain-access-groups': groups,
                    'expectedSimulatorIdentity': app_id == expected and expected in groups})

record('code signature', (output / 'signature-entitlements.plist').read_bytes())
def inspect_slice(data, label):
    if data[:4] not in (b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf'):
        return
    endian = '<' if data[:4] == b'\xcf\xfa\xed\xfe' else '>'
    count = struct.unpack_from(endian + 'I', data, 16)[0]
    offset = 32
    for _ in range(count):
        command, size = struct.unpack_from(endian + 'II', data, offset)
        if command == 0x19:  # LC_SEGMENT_64
            sections = struct.unpack_from(endian + 'I', data, offset + 64)[0]
            for index in range(sections):
                section = offset + 72 + index * 80
                name = data[section:section + 16].split(b'\0', 1)[0]
                segment = data[section + 16:section + 32].split(b'\0', 1)[0]
                if segment == b'__TEXT' and name == b'__entitlements':
                    length = struct.unpack_from(endian + 'Q', data, section + 40)[0]
                    start = struct.unpack_from(endian + 'I', data, section + 48)[0]
                    contents = data[start:start + length]
                    (output / ('simulated-entitlements-' + label + '.plist')).write_bytes(contents.rstrip(b'\0'))
                    record('Mach-O __TEXT,__entitlements ' + label, contents)
        offset += size

fat_formats = {b'\xca\xfe\xba\xbe': ('>', False), b'\xbe\xba\xfe\xca': ('<', False),
               b'\xca\xfe\xba\xbf': ('>', True), b'\xbf\xba\xfe\xca': ('<', True)}
if binary[:4] in fat_formats:
    endian, wide = fat_formats[binary[:4]]
    count = struct.unpack_from(endian + 'I', binary, 4)[0]
    for index in range(count):
        position = 8 + index * (32 if wide else 20)
        start, size = struct.unpack_from(endian + ('QQ' if wide else 'II'), binary, position + 8)
        inspect_slice(binary[start:start + size], str(index))
else:
    inspect_slice(binary, '0')
report = {'expectedSimulatorApplicationIdentifier': expected, 'entitlementSources': records,
          'confirmedInSignatureOrXMLSection': any(item['expectedSimulatorIdentity'] for item in records)}
(output / 'simulator-signing-check.json').write_text(json.dumps(report, indent=2) + '\n')
if report['confirmedInSignatureOrXMLSection']:
    print('Confirmed test-only App ID and Keychain group in the built simulator app.')
else:
    # New Xcode versions may use only a DER section. The real save/relaunch UI
    # assertions below remain the definitive check; preserve diagnostics either way.
    print('Warning: test identity not found in signature/XML section; see signing diagnostics.')
PY

xcodebuild "${build_arguments[@]}" \
    -resultBundlePath "$run_dir/BindingImport.xcresult" test-without-building

echo "PASS: synthetic JSON paste import, success alert and persisted binding UI on iPhone Air."
echo "This does not verify selecting a real file from an iPhone Files provider."
