#include "tracker_ffi.h"

#include "ActivityDetector.h"
#include "Kinematics.h"
#include "RepCounter.h"
#include "TrackerCore.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace {

struct TrackerState {
    STLock lock{};
    uint64_t generation = 0;
};

STFrame buildFrame(double width, double height, double timestamp,
                   uint32_t present, const double *joints_xyz) {
    STFrame frame{};
    frame.width = width;
    frame.height = height;
    frame.timestamp = timestamp;
    if (!joints_xyz) return frame;
    for (unsigned j = 0; j < ST_JOINT_COUNT; ++j) {
        if ((present & (1u << j)) == 0u) continue;
        const size_t base = static_cast<size_t>(j) * 3u;
        STSample s{};
        s.x = joints_xyz[base + 0];
        s.y = joints_xyz[base + 1];
        s.confidence = static_cast<float>(joints_xyz[base + 2]);
        st_set_sample(&frame, j, s);
    }
    return frame;
}

uint64_t toLockID(double v) {
    if (!std::isfinite(v) || v <= 0.0) return 0u;
    return static_cast<uint64_t>(v);
}

STActivityKind toActivityKind(int32_t raw) {
    if (raw < static_cast<int32_t>(ST_ACTIVITY_UNKNOWN) ||
        raw > static_cast<int32_t>(ST_ACTIVITY_JUMPING_JACK)) {
        return ST_ACTIVITY_UNKNOWN;
    }
    return static_cast<STActivityKind>(raw);
}

void writeActivityResult(const STActivityResult &r, int32_t *out4) {
    if (!out4) return;
    out4[0] = static_cast<int32_t>(r.kind);
    out4[1] = static_cast<int32_t>(r.primaryLandmark);
    out4[2] = static_cast<int32_t>(r.sides);
    out4[3] = static_cast<int32_t>(r.windowFrames);
}

bool unpackRuleSpec(const uint32_t *joints6,
                    const uint32_t *suspect2,
                    int32_t inverted,
                    const double *angles5,
                    int32_t combine_mode,
                    uint32_t rule_allowed_sides,
                    STRepRuleSpec &out) {
    if (!joints6 || !angles5) return false;
    out.leftA = joints6[0];
    out.leftB = joints6[1];
    out.leftC = joints6[2];
    out.rightA = joints6[3];
    out.rightB = joints6[4];
    out.rightC = joints6[5];
    out.leftSuspectMask = suspect2 ? suspect2[0] : 0u;
    out.rightSuspectMask = suspect2 ? suspect2[1] : 0u;
    out.inverted = inverted;
    out.readyAngleDeg = angles5[0];
    out.enterApproachDeg = angles5[1];
    out.peakAngleDeg = angles5[2];
    out.exitPeakDeg = angles5[3];
    out.minRomDeg = angles5[4];
    out.combineMode = combine_mode;
    out.allowedSides = rule_allowed_sides;
    return true;
}

} // namespace

