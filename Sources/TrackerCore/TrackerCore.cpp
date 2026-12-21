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

// Keep a short reference to the closest other torso. In a crossing it
// may remain visible after the target is hidden. Use it only as a veto.
constexpr unsigned trunk[] = {ST_SHOULDER, ST_HIP,
                              ST_LANDMARK_COUNT + ST_SHOULDER, ST_LANDMARK_COUNT + ST_HIP};

// Short-lived pose reference. Compare in torso units so translation and
// uniform zoom do not change the signature. Never emit reference samples.
constexpr unsigned signatureMinimum = 10;
struct TorsoSpace {
    double x, y, length;
};

TorsoSpace torsoSpace(const STFrame &f, uint32_t mask) {
    if ((mask & torso) != torso) return {};
    for (auto j : trunk) if (f.samples[j].confidence < acquireQuality) return {};
    const auto &p = f.samples;
    const double sx = (p[0].x + p[6].x) * f.width / 2;
    const double sy = (p[0].y + p[6].y) * f.height / 2;
    const double hx = (p[3].x + p[9].x) * f.width / 2;
    const double hy = (p[3].y + p[9].y) * f.height / 2;
    const double length = std::hypot(hx - sx, hy - sy);
    if (length < 0.05 * f.height) return {};
    return {(sx + hx) / 2, (sy + hy) / 2, length};
}

double signatureError(const STFrame &ref, TorsoSpace a, const STFrame &f,
                      uint32_t mask, TorsoSpace b, unsigned minimum) {
    double sum = 0;
    unsigned n = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(ref.present & mask & bit(j))) continue;
        const auto &p = ref.samples[j];
        const auto &q = f.samples[j];
        if (std::min(p.confidence, q.confidence) < acquireQuality) continue;
        const double dx = (p.x * ref.width - a.x) / a.length - (q.x * f.width - b.x) / b.length;
        const double dy = (p.y * ref.height - a.y) / a.length - (q.y * f.height - b.y) / b.length;
        sum += std::hypot(dx, dy);
        ++n;
    }
    return n >= minimum ? sum / n : std::numeric_limits<double>::infinity();
}

// Only relax spatial limits when every measurable torso shrank sharply.
// A single smaller bystander is insufficient evidence of a camera change.
bool possibleZoomOut(const STFrame *frames, size_t count, STRegion interior,
                     const STFrame &ref, TorsoSpace a) {
    // Do not suppress normal matching if the reference itself could
    // never satisfy the minimum number of reliable shared joints.
    unsigned reliable = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j)
        if ((ref.present & bit(j)) && ref.samples[j].confidence >= acquireQuality) ++reliable;
    if (reliable < signatureMinimum) return false;
    unsigned smaller = 0;
    for (size_t i = 0; i < count; ++i) {
        const auto &f = frames[i];
        if (f.width != ref.width || f.height != ref.height) return false;
        uint32_t mask = f.present & torso;
        for (auto j : trunk) if (!st_sample_is_visible(f.samples[j], interior)) mask &= ~bit(j);
        const auto b = torsoSpace(f, mask);
        if (!b.length) {
            // A partly hidden target may still have one full-length side.
            for (unsigned side : {0u, unsigned(ST_LANDMARK_COUNT)}) {
                const auto pair = bit(side + ST_SHOULDER) | bit(side + ST_HIP);
                if ((mask & pair) == pair && imageBounds(f, pair).diagonal() >= minScaleRatio * a.length)
                    return false;
            }
            continue;
        }
        if (b.length >= minScaleRatio * a.length) return false;
        ++smaller;
    }
    return smaller >= 3;
}

double torsoDistance(const STSample *reference, const STFrame &frame, uint32_t visible) {
    double total = 0;
    unsigned n = 0;
    for (unsigned i = 0; i < 4; ++i) {
        if (!(visible & bit(trunk[i])) || reference[i].confidence < acquireQuality) continue;
        const auto &point = frame.samples[trunk[i]];
        total += std::hypot((point.x - reference[i].x) * frame.width,
                            (point.y - reference[i].y) * frame.height);
        ++n;
    }
    return n >= 2 ? total / n : std::numeric_limits<double>::infinity();
}

