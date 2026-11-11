#!/bin/bash
# 构建真机 Release 包并生成安装用 IPA。使用本机 Xcode 账户的 Apple Development 签名。
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
delivery_dir="${1:-$project_root/delivery/device}"
derived_dir="${XIAOXIAN_DERIVED_DATA:-$project_root/build/device}"
team="${XIAOXIAN_DEVELOPMENT_TEAM:-6W54BA2ZMY}"
cd "$project_root"
xcodegen generate
xcodebuild -project XiaoXian.xcodeproj -scheme XiaoXian -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_dir" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic build

app_path="$derived_dir/Build/Products/Release-iphoneos/XiaoXian.app"
# 真机包必须带开发者签名，不能是仅有 ad-hoc/链接器签名的包。
codesign --verify --deep --strict "$app_path"
codesign -dvv "$app_path" 2>&1 | grep -E '^Authority=Apple Development:' > /dev/null
[[ -f "$app_path/embedded.mobileprovision" ]] || { echo "missing embedded.mobileprovision" >&2; exit 1; }

stage="$(mktemp -d "${TMPDIR:-/tmp}/xiaoxian-ipa.XXXXXX")"
trap 'rm -r "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app_path" "$stage/Payload/XiaoXian.app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$stage/Payload/XiaoXian.app/Info.plist")"
[[ "$bundle_id" == "cn.xiaoxian.parent.app" ]] || { echo "unexpected bundle id: $bundle_id" >&2; exit 1; }

mkdir -p "$delivery_dir"
ditto -c -k --norsrc --keepParent "$stage/Payload" "$delivery_dir/XiaoXian-device.ipa"
( cd "$delivery_dir" && shasum -a 256 XiaoXian-device.ipa > SHA256SUMS )
echo "Device IPA: $delivery_dir/XiaoXian-device.ipa"