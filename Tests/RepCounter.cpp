// Pure C++17 tests for occlusion-aware RepCounter (6/6 real fixtures + adversarial occlusion tests).

#include "RepCounter.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

int gFailures = 0;

void expect(bool ok, const char *name, const std::string &detail = "") {
    if (ok) {
        std::printf("ok %s\n", name);
        return;
    }
    std::printf("FAIL %s%s%s\n", name, detail.empty() ? "" : ": ", detail.c_str());
    ++gFailures;
}

struct Parser {
    const std::string &s;
    size_t pos = 0;

    void skipWs() {
        while (pos < s.size() && std::isspace(static_cast<unsigned char>(s[pos]))) ++pos;
    }

    bool consume(char c) {
        skipWs();
        if (pos < s.size() && s[pos] == c) {
            ++pos;
            return true;
        }
        return false;
    }

    bool parseNull() {
        skipWs();
        if (s.compare(pos, 4, "null") == 0) {
            pos += 4;
            return true;
        }
        return false;
    }

    double parseNumber() {
        skipWs();
        const char *start = s.c_str() + pos;
        char *end = nullptr;
        const double v = std::strtod(start, &end);
        pos = static_cast<size_t>(end - s.c_str());
        return v;
    }

    std::string parseString() {
        skipWs();
        if (!consume('"')) return {};
        std::string out;
        while (pos < s.size() && s[pos] != '"') out.push_back(s[pos++]);
        consume('"');
        return out;
    }

    std::vector<STActivitySample> parseFrameArray(double fps) {
        std::vector<STActivitySample> out;
        if (!consume('[')) return out;
        size_t idx = 0;
        while (pos < s.size()) {
            skipWs();
            if (consume(']')) break;
            STActivitySample sample{};
            sample.frame.width = 1.0;
            sample.frame.height = 1.0;
            sample.frame.timestamp = static_cast<double>(idx) / fps;
            sample.lockID = 1;
            if (consume('[')) {
                unsigned j = 0;
                while (pos < s.size()) {
                    skipWs();
                    if (consume(']')) break;
                    if (!parseNull() && consume('[')) {
                        const double x = parseNumber();
                        consume(',');
                        const double y = parseNumber();
                        consume(']');
                        if (j < 2 * ST_LANDMARK_COUNT) {
                            st_set_sample(&sample.frame, j, STSample{x, y, 0.9f});
                        }
                    }
                    ++j;
                    consume(',');
                }
            }
            out.push_back(sample);
            ++idx;
            consume(',');
        }
        return out;
    }

    void skipValue() {
        skipWs();
        if (pos >= s.size()) return;
        const char c = s[pos];
        if (c == '"') {
            parseString();
        } else if (c == '{') {
            consume('{');
            while (pos < s.size() && !consume('}')) {
                parseString();
                consume(':');
                skipValue();
                consume(',');
            }
        } else if (c == '[') {
            consume('[');
            while (pos < s.size() && !consume(']')) {
                skipValue();
                consume(',');
            }
        } else if (s.compare(pos, 4, "null") == 0 || s.compare(pos, 4, "true") == 0) {
            pos += 4;
        } else if (s.compare(pos, 5, "false") == 0) {
            pos += 5;
        } else {
            parseNumber();
        }
    }

    std::unordered_map<size_t, uint32_t> parseSuspectMap() {
        std::unordered_map<size_t, uint32_t> map;
        if (!consume('{')) return map;
        while (pos < s.size()) {
            skipWs();
            if (consume('}')) break;
            const std::string key = parseString();
            const size_t frameIdx = static_cast<size_t>(std::strtoull(key.c_str(), nullptr, 10));
            consume(':');
            uint32_t mask = 0;
            if (consume('[')) {
                while (pos < s.size()) {
                    skipWs();
                    if (consume(']')) break;
                    const unsigned j = static_cast<unsigned>(parseNumber());
                    if (j < 2 * ST_LANDMARK_COUNT) mask |= (1u << j);
                    consume(',');
                }
            }
            map[frameIdx] = mask;
            consume(',');
        }
        return map;
    }
};