void rememberNeighbor(STLock &lock, const STFrame *frames, size_t count, size_t selected,
                      STRegion interior, double now) {
    if (count < 2) {
        std::fill_n(lock.neighbor, 4, STSample{});
        return;
    }
    const auto &target = frames[selected];
    double best = std::numeric_limits<double>::infinity();
    for (size_t k = 0; k < count; ++k) {
        const auto &f = frames[k];
        if (k == selected || f.width != target.width || f.height != target.height) continue;
        STSample other[4]{};
        for (unsigned i = 0; i < 4; ++i) {
            const unsigned j = trunk[i];
            if ((f.present & bit(j)) && st_sample_is_visible(f.samples[j], interior))
                other[i] = f.samples[j];
        }
        const double distance = torsoDistance(other, lock.previous, lock.matchedJoints);
        if (distance < best) {
            best = distance;
            std::copy_n(other, 4, lock.neighbor);
            lock.neighborAt = now;
        }
    }
}

// When shoulders or hips disappear, the remaining torso span can be too
// small to estimate motion. Require a coherent translation on both sides.
double partialBodyCost(const STLock &lock, const STFrame &frame, uint32_t mask, double now) {
    const auto reject = std::numeric_limits<double>::infinity();
    const auto &prior = lock.previous;
    if (!lock.hasUsableTime || now <= lock.lastUsableAt || now - lock.lastUsableAt > 0.10 ||
        prior.width != frame.width || prior.height != frame.height) return reject;
    const auto shared = mask & lock.matchedJoints;
    const auto core = shared & torso;
    constexpr auto shoulders = bit(ST_SHOULDER) | bit(ST_SHOULDER + ST_LANDMARK_COUNT);
    constexpr auto hips = bit(ST_HIP) | bit(ST_HIP + ST_LANDMARK_COUNT);
    if (!core || ((core & shoulders) && (core & hips))) return reject;
    const double span = imageBounds(prior, shared).diagonal();
    if (span < 0.12 * frame.height) return reject;
    double dx = 0, dy = 0;
    unsigned sides[2]{};
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(shared & bit(j))) continue;
        const auto &a = prior.samples[j];
        const auto &b = frame.samples[j];
        if (std::min(a.confidence, b.confidence) < 0.7) return reject;
        dx += (b.x - a.x) * frame.width;
        dy += (b.y - a.y) * frame.height;
        ++sides[j / ST_LANDMARK_COUNT];
    }
    const unsigned n = sides[0] + sides[1];
    if (n < 5 || std::min(sides[0], sides[1]) < 2) return reject;
    dx /= n;
    dy /= n;
    const double shift = std::hypot(dx, dy) / span;
    if (shift > 0.18) return reject;
    double worst = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(shared & bit(j))) continue;
        const auto &a = prior.samples[j];
        const auto &b = frame.samples[j];
        worst = std::max(worst, std::hypot((b.x - a.x) * frame.width - dx,
                                          (b.y - a.y) * frame.height - dy) / span);
    }
    return worst <= 0.08 ? 0.45 + shift + 3 * worst : reject;
}

