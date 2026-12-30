#include "ActivityDetector.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr unsigned kLimbJoints = 2 * ST_LANDMARK_COUNT;
constexpr double kPi = 3.14159265358979323846;
constexpr double kDefaultWindowDuration = 5.0;
constexpr double kDefaultMaxGap = 0.15;

enum class Signal { Legs, Push, Arms, Spread };

struct Observation {
    double time = 0.0;
    int angle = 0;
    double width = 0.0;
    double height = 0.0;
    double stagger = 0.0;
    double opposite = 0.0;
    double wrist = 0.0;
    double elbow = 0.0;
    double offset = 0.0;
    double rise = 0.0;
};

inline bool hasPoint(const STActivityStoredSample &s, unsigned joint) {
    return joint < kLimbJoints && ((s.present & (1u << joint)) != 0u);
}

inline bool isSuspect(const STActivityStoredSample &s, unsigned joint) {
    return joint < kLimbJoints && ((s.suspectBends & (1u << joint)) != 0u);
}

STActivityStoredSample toStored(const STActivitySample &input) {
    STActivityStoredSample out{};
    out.timestamp = input.frame.timestamp;
    out.lockID = input.lockID;
    out.suspectBends = input.suspectBends & ((1u << kLimbJoints) - 1u);
    const double w = input.frame.width;
    const double h = input.frame.height;
    if (!std::isfinite(w) || !std::isfinite(h) || w <= 0.0 || h <= 0.0) {
        return out;
    }
    for (unsigned j = 0; j < kLimbJoints; ++j) {
        if ((input.frame.present & (1u << j)) == 0u) continue;
        const double px = input.frame.samples[j].x * w;
        const double py = input.frame.samples[j].y * h;
        if (!std::isfinite(px) || !std::isfinite(py)) continue;
        out.x[j] = px;
        out.y[j] = py;
        out.present |= (1u << j);
    }
    return out;
}

// Shoulders use hip-shoulder-elbow. Other joints follow the limb ID order.
bool jointAngle(const STActivityStoredSample &s, unsigned joint, int &outAngle) {
    unsigned ia = 0, ib = 0, ic = 0;
    if (joint % ST_LANDMARK_COUNT == 0u) {
        ia = joint + 3u;
        ib = joint;
        ic = joint + 1u;
    } else {
        ia = joint - 1u;
        ib = joint;
        ic = joint + 1u;
    }
    if (!hasPoint(s, ia) || !hasPoint(s, ib) || !hasPoint(s, ic)) return false;
    const double ax = s.x[ia], ay = s.y[ia];
    const double bx = s.x[ib], by = s.y[ib];
    const double cx = s.x[ic], cy = s.y[ic];
    if ((ax == bx && ay == by) || (cx == bx && cy == by)) return false;
    const double da = std::atan2(ay - by, ax - bx);
    const double dc = std::atan2(cy - by, cx - bx);
    const double cosine = std::clamp(std::cos(da - dc), -1.0, 1.0);
    const double degrees = std::acos(cosine) * 180.0 / kPi;
    outAngle = static_cast<int>(std::floor(degrees + 0.5));
    return true;
}

