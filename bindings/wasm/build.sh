#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$SCRIPT_DIR/dist}"

if ! command -v em++ >/dev/null 2>&1; then
  echo "error: em++ (Emscripten) not found in PATH. Install emsdk or run via GitHub Actions CI." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"

em++ -O3 -std=c++17 \
  -I"$REPO_ROOT/Sources/TrackerCore/include" \
  -I"$REPO_ROOT/bindings/c_abi" \
  "$REPO_ROOT/Sources/TrackerCore/TrackerCore.cpp" \
  "$REPO_ROOT/Sources/TrackerCore/ActivityDetector.cpp" \
  "$REPO_ROOT/Sources/TrackerCore/RepCounter.cpp" \
  "$REPO_ROOT/Sources/TrackerCore/Kinematics.cpp" \
  "$REPO_ROOT/bindings/c_abi/tracker_ffi.cpp" \
  -sMODULARIZE=1 \
  -sEXPORT_ES6=1 \
  -sSINGLE_FILE=1 \
  -sALLOW_MEMORY_GROWTH=1 \
  -sENVIRONMENT=web,worker,node \
  -sEXPORTED_FUNCTIONS='["_malloc","_free","_st_ffi_joint_count","_st_ffi_landmark_count","_st_ffi_loss_grace","_st_ffi_tracker_create","_st_ffi_tracker_destroy","_st_ffi_tracker_reset","_st_ffi_tracker_track","_st_ffi_activity_classify","_st_ffi_activity_stream_create","_st_ffi_activity_stream_destroy","_st_ffi_activity_stream_reset","_st_ffi_activity_stream_update","_st_ffi_rep_create","_st_ffi_rep_validate_rule","_st_ffi_rep_rule_for_activity","_st_ffi_rep_create_custom","_st_ffi_rep_set_custom_rule","_st_ffi_rep_destroy","_st_ffi_rep_reset","_st_ffi_rep_set_activity","_st_ffi_rep_update","_st_ffi_kinematics_create","_st_ffi_kinematics_destroy","_st_ffi_kinematics_reset","_st_ffi_kinematics_update"]' \
  -sEXPORTED_RUNTIME_METHODS='["HEAPF64","HEAPU32","HEAP32"]' \
  -o "$OUT_DIR/tracker_core.mjs"

echo "Built $OUT_DIR/tracker_core.mjs"