// A nearby bystander can line up with one shoulder. In crowds compare
// the rest of the shared skeleton and the motion of the torso as well.
double crowdCost(const STLock &lock, const STFrame &frame, uint32_t mask, double now, double cost) {
    const auto &prior = lock.previous;
    if (frame.width != prior.width || frame.height != prior.height) return cost;
    const auto shared = lock.matchedJoints & mask;
    const auto core = shared & torso;
    if (!core || !(core & (core - 1))) {
        if ((lock.matchedJoints & torso) == torso) return std::numeric_limits<double>::infinity();
        return cost + 1.5;
    }
    const double scale = imageBounds(prior, core).diagonal();
    if (scale < prior.height * 0.03) return cost + 1.5;
    const double dt = trackingDt(lock, now);
    const double horizon = std::min(dt, 0.15);
    const double dx = lock.vx * horizon;
    const double dy = lock.vy * horizon;
    double total = 0, deviation = 0, mx = 0, my = 0;
    unsigned n = 0, anchors = 0, missing = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(shared & bit(j))) {
            if (lock.matchedJoints & bit(j)) ++missing;
            continue;
        }
        const double x = frame.samples[j].x * frame.width - prior.samples[j].x * prior.width;
        const double y = frame.samples[j].y * frame.height - prior.samples[j].y * prior.height;
        total += std::min(1.5, std::hypot(x - dx, y - dy) / scale);
        ++n;
        if (core & bit(j)) {
            mx += x;
            my += y;
            ++anchors;
        }
    }
    double shape = 0;
    mx /= anchors;
    my /= anchors;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(shared & bit(j))) continue;
        const double x = frame.samples[j].x * frame.width - prior.samples[j].x * prior.width;
        const double y = frame.samples[j].y * frame.height - prior.samples[j].y * prior.height;
        const double offset = std::hypot(x - mx, y - my) / scale;
        shape += std::min(1.0, offset);
        if (core & bit(j)) deviation += offset;
    }
    deviation /= anchors;
    const double motion = std::hypot(mx - dx, my - dy) / scale;
    // A fast translation can exceed the per-joint caps. Require broad
    // support and consistent torso displacement for this fallback.
    const double shift = std::hypot(mx, my) / scale;
    const bool coherentPan = lock.hasUsableTime && now > lock.lastUsableAt &&
        dt > singleStep && dt <= 0.16 && n >= 8 && anchors == 4
        && shift <= 1.25 && shape / n < 0.2 && deviation < 0.12;
    if (!std::isfinite(cost) && !coherentPan) {
        // A rapid bend can collapse the torso projection. Require both
        // complete, nearly stationary legs before using the lower body.
        constexpr uint32_t leg = bit(ST_HIP) | bit(ST_KNEE) | bit(ST_ANKLE);
        constexpr uint32_t legs = leg | (leg << ST_LANDMARK_COUNT);
        if ((shared & legs) == legs && lock.hasUsableTime && now > lock.lastUsableAt && dt <= 0.16) {
            const double length = imageBounds(prior, legs).diagonal();
            double worst = 0;
            for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
                if (!(legs & bit(j))) continue;
                const auto &a = prior.samples[j];
                const auto &b = frame.samples[j];
                if (std::min(a.confidence, b.confidence) < acquireQuality) return cost;
                worst = std::max(worst, std::hypot((a.x - b.x) * frame.width, (a.y - b.y) * frame.height));
            }
            if (length >= 0.12 * frame.height && worst < 0.22 * length) return 0.5 + 2 * worst / length;
        }
        if (!lock.hasUsableTime || now <= lock.lastUsableAt || dt > 0.16 || n < 5 ||
            deviation > (dt > singleStep ? 0.25 : 0.35) || std::hypot(mx, my) > 2 * scale ||
            motion > (dt > singleStep ? 1.05 : 0.45)) return cost;
    }
    // Compare joint offsets after removing translation. Penalize partial
    // matches so a small subset cannot win just by hiding moving limbs.
    // Four steady anchors can still identify a person behind another body.
    const bool stableTorso = anchors == 4 && shift < 0.18 && deviation < 0.12;
    return 0.5 * motion + 3 * deviation + (0.5 * total + 3 * shape) / n
        + (stableTorso ? 0.075 : 0.30) * missing;
}

