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

typedef struct {
    STRepConfig config;
    STActivityKind activity;
    STActivityKind lastConcreteActivity;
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

// Initialize or reset an occlusion-aware rep counter. Passing NULL for config uses defaults.
void st_rep_init(STRepCounter *counter, STActivityKind activity, const STRepConfig *config);
void st_rep_reset(STRepCounter *counter);

// Update the target exercise. Switching between two distinct concrete activities resets reps and stats.
// Switching temporarily to ST_ACTIVITY_UNKNOWN aborts any partial rep while preserving completed reps.
void st_rep_set_activity(STRepCounter *counter, STActivityKind activity);

// Feed one tracking tick and return the current occlusion-aware rep state.
// Refuses angles flagged in sample->suspectBends or missing landmarks.
// Holds current phase during brief full occlusion (<= maxOcclusionDuration) and aborts partial reps on
// prolonged occlusion, lock loss, acquired state, lockID change, dimension change, or timestamp gaps > maxGap.
STRepState st_rep_update(STRepCounter *counter, const STActivitySample *sample, bool acquired);

#ifdef __cplusplus
}
#endif
#endif
