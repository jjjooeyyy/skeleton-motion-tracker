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

struct ExerciseSpec {
    unsigned primaryLandmark; // ST_KNEE, ST_ELBOW, ST_SHOULDER
    int polarity;             // -1: ready HIGH -> peak LOW -> ready HIGH; +1: ready LOW -> peak HIGH -> ready LOW
    double readyAngle;
    double peakAngle;
    bool useMinWhenBoth;      // true: min(L, R) for flexion; false: mean(L, R) for bilateral overhead
    bool checkElbowSuspectToo;
};

bool specFor(STActivityKind kind, ExerciseSpec &out) {
    switch (kind) {
    case ST_ACTIVITY_SQUAT:
        out = ExerciseSpec{ST_KNEE, -1, 150.0, 110.0, true, false};
        return true;
    case ST_ACTIVITY_PUSH_UP:
        out = ExerciseSpec{ST_ELBOW, -1, 145.0, 110.0, true, false};
        return true;
    case ST_ACTIVITY_LUNGE:
        out = ExerciseSpec{ST_KNEE, -1, 150.0, 110.0, true, false};
        return true;
    case ST_ACTIVITY_BICEP_CURL:
        out = ExerciseSpec{ST_ELBOW, -1, 140.0, 75.0, true, false};
        return true;
    case ST_ACTIVITY_SHOULDER_PRESS:
        out = ExerciseSpec{ST_ELBOW, +1, 75.0, 145.0, false, false};
        return true;
    case ST_ACTIVITY_JUMPING_JACK:
        out = ExerciseSpec{ST_SHOULDER, +1, 45.0, 110.0, false, true};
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

inline double quietNaN() {
    return std::numeric_limits<double>::quiet_NaN();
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

bool computeSideAngleDeg(const STActivitySample &sample, unsigned base,
                         const ExerciseSpec &spec, double &outDeg) {
    const unsigned joint = base + spec.primaryLandmark;
    if (joint >= kLimbJoints) return false;

    const uint32_t suspectMask = sample.suspectBends & ((1u << kLimbJoints) - 1u);
    if ((suspectMask & (1u << joint)) != 0u) return false;
    if (spec.checkElbowSuspectToo && ((suspectMask & (1u << (base + ST_ELBOW))) != 0u)) {
        return false;
    }

    unsigned ia = 0u, ib = 0u, ic = 0u;
    if (spec.primaryLandmark == ST_SHOULDER) {
        ia = base + ST_HIP;
        ib = base + ST_SHOULDER;
        ic = base + ST_ELBOW;
    } else {
        ia = joint - 1u;
        ib = joint;
        ic = joint + 1u;
    }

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

void st_rep_init(STRepCounter *counter, STActivityKind activity, const STRepConfig *config) {
    if (!counter) return;
    std::memset(counter, 0, sizeof(*counter));
    counter->config = sanitizeConfig(config);
    counter->activity = activity;
    counter->lastConcreteActivity = (activity != ST_ACTIVITY_UNKNOWN) ? activity : ST_ACTIVITY_UNKNOWN;
    counter->phase = ST_REP_PHASE_UNKNOWN;
    clearLastRepStats(counter);
}

void st_rep_reset(STRepCounter *counter) {
    if (!counter) return;
    const STRepConfig savedConfig = sanitizeConfig(&counter->config);
    const STActivityKind savedActivity = counter->activity;
    st_rep_init(counter, savedActivity, &savedConfig);
}

void st_rep_set_activity(STRepCounter *counter, STActivityKind activity) {
    if (!counter) return;
    if (activity == counter->activity) return;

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

    ExerciseSpec spec{};
    if (!specFor(counter->activity, spec)) {
        abortPartialRep(counter, true);
        return makeState(counter, false, false, quietNaN(), 0u, 0u);
    }

    const uint32_t allowed = (cfg.allowedSides == 0u) ? kBothSides : (cfg.allowedSides & kBothSides);
    bool leftValid = false;
    bool rightValid = false;
    double leftAngle = 0.0;
    double rightAngle = 0.0;
    uint32_t occludedSides = 0u;

    if ((allowed & ST_ACTIVITY_SIDE_LEFT) != 0u) {
        leftValid = computeSideAngleDeg(*sample, 0u, spec, leftAngle);
        if (!leftValid) occludedSides |= ST_ACTIVITY_SIDE_LEFT;
    }
    if ((allowed & ST_ACTIVITY_SIDE_RIGHT) != 0u) {
        rightValid = computeSideAngleDeg(*sample, ST_LANDMARK_COUNT, spec, rightAngle);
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
        angle = spec.useMinWhenBoth ? std::min(leftAngle, rightAngle)
                                    : 0.5 * (leftAngle + rightAngle);
        activeSide = kBothSides;
    } else if (leftValid) {
        angle = leftAngle;
        activeSide = ST_ACTIVITY_SIDE_LEFT;
    } else {
        angle = rightAngle;
        activeSide = ST_ACTIVITY_SIDE_RIGHT;
    }

    const double mid = 0.5 * (spec.readyAngle + spec.peakAngle);
    const bool atReady = (spec.polarity < 0) ? (angle >= spec.readyAngle) : (angle <= spec.readyAngle);
    const bool atPeak = (spec.polarity < 0) ? (angle <= spec.peakAngle) : (angle >= spec.peakAngle);
    const bool pastMidToPeak = (spec.polarity < 0) ? (angle < mid) : (angle > mid);
    const bool pastMidToReady = (spec.polarity < 0) ? (angle > mid) : (angle < mid);

    bool justCompleted = false;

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
        if (pastMidToPeak || atPeak) {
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
        if (pastMidToReady || atReady) {
            counter->phase = ST_REP_PHASE_RETURNING;
            counter->dwellCount = atReady ? 1u : 0u;
            if (counter->dwellCount >= cfg.minDwellFrames) {
                const double duration = counter->hasRepStart ? (ts - counter->repStartTime) : 0.0;
                if (duration >= cfg.minRepDuration) {
                    ++counter->reps;
                    justCompleted = true;
                    counter->lastRepDurationSec = duration;
                    counter->lastRepMinAngleDeg = counter->repMinAngle;
                    counter->lastRepMaxAngleDeg = counter->repMaxAngle;
                }
                counter->phase = ST_REP_PHASE_READY;
                counter->dwellCount = 0u;
                counter->hasRepStart = false;
            }
        }
        break;

    case ST_REP_PHASE_RETURNING:
        counter->repMinAngle = std::min(counter->repMinAngle, angle);
        counter->repMaxAngle = std::max(counter->repMaxAngle, angle);
        if (atReady) {
            if (++counter->dwellCount >= cfg.minDwellFrames) {
                const double duration = counter->hasRepStart ? (ts - counter->repStartTime) : 0.0;
                if (duration >= cfg.minRepDuration) {
                    ++counter->reps;
                    justCompleted = true;
                    counter->lastRepDurationSec = duration;
                    counter->lastRepMinAngleDeg = counter->repMinAngle;
                    counter->lastRepMaxAngleDeg = counter->repMaxAngle;
                }
                counter->phase = ST_REP_PHASE_READY;
                counter->dwellCount = 0u;
                counter->hasRepStart = false;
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
