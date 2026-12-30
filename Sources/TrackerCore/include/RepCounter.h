#ifndef SKELETON_MOTION_TRACKER_REP_COUNTER_H
#define SKELETON_MOTION_TRACKER_REP_COUNTER_H

#include "ActivityDetector.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    ST_REP_PHASE_UNKNOWN = 0,
    ST_REP_PHASE_READY,       // Starting position (standing, plank, arms down, rack)
    ST_REP_PHASE_APPROACHING, // Moving from ready toward target peak
    ST_REP_PHASE_PEAK,        // Reached target extreme (bottom of squat/push-up/lunge, curled, overhead)
    ST_REP_PHASE_RETURNING    // Returning from peak back to ready
} STRepPhase;

typedef struct {
    double maxGap;               // Max timestamp delta before aborting partial rep (default 0.15s)
    double maxOcclusionDuration; // Max continuous full-occlusion hold before aborting partial rep (default 0.50s)
    double minRepDuration;       // Minimum duration from leaving ready to rep completion (default 0.35s)
    unsigned minDwellFrames;     // Consecutive valid frames required at ready / peak (default 3)
    uint32_t allowedSides;       // 0 = both sides (auto best-side), or ST_ACTIVITY_SIDE_LEFT / RIGHT mask
} STRepConfig;

typedef struct {
    STActivityKind activity;
    STRepPhase phase;
    uint32_t reps;
    bool justCompletedRep;
    bool isOccluded;           // True when no allowed side has a valid, non-suspect angle on this frame
    double activeAngleDeg;     // NaN when unknown or occluded
    uint32_t activeSide;       // 0 (none), ST_ACTIVITY_SIDE_LEFT, ST_ACTIVITY_SIDE_RIGHT, or BOTH
    uint32_t occludedSides;    // Bitmask of allowed sides rejected on this frame (missing or suspectBends)
    double lastRepDurationSec; // NaN until at least one rep completes
    double lastRepMinAngleDeg; // NaN until at least one rep completes
    double lastRepMaxAngleDeg; // NaN until at least one rep completes
} STRepState;

typedef enum {
    ST_REP_COMBINE_MIN = 0,  // min(left, right) when both sides are valid (flexion default)
    ST_REP_COMBINE_MEAN = 1, // mean(left, right) when both sides are valid (bilateral extension/overhead)
    ST_REP_COMBINE_MAX = 2   // max(left, right) when both sides are valid
} STRepCombineMode;

typedef struct {
    // Joint indices (0 .. ST_JOINT_COUNT - 1) forming angle A-B-C (vertex at B) for each side.
    // Set all three indices of a side to ST_JOINT_COUNT (or >= ST_JOINT_COUNT) to disable that side.
    uint32_t leftA;
    uint32_t leftB;
    uint32_t leftC;
    uint32_t rightA;
    uint32_t rightB;
    uint32_t rightC;

    // Bitmask of suspectBends joints (bits 0..11) that invalidate each side when flagged.
    uint32_t leftSuspectMask;
    uint32_t rightSuspectMask;

    // 0 = bending/decreasing angle reaches peak (readyAngleDeg > peakAngleDeg)
    // 1 = extending/increasing angle reaches peak (readyAngleDeg < peakAngleDeg)
    int32_t inverted;

    // Angle thresholds in degrees [0, 180].
    // Pass NaN for enterApproachDeg or exitPeakDeg to use the midpoint of readyAngleDeg and peakAngleDeg.
    double readyAngleDeg;
    double enterApproachDeg;
    double peakAngleDeg;
    double exitPeakDeg;
    double minRomDeg; // Minimum (repMaxAngle - repMinAngle) required to count a valid rep (>= 0)

    int32_t combineMode;   // STRepCombineMode
    uint32_t allowedSides; // 0 = inherit STRepConfig.allowedSides, or ST_ACTIVITY_SIDE_LEFT / RIGHT / BOTH
} STRepRuleSpec;

typedef struct {
    STRepConfig config;
    STActivityKind activity;
    STActivityKind lastConcreteActivity;
    bool hasCustomRule;
    STRepRuleSpec customRule;
    STRepPhase phase;
    uint32_t reps;
    unsigned dwellCount;
    bool hasRepStart;
    double repStartTime;
    double repMinAngle;
    double repMaxAngle;
    bool isHoldingOcclusion;
    double occlusionStartTime;
    double lastRepDurationSec;
    double lastRepMinAngleDeg;
    double lastRepMaxAngleDeg;
    uint64_t lockID;
    double width;
    double height;
    double lastTimestamp;
    bool hasLast;
} STRepCounter;

// Default configuration: 0.15s maxGap, 0.50s maxOcclusionDuration, 0.35s minRepDuration, 3 dwell frames, both sides.
STRepConfig st_rep_default_config(void);

// Inspect the built-in declarative rule for any of the 6 built-in activities.
// Returns false for ST_ACTIVITY_UNKNOWN or invalid kinds.
bool st_rep_rule_for_activity(STActivityKind activity, STRepRuleSpec *out_rule);

// Validate a declarative rule's joint indices, hysteresis bounds, and side mask.
bool st_rep_validate_rule(const STRepRuleSpec *rule);

// Initialize or reset an occlusion-aware rep counter. Passing NULL for config uses defaults.
void st_rep_init(STRepCounter *counter, STActivityKind activity, const STRepConfig *config);
bool st_rep_init_custom(STRepCounter *counter, const STRepRuleSpec *rule, const STRepConfig *config);
void st_rep_reset(STRepCounter *counter);

// Update the target exercise. Switching between two distinct concrete activities resets reps and stats.
// Switching temporarily to ST_ACTIVITY_UNKNOWN aborts any partial rep while preserving completed reps.
void st_rep_set_activity(STRepCounter *counter, STActivityKind activity);

// Switch the counter to a validated custom rule. Returns false without modifying state if rule is invalid.
// Switching to a different rule resets reps and stats.
bool st_rep_set_custom_rule(STRepCounter *counter, const STRepRuleSpec *rule);

// Feed one tracking tick and return the current occlusion-aware rep state.
// Refuses angles flagged in sample->suspectBends or missing landmarks.
// Holds current phase during brief full occlusion (<= maxOcclusionDuration) and aborts partial reps on
// prolonged occlusion, lock loss, acquired state, lockID change, dimension change, or timestamp gaps > maxGap.
STRepState st_rep_update(STRepCounter *counter, const STActivitySample *sample, bool acquired);

#ifdef __cplusplus
}
#endif
#endif
