#include "Kinematics.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kGravity = 9.80665;
constexpr double kDefaultMaxGap = 0.15;
constexpr double kDefaultTakeoffLiftRatio = 0.12;
constexpr double kDefaultLandingToleranceRatio = 0.06;
constexpr double kDefaultMinHipLiftRatio = 0.04;
constexpr double kDefaultMinAirborneSec = 0.12;
constexpr double kDefaultMaxAirborneSec = 1.50;
constexpr double kGroundEmaAlpha = 0.08;
constexpr double kStandingKneeMinDeg = 135.0;
constexpr double kStandingAnkleStaggerMaxRatio = 0.25;
constexpr double kUprightTorsoVerticalRatio = 0.30;
constexpr unsigned kRequiredTakeoffFrames = 2u;

struct JointTripletDef {
    unsigned a;
    unsigned b;
    unsigned c;
    uint32_t suspectMask;
};

constexpr unsigned kL = 0u;
constexpr unsigned kR = ST_LANDMARK_COUNT;

constexpr JointTripletDef kJointDefs[ST_KIN_JOINT_COUNT] = {
    {kL + ST_SHOULDER, kL + ST_ELBOW,    kL + ST_WRIST,  1u << (kL + ST_ELBOW)},
    {kR + ST_SHOULDER, kR + ST_ELBOW,    kR + ST_WRIST,  1u << (kR + ST_ELBOW)},
    {kL + ST_HIP,      kL + ST_KNEE,     kL + ST_ANKLE,  1u << (kL + ST_KNEE)},
    {kR + ST_HIP,      kR + ST_KNEE,     kR + ST_ANKLE,  1u << (kR + ST_KNEE)},
    {kL + ST_HIP,      kL + ST_SHOULDER, kL + ST_ELBOW,  0u},
    {kR + ST_HIP,      kR + ST_SHOULDER, kR + ST_ELBOW,  0u},
    {kL + ST_SHOULDER, kL + ST_HIP,      kL + ST_KNEE,   0u},
    {kR + ST_SHOULDER, kR + ST_HIP,      kR + ST_KNEE,   0u},
};

constexpr unsigned kPairLeft[ST_KIN_PAIR_COUNT] = {
    ST_KIN_LEFT_ELBOW,
    ST_KIN_LEFT_KNEE,
    ST_KIN_LEFT_SHOULDER,
    ST_KIN_LEFT_HIP,
};

constexpr unsigned kPairRight[ST_KIN_PAIR_COUNT] = {
    ST_KIN_RIGHT_ELBOW,
    ST_KIN_RIGHT_KNEE,
    ST_KIN_RIGHT_SHOULDER,
    ST_KIN_RIGHT_HIP,
};

inline double quietNaN() {
    return std::numeric_limits<double>::quiet_NaN();
}

bool hasJoint(const STFrame &frame, unsigned j, double &x, double &y) {
    if (j >= ST_JOINT_COUNT) return false;
    if ((frame.present & (1u << j)) == 0u) return false;
    const STSample s = st_get_sample(&frame, j);
    if (!std::isfinite(s.x) || !std::isfinite(s.y) || !std::isfinite(s.confidence)) return false;
    x = s.x * frame.width;
    y = s.y * frame.height;
    return std::isfinite(x) && std::isfinite(y);
}

double jointAngleDeg(const STFrame &frame, unsigned a, unsigned b, unsigned c) {
    double ax = 0.0, ay = 0.0, bx = 0.0, by = 0.0, cx = 0.0, cy = 0.0;
    if (!hasJoint(frame, a, ax, ay) ||
        !hasJoint(frame, b, bx, by) ||
        !hasJoint(frame, c, cx, cy)) {
        return quietNaN();
    }
    const double ux = ax - bx;
    const double uy = ay - by;
    const double vx = cx - bx;
    const double vy = cy - by;
    const double un = std::hypot(ux, uy);
    const double vn = std::hypot(vx, vy);
    if (un <= 1e-6 || vn <= 1e-6) return quietNaN();
    double cosTheta = (ux * vx + uy * vy) / (un * vn);
    cosTheta = std::max(-1.0, std::min(1.0, cosTheta));
    return std::acos(cosTheta) * (180.0 / kPi);
}