// One point alone cannot identify anyone. A second, newly visible joint
// can corroborate a partial match against its own last observation.
// Historical samples are never copied into the returned pose.
double reappearanceCost(const STLock &lock, const STFrame &frame, uint32_t visible, double now) {
    const auto reject = std::numeric_limits<double>::infinity();
    const auto shared = visible & lock.matchedJoints;
    if (!shared || (shared & (shared - 1)) || !lock.hasUsableTime ||
        now <= lock.lastUsableAt || now - lock.lastUsableAt > 0.35 ||
        frame.width != lock.previous.width || frame.height != lock.previous.height) return reject;

    Bounds bounds;
    unsigned count = 0;
    double worst = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(visible & bit(j))) continue;
        const auto &p = frame.samples[j];
        const auto &prior = lock.recent[j];
        if (p.confidence < acquireQuality || prior.confidence < acquireQuality ||
            now <= lock.seenAt[j] || now - lock.seenAt[j] > 0.50) {
            if (shared & bit(j)) return reject;
            continue;
        }
        worst = std::max(worst, std::hypot((p.x - prior.x) * frame.width,
                                           (p.y - prior.y) * frame.height));
        bounds.add(p.x * frame.width, p.y * frame.height);
        ++count;
    }
    const double span = bounds.diagonal();
    const bool clustered = count >= 3 && span >= 0.05 * frame.height;
    if (count < 2 || (!clustered && span < 0.06 * frame.height) ||
        worst > std::min(0.035 * frame.height, (clustered ? 0.5 : 0.32) * span)) return reject;
    return 1.0 + worst / span;
}

void updateVelocity(STLock &lock, const STFrame &frame, uint32_t mask, double now) {
    const double dt = trackingDt(lock, now);
    const auto core = lock.matchedJoints & mask & torso;
    double x = 0, y = 0;
    unsigned n = 0;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(core & bit(j))) continue;
        x += frame.samples[j].x * frame.width - lock.previous.samples[j].x * lock.previous.width;
        y += frame.samples[j].y * frame.height - lock.previous.samples[j].y * lock.previous.height;
        ++n;
    }
    if (n >= 2 && dt >= 0.005 && dt <= 0.16 && now > lock.lastUsableAt &&
        frame.width == lock.previous.width && frame.height == lock.previous.height) {
        lock.vx = 0.75 * x / n / dt + 0.25 * lock.vx;
        lock.vy = 0.75 * y / n / dt + 0.25 * lock.vy;
    } else {
        lock.vx = lock.vy = 0;
    }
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

// Re-evaluate a finite direct match when both bilateral torso pairs
// support a label exchange. A partial or near-collinear pose keeps the
// existing cost path. This cannot infer the anatomical side at acquisition.
bool bilateralSwapEvidence(const STLock &lock, const STFrame &frame, uint32_t mask, double now) {
    const auto &prior = lock.previous;
    if ((mask & lock.matchedJoints & torso) != torso ||
        frame.width != prior.width || frame.height != prior.height ||
        !lock.hasUsableTime || now <= lock.lastUsableAt || now - lock.lastUsableAt > 0.12) return false;
    const auto basis = torsoSpace(prior, lock.matchedJoints);
    if (!basis.length) return false;
    auto displacement = [&](unsigned a, unsigned b) {
        return std::hypot((prior.samples[a].x - frame.samples[b].x) * frame.width,
                          (prior.samples[a].y - frame.samples[b].y) * frame.height);
    };
    for (unsigned side0 : {unsigned(ST_SHOULDER), unsigned(ST_HIP)}) {
        const auto side1 = side0 + ST_LANDMARK_COUNT;
        const auto &a = frame.samples[side0];
        const auto &b = frame.samples[side1];
        if (std::min(a.confidence, b.confidence) < acquireQuality ||
            std::hypot((a.x - b.x) * frame.width, (a.y - b.y) * frame.height) < 0.10 * basis.length)
            return false;
        const auto direct = displacement(side0, side0) + displacement(side1, side1);
        const auto exchanged = displacement(side0, side1) + displacement(side1, side0);
        if (exchanged > 0.35 * basis.length || direct - exchanged < 0.16 * basis.length)
            return false;
    }
    return true;
}

