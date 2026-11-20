#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "请在已安装 Xcode 的 Mac 上运行此脚本。" >&2
    exit 1
fi

if [[ $# -ne 1 ]]; then
    echo "用法：TEAM_ID=你的团队ID BUNDLE_ID=你的BundleID bash scripts/build-ipa.sh /完整路径/ExportOptions.plist" >&2
    echo "ExportOptions.plist 使用当前 Xcode 导出向导生成的文件，证书和私钥保留在你的 Mac 上。" >&2
    exit 1
fi

: "${TEAM_ID:?请设置 Apple Developer 团队 TEAM_ID}"
: "${BUNDLE_ID:?请设置你拥有的唯一 BUNDLE_ID，例如 com.yourname.vehicleble}"

if [[ ! "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "TEAM_ID 应为 10 位大写字母或数字。" >&2
    exit 1
fi
if [[ ! "$BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then
    echo "BUNDLE_ID 格式不正确。" >&2
    exit 1
fi
if [[ ! -f "$1" ]]; then
    echo "找不到 ExportOptions.plist：$1" >&2
    exit 1
fi

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export_options="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
archive_path="$project_root/build/VehicleBLE.xcarchive"
export_path="$project_root/build/Export"

/usr/bin/plutil -lint "$export_options"

xcodebuild \
    -project "$project_root/VehicleBLE.xcodeproj" \
    -scheme VehicleBLE \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive_path" \
    -derivedDataPath "$project_root/build/DeviceDerivedData" \
    -allowProvisioningUpdates \
    "DEVELOPMENT_TEAM=$TEAM_ID" \
    "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" \
    CODE_SIGN_STYLE=Automatic \
    archive

xcodebuild \
    -exportArchive \
    -archivePath "$archive_path" \
    -exportPath "$export_path" \
    -exportOptionsPlist "$export_options" \
    -allowProvisioningUpdates

echo "导出完成：$export_path"
echo "已接入车辆鉴权及开锁/上锁；编译签名成功不等于实车验证通过。请在注册的 iPhone 和实际模块上验证。"
