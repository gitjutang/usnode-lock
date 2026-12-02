#!/bin/bash
# 卸载 US Node Lock（默认 ~/Applications/USNodeLock）
set -uo pipefail
PREFIX="${1:-$HOME/Applications/USNodeLock}"
launchctl bootout "gui/$(id -u)/com.usnode.traffic" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/com.usnode.trafficbar" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.usnode.traffic.plist" \
      "$HOME/Library/LaunchAgents/com.usnode.trafficbar.plist"
/usr/bin/osascript -e 'quit app "流量菜单"' >/dev/null 2>&1 || true
rm -rf "$PREFIX"
echo "已卸载：$PREFIX"
echo "配置文件仍保留：$HOME/.config/usnode-lock/config.json（如不再使用可自行删除）"
