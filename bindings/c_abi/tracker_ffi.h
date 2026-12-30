#ifndef SKELETON_MOTION_TRACKER_FFI_H
#define SKELETON_MOTION_TRACKER_FFI_H

#include <stdint.h>

#if defined(_WIN32)
#define ST_FFI_API __declspec(dllexport)
#elif defined(__EMSCRIPTEN__)
#include <emscripten/emscripten.h>
#define ST_FFI_API EMSCRIPTEN_KEEPALIVE
#else
#define ST_FFI_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Flat ABI-safe C FFI layer over TrackerCore, ActivityDetector, and RepCounter.
// Shared by Python (ctypes) and WebAssembly (Emscripten) bindings without exposing
// architecture-dependent struct layouts.

ST_FFI_API int32_t st_ffi_joint_count(void);
ST_FFI_API int32_t st_ffi_landmark_count(void);
ST_FFI_API double st_ffi_loss_grace(void);

// --- SubjectTracker ---
ST_FFI_API void *st_ffi_tracker_create(void);
ST_FFI_API void st_ffi_tracker_destroy(void *handle);
ST_FFI_API void st_ffi_tracker_reset(void *handle);

// detections_present: [count] uint32 bitmasks of present joints (bits 0..18)
// detections_xyz:     [count * 19 * 3] doubles (x, y, confidence per joint)
// required:           [required_count] uint32 side-relative landmark ids (0..5)
// crop4, interior4:   [4] doubles (x, y, width, height)
// out_meta7:          [7] int32: [state, reason, detection_index, usable, complete, swapped, suspect_bends]
//                     state: 0=searching, 1=acquired, 2=tracking, 3=withheld, 4=lost
// out_lock_id:        [1] double (exact integer lock generation, 0 when unlocked)
// out_pose_present:   [1] uint32 (bitmask of corrected pose joints when detection_index >= 0)
// out_pose_xyz:       [19 * 3] doubles (corrected pose x, y, confidence)
// Returns detection_index (>= 0) or -1 on miss.
ST_FFI_API int32_t st_ffi_tracker_track(
    void *handle,
    const uint32_t *detections_present,
    const double *detections_xyz,
    int32_t count,
    double width,
    double height,
    double timestamp,
    const uint32_t *required,
    int32_t required_count,
    const double *crop4,
    const double *interior4,
    double now,
    int32_t *out_meta7,
    double *out_lock_id,
    uint32_t *out_pose_present,
    double *out_pose_xyz);

// --- ActivityDetector ---
// Batch classification over `count` frames.
// timestamps:    [count] doubles
// lock_ids:      [count] doubles (0 = unlocked)
// presents:      [count] uint32 bitmasks
// suspect_bends: [count] uint32 bitmasks
// joints_xyz:    [count * 19 * 3] doubles (x, y, confidence)
// out_result4:   [4] int32: [kind, primary_landmark, sides, window_frames]
ST_FFI_API void st_ffi_activity_classify(
    const double *timestamps,
    const double *lock_ids,
    const uint32_t *presents,
    const uint32_t *suspect_bends,
    const double *joints_xyz,
    int32_t count,
    double width,
    double height,
    int32_t *out_result4);

ST_FFI_API void *st_ffi_activity_stream_create(double window_duration, double max_gap, int32_t max_frames);
ST_FFI_API void st_ffi_activity_stream_destroy(void *handle);
ST_FFI_API void st_ffi_activity_stream_reset(void *handle);

// Feed one frame into the sliding-window activity detector.
// joints_xyz:  [19 * 3] doubles (x, y, confidence)
// out_result4: [4] int32: [kind, primary_landmark, sides, window_frames]
ST_FFI_API void st_ffi_activity_stream_update(
    void *handle,
    double width,
    double height,
    double timestamp,
    double lock_id,
    uint32_t present,
    uint32_t suspect_bends,
    const double *joints_xyz,
    int32_t acquired,
    int32_t *out_result4);

// --- Occlusion-Aware RepCounter ---
ST_FFI_API void *st_ffi_rep_create(
    int32_t activity_kind,
    double max_gap,
    double max_occlusion_duration,
    double min_rep_duration,
    uint32_t min_dwell_frames,
    uint32_t allowed_sides);
