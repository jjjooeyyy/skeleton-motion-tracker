#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
sh Tools/TrackerWeb/build.sh
exec python3 -B Tools/TrackerWeb/server.py