extern "C" {

ST_FFI_API int32_t st_ffi_joint_count(void) {
    return static_cast<int32_t>(ST_JOINT_COUNT);
}

ST_FFI_API int32_t st_ffi_landmark_count(void) {
    return static_cast<int32_t>(ST_LANDMARK_COUNT);
}

ST_FFI_API double st_ffi_loss_grace(void) {
    return st_loss_grace();
}

// --- SubjectTracker ---

ST_FFI_API void *st_ffi_tracker_create(void) {
    auto *state = new TrackerState{};
    st_reset(&state->lock);
    return state;
}

ST_FFI_API void st_ffi_tracker_destroy(void *handle) {
    delete static_cast<TrackerState *>(handle);
}

ST_FFI_API void st_ffi_tracker_reset(void *handle) {
    if (!handle) return;
    auto *state = static_cast<TrackerState *>(handle);
    st_reset(&state->lock);
}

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
    double *out_pose_xyz) {
    if (!handle || !crop4 || !interior4 || count < 0 || required_count < 0) {
        if (out_meta7) {
            out_meta7[0] = 0;
            out_meta7[1] = static_cast<int32_t>(ST_INVALID_INPUT);
            out_meta7[2] = -1;
            out_meta7[3] = 0;
            out_meta7[4] = 0;
            out_meta7[5] = 0;
            out_meta7[6] = 0;
        }
        if (out_lock_id) *out_lock_id = 0.0;
        if (out_pose_present) *out_pose_present = 0u;
        return -1;
    }

    auto *state = static_cast<TrackerState *>(handle);
    const bool held = state->lock.matchedJoints != 0u;

    std::vector<STFrame> frames;
    frames.reserve(static_cast<size_t>(count));
    for (int32_t i = 0; i < count; ++i) {
        const uint32_t present = detections_present ? detections_present[i] : 0u;
        const double *xyz = detections_xyz
            ? (detections_xyz + static_cast<size_t>(i) * ST_JOINT_COUNT * 3u)
            : nullptr;
        frames.push_back(buildFrame(width, height, timestamp, present, xyz));
    }

    std::vector<unsigned> req;
    req.reserve(static_cast<size_t>(required_count));
    for (int32_t i = 0; i < required_count; ++i) {
        req.push_back(required ? static_cast<unsigned>(required[i]) : 0u);
    }

    const STRegion crop{crop4[0], crop4[1], crop4[2], crop4[3]};
    const STRegion interior{interior4[0], interior4[1], interior4[2], interior4[3]};

    STDecision decision{};
    const ptrdiff_t index = st_select_detailed(
        &state->lock,
        frames.empty() ? nullptr : frames.data(),
        frames.size(),
        req.empty() ? nullptr : req.data(),
        req.size(),
        crop,
        interior,
        now,
        &decision);

    const bool locked = state->lock.matchedJoints != 0u;
    if (!held && locked) {
        state->generation += 1u;
    }

    // 0=searching, 1=acquired, 2=tracking, 3=withheld, 4=lost
    int32_t trackState = 0;
    if (index >= 0) {
        trackState = held ? 2 : 1;
    } else if (locked) {
        trackState = 3;
    } else {
        trackState = held ? 4 : 0;
    }

    if (out_meta7) {
        out_meta7[0] = trackState;
        out_meta7[1] = static_cast<int32_t>(decision.reason);
        out_meta7[2] = static_cast<int32_t>(index);
        out_meta7[3] = decision.usable ? 1 : 0;
        out_meta7[4] = decision.complete ? 1 : 0;
        out_meta7[5] = decision.swapped ? 1 : 0;
        out_meta7[6] = static_cast<int32_t>(decision.suspectBends);
    }
    if (out_lock_id) {
        *out_lock_id = locked ? static_cast<double>(state->generation) : 0.0;
    }

    if (index >= 0) {
        if (out_pose_present) *out_pose_present = state->lock.previous.present;
        if (out_pose_xyz) {
            for (unsigned j = 0; j < ST_JOINT_COUNT; ++j) {
                const STSample s = st_get_sample(&state->lock.previous, j);
                const size_t base = static_cast<size_t>(j) * 3u;
                out_pose_xyz[base + 0] = s.x;
                out_pose_xyz[base + 1] = s.y;
                out_pose_xyz[base + 2] = static_cast<double>(s.confidence);
            }
        }
    } else {
        if (out_pose_present) *out_pose_present = 0u;
    }

    return static_cast<int32_t>(index);
}

// --- ActivityDetector ---

ST_FFI_API void st_ffi_activity_classify(
    const double *timestamps,
    const double *lock_ids,
    const uint32_t *presents,
    const uint32_t *suspect_bends,
    const double *joints_xyz,
    int32_t count,
    double width,
    double height,
    int32_t *out_result4) {
    if (count <= 0 || !timestamps || !lock_ids || !presents || !suspect_bends || !joints_xyz) {
        const STActivityResult empty{ST_ACTIVITY_UNKNOWN, ST_LANDMARK_COUNT, 0u, 0u};
        writeActivityResult(empty, out_result4);
        return;
    }
    std::vector<STActivitySample> samples(static_cast<size_t>(count));
    for (int32_t i = 0; i < count; ++i) {
        STActivitySample &s = samples[static_cast<size_t>(i)];
        s.frame = buildFrame(
            width, height, timestamps[i], presents[i],
            joints_xyz + static_cast<size_t>(i) * ST_JOINT_COUNT * 3u);
        s.lockID = toLockID(lock_ids[i]);
        s.suspectBends = suspect_bends[i];
    }
    const STActivityResult r = st_activity_classify(samples.data(), samples.size());
    writeActivityResult(r, out_result4);
}

