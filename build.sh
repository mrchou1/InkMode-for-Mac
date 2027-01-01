#!/usr/bin/env bash
# InkMode 一键编译打包脚本
# 产物：InkMode.app（原生 AppKit 菜单栏应用，无第三方依赖）+ build/InkMode（裸可执行，支持 --selftest/--probe）
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="InkMode"
BUILD_DIR="build"
# clang 模块缓存放在工作区，避免受限环境写系统临时目录失败
export CLANG_MODULE_CACHE_PATH="$PWD/$BUILD_DIR/ModuleCache"
mkdir -p "$BUILD_DIR/ModuleCache"

echo "==> [1/6] 检查编译器"
command -v swiftc >/dev/null 2>&1 || { echo "错误：未找到 swiftc，请先 xcode-select --install"; exit 1; }
echo "    $(swiftc --version | head -1)"

echo "==> [2/6] 编译 Swift 源码（-O、单模块、最低 macOS 14）"
swiftc -O -whole-module-optimization -swift-version 5 \
  -target arm64-apple-macosx14.0 \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  -Xcc -fmodules-cache-path="$BUILD_DIR/ModuleCache" \
  Sources/*.swift -o "$BUILD_DIR/$APP_NAME" 2>&1 | tee "$BUILD_DIR/compile.log"
grep -q "error:" "$BUILD_DIR/compile.log" && { echo "编译失败，详见 $BUILD_DIR/compile.log"; exit 1; } || true
strip "$BUILD_DIR/$APP_NAME" 2>/dev/null || true

echo "==> [3/6] 运行自检（--selftest）"
"$BUILD_DIR/$APP_NAME" --selftest

echo "==> [4/6] 组装 .app 包"
rm -rf "$APP_NAME.app"
mkdir -p "$APP_NAME.app/Contents/MacOS"
cp "$BUILD_DIR/$APP_NAME" "$APP_NAME.app/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP_NAME.app/Contents/Info.plist"
chmod 644 "$APP_NAME.app/Contents/Info.plist"
printf 'APPL????' > "$APP_NAME.app/Contents/PkgInfo"

echo "==> [5/6] Ad-hoc 签名"
codesign --force --sign - "$APP_NAME.app" 2>/dev/null || echo "    （跳过签名）"

echo "==> [6/6] 离屏渲染设置面板（QC 截图）"
"$BUILD_DIR/$APP_NAME" --render-ui "$BUILD_DIR/ui.png" || true

echo ""
echo "✅ 构建完成"
echo "   可执行文件 : $(du -h "$BUILD_DIR/$APP_NAME" | cut -f1)"
echo "   $APP_NAME.app : $(du -sh "$APP_NAME.app" | cut -f1)"
echo ""
echo "   启动：open $APP_NAME.app      菜单栏出现 ◐ 图标，点击打开面板"
echo "   快捷键：⌃⌥⌘E 墨水屏 · ⌃⌥⌘R 阅读模式 · ⌃⌥⌘0 关闭"
