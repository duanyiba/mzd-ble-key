#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "请在已安装 Xcode 和 iOS SDK 的 Mac 或 macOS 构建机上运行此脚本。" >&2
    exit 1
fi
if ! xcrun --find xcodebuild >/dev/null 2>&1; then
    echo "找不到 Xcode，请选择完整 Xcode 的 Developer 目录后重试。" >&2
    exit 1
fi

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
build_root="$project_root/build"
export_path="$build_root/UnsignedExport"
mkdir -p "$build_root" "$export_path"

# A fresh staging directory prevents files from a previous build entering the IPA.
# It is retained locally so this script never recursively deletes a computed path.
stage_path="$(mktemp -d "$build_root/unsigned-stage.XXXXXX")"
products_path="$stage_path/Products"

xcodebuild \
    -project "$project_root/VehicleBLE.xcodeproj" \
    -scheme VehicleBLE \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$build_root/UnsignedDerivedData" \
    "CONFIGURATION_BUILD_DIR=$products_path" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY= \
    DEVELOPMENT_TEAM= \
    build

app_path="$products_path/VehicleBLE.app"
if [[ ! -d "$app_path" || ! -f "$app_path/VehicleBLE" ]]; then
    echo "没有找到完整的 VehicleBLE.app；未生成 IPA。" >&2
    exit 1
fi
/usr/bin/plutil -lint "$app_path/Info.plist"

mkdir -p "$stage_path/Payload"
/usr/bin/ditto "$app_path" "$stage_path/Payload/VehicleBLE.app"
staged_ipa="$stage_path/VehicleBLE-unsigned.ipa"
/usr/bin/ditto -c -k --keepParent "$stage_path/Payload" "$staged_ipa"
/usr/bin/unzip -tq "$staged_ipa"

{
    echo "VehicleBLE unsigned device build"
    echo "Built at (UTC): $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "Signing: disabled; no certificate or provisioning profile supplied."
    echo "This IPA is NOT installable on a normal iPhone until correctly signed and provisioned."
    echo "A successful build does not verify Bluetooth communication or physical vehicle actions."
    echo ""
    xcodebuild -version
    echo "iOS SDK: $(xcrun --sdk iphoneos --show-sdk-version)"
} > "$stage_path/BUILD-INFO.txt"

# Replace public outputs only after this run built and packaged successfully.
mv -f "$staged_ipa" "$export_path/VehicleBLE-unsigned.ipa"
mv -f "$stage_path/BUILD-INFO.txt" "$export_path/BUILD-INFO.txt"
(
    cd "$export_path"
    /usr/bin/shasum -a 256 VehicleBLE-unsigned.ipa > SHA256SUMS.txt
)

echo "已生成未签名包：$export_path/VehicleBLE-unsigned.ipa"
echo "此包尚不能直接安装；需要适用于目标 iPhone 的签名和描述文件。"
echo "临时构建目录：$stage_path"