STKinematicsState makeEmptyState(const STKinematicsAnalyzer *analyzer) {
    STKinematicsState s{};
    s.validFrame = false;
    const double nan = quietNaN();
    for (int i = 0; i < ST_KIN_JOINT_COUNT; ++i) {
        s.jointAnglesDeg[i] = nan;
        s.jointVelocitiesDegPerSec[i] = nan;
    }
    for (int i = 0; i < ST_KIN_PAIR_COUNT; ++i) {
        s.pairAngleDiffDeg[i] = nan;
        s.pairSymmetry[i] = nan;
    }
    s.overallSymmetry = nan;
    s.comX = nan;
    s.comY = nan;
    s.torsoHeightPx = nan;
    s.comVxTorsoPerSec = nan;
    s.comVyTorsoPerSec = nan;
    s.comSpeedTorsoPerSec = nan;
    s.isAirborne = false;
    s.justLanded = false;
    s.jumpCount = analyzer ? analyzer->jumpCount : 0u;
    s.currentAirborneSec = 0.0;
    s.lastAirborneSec = analyzer ? analyzer->lastAirborneSec : nan;
    s.lastJumpHeightMeters = analyzer ? analyzer->lastJumpHeightMeters : nan;
    return s;
}

void resetTransient(STKinematicsAnalyzer *analyzer) {
    if (!analyzer) return;
    analyzer->lockID = 0;
    analyzer->width = 0.0;
    analyzer->height = 0.0;
    analyzer->lastTimestamp = 0.0;
    analyzer->hasLast = false;
    for (int i = 0; i < ST_KIN_JOINT_COUNT; ++i) {
        analyzer->prevAnglesDeg[i] = quietNaN();
        analyzer->hasPrevAngle[i] = false;
    }
    analyzer->prevComX = quietNaN();
    analyzer->prevComY = quietNaN();
    analyzer->hasPrevCom = false;
    analyzer->hasGroundBaseline = false;
    analyzer->groundAnkleY = 0.0;
    analyzer->groundHipY = 0.0;
    analyzer->takeoffFrames = 0u;
    analyzer->pendingTakeoffTime = 0.0;
    analyzer->isAirborne = false;
    analyzer->takeoffTime = 0.0;
}

void computeTorsoAndCom(const STFrame &frame,
                        double &comX,
                        double &comY,
                        double &torsoHeightPx,
                        bool &hasMidShoulder,
                        double &midShoulderY,
                        bool &hasMidHip,
                        double &midHipY) {
    const double nan = quietNaN();
    comX = nan;
    comY = nan;
    torsoHeightPx = nan;
    hasMidShoulder = false;
    midShoulderY = nan;
    hasMidHip = false;
    midHipY = nan;

    double lsx = 0.0, lsy = 0.0, rsx = 0.0, rsy = 0.0;
    double lhx = 0.0, lhy = 0.0, rhx = 0.0, rhy = 0.0;
    const bool hasLS = hasJoint(frame, kL + ST_SHOULDER, lsx, lsy);
    const bool hasRS = hasJoint(frame, kR + ST_SHOULDER, rsx, rsy);
    const bool hasLH = hasJoint(frame, kL + ST_HIP, lhx, lhy);
    const bool hasRH = hasJoint(frame, kR + ST_HIP, rhx, rhy);

    double shX = nan, shY = nan;
    if (hasLS && hasRS) {
        shX = 0.5 * (lsx + rsx);
        shY = 0.5 * (lsy + rsy);
        hasMidShoulder = true;
        midShoulderY = shY;
    } else if (hasLS) {
        shX = lsx;
        shY = lsy;
        hasMidShoulder = true;
        midShoulderY = shY;
    } else if (hasRS) {
        shX = rsx;
        shY = rsy;
        hasMidShoulder = true;
        midShoulderY = shY;
    }

    double hipX = nan, hipY = nan;
    if (hasLH && hasRH) {
        hipX = 0.5 * (lhx + rhx);
        hipY = 0.5 * (lhy + rhy);
        hasMidHip = true;
        midHipY = hipY;
    } else if (hasLH) {
        hipX = lhx;
        hipY = lhy;
        hasMidHip = true;
        midHipY = hipY;
    } else if (hasRH) {
        hipX = rhx;
        hipY = rhy;
        hasMidHip = true;
        midHipY = hipY;
    }

    if (hasMidShoulder && hasMidHip) {
        // Anthropometric trunk center-of-mass proxy: 40% shoulder midpoint + 60% hip midpoint.
        comX = 0.4 * shX + 0.6 * hipX;
        comY = 0.4 * shY + 0.6 * hipY;
        const double dist = std::hypot(shX - hipX, shY - hipY);
        if (dist > 1e-6) torsoHeightPx = dist;
    } else if (hasMidHip) {
        comX = hipX;
        comY = hipY;
    } else if (hasMidShoulder) {
        comX = shX;
        comY = shY;
    }
}