std::vector<STActivitySample> loadFixture(const std::string &path, double fps) {
    std::ifstream in(path);
    if (!in) return {};
    std::ostringstream ss;
    ss << in.rdbuf();
    const std::string text = ss.str();
    Parser p{text};
    p.skipWs();
    if (p.pos < text.size() && text[p.pos] == '[') {
        return p.parseFrameArray(fps);
    }
    std::vector<STActivitySample> samples;
    std::unordered_map<size_t, uint32_t> suspect;
    if (p.consume('{')) {
        while (p.pos < text.size() && !p.consume('}')) {
            const std::string key = p.parseString();
            p.consume(':');
            if (key == "frames") {
                samples = p.parseFrameArray(fps);
            } else if (key == "suspect") {
                suspect = p.parseSuspectMap();
            } else {
                p.skipValue();
            }
            p.consume(',');
        }
    }
    for (const auto &kv : suspect) {
        if (kv.first < samples.size()) {
            samples[kv.first].suspectBends |= kv.second;
        }
    }
    return samples;
}

// Construct a synthetic pose with exact elbow angle on each side (in degrees).
STActivitySample makeElbowSample(double timestamp, double leftDeg, double rightDeg,
                                 uint32_t suspectMask = 0u, uint64_t lockID = 1u,
                                 bool includeLeft = true, bool includeRight = true) {
    constexpr double kPi = 3.14159265358979323846;
    STActivitySample sample{};
    sample.frame.width = 1000.0;
    sample.frame.height = 1000.0;
    sample.frame.timestamp = timestamp;
    sample.lockID = lockID;
    sample.suspectBends = suspectMask;

    auto setArm = [&](unsigned base, double sx, double deg) {
        const double sy = 0.30;
        const double ex = sx;
        const double ey = 0.50;
        // Upper arm vector from elbow to shoulder is (0, -0.20), angle -pi/2.
        // Rotate wrist around elbow by deg from upper arm direction.
        const double rad = deg * kPi / 180.0;
        const double wx = ex + 0.18 * std::sin(rad);
        const double wy = ey - 0.18 * std::cos(rad);
        st_set_sample(&sample.frame, base + ST_SHOULDER, STSample{sx, sy, 0.95f});
        st_set_sample(&sample.frame, base + ST_ELBOW, STSample{ex, ey, 0.95f});
        st_set_sample(&sample.frame, base + ST_WRIST, STSample{wx, wy, 0.95f});
        st_set_sample(&sample.frame, base + ST_HIP, STSample{sx, 0.70, 0.95f});
    };

    if (includeLeft) setArm(0u, 0.40, leftDeg);
    if (includeRight) setArm(ST_LANDMARK_COUNT, 0.60, rightDeg);
    return sample;
}