ST_FFI_API void *st_ffi_activity_stream_create(double window_duration, double max_gap, int32_t max_frames) {
    auto *stream = new STActivityStream{};
    STActivityStreamConfig cfg = st_activity_stream_default_config();
    if (std::isfinite(window_duration) && window_duration > 0.0) cfg.windowDuration = window_duration;
    if (std::isfinite(max_gap) && max_gap > 0.0) cfg.maxGap = max_gap;
    if (max_frames > 0) cfg.maxFrames = static_cast<size_t>(max_frames);
    st_activity_stream_init(stream, &cfg);
    return stream;
}

ST_FFI_API void st_ffi_activity_stream_destroy(void *handle) {
    delete static_cast<STActivityStream *>(handle);
}

ST_FFI_API void st_ffi_activity_stream_reset(void *handle) {
    if (!handle) return;
    st_activity_stream_reset(static_cast<STActivityStream *>(handle));
}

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
    int32_t *out_result4) {
    if (!handle) {
        const STActivityResult empty{ST_ACTIVITY_UNKNOWN, ST_LANDMARK_COUNT, 0u, 0u};
        writeActivityResult(empty, out_result4);
        return;
    }
    STActivitySample sample{};
    sample.frame = buildFrame(width, height, timestamp, present, joints_xyz);
    sample.lockID = toLockID(lock_id);
    sample.suspectBends = suspect_bends;
    const STActivityResult r = st_activity_stream_update(
        static_cast<STActivityStream *>(handle), &sample, acquired != 0);
    writeActivityResult(r, out_result4);
}

// --- RepCounter ---

ST_FFI_API void *st_ffi_rep_create(
    int32_t activity_kind,
    double max_gap,
    double max_occlusion_duration,
    double min_rep_duration,
    uint32_t min_dwell_frames,
    uint32_t allowed_sides) {
    auto *counter = new STRepCounter{};
    STRepConfig cfg = st_rep_default_config();
    if (std::isfinite(max_gap) && max_gap > 0.0) cfg.maxGap = max_gap;
    if (std::isfinite(max_occlusion_duration) && max_occlusion_duration >= 0.0) {
        cfg.maxOcclusionDuration = max_occlusion_duration;
    }
    if (std::isfinite(min_rep_duration) && min_rep_duration >= 0.0) {
        cfg.minRepDuration = min_rep_duration;
    }
    if (min_dwell_frames > 0u) cfg.minDwellFrames = min_dwell_frames;
    cfg.allowedSides = allowed_sides;
    st_rep_init(counter, toActivityKind(activity_kind), &cfg);
    return counter;
}

ST_FFI_API int32_t st_ffi_rep_validate_rule(
    const uint32_t *joints6,
    const uint32_t *suspect2,
    int32_t inverted,
    const double *angles5,
    int32_t combine_mode,
    uint32_t rule_allowed_sides) {
    STRepRuleSpec rule{};
    if (!unpackRuleSpec(joints6, suspect2, inverted, angles5, combine_mode, rule_allowed_sides, rule)) {
        return 0;
    }
    return st_rep_validate_rule(&rule) ? 1 : 0;
}

