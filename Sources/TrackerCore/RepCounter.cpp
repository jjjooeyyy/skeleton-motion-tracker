#include "RepCounter.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>

namespace {

constexpr unsigned kLimbJoints = 2 * ST_LANDMARK_COUNT;
constexpr double kPi = 3.14159265358979323846;
constexpr double kDefaultMaxGap = 0.15;
constexpr double kDefaultMaxOcclusionDuration = 0.50;
constexpr double kDefaultMinRepDuration = 0.35;
constexpr unsigned kDefaultMinDwellFrames = 3u;
constexpr uint32_t kBothSides = ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT;

inline double quietNaN() {
    return std::numeric_limits<double>::quiet_NaN();
}

bool isSideDisabled(uint32_t a, uint32_t b, uint32_t c) {
    return a >= ST_JOINT_COUNT && b >= ST_JOINT_COUNT && c >= ST_JOINT_COUNT;
}

bool isValidTriplet(uint32_t a, uint32_t b, uint32_t c) {
    return a < ST_JOINT_COUNT && b < ST_JOINT_COUNT && c < ST_JOINT_COUNT &&
           a != b && b != c && a != c;
}

bool normalizeRule(const STRepRuleSpec &in, STRepRuleSpec &out) {
    const bool leftDisabled = isSideDisabled(in.leftA, in.leftB, in.leftC);
    const bool rightDisabled = isSideDisabled(in.rightA, in.rightB, in.rightC);
    const bool leftValid = !leftDisabled && isValidTriplet(in.leftA, in.leftB, in.leftC);
    const bool rightValid = !rightDisabled && isValidTriplet(in.rightA, in.rightB, in.rightC);

    if ((!leftDisabled && !leftValid) || (!rightDisabled && !rightValid)) return false;
    if (!leftValid && !rightValid) return false;

    if (in.inverted != 0 && in.inverted != 1) return false;
    if (in.combineMode < ST_REP_COMBINE_MIN || in.combineMode > ST_REP_COMBINE_MAX) return false;

    if (!std::isfinite(in.readyAngleDeg) || !std::isfinite(in.peakAngleDeg) ||
        !std::isfinite(in.minRomDeg)) {
        return false;
    }
    if (in.readyAngleDeg < 0.0 || in.readyAngleDeg > 180.0 ||
        in.peakAngleDeg < 0.0 || in.peakAngleDeg > 180.0 ||
        in.minRomDeg < 0.0 || in.minRomDeg > 180.0) {
        return false;
    }

    const double mid = 0.5 * (in.readyAngleDeg + in.peakAngleDeg);
    const double enter = std::isnan(in.enterApproachDeg) ? mid : in.enterApproachDeg;
    const double exit = std::isnan(in.exitPeakDeg) ? mid : in.exitPeakDeg;
    if (!std::isfinite(enter) || !std::isfinite(exit) ||
        enter < 0.0 || enter > 180.0 || exit < 0.0 || exit > 180.0) {
        return false;
    }

    if (in.inverted == 0) {
        if (!(in.readyAngleDeg > in.peakAngleDeg + 1e-6)) return false;
        if (enter > in.readyAngleDeg || enter < in.peakAngleDeg) return false;
        if (exit > in.readyAngleDeg || exit < in.peakAngleDeg) return false;
    } else {
        if (!(in.peakAngleDeg > in.readyAngleDeg + 1e-6)) return false;
        if (enter < in.readyAngleDeg || enter > in.peakAngleDeg) return false;
        if (exit < in.readyAngleDeg || exit > in.peakAngleDeg) return false;
    }

    const uint32_t enabledSides = (leftValid ? ST_ACTIVITY_SIDE_LEFT : 0u) |
                                  (rightValid ? ST_ACTIVITY_SIDE_RIGHT : 0u);
    const uint32_t reqSides = in.allowedSides & kBothSides;
    if (reqSides != 0u && (enabledSides & reqSides) == 0u) return false;

    out = in;
    if (leftDisabled) {
        out.leftA = ST_JOINT_COUNT;
        out.leftB = ST_JOINT_COUNT;
        out.leftC = ST_JOINT_COUNT;
        out.leftSuspectMask = 0u;
    } else {
        out.leftSuspectMask &= ((1u << kLimbJoints) - 1u);
    }
    if (rightDisabled) {
        out.rightA = ST_JOINT_COUNT;
        out.rightB = ST_JOINT_COUNT;
        out.rightC = ST_JOINT_COUNT;
        out.rightSuspectMask = 0u;
    } else {
        out.rightSuspectMask &= ((1u << kLimbJoints) - 1u);
    }
    out.enterApproachDeg = enter;
    out.exitPeakDeg = exit;
    out.allowedSides = reqSides;
    return true;
}

bool rulesEqual(const STRepRuleSpec &a, const STRepRuleSpec &b) {
    return a.leftA == b.leftA && a.leftB == b.leftB && a.leftC == b.leftC &&
           a.rightA == b.rightA && a.rightB == b.rightB && a.rightC == b.rightC &&
           a.leftSuspectMask == b.leftSuspectMask && a.rightSuspectMask == b.rightSuspectMask &&
           a.inverted == b.inverted &&
           a.readyAngleDeg == b.readyAngleDeg &&
           a.enterApproachDeg == b.enterApproachDeg &&
           a.peakAngleDeg == b.peakAngleDeg &&
           a.exitPeakDeg == b.exitPeakDeg &&
           a.minRomDeg == b.minRomDeg &&
           a.combineMode == b.combineMode &&
           a.allowedSides == b.allowedSides;
}

bool builtInRuleFor(STActivityKind kind, STRepRuleSpec &out) {
    const unsigned L = 0u;
    const unsigned R = ST_LANDMARK_COUNT;
    switch (kind) {
    case ST_ACTIVITY_SQUAT:
        out = STRepRuleSpec{
            L + ST_HIP, L + ST_KNEE, L + ST_ANKLE,
            R + ST_HIP, R + ST_KNEE, R + ST_ANKLE,
            1u << (L + ST_KNEE), 1u << (R + ST_KNEE),
            0, 150.0, 130.0, 110.0, 130.0, 0.0,
            ST_REP_COMBINE_MIN, 0u
        };
        return true;
    case ST_ACTIVITY_PUSH_UP:
        out = STRepRuleSpec{
            L + ST_SHOULDER, L + ST_ELBOW, L + ST_WRIST,
            R + ST_SHOULDER, R + ST_ELBOW, R + ST_WRIST,
            1u << (L + ST_ELBOW), 1u << (R + ST_ELBOW),
            0, 145.0, 127.5, 110.0, 127.5, 0.0,
            ST_REP_COMBINE_MIN, 0u
        };
        return true;
    case ST_ACTIVITY_LUNGE:
        out = STRepRuleSpec{
            L + ST_HIP, L + ST_KNEE, L + ST_ANKLE,
            R + ST_HIP, R + ST_KNEE, R + ST_ANKLE,
            1u << (L + ST_KNEE), 1u << (R + ST_KNEE),
            0, 150.0, 130.0, 110.0, 130.0, 0.0,
            ST_REP_COMBINE_MIN, 0u
        };
        return true;
    case ST_ACTIVITY_BICEP_CURL:
        out = STRepRuleSpec{
            L + ST_SHOULDER, L + ST_ELBOW, L + ST_WRIST,
            R + ST_SHOULDER, R + ST_ELBOW, R + ST_WRIST,
            1u << (L + ST_ELBOW), 1u << (R + ST_ELBOW),
            0, 140.0, 107.5, 75.0, 107.5, 0.0,
            ST_REP_COMBINE_MIN, 0u
        };
        return true;
    case ST_ACTIVITY_SHOULDER_PRESS:
        out = STRepRuleSpec{
            L + ST_SHOULDER, L + ST_ELBOW, L + ST_WRIST,
            R + ST_SHOULDER, R + ST_ELBOW, R + ST_WRIST,
            1u << (L + ST_ELBOW), 1u << (R + ST_ELBOW),
            1, 75.0, 110.0, 145.0, 110.0, 0.0,
            ST_REP_COMBINE_MEAN, 0u
        };
        return true;
    case ST_ACTIVITY_JUMPING_JACK:
        out = STRepRuleSpec{
            L + ST_HIP, L + ST_SHOULDER, L + ST_ELBOW,
            R + ST_HIP, R + ST_SHOULDER, R + ST_ELBOW,
            (1u << (L + ST_SHOULDER)) | (1u << (L + ST_ELBOW)),
            (1u << (R + ST_SHOULDER)) | (1u << (R + ST_ELBOW)),
            1, 45.0, 77.5, 110.0, 77.5, 0.0,
            ST_REP_COMBINE_MEAN, 0u
        };
        return true;
    default:
        return false;
    }
}

STRepConfig sanitizeConfig(const STRepConfig *config) {
    STRepConfig out = st_rep_default_config();
    if (!config) return out;
    if (std::isfinite(config->maxGap) && config->maxGap > 0.0) {
        out.maxGap = config->maxGap;
    }
    if (std::isfinite(config->maxOcclusionDuration) && config->maxOcclusionDuration >= 0.0) {
        out.maxOcclusionDuration = config->maxOcclusionDuration;
    }
    if (std::isfinite(config->minRepDuration) && config->minRepDuration >= 0.0) {
        out.minRepDuration = config->minRepDuration;
    }
    if (config->minDwellFrames >= 1u) {
        out.minDwellFrames = config->minDwellFrames;
    }
    out.allowedSides = config->allowedSides & kBothSides;
    return out;
}

void clearLastRepStats(STRepCounter *counter) {
    counter->lastRepDurationSec = quietNaN();
    counter->lastRepMinAngleDeg = quietNaN();
    counter->lastRepMaxAngleDeg = quietNaN();
}

void abortPartialRep(STRepCounter *counter, bool clearOcclusion) {
    counter->phase = ST_REP_PHASE_UNKNOWN;
    counter->dwellCount = 0u;
    counter->hasRepStart = false;
    counter->repStartTime = 0.0;
    counter->repMinAngle = 0.0;
    counter->repMaxAngle = 0.0;
    if (clearOcclusion) {
        counter->isHoldingOcclusion = false;
        counter->occlusionStartTime = 0.0;
    }
}

STRepState makeState(const STRepCounter *counter, bool justCompleted, bool isOccluded,
                     double activeAngleDeg, uint32_t activeSide, uint32_t occludedSides) {
    STRepState state{};
    state.activity = counter->activity;
    state.phase = counter->phase;
    state.reps = counter->reps;
    state.justCompletedRep = justCompleted;
    state.isOccluded = isOccluded;
    state.activeAngleDeg = activeAngleDeg;
    state.activeSide = activeSide;
    state.occludedSides = occludedSides;
    state.lastRepDurationSec = counter->lastRepDurationSec;
    state.lastRepMinAngleDeg = counter->lastRepMinAngleDeg;
    state.lastRepMaxAngleDeg = counter->lastRepMaxAngleDeg;
    return state;
}

bool computeTripletAngleDeg(const STActivitySample &sample,
                            uint32_t ia, uint32_t ib, uint32_t ic,
                            uint32_t ruleSuspectMask, double &outDeg) {
    if (!isValidTriplet(ia, ib, ic)) return false;

    const uint32_t suspectMask = sample.suspectBends & ((1u << kLimbJoints) - 1u);
    if ((suspectMask & ruleSuspectMask) != 0u) return false;

    const uint32_t needMask = (1u << ia) | (1u << ib) | (1u << ic);
    if ((sample.frame.present & needMask) != needMask) return false;

    const double w = sample.frame.width;
    const double h = sample.frame.height;
    const double ax = sample.frame.samples[ia].x * w;
    const double ay = sample.frame.samples[ia].y * h;
    const double bx = sample.frame.samples[ib].x * w;
    const double by = sample.frame.samples[ib].y * h;
    const double cx = sample.frame.samples[ic].x * w;
    const double cy = sample.frame.samples[ic].y * h;
    if (!std::isfinite(ax) || !std::isfinite(ay) ||
        !std::isfinite(bx) || !std::isfinite(by) ||
        !std::isfinite(cx) || !std::isfinite(cy)) {
        return false;
    }

    const double v1x = ax - bx;
    const double v1y = ay - by;
    const double v2x = cx - bx;
    const double v2y = cy - by;
    const double n1 = std::hypot(v1x, v1y);
    const double n2 = std::hypot(v2x, v2y);
    if (n1 <= 1e-6 || n2 <= 1e-6) return false;

    const double cosv = std::clamp((v1x * v2x + v1y * v2y) / (n1 * n2), -1.0, 1.0);
    outDeg = std::acos(cosv) * 180.0 / kPi;
    return std::isfinite(outDeg);
}

} // namespace

