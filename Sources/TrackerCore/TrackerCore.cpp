#include "TrackerCore.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace {

constexpr double lossGrace = 0.75;
constexpr double nominalDt = 1.0 / 30.0;
// Steps at or under one 20 fps tick keep the original per-frame caps.
constexpr double singleStep = 0.05;
constexpr double acquireQuality = 0.45;
constexpr double holdQuality = 0.30;
constexpr double minScaleRatio = 0.65;
constexpr double maxScaleRatio = 1.5;
constexpr double movementFactor = 0.45;
constexpr uint32_t bit(unsigned joint) { return uint32_t{1} << joint; }
constexpr uint32_t torso = bit(ST_SHOULDER) | bit(ST_HIP)
    | bit(ST_LANDMARK_COUNT + ST_SHOULDER) | bit(ST_LANDMARK_COUNT + ST_HIP);

struct Bounds {
    double minX = std::numeric_limits<double>::infinity();
    double minY = minX;
    double maxX = -minX;
    double maxY = maxX;

    void add(double x, double y) {
        minX = std::min(minX, x);
        minY = std::min(minY, y);
        maxX = std::max(maxX, x);
        maxY = std::max(maxY, y);
    }

    double width() const { return std::max(0.0, maxX - minX); }
    double height() const { return std::max(0.0, maxY - minY); }
    double diagonal() const { return std::hypot(width(), height()); }
};

struct SideRead {
    double mean = 0;
    unsigned count = 0;
};

Bounds imageBounds(const STFrame &frame, uint32_t mask) {
    Bounds bounds;
    for (unsigned joint = 0; joint < ST_JOINT_COUNT; ++joint) {
        if (!(mask & bit(joint))) continue;
        auto point = frame.samples[joint];
        bounds.add(point.x * frame.width, point.y * frame.height);
    }
    return bounds;
}

double spanFor(double dt) {
    if (!(dt > singleStep) || !std::isfinite(dt)) return 1;
    // Two frame-times cover one dropped 30 fps frame. A longer gap does not
    // get a larger budget, so a far detection stays a different person.
    return std::min(2.0, std::max(1.0, dt / nominalDt));
}

double trackingDt(const STLock &lock, double now) {
    if (!lock.hasUsableTime) return nominalDt;
    const double elapsed = now - lock.lastUsableAt;
    if (!std::isfinite(elapsed) || elapsed <= 0) return nominalDt;
    return elapsed;
}

double matchCost(const STLock &lock, const STFrame &frame, uint32_t matchJoints, double now) {
    const double noMatch = std::numeric_limits<double>::infinity();
    const auto &previous = lock.previous;
    const auto shared = lock.matchedJoints & matchJoints;
    const double minimumScale = previous.height * 0.04;
    const auto sharedTorso = shared & torso;
    const auto keys = imageBounds(previous, sharedTorso).diagonal() >= minimumScale ? sharedTorso : shared;
    if (!keys || !(keys & (keys - 1))) return noMatch;
    const double scale = imageBounds(previous, keys).diagonal();
    if (scale < minimumScale) return noMatch;
    const double span = spanFor(trackingDt(lock, now));
    const double ratio = imageBounds(frame, keys).diagonal() / scale;
    if (ratio < std::pow(minScaleRatio, span) || ratio > std::pow(maxScaleRatio, span)) return noMatch;

    double total = 0;
    unsigned count = 0;
    for (unsigned joint = 0; joint < ST_JOINT_COUNT; ++joint) {
        if (!(keys & bit(joint))) continue;
        const auto before = previous.samples[joint];
        const auto after = frame.samples[joint];
        const double movement = std::hypot(before.x * previous.width - after.x * frame.width,
                                           before.y * previous.height - after.y * frame.height);
        if (movement > scale * movementFactor * span) return noMatch;
        total += movement;
        ++count;
    }
    return total / count / scale + std::abs(std::log(ratio));
}

SideRead bestSide(const STFrame &frame, uint32_t visible) {
    SideRead best;
    for (unsigned side : {0u, unsigned(ST_LANDMARK_COUNT)}) {
        double sum = 0;
        unsigned count = 0;
        for (unsigned landmark = 0; landmark < ST_LANDMARK_COUNT; ++landmark) {
            const unsigned joint = side + landmark;
            if (!(visible & bit(joint))) continue;
            sum += frame.samples[joint].confidence;
            ++count;
        }
        if (count < 2) continue;
        const double mean = sum / count;
        if (count > best.count || (count == best.count && mean > best.mean)) best = {mean, count};
    }
    return best;
}

