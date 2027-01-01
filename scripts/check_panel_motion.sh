#!/bin/bash
# macOS 桌面会话内运行。仅建立未显示的面板，不发送鼠标事件。
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
swift build --disable-sandbox --target TokenNotchCore
bin="$(swift build --disable-sandbox --show-bin-path)"
check="$PWD/.build/panel-motion"
mkdir -p "$check"
core_objs=()
for f in Sources/TokenNotchCore/*.swift; do
  obj="$bin/TokenNotchCore.build/$(basename "$f").o"
  if [ -f "$obj" ]; then
    core_objs+=("$obj")
  fi
done
swiftc -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$CLANG_MODULE_CACHE_PATH" -I "$bin" -I "$bin/Modules" \
  scripts/PanelMotionChecks.swift \
  Sources/TokenNotchApp/{AppViewModel,BrandIconView,UsageBrandMarks,EdgePanelController,NotchOverlayView,PanelReveal,RingView}.swift \
  "${core_objs[@]}" -o "$check/PanelMotionChecks"
"$check/PanelMotionChecks"
