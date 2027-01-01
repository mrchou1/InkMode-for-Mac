#!/usr/bin/env bash
# DisplayModePoC 编译脚本（clang 模块缓存放在工作区，避免沙箱/权限问题）
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
swiftc -O -swift-version 5 -module-cache-path build/ModuleCache \
  -Xcc -fmodules-cache-path="$PWD/build/ModuleCache" \
  displaymode.swift -o build/displaymode
echo "✅ build/displaymode   （运行 ./build/displaymode demo 可依次观看全部模式）"