void testRealFixtures(const std::string &dir) {
    // 1. Squat (1 complete rep)
    {
        auto clip = loadFixture(dir + "/squat.json", 25.0);
        expect(clip.size() == 225, "load squat.json");
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_SQUAT, nullptr);
        STRepState last{};
        int completedEvents = 0;
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
            if (last.justCompletedRep) ++completedEvents;
        }
        expect(last.reps == 1 && completedEvents == 1 && last.phase == ST_REP_PHASE_READY &&
               std::isfinite(last.lastRepDurationSec) && last.lastRepMinAngleDeg < 65.0,
               "real squat.json counts 1 rep",
               "reps=" + std::to_string(last.reps) + " min=" + std::to_string(last.lastRepMinAngleDeg));
    }

    // 2. Push-up (second.json: bottom->top->bottom single pass = 0 reps at PEAK; looped 2x = 1 rep)
    {
        auto clip = loadFixture(dir + "/second.json", 30.0);
        expect(clip.size() == 22, "load second.json");
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_PUSH_UP, nullptr);
        STRepState last{};
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
        }
        expect(last.reps == 0 && last.phase == ST_REP_PHASE_PEAK,
               "real second.json single pass stops at peak without ghost rep",
               "reps=" + std::to_string(last.reps) + " phase=" + std::to_string(last.phase));

        // Continue with a second loop to complete top -> bottom -> top.
        for (size_t i = 0; i < clip.size(); ++i) {
            STActivitySample next = clip[i];
            next.frame.timestamp = static_cast<double>(clip.size() + i) / 30.0;
            last = st_rep_update(&counter, &next, false);
        }
        expect(last.reps == 1 && last.lastRepMinAngleDeg < 100.0 && last.lastRepMaxAngleDeg > 155.0,
               "real second.json looped 2x counts 1 push-up rep",
               "reps=" + std::to_string(last.reps));
    }

    // 3. Jumping Jack (1 complete rep)
    {
        auto clip = loadFixture(dir + "/third.json", 30000.0 / 1001.0);
        expect(clip.size() == 31, "load third.json");
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_JUMPING_JACK, nullptr);
        STRepState last{};
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY && last.lastRepMaxAngleDeg > 130.0,
               "real third.json counts 1 jumping jack rep",
               "reps=" + std::to_string(last.reps));
    }

    // 4. Lunge (1 complete rep)
    {
        auto clip = loadFixture(dir + "/fourth.json", 30000.0 / 1001.0);
        expect(clip.size() == 90, "load fourth.json");
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_LUNGE, nullptr);
        STRepState last{};
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY && last.lastRepMinAngleDeg < 90.0,
               "real fourth.json counts 1 lunge rep",
               "reps=" + std::to_string(last.reps));
    }

    // 5. Shoulder Press (1 complete rep)
    {
        auto clip = loadFixture(dir + "/fifth.json", 30.0);
        expect(clip.size() == 140, "load fifth.json");
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_SHOULDER_PRESS, nullptr);
        STRepState last{};
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY && last.lastRepMaxAngleDeg > 165.0,
               "real fifth.json counts 1 shoulder press rep",
               "reps=" + std::to_string(last.reps));
    }

    // 6. Bicep Curl (sixth.json: 7 real suspectBends frames f66-70, f72-73; half-cycle extended->curled)
    {
        const double fps = 30000.0 / 1001.0;
        auto clip = loadFixture(dir + "/sixth.json", fps);
        expect(clip.size() == 140, "load sixth.json");

        // Bilateral auto mode: f67-69 both suspect -> isOccluded=true, NaN; f66/70 reject L; f72/73 reject R; 0 ghost reps.
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        STRepState last{};
        int bilateralFullOccluded = 0;
        int partialLeftRejected = 0;
        int partialRightRejected = 0;
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
            if (i >= 67 && i <= 69) {
                if (last.isOccluded && std::isnan(last.activeAngleDeg) &&
                    last.occludedSides == (ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT)) {
                    ++bilateralFullOccluded;
                }
            } else if (i == 66 || i == 70) {
                if (!last.isOccluded && last.activeSide == ST_ACTIVITY_SIDE_RIGHT &&
                    last.occludedSides == ST_ACTIVITY_SIDE_LEFT) {
                    ++partialLeftRejected;
                }
            } else if (i == 72 || i == 73) {
                if (!last.isOccluded && last.activeSide == ST_ACTIVITY_SIDE_LEFT &&
                    last.occludedSides == ST_ACTIVITY_SIDE_RIGHT) {
                    ++partialRightRejected;
                }
            }
        }
        expect(bilateralFullOccluded == 3 && partialLeftRejected == 2 && partialRightRejected == 2,
               "real sixth.json handles all 7 suspectBends frames honestly (3 full + 4 single-side fallback)");
        expect(last.reps == 0 && last.phase == ST_REP_PHASE_PEAK,
               "real sixth.json single pass ends at peak with 0 ghost reps",
               "reps=" + std::to_string(last.reps) + " phase=" + std::to_string(last.phase));

        // Single-side verification: every single one of the 7 suspect frames produces isOccluded=true + NaN on its flagged side.
        STRepConfig leftOnly = st_rep_default_config();
        leftOnly.allowedSides = ST_ACTIVITY_SIDE_LEFT;
        STRepCounter leftCounter{};
        st_rep_init(&leftCounter, ST_ACTIVITY_BICEP_CURL, &leftOnly);
        int leftSuspectOccluded = 0;
        for (size_t i = 0; i < clip.size(); ++i) {
            const STRepState st = st_rep_update(&leftCounter, &clip[i], i == 0);
            if (i >= 66 && i <= 70 && st.isOccluded && std::isnan(st.activeAngleDeg)) {
                ++leftSuspectOccluded;
            }
        }
        STRepConfig rightOnly = st_rep_default_config();
        rightOnly.allowedSides = ST_ACTIVITY_SIDE_RIGHT;
        STRepCounter rightCounter{};
        st_rep_init(&rightCounter, ST_ACTIVITY_BICEP_CURL, &rightOnly);
        int rightSuspectOccluded = 0;
        for (size_t i = 0; i < clip.size(); ++i) {
            const STRepState st = st_rep_update(&rightCounter, &clip[i], i == 0);
            if (((i >= 67 && i <= 69) || i == 72 || i == 73) && st.isOccluded && std::isnan(st.activeAngleDeg)) {
                ++rightSuspectOccluded;
            }
        }
        expect(leftSuspectOccluded == 5 && rightSuspectOccluded == 5,
               "real sixth.json single-side modes mark all flagged suspect frames occluded with NaN angle");

        // Append reversed clip to complete curl return (extended -> curled -> extended) -> 1 rep.
        for (size_t i = 0; i < clip.size(); ++i) {
            STActivitySample rev = clip[clip.size() - 1 - i];
            rev.frame.timestamp = static_cast<double>(clip.size() + i) / fps;
            last = st_rep_update(&counter, &rev, false);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY,
               "real sixth.json mirrored full cycle counts 1 bicep curl rep",
               "reps=" + std::to_string(last.reps));
    }
}

