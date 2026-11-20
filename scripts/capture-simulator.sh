#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "此截图脚本需要安装完整 Xcode 的 macOS。" >&2
    exit 1
fi

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app_path="$project_root/build/SimulatorDerivedData/Build/Products/Debug-iphonesimulator/VehicleBLE.app"
capture_dir="$project_root/build/SimulatorScreenshots"
mkdir -p "$capture_dir"

if [[ ! -d "$app_path" ]]; then
    echo "找不到模拟器 App，请先运行 bash scripts/check-build.sh。" >&2
    exit 1
fi
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist")"
device_type='com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation'

# Use the installed tools as the source of truth; do not download a runtime.
xcrun simctl list devicetypes --json > "$capture_dir/device-types.json"
xcrun simctl list runtimes --json > "$capture_dir/runtimes.json"
xcrun simctl list devices available --json > "$capture_dir/available-devices.json"
runtime_id="$(python3 - "$capture_dir" "$device_type" <<'PY'
import json
import re
import sys
from pathlib import Path

folder = Path(sys.argv[1])
device_type = sys.argv[2]
types = json.loads((folder / 'device-types.json').read_text())['devicetypes']
if not any(item['identifier'] == device_type for item in types):
    raise SystemExit('The selected Xcode has no iPhone SE (3rd generation) device type.')
runtimes = json.loads((folder / 'runtimes.json').read_text())['runtimes']
available = [item for item in runtimes
             if item.get('isAvailable')
             and '.SimRuntime.iOS-' in item['identifier']
             and int(item['version'].split('.')[0]) >= 16]
if not available:
    raise SystemExit('No available iOS 16 or newer Simulator runtime is installed.')
selected = max(available, key=lambda item: tuple(int(n) for n in re.findall(r'\d+', item['version'])))
(folder / 'selection.json').write_text(json.dumps({
    'deviceType': device_type,
    'runtime': selected['identifier'],
    'runtimeName': selected['name'],
    'viewportPoints': {'width': 375, 'height': 667},
    'expectedPixels': {'width': 750, 'height': 1334},
    'bindingImported': False,
}, indent=2) + '\n')
print(selected['identifier'])
PY
)"

# An isolated simulator avoids reusing a developer's installed app or Keychain.
simulator_id=''
cleanup() {
    if [[ -n "$simulator_id" ]]; then
        xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true
        xcrun simctl delete "$simulator_id" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT
simulator_id="$(xcrun simctl create "VehicleBLE SE3 layout $(date +%s)" "$device_type" "$runtime_id")"
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b
xcrun simctl ui "$simulator_id" appearance light
xcrun simctl install "$simulator_id" "$app_path"

# Grant only Bluetooth if this Xcode explicitly advertises that privacy service.
# Otherwise leave the OS permission prompt intact; do not change the app or TCC DB.
xcrun simctl help privacy > "$capture_dir/privacy-help.txt" 2>&1 || true
privacy_service="$(python3 - "$capture_dir/privacy-help.txt" <<'PY'
import re
import sys
from pathlib import Path
text = Path(sys.argv[1]).read_text(errors='replace')
match = re.search(r'^\s*(bluetooth(?:-always)?)(?::|\s|$)', text, flags=re.MULTILINE)
print(match.group(1) if match else '')
PY
)"
privacy_note='Bluetooth privacy service is not advertised; a system prompt may cover the app.'
if [[ -n "$privacy_service" ]]; then
    if xcrun simctl privacy "$simulator_id" grant "$privacy_service" "$bundle_id"; then
        privacy_note="Granted $privacy_service in this temporary simulator only."
    else
        privacy_note='Bluetooth permission pregrant failed; a system prompt may cover the app.'
    fi
fi

xcrun simctl launch "$simulator_id" "$bundle_id"
# Allow SwiftUI's first layout and system permission presentation to settle.
sleep 5
xcrun simctl io "$simulator_id" screenshot "$capture_dir/home-se3-375x667.png"
image_size="$(/usr/bin/sips -g pixelWidth -g pixelHeight "$capture_dir/home-se3-375x667.png")"
printf '%s\n' "$image_size" > "$capture_dir/image-size.txt"
if ! printf '%s\n' "$image_size" | /usr/bin/grep -q 'pixelWidth: 750' || \
   ! printf '%s\n' "$image_size" | /usr/bin/grep -q 'pixelHeight: 1334'; then
    echo "截图尺寸与 SE3 竖屏的 750×1334 像素不符。" >&2
    exit 1
fi

{
    echo "iPhone SE (3rd generation): 375 x 667 points, 750 x 1334 pixels, portrait."
    echo "Runtime: $runtime_id"
    echo "Bundle: $bundle_id"
    echo "Binding: none imported; this is the real app's initial unbound state."
    echo "Privacy: $privacy_note"
    echo "Review home-se3-375x667.png visually for all seven control buttons on the first screen."
    echo "A screenshot of a permission prompt or SpringBoard is NOT a passing layout check."
    echo "Simulator screenshots do not test Bluetooth, vehicle actions or the Files picker."
    xcodebuild -version
} > "$capture_dir/CAPTURE-INFO.txt"
echo "模拟器截图已保存：$capture_dir/home-se3-375x667.png"
echo "$privacy_note"
