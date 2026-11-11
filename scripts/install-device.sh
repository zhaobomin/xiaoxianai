#!/bin/bash
# 把已签名的真机 IPA 覆盖安装到已配对并信任的 iPhone，然后启动。
# 覆盖安装保留相同 Bundle ID 的 App 容器；不卸载、不擦除本机数据。
set -euo pipefail
if [[ $# -lt 1 ]]; then
  echo "Usage: install-device.sh /path/XiaoXian-device.ipa [device-id]" >&2
  echo "device-id 使用 xcrun devicectl list devices 的 Identifier，默认取 XIAOXIAN_DEVICE_ID。" >&2
  exit 2
fi
archive="$1"
device="${2:-${XIAOXIAN_DEVICE_ID:-7876EE01-46BF-5347-BE88-52615B42D881}}"
install_stage="$(mktemp -d "${TMPDIR:-/tmp}/xiaoxian-install.XXXXXX")"
trap 'rm -r "$install_stage"' EXIT
ditto -x -k "$archive" "$install_stage"
app_path="$install_stage/Payload/XiaoXian.app"
[[ -d "$app_path" ]] || { echo "not an IPA with Payload/XiaoXian.app: $archive" >&2; exit 1; }
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app_path/Info.plist")"
[[ "$bundle_id" == "cn.xiaoxian.parent.app" ]] || { echo "unexpected bundle id: $bundle_id" >&2; exit 1; }
xcrun devicectl device install app --device "$device" "$app_path"
# 安装后立即启动，确认可执行文件能在设备上运行（锁屏或未信任时 devicectl 会报错）。
xcrun devicectl device process launch --device "$device" "$bundle_id"