void testAdversarialOcclusionAndSafety(const std::string &dir) {
    const uint32_t kBothElbows = (1u << ST_ELBOW) | (1u << (ST_LANDMARK_COUNT + ST_ELBOW));

    // 1. Fake 160 -> 35 -> 160 cycles marked with suspectBends -> MUST count 0 reps.
    {
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        bool allSuspectWithheld = true;
        for (int i = 0; i < 60; ++i) {
            const double t = i / 30.0;
            const bool fakeDip = (i >= 15 && i < 35);
            const double deg = fakeDip ? 35.0 : 165.0;
            const uint32_t sus = fakeDip ? kBothElbows : 0u;
            const STActivitySample s = makeElbowSample(t, deg, deg, sus);
            const STRepState st = st_rep_update(&counter, &s, i == 0);
            if (fakeDip && (!st.isOccluded || !std::isnan(st.activeAngleDeg))) {
                allSuspectWithheld = false;
            }
        }
        expect(counter.reps == 0 && allSuspectWithheld,
               "adversarial suspectBends 160->35->160 spike counts 0 ghost reps");
    }

    // 2. Single-frame and 2-frame jitter spikes without suspectBends -> MUST count 0 reps.
    {
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        for (int i = 0; i < 50; ++i) {
            const double t = i / 30.0;
            const double deg = (i == 15 || i == 25 || i == 26) ? 30.0 : 165.0;
            const STActivitySample s = makeElbowSample(t, deg, deg, 0u);
            st_rep_update(&counter, &s, i == 0);
        }
        expect(counter.reps == 0, "adversarial 1-2 frame jitter spikes count 0 ghost reps");
    }

    // 3. Push-up with left elbow permanently occluded -> still counts 1 rep accurately via right arm.
    {
        auto clip = loadFixture(dir + "/second.json", 30.0);
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_PUSH_UP, nullptr);
        STRepState last{};
        bool alwaysUsedRight = true;
        for (size_t loop = 0; loop < 2; ++loop) {
            for (size_t i = 0; i < clip.size(); ++i) {
                STActivitySample s = clip[i];
                s.frame.timestamp = static_cast<double>(loop * clip.size() + i) / 30.0;
                s.suspectBends |= (1u << ST_ELBOW); // permanently occlude left elbow
                last = st_rep_update(&counter, &s, loop == 0 && i == 0);
                if (last.isOccluded || last.activeSide != ST_ACTIVITY_SIDE_RIGHT ||
                    last.occludedSides != ST_ACTIVITY_SIDE_LEFT) {
                    alwaysUsedRight = false;
                }
            }
        }
        expect(last.reps == 1 && alwaysUsedRight,
               "adversarial push-up with left arm occluded counts accurately via right arm");
    }

    // 4. Brief full occlusion (300ms <= 500ms) mid-rep holds cleanly and counts exactly 1 rep.
    {
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        STRepState last{};
        bool heldPeakDuringOcclusion = true;
        for (int i = 0; i < 55; ++i) {
            const double t = i / 30.0;
            double deg = 165.0;
            uint32_t sus = 0u;
            if (i >= 10 && i < 20) deg = 45.0;       // reach peak
            else if (i >= 20 && i < 29) {            // 9 frames = 300ms full occlusion
                deg = 165.0;
                sus = kBothElbows;
            } else if (i >= 29 && i < 34) deg = 55.0; // still near peak after occlusion
            else if (i >= 34) deg = 165.0;            // clean return -> completes 1 rep
            const STActivitySample s = makeElbowSample(t, deg, deg, sus);
            last = st_rep_update(&counter, &s, i == 0);
            if (i >= 20 && i < 29) {
                if (!last.isOccluded || !std::isnan(last.activeAngleDeg) || last.phase != ST_REP_PHASE_PEAK) {
                    heldPeakDuringOcclusion = false;
                }
            }
        }
        expect(last.reps == 1 && heldPeakDuringOcclusion,
               "brief 300ms full occlusion holds peak and completes exactly 1 rep");
    }

    // 5. Prolonged full occlusion (700ms > 500ms) aborts partial rep -> 0 ghost reps.
    {
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        STRepState last{};
        bool abortedAfterTimeout = false;
        for (int i = 0; i < 65; ++i) {
            const double t = i / 30.0;
            double deg = 165.0;
            uint32_t sus = 0u;
            if (i >= 10 && i < 20) deg = 45.0;        // reach peak
            else if (i >= 20 && i < 42) sus = kBothElbows; // 22 frames = 733ms > 500ms
            else if (i >= 42) deg = 165.0;            // returns to ready AFTER timeout -> must NOT award rep
            const STActivitySample s = makeElbowSample(t, deg, deg, sus);
            last = st_rep_update(&counter, &s, i == 0);
            if (i == 41 && last.isOccluded && last.phase == ST_REP_PHASE_UNKNOWN) {
                abortedAfterTimeout = true;
            }
        }
        expect(last.reps == 0 && abortedAfterTimeout,
               "prolonged >500ms occlusion aborts partial rep without ghost rep");
    }

    // 6. Lock loss, >150ms gap, and activity switching behavior.
    {
        STRepCounter counter{};
        st_rep_init(&counter, ST_ACTIVITY_BICEP_CURL, nullptr);
        // Complete 1 clean rep first.
        for (int i = 0; i < 40; ++i) {
            const double deg = (i >= 10 && i < 25) ? 45.0 : 165.0;
            const STActivitySample s = makeElbowSample(i / 30.0, deg, deg);
            st_rep_update(&counter, &s, i == 0);
        }
        expect(counter.reps == 1, "baseline clean synthetic curl counts 1 rep");

        // Start a 2nd rep, reach peak, then lose lock -> must abort 2nd rep while preserving reps == 1.
        for (int i = 40; i < 55; ++i) {
            const double deg = (i >= 45) ? 45.0 : 165.0;
            const STActivitySample s = makeElbowSample(i / 30.0, deg, deg);
            st_rep_update(&counter, &s, false);
        }
        STRepState lost = st_rep_update(&counter, nullptr, false);
        expect(lost.phase == ST_REP_PHASE_UNKNOWN && lost.reps == 1,
               "lock loss aborts partial rep and preserves completed reps");

        // Return directly at ready after lock loss -> must NOT award ghost 2nd rep.
        for (int i = 56; i < 66; ++i) {
            const STActivitySample s = makeElbowSample(i / 30.0, 165.0, 165.0, 0u, 2u);
            st_rep_update(&counter, &s, i == 56);
        }
        expect(counter.reps == 1, "re-acquiring at ready after lock loss awards 0 ghost reps");

        // Temporary UNKNOWN preserves reps when same activity returns; different activity resets reps to 0.
        st_rep_set_activity(&counter, ST_ACTIVITY_UNKNOWN);
        st_rep_set_activity(&counter, ST_ACTIVITY_BICEP_CURL);
        expect(counter.reps == 1, "transient unknown->same activity preserves reps");
        st_rep_set_activity(&counter, ST_ACTIVITY_SQUAT);
        expect(counter.reps == 0 && counter.activity == ST_ACTIVITY_SQUAT,
               "switching to different concrete activity resets reps to 0");
    }
}