bool sideComplete(uint32_t visible, unsigned side, const unsigned *required, size_t requiredCount) {
    for (size_t i = 0; i < requiredCount; ++i) {
        if (!(visible & bit(side + required[i]))) return false;
    }
    return requiredCount > 0;
}

SideRead readComplete(const STFrame &frame, uint32_t visible, unsigned side, const unsigned *required,
                     size_t requiredCount) {
    double sum = 0;
    unsigned count = 0;
    for (size_t index = 0; index < requiredCount; ++index) {
        const unsigned joint = side + required[index];
        if (!(visible & bit(joint))) continue;
        sum += frame.samples[joint].confidence;
        ++count;
    }
    if (!count) return {};
    return {sum / count, count};
}

SideRead chosenSide(const STFrame &frame, uint32_t visible, const unsigned *required,
                    size_t requiredCount, bool &complete) {
    complete = false;
    SideRead best;
    for (unsigned side : {0u, unsigned(ST_LANDMARK_COUNT)}) {
        if (!sideComplete(visible, side, required, requiredCount)) continue;
        const SideRead sideRead = readComplete(frame, visible, side, required, requiredCount);
        complete = true;
        if (sideRead.mean > best.mean) best = sideRead;
    }
    if (complete) return best;
    return bestSide(frame, visible);
}

double geometricScore(double quality, const Bounds &bounds) {
    const double distance = std::hypot((bounds.minX + bounds.maxX) / 2 - 0.5,
                                       (bounds.minY + bounds.maxY) / 2 - 0.5);
    return quality + 2 * std::sqrt(bounds.width() * bounds.height()) - 2 * distance;
}

double activeGrace(const STLock &lock) {
    if (!(lock.frameInterval > 0)) return lossGrace;
    return std::max(lossGrace, lock.frameInterval * 3);
}

void noteCall(STLock *lock, double now) {
    if (lock->hasCallTime && now > lock->lastCallAt) {
        const double step = now - lock->lastCallAt;
        const bool first = !(lock->frameInterval > 0);
        if (step > 0 && step <= lossGrace && (first || step <= lock->frameInterval * 1.5)) {
            lock->frameInterval = step;
        }
    }
    lock->lastCallAt = now;
    lock->hasCallTime = true;
}

// Vision sometimes exchanges left and right labels without moving the person.
// A full exchange is the same subject. A partial exchange still fails the caps.
uint32_t swappedBits(uint32_t mask) {
    const uint32_t midline = bit(ST_NOSE) | bit(ST_NECK) | bit(ST_ROOT);
    uint32_t out = mask & midline;
    for (unsigned landmark = 0; landmark < ST_LANDMARK_COUNT; ++landmark) {
        if (mask & bit(landmark)) out |= bit(landmark + ST_LANDMARK_COUNT);
        if (mask & bit(landmark + ST_LANDMARK_COUNT)) out |= bit(landmark);
    }
    if (mask & bit(ST_LEFT_EYE)) out |= bit(ST_RIGHT_EYE);
    if (mask & bit(ST_RIGHT_EYE)) out |= bit(ST_LEFT_EYE);
    if (mask & bit(ST_LEFT_EAR)) out |= bit(ST_RIGHT_EAR);
    if (mask & bit(ST_RIGHT_EAR)) out |= bit(ST_LEFT_EAR);
    return out;
}

STFrame swappedSides(const STFrame &frame) {
    STFrame out = frame;
    out.present = swappedBits(frame.present);
    for (unsigned landmark = 0; landmark < ST_LANDMARK_COUNT; ++landmark) {
        out.samples[landmark] = frame.samples[landmark + ST_LANDMARK_COUNT];
        out.samples[landmark + ST_LANDMARK_COUNT] = frame.samples[landmark];
    }
    out.samples[ST_LEFT_EYE] = frame.samples[ST_RIGHT_EYE];
    out.samples[ST_RIGHT_EYE] = frame.samples[ST_LEFT_EYE];
    out.samples[ST_LEFT_EAR] = frame.samples[ST_RIGHT_EAR];
    out.samples[ST_RIGHT_EAR] = frame.samples[ST_LEFT_EAR];
    return out;
}

void dropLock(STLock *lock, double now) {
    *lock = {};
    noteCall(lock, now);
}

} // namespace

