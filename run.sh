#!/bin/sh
# 构建「琉璃」（release），打包为 .app 并打开。
#   ./run.sh                       build and open
#   ./run.sh --selftest            extra arguments go to the app (output in $TMPDIR/liuli.log)
#   ./run.sh --build-only          only build the bundle
#   .build/liuli help              命令行（应用包内的 Contents/Resources/liuli）
set -e
cd "$(dirname "$0")"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Liuli"
APP=".build/Liuli.app"
mkdir -p "$APP/Contents/MacOS"
# Removed first, then copied: a new file, not the running app's (or helper's) overwritten in place (--build-only while
# Vitro runs from this bundle).
rm -f "$APP/Contents/MacOS/Liuli"
cp "$BIN" "$APP/Contents/MacOS/Liuli"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# 应用图标：Resources/AppIcon.icon 是 Icon Composer 文稿；actool 把它编译为 Assets.car 和 AppIcon.icns。
# 使用绝对路径：actool 的辅助程序会用自身的工作目录解析相对路径。
mkdir -p "$APP/Contents/Resources"
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist "${TMPDIR:-/tmp}/liuli-icon.plist" \
    >/dev/null || echo "run.sh: actool could not compile Resources/AppIcon.icon" >&2
# 命令行（liuli help）：与资源放在一起的脚本（Contents/MacOS/liuli 在大小写不敏感的磁盘上会和 Liuli 冲突），
# 并创建指向它的 .build/liuli。
cp Resources/liuli "$APP/Contents/Resources/liuli"
chmod +x "$APP/Contents/Resources/liuli"
ln -sf "$PWD/$APP/Contents/Resources/liuli" .build/liuli
# The app-icons agent skill （liuli skill install）, replaced as a whole so removed files do not linger.
rm -rf "$APP/Contents/Resources/Skills"
mkdir -p "$APP/Contents/Resources/Skills"
cp -R Skills/app-icons "$APP/Contents/Resources/Skills/app-icons"
find "$APP/Contents/Resources/Skills" -name .DS_Store -delete
# iOS 模拟器玻璃辅助工具（SimGlass/）：需要 Xcode 的 iOS Simulator SDK，没有则无法使用 iOS 预设。
if SimGlass/build.sh "$PWD/.build/simglass"; then
  mkdir -p "$APP/Contents/Helpers"
  for f in vitro-simglass-host vitro-simglass vitro-simglass-shim.dylib; do
    rm -f "$APP/Contents/Helpers/$f"
    cp ".build/simglass/$f" "$APP/Contents/Helpers/$f"
    codesign --force --sign - "$APP/Contents/Helpers/$f" >/dev/null 2>&1
  done
else
  echo "run.sh: the iOS simulator glass helper did not build (Xcode's iOS SDK?): no iOS presets" >&2
fi
codesign --force --sign - "$APP" >/dev/null 2>&1
[ "$1" = "--build-only" ] && { echo "$PWD/$APP"; exit 0; }
pkill -x Liuli 2>/dev/null || true
# 日志写入 $TMPDIR：LaunchServices 拒绝把输出重定向到此外部卷。
LOG="${TMPDIR:-/tmp}/liuli.log"
rm -f "$LOG"
open -n "$APP" --stdout "$LOG" --stderr "$LOG" --args "$@"
# 从后台 shell 打开的 app 在 macOS 27 上不一定自动激活，而 SwiftUI 只在应用激活后才创建窗口。
# 第二次 open 会激活正在运行的实例。
sleep 0.5
open "$APP"