// Construct a synthetic pose with exact angle at vertex B (between A and C) on both sides.
STActivitySample makeTripletSample(double timestamp,
                                   uint32_t leftA, uint32_t leftB, uint32_t leftC, double leftDeg,
                                   uint32_t rightA, uint32_t rightB, uint32_t rightC, double rightDeg,
                                   uint32_t suspectMask = 0u, uint64_t lockID = 1u) {
    constexpr double kPi = 3.14159265358979323846;
    STActivitySample sample{};
    sample.frame.width = 1000.0;
    sample.frame.height = 1000.0;
    sample.frame.timestamp = timestamp;
    sample.lockID = lockID;
    sample.suspectBends = suspectMask;

    auto setSide = [&](uint32_t ia, uint32_t ib, uint32_t ic, double bx, double deg) {
        const double by = 0.50;
        const double ax = bx;
        const double ay = by - 0.20;
        const double rad = deg * kPi / 180.0;
        const double cx = bx + 0.20 * std::sin(rad);
        const double cy = by - 0.20 * std::cos(rad);
        st_set_sample(&sample.frame, ia, STSample{ax, ay, 0.95f});
        st_set_sample(&sample.frame, ib, STSample{bx, by, 0.95f});
        st_set_sample(&sample.frame, ic, STSample{cx, cy, 0.95f});
    };

    setSide(leftA, leftB, leftC, 0.35, leftDeg);
    setSide(rightA, rightB, rightC, 0.65, rightDeg);
    return sample;
}

