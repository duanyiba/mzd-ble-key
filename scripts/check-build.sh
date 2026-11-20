#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "请在已安装 Xcode 和 iOS Simulator SDK 的 Mac 上运行此脚本。" >&2
    exit 1
fi

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
xcodebuild \
    -project "$project_root/VehicleBLE.xcodeproj" \
    -scheme VehicleBLE \
    -configuration Debug \
    -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$project_root/build/SimulatorDerivedData" \
    CODE_SIGNING_ALLOWED=NO \
    build

echo "模拟器编译完成。此检查不验证真实蓝牙功能；请继续在 iPhone 和实际模块上测试。"
