#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SRC="$ROOT/Tools/TrackerWeb"
DEST="$ROOT/docs/demo"

mkdir -p "$DEST"
for file in activity.js demo.js demo.css squat.json second.json third.json fourth.json fifth.json sixth.json; do
  cp "$SRC/$file" "$DEST/$file"
done
printf 'Synced static demo assets to %s\n' "$DEST"