ST_FFI_API int32_t st_ffi_rep_rule_for_activity(
    int32_t activity_kind,
    uint32_t *out_joints6,
    uint32_t *out_suspect2,
    int32_t *out_inverted,
    double *out_angles5,
    int32_t *out_combine_mode,
    uint32_t *out_rule_allowed_sides) {
    STRepRuleSpec rule{};
    if (!st_rep_rule_for_activity(toActivityKind(activity_kind), &rule)) return 0;
    if (out_joints6) {
        out_joints6[0] = rule.leftA;
        out_joints6[1] = rule.leftB;
        out_joints6[2] = rule.leftC;
        out_joints6[3] = rule.rightA;
        out_joints6[4] = rule.rightB;
        out_joints6[5] = rule.rightC;
    }
    if (out_suspect2) {
        out_suspect2[0] = rule.leftSuspectMask;
        out_suspect2[1] = rule.rightSuspectMask;
    }
    if (out_inverted) *out_inverted = rule.inverted;
    if (out_angles5) {
        out_angles5[0] = rule.readyAngleDeg;
        out_angles5[1] = rule.enterApproachDeg;
        out_angles5[2] = rule.peakAngleDeg;
        out_angles5[3] = rule.exitPeakDeg;
        out_angles5[4] = rule.minRomDeg;
    }
    if (out_combine_mode) *out_combine_mode = rule.combineMode;
    if (out_rule_allowed_sides) *out_rule_allowed_sides = rule.allowedSides;
    return 1;
}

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
    uint32_t allowed_sides) {
    STRepRuleSpec rule{};
    if (!unpackRuleSpec(joints6, suspect2, inverted, angles5, combine_mode, rule_allowed_sides, rule)) {
        return nullptr;
    }
    if (!st_rep_validate_rule(&rule)) return nullptr;

    auto *counter = new STRepCounter{};
    STRepConfig cfg = st_rep_default_config();
    if (std::isfinite(max_gap) && max_gap > 0.0) cfg.maxGap = max_gap;
    if (std::isfinite(max_occlusion_duration) && max_occlusion_duration >= 0.0) {
        cfg.maxOcclusionDuration = max_occlusion_duration;
    }
    if (std::isfinite(min_rep_duration) && min_rep_duration >= 0.0) {
        cfg.minRepDuration = min_rep_duration;
    }
    if (min_dwell_frames > 0u) cfg.minDwellFrames = min_dwell_frames;
    cfg.allowedSides = allowed_sides;
    if (!st_rep_init_custom(counter, &rule, &cfg)) {
        delete counter;
        return nullptr;
    }
    return counter;
}

ST_FFI_API int32_t st_ffi_rep_set_custom_rule(
    void *handle,
    const uint32_t *joints6,
    const uint32_t *suspect2,
    int32_t inverted,
    const double *angles5,
    int32_t combine_mode,
    uint32_t rule_allowed_sides) {
    if (!handle) return 0;
    STRepRuleSpec rule{};
    if (!unpackRuleSpec(joints6, suspect2, inverted, angles5, combine_mode, rule_allowed_sides, rule)) {
        return 0;
    }
    return st_rep_set_custom_rule(static_cast<STRepCounter *>(handle), &rule) ? 1 : 0;
}

ST_FFI_API void st_ffi_rep_destroy(void *handle) {
    delete static_cast<STRepCounter *>(handle);
}

ST_FFI_API void st_ffi_rep_reset(void *handle) {
    if (!handle) return;
    st_rep_reset(static_cast<STRepCounter *>(handle));
}

ST_FFI_API void st_ffi_rep_set_activity(void *handle, int32_t activity_kind) {
    if (!handle) return;
    st_rep_set_activity(static_cast<STRepCounter *>(handle), toActivityKind(activity_kind));
}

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
    double *out_doubles4) {
    if (!handle) {
        if (out_ints7) {
            for (int i = 0; i < 7; ++i) out_ints7[i] = 0;
        }
        if (out_doubles4) {
            for (int i = 0; i < 4; ++i) out_doubles4[i] = NAN;
        }
        return;
    }
    STActivitySample sample{};
    sample.frame = buildFrame(width, height, timestamp, present, joints_xyz);
    sample.lockID = toLockID(lock_id);
    sample.suspectBends = suspect_bends;
    const STRepState s = st_rep_update(
        static_cast<STRepCounter *>(handle), &sample, acquired != 0);
    if (out_ints7) {
        out_ints7[0] = static_cast<int32_t>(s.activity);
        out_ints7[1] = static_cast<int32_t>(s.phase);
        out_ints7[2] = static_cast<int32_t>(s.reps);
        out_ints7[3] = s.justCompletedRep ? 1 : 0;
        out_ints7[4] = s.isOccluded ? 1 : 0;
        out_ints7[5] = static_cast<int32_t>(s.activeSide);
        out_ints7[6] = static_cast<int32_t>(s.occludedSides);
    }
    if (out_doubles4) {
        out_doubles4[0] = s.activeAngleDeg;
        out_doubles4[1] = s.lastRepDurationSec;
        out_doubles4[2] = s.lastRepMinAngleDeg;
        out_doubles4[3] = s.lastRepMaxAngleDeg;
    }
}

