#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 ]]; then
  echo 'Usage: install-simulator.sh /path/XiaoXian-simulator.zip [simulator-UDID]' >&2
  exit 2
fi
archive="$1"
device="${2:-4696FAEB-697E-4405-A4B9-A93F8F1BDE14}"
install_stage="$(mktemp -d "${TMPDIR:-/tmp}/xiaoxian-install.XXXXXX")"
trap 'rm -r "$install_stage"' EXIT
ditto -x -k "$archive" "$install_stage"
/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$install_stage/XiaoXian.app/Info.plist" | \
  /usr/bin/awk '$0 != "cn.xiaoxian.parent.app" { exit 1 }'
xcrun simctl install "$device" "$install_stage/XiaoXian.app"
xcrun simctl launch "$device" cn.xiaoxian.parent.app