void testCustomRuleEngine(const std::string &dir) {
    // 1. Inspect built-in rules and validate edge cases.
    STRepRuleSpec builtIn{};
    expect(st_rep_rule_for_activity(ST_ACTIVITY_SQUAT, &builtIn) && st_rep_validate_rule(&builtIn),
           "st_rep_rule_for_activity returns valid squat preset");
    expect(!st_rep_rule_for_activity(ST_ACTIVITY_UNKNOWN, &builtIn),
           "st_rep_rule_for_activity rejects UNKNOWN");

    STRepRuleSpec bad = builtIn;
    bad.readyAngleDeg = 80.0;
    bad.peakAngleDeg = 140.0; // inverted == 0 requires ready > peak
    expect(!st_rep_validate_rule(&bad), "validate rejects flexion rule with ready < peak");

    bad = builtIn;
    bad.leftB = bad.leftA; // duplicate joint
    expect(!st_rep_validate_rule(&bad), "validate rejects duplicate joint in triplet");

    bad = builtIn;
    bad.leftA = bad.leftB = bad.leftC = ST_JOINT_COUNT;
    bad.rightA = bad.rightB = bad.rightC = ST_JOINT_COUNT;
    expect(!st_rep_validate_rule(&bad), "validate rejects rule with both sides disabled");

    bad = builtIn;
    bad.rightA = bad.rightB = bad.rightC = ST_JOINT_COUNT;
    bad.allowedSides = ST_ACTIVITY_SIDE_RIGHT;
    expect(!st_rep_validate_rule(&bad), "validate rejects allowedSides targeting disabled side");

    // 2. Test 4 new exercises via declarative custom rules: pull_up, deadlift, lateral_raise, sit_up.
    struct CustomCase {
        const char *name;
        STRepRuleSpec rule;
        double readyDeg;
        double peakDeg;
        uint32_t suspectBoth;
    };

    const unsigned L = 0u;
    const unsigned R = ST_LANDMARK_COUNT;
    const CustomCase cases[] = {
        {
            "pull_up",
            STRepRuleSpec{
                L + ST_SHOULDER, L + ST_ELBOW, L + ST_WRIST,
                R + ST_SHOULDER, R + ST_ELBOW, R + ST_WRIST,
                1u << (L + ST_ELBOW), 1u << (R + ST_ELBOW),
                0, 145.0, 120.0, 75.0, 100.0, 45.0, ST_REP_COMBINE_MIN, 0u
            },
            165.0, 55.0, (1u << (L + ST_ELBOW)) | (1u << (R + ST_ELBOW))
        },
        {
            "deadlift",
            STRepRuleSpec{
                L + ST_SHOULDER, L + ST_HIP, L + ST_KNEE,
                R + ST_SHOULDER, R + ST_HIP, R + ST_KNEE,
                1u << (L + ST_KNEE), 1u << (R + ST_KNEE),
                1, 110.0, 130.0, 160.0, 140.0, 40.0, ST_REP_COMBINE_MEAN, 0u
            },
            95.0, 175.0, (1u << (L + ST_KNEE)) | (1u << (R + ST_KNEE))
        },
        {
            "lateral_raise",
            STRepRuleSpec{
                L + ST_HIP, L + ST_SHOULDER, L + ST_ELBOW,
                R + ST_HIP, R + ST_SHOULDER, R + ST_ELBOW,
                1u << (L + ST_ELBOW), 1u << (R + ST_ELBOW),
                1, 30.0, 50.0, 75.0, 55.0, 35.0, ST_REP_COMBINE_MEAN, 0u
            },
            15.0, 90.0, (1u << (L + ST_ELBOW)) | (1u << (R + ST_ELBOW))
        },
        {
            "sit_up",
            STRepRuleSpec{
                L + ST_SHOULDER, L + ST_HIP, L + ST_KNEE,
                R + ST_SHOULDER, R + ST_HIP, R + ST_KNEE,
                1u << (L + ST_KNEE), 1u << (R + ST_KNEE),
                0, 130.0, 110.0, 80.0, 100.0, 35.0, ST_REP_COMBINE_MIN, 0u
            },
            150.0, 65.0, (1u << (L + ST_KNEE)) | (1u << (R + ST_KNEE))
        }
    };

    for (const auto &tc : cases) {
        STRepCounter counter{};
        expect(st_rep_init_custom(&counter, &tc.rule, nullptr), tc.name);

        // Clean 1-rep cycle -> must count 1 rep.
        STRepState last{};
        for (int i = 0; i < 45; ++i) {
            double deg = tc.readyDeg;
            if (i >= 10 && i < 15) {
                const double alpha = (i - 9) / 6.0;
                deg = tc.readyDeg + alpha * (tc.peakDeg - tc.readyDeg);
            } else if (i >= 15 && i < 25) {
                deg = tc.peakDeg;
            } else if (i >= 25 && i < 30) {
                const double alpha = (i - 24) / 6.0;
                deg = tc.peakDeg + alpha * (tc.readyDeg - tc.peakDeg);
            }
            const STActivitySample s = makeTripletSample(
                i / 30.0,
                tc.rule.leftA, tc.rule.leftB, tc.rule.leftC, deg,
                tc.rule.rightA, tc.rule.rightB, tc.rule.rightC, deg);
            last = st_rep_update(&counter, &s, i == 0);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY && !last.isOccluded,
               (std::string("custom ") + tc.name + " clean cycle counts 1 rep").c_str(),
               "reps=" + std::to_string(last.reps));

        // Reset preserves custom rule while zeroing reps.
        st_rep_reset(&counter);
        expect(counter.reps == 0 && counter.hasCustomRule,
               (std::string("custom ") + tc.name + " reset preserves rule").c_str());

        // Occluded fake peak flagged in suspectBends -> must count 0 ghost reps.
        bool sawOccluded = false;
        for (int i = 0; i < 45; ++i) {
            const bool fakePeak = (i >= 12 && i < 26);
            const double deg = fakePeak ? tc.peakDeg : tc.readyDeg;
            const uint32_t mask = fakePeak ? tc.suspectBoth : 0u;
            const STActivitySample s = makeTripletSample(
                i / 30.0,
                tc.rule.leftA, tc.rule.leftB, tc.rule.leftC, deg,
                tc.rule.rightA, tc.rule.rightB, tc.rule.rightC, deg,
                mask);
            last = st_rep_update(&counter, &s, i == 0);
            if (fakePeak && last.isOccluded && std::isnan(last.activeAngleDeg)) {
                sawOccluded = true;
            }
        }
        expect(last.reps == 0 && sawOccluded,
               (std::string("custom ") + tc.name + " suspectBends suppresses ghost rep").c_str(),
               "reps=" + std::to_string(last.reps));
    }

    // 3. Built-in squat rule extracted via st_rep_rule_for_activity matches real squat.json (1 rep).
    {
        auto clip = loadFixture(dir + "/squat.json", 25.0);
        STRepCounter counter{};
        st_rep_init_custom(&counter, &builtIn, nullptr);
        STRepState last{};
        for (size_t i = 0; i < clip.size(); ++i) {
            last = st_rep_update(&counter, &clip[i], i == 0);
        }
        expect(last.reps == 1 && last.phase == ST_REP_PHASE_READY,
               "custom rule from squat preset matches real squat.json (1 rep)");
    }
}

} // namespace

int main(int argc, char **argv) {
    const std::string dir = (argc > 1) ? argv[1] : "Tools/TrackerWeb";
    testRealFixtures(dir);
    testAdversarialOcclusionAndSafety(dir);
    testCustomRuleEngine(dir);
    if (gFailures > 0) {
        std::printf("%d failure(s)\n", gFailures);
        return 1;
    }
    std::printf("rep-counter PASS\n");
    return 0;
}