// --- KinematicsAnalyzer ---

ST_FFI_API void *st_ffi_kinematics_create(
    double max_gap,
    double takeoff_lift_ratio,
    double landing_tolerance_ratio,
    double min_hip_lift_ratio,
    double min_airborne_sec,
    double max_airborne_sec) {
    auto *analyzer = new STKinematicsAnalyzer{};
    STKinematicsConfig cfg = st_kinematics_default_config();
    if (std::isfinite(max_gap) && max_gap > 0.0) cfg.maxGap = max_gap;
    if (std::isfinite(takeoff_lift_ratio) && takeoff_lift_ratio > 0.0) {
        cfg.takeoffLiftRatio = takeoff_lift_ratio;
    }
    if (std::isfinite(landing_tolerance_ratio) && landing_tolerance_ratio >= 0.0) {
        cfg.landingToleranceRatio = landing_tolerance_ratio;
    }
    if (std::isfinite(min_hip_lift_ratio) && min_hip_lift_ratio >= 0.0) {
        cfg.minHipLiftRatio = min_hip_lift_ratio;
    }
    if (std::isfinite(min_airborne_sec) && min_airborne_sec >= 0.0) {
        cfg.minAirborneSec = min_airborne_sec;
    }
    if (std::isfinite(max_airborne_sec) && max_airborne_sec > 0.0) {
        cfg.maxAirborneSec = max_airborne_sec;
    }
    st_kinematics_init(analyzer, &cfg);
    return analyzer;
}

ST_FFI_API void st_ffi_kinematics_destroy(void *handle) {
    delete static_cast<STKinematicsAnalyzer *>(handle);
}

ST_FFI_API void st_ffi_kinematics_reset(void *handle) {
    if (!handle) return;
    st_kinematics_reset(static_cast<STKinematicsAnalyzer *>(handle));
}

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
    double *out_doubles34) {
    if (!handle) {
        if (out_ints4) {
            for (int i = 0; i < 4; ++i) out_ints4[i] = 0;
        }
        if (out_doubles34) {
            for (int i = 0; i < 34; ++i) out_doubles34[i] = NAN;
            out_doubles34[31] = 0.0;
        }
        return;
    }
    STActivitySample sample{};
    sample.frame = buildFrame(width, height, timestamp, present, joints_xyz);
    sample.lockID = toLockID(lock_id);
    sample.suspectBends = suspect_bends;
    const STKinematicsState s = st_kinematics_update(
        static_cast<STKinematicsAnalyzer *>(handle), &sample, acquired != 0);
    if (out_ints4) {
        out_ints4[0] = s.validFrame ? 1 : 0;
        out_ints4[1] = s.isAirborne ? 1 : 0;
        out_ints4[2] = s.justLanded ? 1 : 0;
        out_ints4[3] = static_cast<int32_t>(s.jumpCount);
    }
    if (out_doubles34) {
        for (int i = 0; i < ST_KIN_JOINT_COUNT; ++i) {
            out_doubles34[i] = s.jointAnglesDeg[i];
            out_doubles34[8 + i] = s.jointVelocitiesDegPerSec[i];
        }
        for (int p = 0; p < ST_KIN_PAIR_COUNT; ++p) {
            out_doubles34[16 + p] = s.pairAngleDiffDeg[p];
            out_doubles34[20 + p] = s.pairSymmetry[p];
        }
        out_doubles34[24] = s.overallSymmetry;
        out_doubles34[25] = s.comX;
        out_doubles34[26] = s.comY;
        out_doubles34[27] = s.torsoHeightPx;
        out_doubles34[28] = s.comVxTorsoPerSec;
        out_doubles34[29] = s.comVyTorsoPerSec;
        out_doubles34[30] = s.comSpeedTorsoPerSec;
        out_doubles34[31] = s.currentAirborneSec;
        out_doubles34[32] = s.lastAirborneSec;
        out_doubles34[33] = s.lastJumpHeightMeters;
    }
}

} // extern "C"