bool makeObservation(const STActivityStoredSample &s, unsigned base, Signal signal, Observation &out) {
    if (s.lockID == 0u || !std::isfinite(s.timestamp)) return false;
    const unsigned is = base + ST_SHOULDER;
    const unsigned ie = base + ST_ELBOW;
    const unsigned iw = base + ST_WRIST;
    const unsigned ih = base + ST_HIP;
    const unsigned ik = base + ST_KNEE;
    const unsigned ia = base + ST_ANKLE;
    if (!hasPoint(s, is) || !hasPoint(s, ih)) return false;
    const double dx = std::fabs(s.x[is] - s.x[ih]);
    const double dy = s.y[ih] - s.y[is];
    const double torso = std::hypot(dx, dy);
    if (!(torso > 0.0)) return false;

    const unsigned joint = base + (signal == Signal::Legs ? ST_KNEE
                                   : signal == Signal::Spread ? ST_SHOULDER
                                   : ST_ELBOW);
    int angle = 0;
    if (!jointAngle(s, joint, angle) || isSuspect(s, joint)) return false;

    out = Observation{};
    out.time = s.timestamp;
    out.angle = angle;

    if (signal == Signal::Push) {
        if (hasPoint(s, ia) && s.y[ia] > s.y[ih] && dx > std::fabs(dy) * 1.35 &&
            s.y[iw] > s.y[is] && std::fabs(s.x[ia] - s.x[is]) > 1.7 * torso &&
            std::fabs(s.y[iw] - s.y[ia]) < 0.65 * torso) {
            out.height = (s.y[iw] - s.y[is]) / torso;
            return true;
        }
        return false;
    }

    if (dy <= dx * 1.25) return false;

    if (signal == Signal::Arms) {
        out.wrist = (s.y[is] - s.y[iw]) / torso;
        out.elbow = (s.y[is] - s.y[ie]) / torso;
        out.offset = std::fabs(s.x[ie] - s.x[is]) / torso;
        return true;
    }

    const unsigned other = ST_LANDMARK_COUNT - base;
    const unsigned foot = other + ST_ANKLE;
    if (!hasPoint(s, ia) || !hasPoint(s, foot) || s.y[ia] <= s.y[ih]) return false;
    const double width = std::fabs(s.x[ia] - s.x[foot]) / torso;

    if (signal == Signal::Spread) {
        const unsigned oShoulder = other + ST_SHOULDER;
        const unsigned oElbow = other + ST_ELBOW;
        const unsigned oHand = other + ST_WRIST;
        if (!hasPoint(s, oShoulder) || !hasPoint(s, oHand) || !hasPoint(s, iw) ||
            !hasPoint(s, oElbow) || isSuspect(s, ie) || isSuspect(s, oElbow)) {
            return false;
        }
        const double rise = (s.y[is] - s.y[iw]) / torso;
        const double opposite = (s.y[oShoulder] - s.y[oHand]) / torso;
        if (std::fabs(rise - opposite) < 0.55) {
            out.width = width;
            out.rise = rise;
            return true;
        }
        return false;
    }

    int opposite = 0;
    const unsigned oKnee = other + ST_KNEE;
    if (!jointAngle(s, oKnee, opposite) || isSuspect(s, oKnee)) return false;
    out.width = width;
    out.height = (s.y[ia] - s.y[ih]) / torso;
    out.stagger = std::fabs(s.y[ik] - s.y[oKnee]) / torso;
    out.opposite = static_cast<double>(opposite);
    return true;
}

template <typename Pred>
size_t countMatching(const std::vector<Observation> &run, size_t begin, size_t end, Pred pred) {
    size_t matches = 0;
    for (size_t i = begin; i < end; ++i) {
        if (pred(run[i])) ++matches;
    }
    return matches;
}

