#include "TrackerCore.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace {

constexpr double lossGrace = 0.75;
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

Bounds imageBounds(const STFrame &frame, uint32_t mask) {
    Bounds bounds;
    for (unsigned joint = 0; joint < ST_JOINT_COUNT; ++joint) {
        if (!(mask & bit(joint))) continue;
        auto point = frame.samples[joint];
        bounds.add(point.x * frame.width, point.y * frame.height);
    }
    return bounds;
}

double matchCost(const STLock &lock, const STFrame &frame, uint32_t matchJoints) {
    const double noMatch = std::numeric_limits<double>::infinity();
    const auto &previous = lock.previous;
    const auto shared = lock.matchedJoints & matchJoints;
    const double minimumScale = previous.height * 0.04;
    const auto sharedTorso = shared & torso;
    const auto keys = imageBounds(previous, sharedTorso).diagonal() >= minimumScale ? sharedTorso : shared;
    if (!keys || !(keys & (keys - 1))) return noMatch;
    const double scale = imageBounds(previous, keys).diagonal();
    if (scale < minimumScale) return noMatch;
    const double ratio = imageBounds(frame, keys).diagonal() / scale;
    if (ratio < 0.65 || ratio > 1.5) return noMatch;

    double total = 0;
    unsigned count = 0;
    for (unsigned joint = 0; joint < ST_JOINT_COUNT; ++joint) {
        if (!(keys & bit(joint))) continue;
        const auto before = previous.samples[joint];
        const auto after = frame.samples[joint];
        const double movement = std::hypot(before.x * previous.width - after.x * frame.width,
                                           before.y * previous.height - after.y * frame.height);
        if (movement > scale * 0.45) return noMatch;
        total += movement;
        ++count;
    }
    return total / count / scale + std::abs(std::log(ratio));
}

double acquisitionScore(const STFrame &frame, uint32_t visible, const unsigned *required,
                        size_t requiredCount, const Bounds &bounds) {
    float bestRank = -1;
    double quality = 0;
    for (unsigned side : {0u, unsigned(ST_LANDMARK_COUNT)}) {
        float rank = 0;
        double sum = 0;
        size_t found = 0;
        for (size_t i = 0; i < requiredCount; ++i) {
            const unsigned joint = side + required[i];
            if (!(visible & bit(joint))) break;
            rank += frame.samples[joint].confidence;
            sum += frame.samples[joint].confidence;
            ++found;
        }
        if (found == requiredCount && rank > bestRank) {
            bestRank = rank;
            quality = sum / requiredCount;
        }
    }
    if (quality < 0.45) return -std::numeric_limits<double>::infinity();
    const double distance = std::hypot((bounds.minX + bounds.maxX) / 2 - 0.5,
                                       (bounds.minY + bounds.maxY) / 2 - 0.5);
    return quality + 2 * std::sqrt(bounds.width() * bounds.height()) - 2 * distance;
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

ptrdiff_t st_select(STLock *lock, const STFrame *frames, size_t count,
                    const unsigned *required, size_t requiredCount,
                    STRegion crop, STRegion interior, double now) {
    if (lock->hasUsableTime && now - lock->lastUsableAt >= lossGrace) {
        *lock = {};
        return -1;
    }
    if (!requiredCount || !(crop.width > 0 && crop.height > 0) || !std::isfinite(now)) return -1;

    uint32_t matching = torso;
    for (size_t i = 0; i < requiredCount; ++i) {
        if (required[i] >= ST_LANDMARK_COUNT) return -1;
        matching |= bit(required[i]) | bit(ST_LANDMARK_COUNT + required[i]);
    }

    const bool locked = lock->matchedJoints != 0;
    double best = std::numeric_limits<double>::infinity();
    double runnerUp = best;
    ptrdiff_t selected = -1;
    uint32_t selectedMask = 0;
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
        const double score = acquisitionScore(frame, visible, required, requiredCount, bounds);
        const double cost = locked ? matchCost(*lock, frame, matchJoints) : -score;
        if (cost < best) {
            runnerUp = best;
            best = cost;
            selected = static_cast<ptrdiff_t>(i);
            selectedMask = matchJoints;
            usable = std::isfinite(score);
        } else if (cost < runnerUp) {
            runnerUp = cost;
        }
    }

    if (selected < 0 || (locked && runnerUp - best < 0.12)) return -1;
    lock->previous = frames[selected];
    lock->matchedJoints = selectedMask;
    if (usable) {
        lock->lastUsableAt = now;
        lock->hasUsableTime = true;
    }
    return selected;
}