void st_set_sample(STFrame *frame, unsigned joint, STSample sample) {
    if (joint >= ST_JOINT_COUNT) return;
    frame->samples[joint] = sample;
    frame->present |= bit(joint);
}

bool st_sample_is_visible(STSample sample, STRegion interior) {
    return sample.confidence >= 0.30f
        && sample.x >= interior.x && sample.x < interior.x + interior.width
        && sample.y >= interior.y && sample.y < interior.y + interior.height;
}

double st_loss_grace(void) { return lossGrace; }

void st_reset(STLock *lock) {
    if (lock) *lock = {};
}

ptrdiff_t st_select(STLock *lock, const STFrame *frames, size_t count,
                    const unsigned *required, size_t requiredCount,
                    STRegion crop, STRegion interior, double now) {
    const double grace = activeGrace(*lock);
    const bool expired = lock->hasUsableTime && now - lock->lastUsableAt >= grace;
    const bool held = lock->matchedJoints != 0;
    noteCall(lock, now);
    if (!requiredCount || !(crop.width > 0 && crop.height > 0) || !std::isfinite(now)) {
        if (held && expired) dropLock(lock, now);
        return -1;
    }

    uint32_t matching = 0;
    for (unsigned joint = 0; joint < 2 * ST_LANDMARK_COUNT; ++joint) matching |= bit(joint);
    for (size_t i = 0; i < requiredCount; ++i) {
        if (required[i] >= ST_LANDMARK_COUNT) {
            if (held && expired) dropLock(lock, now);
            return -1;
        }
    }

    const bool locked = held;
    double best = std::numeric_limits<double>::infinity();
    double runnerUp = best;
    ptrdiff_t selected = -1;
    uint32_t selectedMask = 0;
    STFrame selectedFrame{};
    bool usable = false;
    for (size_t i = 0; i < count; ++i) {
        const auto &frame = frames[i];
        if (!(frame.width > 0 && frame.height > 0)) continue;
        uint32_t visible = 0;
        Bounds bounds;
        for (unsigned joint = 0; joint < ST_JOINT_COUNT; ++joint) {
            if (!(frame.present & bit(joint))) continue;
            const auto sample = frame.samples[joint];
            if (!st_sample_is_visible(sample, interior)) continue;
            visible |= bit(joint);
            bounds.add((sample.x - crop.x) / crop.width, (sample.y - crop.y) / crop.height);
        }
        const uint32_t matchJoints = visible & matching;
        if (!matchJoints || !(matchJoints & (matchJoints - 1))) continue;
        bool complete = false;
        const SideRead side = chosenSide(frame, visible, required, requiredCount, complete);
        const bool enough = complete || side.count >= 2;
        const bool acquired = enough && side.mean >= acquireQuality;
        const double score = acquired ? geometricScore(side.mean, bounds)
                                      : -std::numeric_limits<double>::infinity();
        // A partial body stays selectable, but loses to any complete required side.
        // Direct identity wins. A full left/right exchange is tried only after it fails,
        // and the stored pose keeps the lock's original sides.
        double cost = locked ? matchCost(*lock, frame, matchJoints, now)
                             : (acquired ? (complete ? -score : -score + 1000) : -score);
        STFrame stored = frame;
        uint32_t storedMask = matchJoints;
        if (locked && !std::isfinite(cost)) {
            const STFrame mirror = swappedSides(frame);
            const uint32_t mirrorMask = swappedBits(matchJoints);
            const double mirrored = matchCost(*lock, mirror, mirrorMask, now);
            if (std::isfinite(mirrored)) {
                cost = mirrored;
                stored = mirror;
                storedMask = mirrorMask;
            }
        }
        if (!std::isfinite(cost)) continue;
        if (cost < best) {
            runnerUp = best;
            best = cost;
            selected = static_cast<ptrdiff_t>(i);
            selectedMask = storedMask;
            selectedFrame = stored;
            usable = acquired || (locked && side.count >= 2 && side.mean >= holdQuality);
        } else if (cost < runnerUp) {
            runnerUp = cost;
        }
    }

    // A grace-expiry tick keeps the lock only when a candidate still passes the caps.
    // The failing candidate does not acquire in that same call.
    if (selected < 0 || (locked && runnerUp - best < 0.12)) {
        if (held && expired) dropLock(lock, now);
        return -1;
    }
    lock->previous = selectedFrame;
    lock->matchedJoints = selectedMask;
    if (usable) {
        lock->lastUsableAt = now;
        lock->hasUsableTime = true;
    }
    return selected;
}