STActivityKind classifyRun(const std::vector<Observation> &run, Signal signal) {
    const size_t n = std::max<size_t>(2, static_cast<size_t>(std::ceil(static_cast<double>(run.size()) * 0.1)));
    auto enough = [&](auto pred) { return countMatching(run, 0, run.size(), pred) >= n; };

    if (signal == Signal::Spread) {
        if (enough([](const Observation &v) { return v.width > 1.35 && v.rise > 0.3 && v.angle > 100; }) &&
            enough([](const Observation &v) { return v.width < 0.85 && v.rise < -0.55 && v.angle < 45; })) {
            return ST_ACTIVITY_JUMPING_JACK;
        }
        return ST_ACTIVITY_UNKNOWN;
    }

    std::vector<Observation> ordered = run;
    std::stable_sort(ordered.begin(), ordered.end(),
                     [](const Observation &a, const Observation &b) { return a.angle < b.angle; });
    const size_t total = ordered.size();
    const size_t highStart = total - n;

    auto mean = [&](size_t start, size_t count, double Observation::*field) {
        double sum = 0.0;
        for (size_t i = 0; i < count; ++i) sum += ordered[start + i].*field;
        return sum / static_cast<double>(count);
    };

    const int lowMaxAngle = ordered[n - 1].angle;
    const int highMinAngle = ordered[highStart].angle;
    if (lowMaxAngle > 125 || highMinAngle - lowMaxAngle < 30 || highMinAngle < 135) {
        return ST_ACTIVITY_UNKNOWN;
    }

    if (signal == Signal::Arms) {
        if (enough([](const Observation &v) {
                return v.angle < 95 && v.wrist > -0.25 && v.wrist < 0.35 &&
                       v.elbow < -0.32 && v.offset < 0.42;
            }) &&
            enough([](const Observation &v) {
                return v.angle > 140 && v.wrist < -0.7 && v.elbow < -0.32 && v.offset < 0.42;
            }) &&
            !enough([](const Observation &v) { return v.elbow > 0.0; })) {
            return ST_ACTIVITY_BICEP_CURL;
        }

        // A single lift into an overhead squat is not a press cycle.
        auto rack = [](const Observation &v) {
            return v.angle < 115 && v.wrist > 0.05 && v.elbow < 0.12;
        };
        auto overhead = [](const Observation &v) {
            return v.angle > 145 && v.wrist > 0.82 && v.elbow > 0.3;
        };
        if (enough(rack) && enough(overhead) &&
            !enough([](const Observation &v) { return v.wrist < -0.35; })) {
            size_t first = run.size();
            size_t last = 0;
            for (size_t i = 0; i < run.size(); ++i) {
                if (rack(run[i])) {
                    if (first == run.size()) first = i;
                    last = i;
                }
            }
            if (first < last && countMatching(run, first, last, overhead) >= n) {
                return ST_ACTIVITY_SHOULDER_PRESS;
            }
        }
        return ST_ACTIVITY_UNKNOWN;
    }

    if (mean(highStart, n, &Observation::height) - mean(0, n, &Observation::height) < 0.18) {
        return ST_ACTIVITY_UNKNOWN;
    }
    if (signal == Signal::Push) return ST_ACTIVITY_PUSH_UP;

    const double lowWidth = mean(0, n, &Observation::width);
    const double lowStagger = mean(0, n, &Observation::stagger);
    if (lowWidth > 1.15 && lowStagger > 0.32) return ST_ACTIVITY_LUNGE;
    if (lowWidth < 1.15 && lowStagger < 0.22 &&
        mean(0, n, &Observation::opposite) < 130.0 &&
        mean(highStart, n, &Observation::opposite) > 135.0) {
        return ST_ACTIVITY_SQUAT;
    }
    return ST_ACTIVITY_UNKNOWN;
}

// In front view, a forearm pointing at the camera can briefly lose its projected bend.
// Track both wrist paths independently of that angle. Only clean bilateral bends may
// establish either end of the movement.
bool bilateralCurl(const std::vector<STActivityStoredSample> &samples) {
    bool hasLast = false;
    double lastTime = 0.0;
    uint64_t lastLock = 0u;
    double lastDepth = 0.0;
    double start = 0.0;
    int extended = 0, middle = 0, flexed = 0;

    for (const auto &s : samples) {
        if (s.lockID == 0u || !std::isfinite(s.timestamp)) {
            hasLast = false;
            continue;
        }
        bool ok = true;
        double depths[2] = {0.0, 0.0};
        bool hasAngles[2] = {false, false};
        int angles[2] = {0, 0};

        for (unsigned sideIdx = 0; sideIdx < 2; ++sideIdx) {
            const unsigned base = sideIdx * ST_LANDMARK_COUNT;
            const unsigned is = base + ST_SHOULDER;
            const unsigned ie = base + ST_ELBOW;
            const unsigned iw = base + ST_WRIST;
            const unsigned ih = base + ST_HIP;
            if (!hasPoint(s, is) || !hasPoint(s, ie) || !hasPoint(s, iw) || !hasPoint(s, ih)) {
                ok = false;
                break;
            }
            const double scale = s.y[ih] - s.y[is];
            if (scale <= 0.0 ||
                std::fabs(s.x[is] - s.x[ih]) > 0.4 * scale ||
                std::fabs(s.x[iw] - s.x[is]) > 0.45 * scale ||
                s.y[ie] - s.y[is] < 0.32 * scale ||
                std::fabs(s.x[ie] - s.x[is]) > 0.4 * scale) {
                ok = false;
                break;
            }
            depths[sideIdx] = (s.y[iw] - s.y[is]) / scale;
            Observation armObs;
            if (makeObservation(s, base, Signal::Arms, armObs)) {
                hasAngles[sideIdx] = true;
                angles[sideIdx] = armObs.angle;
            }
        }

        if (!ok ||
            depths[0] < -0.15 || depths[0] > 1.4 ||
            depths[1] < -0.15 || depths[1] > 1.4 ||
            std::fabs(depths[0] - depths[1]) > 0.22) {
            hasLast = false;
            continue;
        }

        const double depth = (depths[0] + depths[1]) * 0.5;
        if (!hasLast || s.lockID != lastLock || s.timestamp <= lastTime ||
            s.timestamp - lastTime > 0.1 || std::fabs(depth - lastDepth) > 0.18) {
            extended = middle = flexed = 0;
            start = s.timestamp;
        }
        hasLast = true;
        lastTime = s.timestamp;
        lastLock = s.lockID;
        lastDepth = depth;

        const bool bothFlexed = hasAngles[0] && hasAngles[1] && angles[0] < 85 && angles[1] < 85;
        const bool bothExtended = hasAngles[0] && hasAngles[1] && angles[0] > 145 && angles[1] > 145;

        if (middle >= 4 && depth < 0.25 && bothFlexed) {
            if (++flexed >= 10 && s.timestamp - start >= 0.3) return true;
        } else {
            flexed = 0;
            if (depth > 0.8 && bothExtended) {
                ++extended;
                middle = 0;
            } else if (extended >= 10 && depth >= 0.3 && depth <= 0.75) {
                ++middle;
            } else if (extended < 10) {
                extended = 0;
            }
        }
    }
    return false;
}