// Screen extreme 2D foreshortening or inconsistent detections, not form.
// Keep original measurements and identity. Missing chains remain unassessed.
uint32_t suspectBends(const STFrame &frame, uint32_t visible) {
    uint32_t flags = 0;
    for (unsigned middle : {1u, 4u, 7u, 10u}) {
        const uint32_t chain = bit(middle - 1) | bit(middle) | bit(middle + 1);
        if ((visible & chain) != chain) continue;
        const auto length = [&](unsigned end) {
            const auto &p = frame.samples[middle];
            const auto &q = frame.samples[end];
            return std::hypot((p.x - q.x) * frame.width, (p.y - q.y) * frame.height);
        };
        const double a = length(middle - 1), b = length(middle + 1);
        if (std::min(a, b) <= 0.18 * std::max(a, b)) flags |= bit(middle);
    }
    return flags;
}

void dropLock(STLock *lock, double now, bool crowded) {
    *lock = {};
    lock->needsSingleCandidate = crowded;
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
    STDecision decision{};
    return st_select_detailed(lock, frames, count, required, requiredCount, crop, interior, now, &decision);
}

STSample st_get_sample(const STFrame *frame, unsigned joint) {
    return frame && joint < ST_JOINT_COUNT ? frame->samples[joint] : STSample{};
}