extern "C" {

STRepConfig st_rep_default_config(void) {
    return STRepConfig{
        kDefaultMaxGap,
        kDefaultMaxOcclusionDuration,
        kDefaultMinRepDuration,
        kDefaultMinDwellFrames,
        0u
    };
}

bool st_rep_rule_for_activity(STActivityKind activity, STRepRuleSpec *out_rule) {
    if (!out_rule) return false;
    STRepRuleSpec rule{};
    if (!builtInRuleFor(activity, rule)) return false;
    *out_rule = rule;
    return true;
}

bool st_rep_validate_rule(const STRepRuleSpec *rule) {
    if (!rule) return false;
    STRepRuleSpec normalized{};
    return normalizeRule(*rule, normalized);
}

void st_rep_init(STRepCounter *counter, STActivityKind activity, const STRepConfig *config) {
    if (!counter) return;
    std::memset(counter, 0, sizeof(*counter));
    counter->config = sanitizeConfig(config);
    counter->activity = activity;
    counter->lastConcreteActivity = (activity != ST_ACTIVITY_UNKNOWN) ? activity : ST_ACTIVITY_UNKNOWN;
    counter->hasCustomRule = false;
    counter->phase = ST_REP_PHASE_UNKNOWN;
    clearLastRepStats(counter);
}

bool st_rep_init_custom(STRepCounter *counter, const STRepRuleSpec *rule, const STRepConfig *config) {
    if (!counter) return false;
    st_rep_init(counter, ST_ACTIVITY_UNKNOWN, config);
    if (!rule) return false;
    STRepRuleSpec normalized{};
    if (!normalizeRule(*rule, normalized)) return false;
    counter->hasCustomRule = true;
    counter->customRule = normalized;
    return true;
}

void st_rep_reset(STRepCounter *counter) {
    if (!counter) return;
    const STRepConfig savedConfig = sanitizeConfig(&counter->config);
    const STActivityKind savedActivity = counter->activity;
    const bool savedHasCustom = counter->hasCustomRule;
    const STRepRuleSpec savedCustom = counter->customRule;
    if (savedHasCustom) {
        st_rep_init_custom(counter, &savedCustom, &savedConfig);
    } else {
        st_rep_init(counter, savedActivity, &savedConfig);
    }
}

void st_rep_set_activity(STRepCounter *counter, STActivityKind activity) {
    if (!counter) return;
    if (!counter->hasCustomRule && activity == counter->activity) return;

    if (counter->hasCustomRule) {
        counter->hasCustomRule = false;
        std::memset(&counter->customRule, 0, sizeof(counter->customRule));
        counter->reps = 0u;
        clearLastRepStats(counter);
        counter->activity = activity;
        counter->lastConcreteActivity = (activity != ST_ACTIVITY_UNKNOWN) ? activity : ST_ACTIVITY_UNKNOWN;
        abortPartialRep(counter, true);
        return;
    }

    if (activity == ST_ACTIVITY_UNKNOWN) {
        counter->activity = ST_ACTIVITY_UNKNOWN;
        abortPartialRep(counter, true);
        return;
    }

    if (counter->lastConcreteActivity != ST_ACTIVITY_UNKNOWN &&
        counter->lastConcreteActivity != activity) {
        counter->reps = 0u;
        clearLastRepStats(counter);
    }
    counter->activity = activity;
    counter->lastConcreteActivity = activity;
    abortPartialRep(counter, true);
}

bool st_rep_set_custom_rule(STRepCounter *counter, const STRepRuleSpec *rule) {
    if (!counter || !rule) return false;
    STRepRuleSpec normalized{};
    if (!normalizeRule(*rule, normalized)) return false;
    if (counter->hasCustomRule && rulesEqual(counter->customRule, normalized)) {
        return true;
    }
    counter->hasCustomRule = true;
    counter->customRule = normalized;
    counter->activity = ST_ACTIVITY_UNKNOWN;
    counter->lastConcreteActivity = ST_ACTIVITY_UNKNOWN;
    counter->reps = 0u;
    clearLastRepStats(counter);
    abortPartialRep(counter, true);
    return true;
}

STRepState st_rep_update(STRepCounter *counter, const STActivitySample *sample, bool acquired) {
    if (!counter) {
        STRepState empty{};
        empty.activeAngleDeg = quietNaN();
        empty.lastRepDurationSec = quietNaN();
        empty.lastRepMinAngleDeg = quietNaN();
        empty.lastRepMaxAngleDeg = quietNaN();
        return empty;
    }

    const STRepConfig cfg = sanitizeConfig(&counter->config);
    counter->config = cfg;

    if (!sample || sample->lockID == 0u ||
        !std::isfinite(sample->frame.timestamp) ||
        !std::isfinite(sample->frame.width) || !std::isfinite(sample->frame.height) ||
        sample->frame.width <= 0.0 || sample->frame.height <= 0.0) {
        abortPartialRep(counter, true);
        counter->hasLast = false;
        counter->lockID = 0u;
        return makeState(counter, false, false, quietNaN(), 0u, 0u);
    }

    const double ts = sample->frame.timestamp;
    bool discontinuity = acquired || !counter->hasLast ||
                         sample->lockID != counter->lockID ||
                         sample->frame.width != counter->width ||
                         sample->frame.height != counter->height;
    if (!discontinuity) {
        const double dt = ts - counter->lastTimestamp;
        if (dt <= 0.0 || dt > cfg.maxGap) discontinuity = true;
    }
    if (discontinuity) {
        abortPartialRep(counter, true);
    }

    counter->lockID = sample->lockID;
    counter->width = sample->frame.width;
    counter->height = sample->frame.height;
    counter->lastTimestamp = ts;
    counter->hasLast = true;

    STRepRuleSpec rule{};
    if (counter->hasCustomRule) {
        if (!normalizeRule(counter->customRule, rule)) {
            abortPartialRep(counter, true);
            return makeState(counter, false, false, quietNaN(), 0u, 0u);
        }
    } else if (!builtInRuleFor(counter->activity, rule)) {
        abortPartialRep(counter, true);
        return makeState(counter, false, false, quietNaN(), 0u, 0u);
    }

    const bool hasLeftTriplet = isValidTriplet(rule.leftA, rule.leftB, rule.leftC);
    const bool hasRightTriplet = isValidTriplet(rule.rightA, rule.rightB, rule.rightC);
    uint32_t allowed = (hasLeftTriplet ? ST_ACTIVITY_SIDE_LEFT : 0u) |
                       (hasRightTriplet ? ST_ACTIVITY_SIDE_RIGHT : 0u);
    if (rule.allowedSides != 0u) allowed &= (rule.allowedSides & kBothSides);
    if (cfg.allowedSides != 0u) allowed &= (cfg.allowedSides & kBothSides);
    if (allowed == 0u) {
        abortPartialRep(counter, true);
        return makeState(counter, false, false, quietNaN(), 0u, 0u);
    }

    bool leftValid = false;
    bool rightValid = false;
    double leftAngle = 0.0;
    double rightAngle = 0.0;
    uint32_t occludedSides = 0u;

    if ((allowed & ST_ACTIVITY_SIDE_LEFT) != 0u) {
        leftValid = computeTripletAngleDeg(*sample, rule.leftA, rule.leftB, rule.leftC,
                                           rule.leftSuspectMask, leftAngle);
        if (!leftValid) occludedSides |= ST_ACTIVITY_SIDE_LEFT;
    }
    if ((allowed & ST_ACTIVITY_SIDE_RIGHT) != 0u) {
        rightValid = computeTripletAngleDeg(*sample, rule.rightA, rule.rightB, rule.rightC,
                                            rule.rightSuspectMask, rightAngle);
        if (!rightValid) occludedSides |= ST_ACTIVITY_SIDE_RIGHT;
    }

    if (!leftValid && !rightValid) {
        if (!counter->isHoldingOcclusion) {
            counter->isHoldingOcclusion = true;
            counter->occlusionStartTime = ts;
        } else if (ts - counter->occlusionStartTime > cfg.maxOcclusionDuration) {
            abortPartialRep(counter, false);
        }
        return makeState(counter, false, true, quietNaN(), 0u, occludedSides);
    }

    // At least one allowed side has a clean, non-suspect angle.
    counter->isHoldingOcclusion = false;
    counter->occlusionStartTime = 0.0;

    double angle = 0.0;
    uint32_t activeSide = 0u;
    if (leftValid && rightValid) {
        if (rule.combineMode == ST_REP_COMBINE_MEAN) {
            angle = 0.5 * (leftAngle + rightAngle);
        } else if (rule.combineMode == ST_REP_COMBINE_MAX) {
            angle = std::max(leftAngle, rightAngle);
        } else {
            angle = std::min(leftAngle, rightAngle);
        }
        activeSide = kBothSides;
    } else if (leftValid) {
        angle = leftAngle;
        activeSide = ST_ACTIVITY_SIDE_LEFT;
    } else {
        angle = rightAngle;
        activeSide = ST_ACTIVITY_SIDE_RIGHT;
    }

    const bool inverted = (rule.inverted != 0);
    const bool atReady = !inverted ? (angle >= rule.readyAngleDeg) : (angle <= rule.readyAngleDeg);
    const bool atPeak = !inverted ? (angle <= rule.peakAngleDeg) : (angle >= rule.peakAngleDeg);
    const bool pastEnterToPeak = !inverted ? (angle < rule.enterApproachDeg) : (angle > rule.enterApproachDeg);
    const bool pastExitToReady = !inverted ? (angle > rule.exitPeakDeg) : (angle < rule.exitPeakDeg);

    bool justCompleted = false;

    auto tryCompleteRep = [&]() {
        const double duration = counter->hasRepStart ? (ts - counter->repStartTime) : 0.0;
        const double rom = counter->repMaxAngle - counter->repMinAngle;
        if (duration >= cfg.minRepDuration && rom >= rule.minRomDeg) {
            ++counter->reps;
            justCompleted = true;
            counter->lastRepDurationSec = duration;
            counter->lastRepMinAngleDeg = counter->repMinAngle;
            counter->lastRepMaxAngleDeg = counter->repMaxAngle;
        }
        counter->phase = ST_REP_PHASE_READY;
        counter->dwellCount = 0u;
        counter->hasRepStart = false;
    };

    switch (counter->phase) {
    case ST_REP_PHASE_UNKNOWN:
        if (atReady) {
            if (++counter->dwellCount >= cfg.minDwellFrames) {
                counter->phase = ST_REP_PHASE_READY;
                counter->dwellCount = 0u;
            }
        } else {
            counter->dwellCount = 0u;
        }
        break;

    case ST_REP_PHASE_READY:
        if (pastEnterToPeak || atPeak) {
            counter->phase = ST_REP_PHASE_APPROACHING;
            counter->hasRepStart = true;
            counter->repStartTime = ts;
            counter->repMinAngle = angle;
            counter->repMaxAngle = angle;
            counter->dwellCount = atPeak ? 1u : 0u;
            if (counter->dwellCount >= cfg.minDwellFrames) {
                counter->phase = ST_REP_PHASE_PEAK;
                counter->dwellCount = 0u;
            }
        }
        break;

    case ST_REP_PHASE_APPROACHING:
        counter->repMinAngle = std::min(counter->repMinAngle, angle);
        counter->repMaxAngle = std::max(counter->repMaxAngle, angle);
        if (atPeak) {
            if (++counter->dwellCount >= cfg.minDwellFrames) {
                counter->phase = ST_REP_PHASE_PEAK;
                counter->dwellCount = 0u;
            }
        } else if (atReady) {
            counter->phase = ST_REP_PHASE_READY;
            counter->dwellCount = 0u;
            counter->hasRepStart = false;
        } else {
            counter->dwellCount = 0u;
        }
        break;

    case ST_REP_PHASE_PEAK:
        counter->repMinAngle = std::min(counter->repMinAngle, angle);
        counter->repMaxAngle = std::max(counter->repMaxAngle, angle);
        if (pastExitToReady || atReady) {
            counter->phase = ST_REP_PHASE_RETURNING;
            counter->dwellCount = atReady ? 1u : 0u;
            if (counter->dwellCount >= cfg.minDwellFrames) {
                tryCompleteRep();
            }
        }
        break;

    case ST_REP_PHASE_RETURNING:
        counter->repMinAngle = std::min(counter->repMinAngle, angle);
        counter->repMaxAngle = std::max(counter->repMaxAngle, angle);
        if (atReady) {
            if (++counter->dwellCount >= cfg.minDwellFrames) {
                tryCompleteRep();
            }
        } else if (atPeak) {
            counter->phase = ST_REP_PHASE_PEAK;
            counter->dwellCount = 0u;
        } else {
            counter->dwellCount = 0u;
        }
        break;
    }

    return makeState(counter, justCompleted, false, angle, activeSide, occludedSides);
}

} // extern "C"