STKinematicsConfig sanitizeConfig(const STKinematicsConfig *in) {
    STKinematicsConfig cfg = st_kinematics_default_config();
    if (!in) return cfg;
    if (std::isfinite(in->maxGap) && in->maxGap > 0.0) cfg.maxGap = in->maxGap;
    if (std::isfinite(in->takeoffLiftRatio) && in->takeoffLiftRatio > 0.0) {
        cfg.takeoffLiftRatio = in->takeoffLiftRatio;
    }
    if (std::isfinite(in->landingToleranceRatio) && in->landingToleranceRatio >= 0.0) {
        cfg.landingToleranceRatio = in->landingToleranceRatio;
    }
    if (std::isfinite(in->minHipLiftRatio) && in->minHipLiftRatio >= 0.0) {
        cfg.minHipLiftRatio = in->minHipLiftRatio;
    }
    if (std::isfinite(in->minAirborneSec) && in->minAirborneSec >= 0.0) {
        cfg.minAirborneSec = in->minAirborneSec;
    }
    if (std::isfinite(in->maxAirborneSec) && in->maxAirborneSec > cfg.minAirborneSec) {
        cfg.maxAirborneSec = in->maxAirborneSec;
    }
    if (cfg.landingToleranceRatio >= cfg.takeoffLiftRatio) {
        cfg.landingToleranceRatio = 0.5 * cfg.takeoffLiftRatio;
    }
    return cfg;
}

} // namespace