ptrdiff_t st_select_detailed(STLock *lock, const STFrame *frames, size_t count,
                             const unsigned *required, size_t requiredCount,
                             STRegion crop, STRegion interior, double now, STDecision *decision) {
    if (!decision) return -1;
    *decision = {ST_INVALID_INPUT, false, false, false, 0};
    if (!lock || (count && !frames) || (requiredCount && !required)) return -1;
    const double grace = activeGrace(*lock);
    const bool expired = lock->hasUsableTime && now - lock->lastUsableAt >= grace;
    const bool held = lock->matchedJoints != 0;
    if (std::isfinite(now)) noteCall(lock, now);
    if (!requiredCount || !(crop.width > 0 && crop.height > 0) || !std::isfinite(now)) {
        if (held && expired) dropLock(lock, now, count > 1);
        return -1;
    }

    uint32_t matching = 0;
    for (unsigned joint = 0; joint < 2 * ST_LANDMARK_COUNT; ++joint) matching |= bit(joint);
    for (size_t i = 0; i < requiredCount; ++i) {
        if (required[i] >= ST_LANDMARK_COUNT) {
            if (held && expired) dropLock(lock, now, count > 1);
            return -1;
        }
    }

    // After loss in a crowd, avoid choosing a replacement by size. A single
    // candidate or an explicit reset can start a new generation.
    if (!held && lock->needsSingleCandidate && count > 1) {
        decision->reason = ST_AMBIGUOUS;
        return -1;
    }
    const bool locked = held;
    const auto &ref = lock->identity;
    const double age = now - lock->identityAt;
    const auto basis = held && count > 1 && age > 0 && age <= 0.35
        ? torsoSpace(ref, ref.present) : TorsoSpace{};
    const bool zoom = basis.length && age <= 0.16 && count >= 3 &&
        possibleZoomOut(frames, count, interior, ref, basis);
    double best = std::numeric_limits<double>::infinity();
    double runnerUp = best;
    ptrdiff_t selected = -1;
    uint32_t selectedMask = 0;
    STFrame selectedFrame{};
    bool usable = false;
    bool hasCandidate = false;
    bool selectedComplete = false;
    bool selectedSwapped = false;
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
        hasCandidate = true;
        if (locked && now > lock->neighborAt && now - lock->neighborAt <= 0.30 &&
            frame.width == lock->previous.width && frame.height == lock->previous.height) {
            const double rival = torsoDistance(lock->neighbor, frame, matchJoints);
            const double scale = imageBounds(frame, matchJoints & torso).diagonal();
            if (rival < 0.15 * scale) {
                STSample own[4]{};
                for (unsigned k = 0; k < 4; ++k) {
                    if (lock->matchedJoints & bit(trunk[k])) own[k] = lock->previous.samples[trunk[k]];
                }
                const double target = torsoDistance(own, frame, matchJoints);
                if (rival + 0.06 * scale < target) {
                    // Two walkers may exchange positions between captures.
                    // Keep the candidate on the target's predicted path in
                    // contention when both walkers are still in view.
                    const double dt = now - lock->lastUsableAt;
                    if (count < 2 || !lock->hasUsableTime || dt <= 0 || dt > 0.15) continue;
                    for (auto &p : own) {
                        p.x += lock->vx * dt / frame.width;
                        p.y += lock->vy * dt / frame.height;
                    }
                    const double residual = torsoDistance(own, frame, matchJoints) / scale;
                    if (residual > 0.06) {
                        // The target can move through the neighbor's previous
                        // position. Require both trajectory and limb agreement.
                        if (residual > 0.15 || !basis.length || age > 0.15) continue;
                        const auto b = torsoSpace(frame, matchJoints);
                        if (!b.length || signatureError(ref, basis, frame, matchJoints, b, signatureMinimum) > 0.20)
                            continue;
                    }
                }
            }
        }
        bool swapped = false;
        bool complete = false;
        const SideRead side = chosenSide(frame, visible, required, requiredCount, complete);
        const bool enough = complete || side.count >= 2;
        const bool acquired = enough && side.mean >= acquireQuality;
        const double score = acquired ? geometricScore(side.mean, bounds)
                                      : -std::numeric_limits<double>::infinity();
        // A partial body stays selectable, but loses to any complete required side.
        // The stored pose keeps the lock's original sides when a whole-body exchange is supported.
        double cost = locked ? matchCost(*lock, frame, matchJoints, now)
                             : (acquired ? (complete ? -score : -score + 1000) : -score);
        if (locked && count > 1) cost = crowdCost(*lock, frame, matchJoints, now, cost);
        if (locked && count > 1 && (!std::isfinite(cost) || cost > 1.5))
            cost = std::min(cost, partialBodyCost(*lock, frame, matchJoints, now));
        STFrame stored = frame;
        uint32_t storedMask = matchJoints;
        if (locked && (!std::isfinite(cost) || bilateralSwapEvidence(*lock, frame, matchJoints, now))) {
            const STFrame mirror = swappedSides(frame);
            const uint32_t mirrorMask = swappedBits(matchJoints);
            double mirrored = matchCost(*lock, mirror, mirrorMask, now);
            if (count > 1) mirrored = crowdCost(*lock, mirror, mirrorMask, now, mirrored) + 0.4;
            if (std::isfinite(mirrored) && (!std::isfinite(cost) || mirrored + 0.04 < cost)) {
                cost = mirrored;
                swapped = true;
                stored = mirror;
                storedMask = mirrorMask;
            }
        }
        // Alternating occlusions can leave only one common landmark with
        // the last partial match. Require a stable shared point and a strict
        // match against the last complete side. Never override a failed
        // two-point comparison, swap labels or choose between people here.
        const auto shared = matchJoints & lock->matchedJoints;
        if (locked && count == 1 && !std::isfinite(cost) && shared && !(shared & (shared - 1))
            && lock->anchorMask && now > lock->anchorAt && now - lock->anchorAt <= 0.15
            && acquired && frame.width == lock->anchor.width && frame.height == lock->anchor.height) {
            unsigned joint = 0;
            while (!(shared & bit(joint))) ++joint;
            const auto &a = lock->previous.samples[joint];
            const auto &b = frame.samples[joint];
            if (std::hypot((a.x - b.x) * frame.width, (a.y - b.y) * frame.height) < frame.height * 0.04) {
                STLock reference{};
                reference.previous = lock->anchor;
                reference.matchedJoints = lock->anchorMask;
                const double recovery = matchCost(reference, frame, matchJoints, now);
                if (recovery < 0.25) cost = recovery;
            }
        }
        if (locked && count > 1 && !std::isfinite(cost) && !swapped) {
            cost = reappearanceCost(*lock, frame, matchJoints, now);
        }
        if (basis.length && frame.width == ref.width && frame.height == ref.height) {
            if (zoom) {
                const auto b = torsoSpace(frame, matchJoints);
                if (!b.length || !acquired || b.length < 0.4 * basis.length) continue;
                cost = signatureError(ref, basis, frame, matchJoints, b, signatureMinimum);
                stored = frame;
                storedMask = matchJoints;
                swapped = false;
            } else if (std::isfinite(cost) && cost > 3.5) {
                // Veto a weak spatial match only when both projected size
                // and articulated pose disagree with the last reliable torso.
                const auto b = torsoSpace(stored, storedMask);
                if (b.length > maxScaleRatio * basis.length ||
                    (b.length && b.length < minScaleRatio * basis.length)) {
                    const double error = signatureError(ref, basis, stored, storedMask, b, 8);
                    if (std::isfinite(error) && error > 0.55) continue;
                }
            }
        }
        if (!std::isfinite(cost)) continue;
        if (cost < best) {
            runnerUp = best;
            best = cost;
            selected = static_cast<ptrdiff_t>(i);
            selectedMask = storedMask;
            selectedFrame = stored;
            selectedComplete = complete;
            selectedSwapped = swapped;
            usable = acquired || (locked && side.count >= 2 && side.mean >= holdQuality);
        } else if (cost < runnerUp) {
            runnerUp = cost;
        }
    }

    // A grace-expiry tick keeps the lock only when a candidate still passes the caps.
    // The failing candidate does not acquire in that same call.
    // Zoom scores are mean distances in torso units, not ordinary motion costs.
    const double margin = zoom ? 0.03 : 0.12;
    if (selected < 0 || (zoom && best > 0.18) || (locked && runnerUp - best < margin)) {
        lock->anchorMask = 0;
        if (selected >= 0) decision->reason = ST_AMBIGUOUS;
        else if (!count) decision->reason = ST_NO_DETECTIONS;
        else if (!hasCandidate) decision->reason = ST_INSUFFICIENT_JOINTS;
        else decision->reason = locked ? ST_GEOMETRY_REJECTED : ST_LOW_QUALITY;
        if (held && expired) dropLock(lock, now, count > 1);
        return -1;
    }
    *decision = {ST_SELECTED, usable, selectedComplete, selectedSwapped,
                 suspectBends(selectedFrame, selectedMask)};
    if (count != 1 || selectedSwapped) {
        lock->anchorMask = 0;
    } else if (selectedComplete && usable) {
        lock->anchor = selectedFrame;
        lock->anchorMask = selectedMask;
        lock->anchorAt = now;
    }
    lock->needsSingleCandidate = false;
    if (zoom) {
        // A camera jump is not body velocity. Discard old image coordinates.
        lock->vx = lock->vy = 0;
        std::fill_n(lock->recent, 2 * ST_LANDMARK_COUNT, STSample{});
        std::fill_n(lock->neighbor, 4, STSample{});
    } else {
        updateVelocity(*lock, selectedFrame, selectedMask, now);
    }
    if (lock->previous.width != selectedFrame.width || lock->previous.height != selectedFrame.height) {
        lock->identity = {};
        std::fill_n(lock->recent, 2 * ST_LANDMARK_COUNT, STSample{});
        std::fill_n(lock->neighbor, 4, STSample{});
    }
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if (!(selectedMask & bit(j))) continue;
        if (!usable && !(lock->matchedJoints & bit(j))) continue;
        lock->recent[j] = selectedFrame.samples[j];
        lock->seenAt[j] = now;
    }
    if (usable && torsoSpace(selectedFrame, selectedMask).length) {
        lock->identity = selectedFrame;
        lock->identity.present = selectedMask;
        lock->identityAt = now;
    }
    lock->previous = selectedFrame;
    lock->matchedJoints = selectedMask;
    if (usable) {
        rememberNeighbor(*lock, frames, count, static_cast<size_t>(selected), interior, now);
        lock->lastUsableAt = now;
        lock->hasUsableTime = true;
    }
    return selected;
}