unsigned primaryLandmarkFor(STActivityKind kind) {
    switch (kind) {
        case ST_ACTIVITY_SQUAT:
        case ST_ACTIVITY_LUNGE:
            return ST_KNEE;
        case ST_ACTIVITY_PUSH_UP:
        case ST_ACTIVITY_BICEP_CURL:
        case ST_ACTIVITY_SHOULDER_PRESS:
            return ST_ELBOW;
        case ST_ACTIVITY_JUMPING_JACK:
            return ST_SHOULDER;
        case ST_ACTIVITY_UNKNOWN:
        default:
            return ST_LANDMARK_COUNT;
    }
}

STActivityResult identifyStored(const std::vector<STActivityStoredSample> &samples) {
    STActivityResult unknown{ST_ACTIVITY_UNKNOWN, ST_LANDMARK_COUNT, 0u, samples.size()};
    if (samples.empty()) return unknown;

    // sidesMask indexed by STActivityKind (0..6)
    uint32_t sidesByKind[7] = {0u, 0u, 0u, 0u, 0u, 0u, 0u};
    auto addHit = [&](STActivityKind kind, unsigned base) {
        if (kind == ST_ACTIVITY_UNKNOWN) return;
        sidesByKind[static_cast<unsigned>(kind)] |= (base == 0u ? ST_ACTIVITY_SIDE_LEFT : ST_ACTIVITY_SIDE_RIGHT);
    };

    const unsigned bases[2] = {0u, ST_LANDMARK_COUNT};
    const Signal signals[4] = {Signal::Legs, Signal::Push, Signal::Arms, Signal::Spread};

    std::vector<Observation> run;
    run.reserve(samples.size());

    for (unsigned base : bases) {
        for (Signal signal : signals) {
            run.clear();
            bool hasLast = false;
            uint64_t lastLock = 0u;
            double lastTime = 0.0;

            auto finish = [&]() {
                if (run.size() < 10 || run.back().time - run.front().time < 0.3) return;
                const STActivityKind kind = classifyRun(run, signal);
                if (kind != ST_ACTIVITY_UNKNOWN) addHit(kind, base);
            };

            for (const auto &s : samples) {
                Observation obs;
                const bool valid = makeObservation(s, base, signal, obs);
                if (!valid || !hasLast || s.lockID != lastLock || !std::isfinite(s.timestamp) ||
                    s.timestamp <= lastTime || s.timestamp - lastTime > 0.2) {
                    finish();
                    run.clear();
                }
                if (valid) run.push_back(obs);
                hasLast = true;
                lastLock = s.lockID;
                lastTime = s.timestamp;
            }
            finish();
        }
    }

    if (sidesByKind[static_cast<unsigned>(ST_ACTIVITY_BICEP_CURL)] == 0u && bilateralCurl(samples)) {
        addHit(ST_ACTIVITY_BICEP_CURL, 0u);
        addHit(ST_ACTIVITY_BICEP_CURL, ST_LANDMARK_COUNT);
    }

    unsigned hitCount = 0u;
    STActivityKind matched = ST_ACTIVITY_UNKNOWN;
    for (unsigned k = 1u; k <= static_cast<unsigned>(ST_ACTIVITY_JUMPING_JACK); ++k) {
        if (sidesByKind[k] != 0u) {
            ++hitCount;
            matched = static_cast<STActivityKind>(k);
        }
    }
    if (hitCount != 1u) return unknown;

    return STActivityResult{
        matched,
        primaryLandmarkFor(matched),
        sidesByKind[static_cast<unsigned>(matched)],
        samples.size()
    };
}

