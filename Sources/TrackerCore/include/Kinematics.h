#ifndef SKELETON_MOTION_TRACKER_KINEMATICS_H
#define SKELETON_MOTION_TRACKER_KINEMATICS_H

#include "ActivityDetector.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    ST_KIN_LEFT_ELBOW = 0,
    ST_KIN_RIGHT_ELBOW = 1,
    ST_KIN_LEFT_KNEE = 2,
    ST_KIN_RIGHT_KNEE = 3,
    ST_KIN_LEFT_SHOULDER = 4,
    ST_KIN_RIGHT_SHOULDER = 5,
    ST_KIN_LEFT_HIP = 6,
    ST_KIN_RIGHT_HIP = 7,
    ST_KIN_JOINT_COUNT = 8
} STKinematicsJoint;

typedef enum {
    ST_KIN_PAIR_ELBOW = 0,
    ST_KIN_PAIR_KNEE = 1,
    ST_KIN_PAIR_SHOULDER = 2,
    ST_KIN_PAIR_HIP = 3,
    ST_KIN_PAIR_COUNT = 4
} STKinematicsPair;

typedef struct {
    double maxGap;                // Max timestamp delta before resetting derivatives/airborne state (default 0.15s)
    double takeoffLiftRatio;      // Minimum simultaneous ankle lift in torso heights to enter airborne (default 0.12)
    double landingToleranceRatio; // Ankle elevation in torso heights at/below which subject is grounded (default 0.06)
    double minHipLiftRatio;       // Minimum hip elevation in torso heights required at takeoff (default 0.04)
    double minAirborneSec;        // Minimum airborne duration to count a jump (default 0.12s)
    double maxAirborneSec;        // Maximum airborne duration before aborting stale flight (default 1.50s)
} STKinematicsConfig;

typedef struct {
    bool validFrame; // True when lock is active and frame was accepted
    // 8 primary joint angles (deg) and angular velocities (deg/s). NaN when missing or suspectBends-flagged.
    double jointAnglesDeg[ST_KIN_JOINT_COUNT];
    double jointVelocitiesDegPerSec[ST_KIN_JOINT_COUNT];
    // Bilateral left/right symmetry across elbow, knee, shoulder, hip pairs.
    double pairAngleDiffDeg[ST_KIN_PAIR_COUNT]; // |L - R| in degrees, NaN if either side unavailable
    double pairSymmetry[ST_KIN_PAIR_COUNT];     // [0, 1] where 1.0 = symmetric, NaN if either side unavailable
    double overallSymmetry;                     // Mean of valid pairSymmetry entries, NaN if none valid
    // Center-of-mass proxy trajectory (image coords) and torso-normalized velocity.
    double comX;
    double comY;
    double torsoHeightPx;
    double comVxTorsoPerSec;
    double comVyTorsoPerSec;
    double comSpeedTorsoPerSec;
    // Jump / airborne flight-time metrics (height = g * t^2 / 8, distance-independent).
    bool isAirborne;
    bool justLanded;
    uint32_t jumpCount;
    double currentAirborneSec;   // 0.0 when grounded
    double lastAirborneSec;      // NaN until at least one valid jump lands
    double lastJumpHeightMeters; // NaN until at least one valid jump lands
} STKinematicsState;

typedef struct {
    STKinematicsConfig config;
    uint64_t lockID;
    double width;
    double height;
    double lastTimestamp;
    bool hasLast;
    double prevAnglesDeg[ST_KIN_JOINT_COUNT];
    bool hasPrevAngle[ST_KIN_JOINT_COUNT];
    double prevComX;
    double prevComY;
    bool hasPrevCom;
    // Ground baseline & airborne tracking
    bool hasGroundBaseline;
    double groundAnkleY;
    double groundHipY;
    unsigned takeoffFrames;
    double pendingTakeoffTime;
    bool isAirborne;
    double takeoffTime;
    uint32_t jumpCount;
    double lastAirborneSec;
    double lastJumpHeightMeters;
} STKinematicsAnalyzer;

// Default configuration: maxGap=0.15s, takeoffLiftRatio=0.12, landingToleranceRatio=0.06,
// minHipLiftRatio=0.04, minAirborneSec=0.12s, maxAirborneSec=1.50s.
STKinematicsConfig st_kinematics_default_config(void);

// Initialize or fully reset a sport-agnostic kinematics analyzer. Passing NULL for config uses defaults.
void st_kinematics_init(STKinematicsAnalyzer *analyzer, const STKinematicsConfig *config);
void st_kinematics_reset(STKinematicsAnalyzer *analyzer);

// Feed one tracking tick and compute joint angles/velocities, bilateral symmetry, CoM velocity,
// and jump flight-time metrics. Respects suspectBends by withholding suspect elbow/knee angles
// and preventing cross-occlusion angular-velocity spikes.
STKinematicsState st_kinematics_update(STKinematicsAnalyzer *analyzer,
                                       const STActivitySample *sample,
                                       bool acquired);

#ifdef __cplusplus
}
#endif
#endif
