#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
delivery_dir="${1:-$project_root/delivery/simulator}"
derived_dir="${XIAOXIAN_DERIVED_DATA:-/tmp/xiaoxian-delivery-derived}"
cd "$project_root"
xcodegen generate
xcodebuild -project XiaoXian.xcodeproj -scheme XiaoXian -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived_dir" CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build
app_path="$derived_dir/Build/Products/Debug-iphonesimulator/XiaoXian.app"
# Reject linker-only signatures: Keychain requires a fully signed simulator app.
codesign --verify --deep --strict "$app_path"
mkdir -p "$delivery_dir"
ditto -c -k --sequesterRsrc --keepParent "$derived_dir/Build/Products/Debug-iphonesimulator/XiaoXian.app" "$delivery_dir/XiaoXian-simulator.zip"
shasum -a 256 "$delivery_dir/XiaoXian-simulator.zip" > "$delivery_dir/SHA256SUMS"
echo "Simulator archive: $delivery_dir/XiaoXian-simulator.zip"