// Flat declarative custom rule arguments:
// joints6:  [6] uint32: [leftA, leftB, leftC, rightA, rightB, rightC] (use 19 / ST_JOINT_COUNT to disable a side)
// suspect2: [2] uint32: [leftSuspectMask, rightSuspectMask]
// angles5:  [5] double: [readyAngleDeg, enterApproachDeg (NaN=mid), peakAngleDeg, exitPeakDeg (NaN=mid), minRomDeg]
// combine_mode: 0=min, 1=mean, 2=max
ST_FFI_API int32_t st_ffi_rep_validate_rule(
    const uint32_t *joints6,
    const uint32_t *suspect2,
    int32_t inverted,
    const double *angles5,
    int32_t combine_mode,
    uint32_t rule_allowed_sides);
ST_FFI_API int32_t st_ffi_rep_rule_for_activity(
    int32_t activity_kind,
    uint32_t *out_joints6,
    uint32_t *out_suspect2,
    int32_t *out_inverted,
    double *out_angles5,
    int32_t *out_combine_mode,
    uint32_t *out_rule_allowed_sides);
ST_FFI_API void *st_ffi_rep_create_custom(
    const uint32_t *joints6,
    const uint32_t *suspect2,
    int32_t inverted,
    const double *angles5,
    int32_t combine_mode,
    uint32_t rule_allowed_sides,
    double max_gap,
    double max_occlusion_duration,
    double min_rep_duration,
    uint32_t min_dwell_frames,
    uint32_t allowed_sides);
ST_FFI_API int32_t st_ffi_rep_set_custom_rule(
    void *handle,
    const uint32_t *joints6,
    const uint32_t *suspect2,
    int32_t inverted,
    const double *angles5,
    int32_t combine_mode,
    uint32_t rule_allowed_sides);
ST_FFI_API void st_ffi_rep_destroy(void *handle);
ST_FFI_API void st_ffi_rep_reset(void *handle);
ST_FFI_API void st_ffi_rep_set_activity(void *handle, int32_t activity_kind);

// Feed one frame into the occlusion-aware rep counter.
// joints_xyz:    [19 * 3] doubles (x, y, confidence)
// out_ints7:     [7] int32: [activity, phase, reps, just_completed, is_occluded, active_side, occluded_sides]
// out_doubles4:  [4] doubles: [active_angle_deg, last_rep_duration_sec, last_rep_min_angle_deg, last_rep_max_angle_deg]
ST_FFI_API void st_ffi_rep_update(
    void *handle,
    double width,
    double height,
    double timestamp,
    double lock_id,
    uint32_t present,
    uint32_t suspect_bends,
    const double *joints_xyz,
    int32_t acquired,
    int32_t *out_ints7,
    double *out_doubles4);

// --- Sport-Agnostic KinematicsAnalyzer ---
ST_FFI_API void *st_ffi_kinematics_create(
    double max_gap,
    double takeoff_lift_ratio,
    double landing_tolerance_ratio,
    double min_hip_lift_ratio,
    double min_airborne_sec,
    double max_airborne_sec);
ST_FFI_API void st_ffi_kinematics_destroy(void *handle);
ST_FFI_API void st_ffi_kinematics_reset(void *handle);

// Feed one frame into the sport-agnostic kinematics analyzer.
// out_ints4:     [4] int32: [valid_frame, is_airborne, just_landed, jump_count]
// out_doubles34: [34] double:
//   [0..7]   jointAnglesDeg (leftElbow, rightElbow, leftKnee, rightKnee, leftShoulder, rightShoulder, leftHip, rightHip)
//   [8..15]  jointVelocitiesDegPerSec
//   [16..19] pairAngleDiffDeg (elbow, knee, shoulder, hip)
//   [20..23] pairSymmetry (elbow, knee, shoulder, hip)
//   [24]     overallSymmetry
//   [25..27] comX, comY, torsoHeightPx
//   [28..30] comVxTorsoPerSec, comVyTorsoPerSec, comSpeedTorsoPerSec
//   [31..33] currentAirborneSec, lastAirborneSec, lastJumpHeightMeters
ST_FFI_API void st_ffi_kinematics_update(
    void *handle,
    double width,
    double height,
    double timestamp,
    double lock_id,
    uint32_t present,
    uint32_t suspect_bends,
    const double *joints_xyz,
    int32_t acquired,
    int32_t *out_ints4,
    double *out_doubles34);

#ifdef __cplusplus
}
#endif
#endif
