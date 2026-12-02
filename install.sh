#!/bin/bash
# US Node Lock 安装脚本
#   用法：bash install.sh [--agents] [--prefix DIR]
#   --agents   同时安装每小时流量检查（低量通知）
#   --prefix   安装目录，默认 ~/Applications/USNodeLock
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
PREFIX="$HOME/Applications/USNodeLock"
WITH_AGENTS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --agents) WITH_AGENTS=1; shift;;
    --prefix) PREFIX="$2"; shift 2;;
    *) echo "未知参数：$1"; exit 1;;
  esac
done

echo "安装到：$PREFIX"
mkdir -p "$PREFIX"
cp "$SRC/us_node_lock.py" "$PREFIX/"
cp "$SRC/TrafficBar.swift" "$PREFIX/" 2>/dev/null || true
chmod +x "$PREFIX/us_node_lock.py"

# 1) 锁定 App（shell 包）
APP="$PREFIX/美国专线锁定.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>app.sh</string>
  <key>CFBundleIdentifier</key><string>com.usnode.lock</string>
  <key>CFBundleName</key><string>美国专线锁定</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
</dict></plist>
PL
cat > "$APP/Contents/MacOS/app.sh" <<'SH'
#!/bin/bash
DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
PY=/usr/bin/python3; [ -x "$PY" ] || PY="$(command -v python3)"
OUT=$("$PY" "$DIR/us_node_lock.py" 2>&1); CODE=$?
osascript -e "display notification \"$(echo "$OUT" | sed -n '1p')\" with title \"美国专线锁定\"" >/dev/null 2>&1
if [ "$CODE" -ge 2 ]; then ICON=stop; elif [ "$CODE" -eq 1 ]; then ICON=caution; else ICON=note; fi
osascript <<AS >/dev/null 2>&1
display dialog "$(echo "$OUT" | sed 's/"/\\"/g')" with title "美国专线锁定" buttons {"好"} default button "好" with icon $ICON
AS
exit 0
SH
chmod +x "$APP/Contents/MacOS/app.sh"

# 2) 菜单栏 App（需要 Xcode Command Line Tools）
MENU="$PREFIX/流量菜单.app"
if xcrun --find swiftc >/dev/null 2>&1; then
  mkdir -p "$MENU/Contents/MacOS"
  cat > "$MENU/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>TrafficBar</string>
  <key>CFBundleIdentifier</key><string>com.usnode.trafficbar</string>
  <key>CFBundleName</key><string>流量菜单</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PL
  echo "编译菜单栏 App…"
  xcrun swiftc -O "$SRC/TrafficBar.swift" -o "$MENU/Contents/MacOS/TrafficBar" -framework Cocoa
else
  echo "跳过菜单栏 App：未安装 Xcode Command Line Tools（xcode-select --install 后可重跑）"
fi

# 3) 可选：每小时流量检查
if [ "$WITH_AGENTS" = "1" ]; then
  PLIST="$HOME/Library/LaunchAgents/com.usnode.traffic.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.usnode.traffic</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/python3</string>
    <string>$PREFIX/us_node_lock.py</string>
    <string>--monitor</string>
  </array>
  <key>StartInterval</key><integer>3600</integer>
  <key>RunAtLoad</key><true/>
</dict></plist>
PL
  launchctl bootout "gui/$(id -u)/com.usnode.traffic" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "已安装流量检查（每小时）"
fi

# 4) 首次自动探测并写配置
/usr/bin/python3 "$PREFIX/us_node_lock.py" --init >/dev/null 2>&1 || true

echo
echo "完成。"
echo "  锁定：open \"$APP\""
echo "  菜单栏：open \"$MENU\""
echo "  命令行：/usr/bin/python3 \"$PREFIX/us_node_lock.py\""
