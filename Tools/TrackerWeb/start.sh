#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
cache="$PWD/research/cache/web"
mkdir -p "$cache"
export CLANG_MODULE_CACHE_PATH="$cache/modules"
swift build --package-path Tools/TrackerEval --disable-sandbox -c release --scratch-path "$cache/build"
exec python3 -B Tools/TrackerWeb/server.py