STActivityStreamConfig sanitizeConfig(const STActivityStreamConfig *config) {
    STActivityStreamConfig out = st_activity_stream_default_config();
    if (!config) return out;
    if (std::isfinite(config->windowDuration) && config->windowDuration > 0.0) {
        out.windowDuration = config->windowDuration;
    }
    if (std::isfinite(config->maxGap) && config->maxGap > 0.0) {
        out.maxGap = config->maxGap;
    }
    if (config->maxFrames > 0u) {
        out.maxFrames = std::min<size_t>(config->maxFrames, ST_ACTIVITY_STREAM_CAPACITY);
    }
    return out;
}

} // namespace

extern "C" {

STActivityResult st_activity_classify(const STActivitySample *samples, size_t count) {
    if (!samples || count == 0u) {
        return STActivityResult{ST_ACTIVITY_UNKNOWN, ST_LANDMARK_COUNT, 0u, 0u};
    }
    std::vector<STActivityStoredSample> stored;
    stored.reserve(count);
    for (size_t i = 0; i < count; ++i) {
        stored.push_back(toStored(samples[i]));
    }
    return identifyStored(stored);
}

STActivityStreamConfig st_activity_stream_default_config(void) {
    return STActivityStreamConfig{
        kDefaultWindowDuration,
        kDefaultMaxGap,
        ST_ACTIVITY_STREAM_CAPACITY
    };
}

void st_activity_stream_init(STActivityStream *stream, const STActivityStreamConfig *config) {
    if (!stream) return;
    std::memset(stream, 0, sizeof(*stream));
    stream->config = sanitizeConfig(config);
}

void st_activity_stream_reset(STActivityStream *stream) {
    if (!stream) return;
    const STActivityStreamConfig saved = sanitizeConfig(&stream->config);
    std::memset(stream, 0, sizeof(*stream));
    stream->config = saved;
}

STActivityResult st_activity_stream_update(STActivityStream *stream, const STActivitySample *sample, bool acquired) {
    const STActivityResult unknown{ST_ACTIVITY_UNKNOWN, ST_LANDMARK_COUNT, 0u, 0u};
    if (!stream) return unknown;

    const STActivityStreamConfig cfg = sanitizeConfig(&stream->config);
    stream->config = cfg;

    if (!sample || sample->lockID == 0u ||
        !std::isfinite(sample->frame.timestamp) ||
        !std::isfinite(sample->frame.width) || !std::isfinite(sample->frame.height) ||
        sample->frame.width <= 0.0 || sample->frame.height <= 0.0) {
        st_activity_stream_reset(stream);
        return unknown;
    }

    const double ts = sample->frame.timestamp;
    bool discontinuity = acquired || !stream->hasLast ||
                         sample->lockID != stream->lockID ||
                         sample->frame.width != stream->width ||
                         sample->frame.height != stream->height;
    if (!discontinuity) {
        const double dt = ts - stream->lastTimestamp;
        if (dt <= 0.0 || dt > cfg.maxGap) discontinuity = true;
    }
    if (discontinuity) {
        stream->head = 0u;
        stream->count = 0u;
    }

    stream->lockID = sample->lockID;
    stream->width = sample->frame.width;
    stream->height = sample->frame.height;
    stream->lastTimestamp = ts;
    stream->hasLast = true;

    const STActivityStoredSample stored = toStored(*sample);
    if (stream->count == cfg.maxFrames) {
        stream->ring[stream->head] = stored;
        stream->head = (stream->head + 1u) % cfg.maxFrames;
    } else {
        const size_t tail = (stream->head + stream->count) % cfg.maxFrames;
        stream->ring[tail] = stored;
        ++stream->count;
    }

    while (stream->count > 0u && ts - stream->ring[stream->head].timestamp > cfg.windowDuration) {
        stream->head = (stream->head + 1u) % cfg.maxFrames;
        --stream->count;
    }

    std::vector<STActivityStoredSample> window;
    window.reserve(stream->count);
    for (size_t i = 0; i < stream->count; ++i) {
        window.push_back(stream->ring[(stream->head + i) % cfg.maxFrames]);
    }
    return identifyStored(window);
}

} // extern "C"