extern "C" {

STKinematicsConfig st_kinematics_default_config(void) {
    STKinematicsConfig cfg{};
    cfg.maxGap = kDefaultMaxGap;
    cfg.takeoffLiftRatio = kDefaultTakeoffLiftRatio;
    cfg.landingToleranceRatio = kDefaultLandingToleranceRatio;
    cfg.minHipLiftRatio = kDefaultMinHipLiftRatio;
    cfg.minAirborneSec = kDefaultMinAirborneSec;
    cfg.maxAirborneSec = kDefaultMaxAirborneSec;
    return cfg;
}

void st_kinematics_init(STKinematicsAnalyzer *analyzer, const STKinematicsConfig *config) {
    if (!analyzer) return;
    std::memset(analyzer, 0, sizeof(*analyzer));
    analyzer->config = sanitizeConfig(config);
    analyzer->lastAirborneSec = quietNaN();
    analyzer->lastJumpHeightMeters = quietNaN();
    resetTransient(analyzer);
}

void st_kinematics_reset(STKinematicsAnalyzer *analyzer) {
    if (!analyzer) return;
    const STKinematicsConfig cfg = analyzer->config;
    st_kinematics_init(analyzer, &cfg);
}

STKinematicsState st_kinematics_update(STKinematicsAnalyzer *analyzer,
                                       const STActivitySample *sample,
                                       bool acquired) {
    if (!analyzer) return makeEmptyState(nullptr);
    if (!sample || sample->lockID == 0 ||
        !std::isfinite(sample->frame.timestamp) ||
        !std::isfinite(sample->frame.width) ||
        !std::isfinite(sample->frame.height) ||
        sample->frame.width <= 0.0 ||
        sample->frame.height <= 0.0) {
        resetTransient(analyzer);
        return makeEmptyState(analyzer);
    }

    const STFrame &frame = sample->frame;
    double dt = 0.0;
    bool continuous = false;
    if (acquired || !analyzer->hasLast ||
        analyzer->lockID != sample->lockID ||
        analyzer->width != frame.width ||
        analyzer->height != frame.height ||
        frame.timestamp <= analyzer->lastTimestamp ||
        (frame.timestamp - analyzer->lastTimestamp) > analyzer->config.maxGap) {
        resetTransient(analyzer);
    } else {
        dt = frame.timestamp - analyzer->lastTimestamp;
        continuous = (dt > 1e-9);
    }

    analyzer->lockID = sample->lockID;
    analyzer->width = frame.width;
    analyzer->height = frame.height;
    analyzer->lastTimestamp = frame.timestamp;
    analyzer->hasLast = true;

    STKinematicsState out = makeEmptyState(analyzer);
    out.validFrame = true;

    // 1. 8 primary joint angles & occlusion-safe angular velocities.
    for (int i = 0; i < ST_KIN_JOINT_COUNT; ++i) {
        const JointTripletDef &def = kJointDefs[i];
        const bool suspect = (def.suspectMask != 0u) && ((sample->suspectBends & def.suspectMask) != 0u);
        if (suspect) {
            out.jointAnglesDeg[i] = quietNaN();
            out.jointVelocitiesDegPerSec[i] = quietNaN();
            analyzer->hasPrevAngle[i] = false;
            analyzer->prevAnglesDeg[i] = quietNaN();
            continue;
        }
        const double angle = jointAngleDeg(frame, def.a, def.b, def.c);
        if (!std::isfinite(angle)) {
            out.jointAnglesDeg[i] = quietNaN();
            out.jointVelocitiesDegPerSec[i] = quietNaN();
            analyzer->hasPrevAngle[i] = false;
            analyzer->prevAnglesDeg[i] = quietNaN();
            continue;
        }
        out.jointAnglesDeg[i] = angle;
        if (continuous && analyzer->hasPrevAngle[i] && std::isfinite(analyzer->prevAnglesDeg[i])) {
            out.jointVelocitiesDegPerSec[i] = (angle - analyzer->prevAnglesDeg[i]) / dt;
        } else {
            out.jointVelocitiesDegPerSec[i] = quietNaN();
        }
        analyzer->prevAnglesDeg[i] = angle;
        analyzer->hasPrevAngle[i] = true;
    }

    // 2. Bilateral left/right symmetry across elbow, knee, shoulder, hip.
    double symSum = 0.0;
    int symCount = 0;
    for (int p = 0; p < ST_KIN_PAIR_COUNT; ++p) {
        const double left = out.jointAnglesDeg[kPairLeft[p]];
        const double right = out.jointAnglesDeg[kPairRight[p]];
        if (std::isfinite(left) && std::isfinite(right)) {
            const double diff = std::fabs(left - right);
            const double sym = std::max(0.0, std::min(1.0, 1.0 - diff / 180.0));
            out.pairAngleDiffDeg[p] = diff;
            out.pairSymmetry[p] = sym;
            symSum += sym;
            ++symCount;
        } else {
            out.pairAngleDiffDeg[p] = quietNaN();
            out.pairSymmetry[p] = quietNaN();
        }
    }
    out.overallSymmetry = (symCount > 0) ? (symSum / static_cast<double>(symCount)) : quietNaN();

    // 3. Center of Mass (CoM) proxy trajectory & torso-normalized velocity.
    bool hasMidShoulder = false;
    bool hasMidHip = false;
    double midShoulderY = quietNaN();
    double midHipY = quietNaN();
    computeTorsoAndCom(frame, out.comX, out.comY, out.torsoHeightPx,
                       hasMidShoulder, midShoulderY, hasMidHip, midHipY);

    if (std::isfinite(out.comX) && std::isfinite(out.comY)) {
        if (continuous && analyzer->hasPrevCom &&
            std::isfinite(analyzer->prevComX) && std::isfinite(analyzer->prevComY) &&
            std::isfinite(out.torsoHeightPx) && out.torsoHeightPx > 1e-6) {
            const double invDenom = 1.0 / (dt * out.torsoHeightPx);
            out.comVxTorsoPerSec = (out.comX - analyzer->prevComX) * invDenom;
            out.comVyTorsoPerSec = (out.comY - analyzer->prevComY) * invDenom;
            out.comSpeedTorsoPerSec = std::hypot(out.comVxTorsoPerSec, out.comVyTorsoPerSec);
        }
        analyzer->prevComX = out.comX;
        analyzer->prevComY = out.comY;
        analyzer->hasPrevCom = true;
    } else {
        analyzer->prevComX = quietNaN();
        analyzer->prevComY = quietNaN();
        analyzer->hasPrevCom = false;
    }

    // 4. Jump / airborne flight-time & distance-independent height (h = g * t^2 / 8).
    double lax = 0.0, lay = 0.0, rax = 0.0, ray = 0.0;
    const bool hasBothAnkles = hasJoint(frame, kL + ST_ANKLE, lax, lay) &&
                               hasJoint(frame, kR + ST_ANKLE, rax, ray);
    const bool hasTorsoScale = hasMidShoulder && hasMidHip &&
                               std::isfinite(out.torsoHeightPx) && out.torsoHeightPx > 1e-6;
    const bool upright = hasTorsoScale &&
                         ((midHipY - midShoulderY) >= kUprightTorsoVerticalRatio * out.torsoHeightPx);

    if (hasBothAnkles && upright) {
        // In standard image coordinates (y increases downward), the lowest foot has the largest y.
        const double lowestAnkleY = std::max(lay, ray);
        const double ankleStaggerRatio = std::fabs(lay - ray) / out.torsoHeightPx;
        const double lKnee = out.jointAnglesDeg[ST_KIN_LEFT_KNEE];
        const double rKnee = out.jointAnglesDeg[ST_KIN_RIGHT_KNEE];
        const bool kneesExtended =
            (!std::isfinite(lKnee) || lKnee >= kStandingKneeMinDeg) &&
            (!std::isfinite(rKnee) || rKnee >= kStandingKneeMinDeg);
        const bool standingPosture = kneesExtended && (ankleStaggerRatio <= kStandingAnkleStaggerMaxRatio);

        if (!analyzer->hasGroundBaseline) {
            if (standingPosture) {
                analyzer->hasGroundBaseline = true;
                analyzer->groundAnkleY = lowestAnkleY;
                analyzer->groundHipY = midHipY;
            }
        } else {
            const double ankleLiftRatio = (analyzer->groundAnkleY - lowestAnkleY) / out.torsoHeightPx;
            const double hipLiftRatio = (analyzer->groundHipY - midHipY) / out.torsoHeightPx;

            if (!analyzer->isAirborne) {
                if (ankleLiftRatio >= analyzer->config.takeoffLiftRatio &&
                    hipLiftRatio >= analyzer->config.minHipLiftRatio) {
                    if (analyzer->takeoffFrames == 0u) {
                        analyzer->pendingTakeoffTime = frame.timestamp;
                    }
                    analyzer->takeoffFrames += 1u;
                    if (analyzer->takeoffFrames >= kRequiredTakeoffFrames) {
                        analyzer->isAirborne = true;
                        analyzer->takeoffTime = analyzer->pendingTakeoffTime;
                    }
                } else {
                    analyzer->takeoffFrames = 0u;
                    // Slowly adapt ground baseline only when clearly standing on the ground.
                    if (standingPosture &&
                        std::fabs(ankleLiftRatio) <= analyzer->config.landingToleranceRatio &&
                        hipLiftRatio <= analyzer->config.minHipLiftRatio) {
                        analyzer->groundAnkleY =
                            (1.0 - kGroundEmaAlpha) * analyzer->groundAnkleY + kGroundEmaAlpha * lowestAnkleY;
                        analyzer->groundHipY =
                            (1.0 - kGroundEmaAlpha) * analyzer->groundHipY + kGroundEmaAlpha * midHipY;
                    }
                }
            } else {
                const double elapsed = frame.timestamp - analyzer->takeoffTime;
                if (elapsed > analyzer->config.maxAirborneSec) {
                    // Stale flight (e.g., camera panned up or subject stepped onto a box) — abort cleanly.
                    analyzer->isAirborne = false;
                    analyzer->takeoffFrames = 0u;
                    if (standingPosture) {
                        analyzer->groundAnkleY = lowestAnkleY;
                        analyzer->groundHipY = midHipY;
                    }
                } else if (ankleLiftRatio <= analyzer->config.landingToleranceRatio) {
                    // Touchdown!
                    if (elapsed >= analyzer->config.minAirborneSec) {
                        analyzer->jumpCount += 1u;
                        analyzer->lastAirborneSec = elapsed;
                        analyzer->lastJumpHeightMeters = (kGravity * elapsed * elapsed) / 8.0;
                        out.justLanded = true;
                    }
                    analyzer->isAirborne = false;
                    analyzer->takeoffFrames = 0u;
                }
            }
        }
    } else if (analyzer->isAirborne) {
        // Missing ankles or non-upright torso mid-flight — abort airborne state to prevent fake jumps.
        analyzer->isAirborne = false;
        analyzer->takeoffFrames = 0u;
    } else {
        analyzer->takeoffFrames = 0u;
    }

    out.isAirborne = analyzer->isAirborne;
    out.jumpCount = analyzer->jumpCount;
    out.currentAirborneSec = analyzer->isAirborne
        ? std::max(0.0, frame.timestamp - analyzer->takeoffTime)
        : 0.0;
    out.lastAirborneSec = analyzer->lastAirborneSec;
    out.lastJumpHeightMeters = analyzer->lastJumpHeightMeters;
    return out;
}

} // extern "C"
