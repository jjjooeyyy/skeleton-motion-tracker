// Pure C++17 tests for sport-agnostic KinematicsAnalyzer:
// analytical angular velocity, suspectBends occlusion safety, bilateral symmetry,
// CoM velocity, jump flight-time physics, stream reset, and real-clip verification.

#include "Kinematics.h"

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

constexpr double kPi = 3.14159265358979323846;
constexpr unsigned kL = 0u;
constexpr unsigned kR = ST_LANDMARK_COUNT;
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

    std::unordered_map<size_t, uint32_t> parseSuspectMap() {
        std::unordered_map<size_t, uint32_t> out;
        if (!consume('{')) return out;
        while (pos < s.size()) {
            skipWs();
            if (consume('}')) break;
            const std::string key = parseString();
            consume(':');
            uint32_t mask = 0;
            if (consume('[')) {
                while (pos < s.size()) {
                    skipWs();
                    if (consume(']')) break;
                    const int idx = static_cast<int>(parseNumber());
                    if (idx >= 0 && idx < static_cast<int>(2 * ST_LANDMARK_COUNT)) {
                        mask |= (1u << static_cast<unsigned>(idx));
                    }
                    consume(',');
                }
            }
            if (!key.empty()) out[static_cast<size_t>(std::strtoull(key.c_str(), nullptr, 10))] = mask;
            consume(',');
        }
        return out;
    }
};

std::vector<STActivitySample> loadFixture(const std::string &path, double fps) {
    std::ifstream in(path);
    std::ostringstream ss;
    ss << in.rdbuf();
    const std::string text = ss.str();
    Parser p{text};
    p.skipWs();
    if (p.pos < text.size() && text[p.pos] == '[') {
        return p.parseFrameArray(fps);
    }
    std::vector<STActivitySample> frames;
    std::unordered_map<size_t, uint32_t> suspect;
    if (p.consume('{')) {
        while (p.pos < text.size()) {
            p.skipWs();
            if (p.consume('}')) break;
            const std::string key = p.parseString();
            p.consume(':');
            if (key == "frames") {
                frames = p.parseFrameArray(fps);
            } else if (key == "suspect") {
                suspect = p.parseSuspectMap();
            }
            p.consume(',');
        }
    }
    for (const auto &kv : suspect) {
        if (kv.first < frames.size()) frames[kv.first].suspectBends = kv.second;
    }
    return frames;
}

STActivitySample makeStandingFrame(double timestamp,
                                   double liftPx = 0.0,
                                   double shiftXPx = 0.0,
                                   double leftElbowDeg = 160.0,
                                   double rightElbowDeg = 160.0,
                                   double leftKneeDeg = 175.0,
                                   double rightKneeDeg = 175.0,
                                   uint64_t lockID = 1,
                                   uint32_t suspectBends = 0) {
    STActivitySample sample{};
    sample.frame.width = 1.0;
    sample.frame.height = 1.0;
    sample.frame.timestamp = timestamp;
    sample.lockID = lockID;
    sample.suspectBends = suspectBends;

    // Torso height = 200 px (shoulders y=200-lift, hips y=400-lift).
    const double lShX = 460.0 + shiftXPx, lShY = 200.0 - liftPx;
    const double rShX = 540.0 + shiftXPx, rShY = 200.0 - liftPx;
    const double lHipX = 470.0 + shiftXPx, lHipY = 400.0 - liftPx;
    const double rHipX = 530.0 + shiftXPx, rHipY = 400.0 - liftPx;

    // Upper arms point vertically down (length 100), forearm rotated so shoulder-elbow-wrist == elbowDeg.
    const double lElX = lShX, lElY = lShY + 100.0;
    const double rElX = rShX, rElY = rShY + 100.0;
    const double lRad = leftElbowDeg * kPi / 180.0;
    const double rRad = rightElbowDeg * kPi / 180.0;
    // Vector elbow->shoulder is (0, -1). Rotate by elbowDeg to get elbow->wrist.
    const double lWrX = lElX - 100.0 * std::sin(lRad);
    const double lWrY = lElY - 100.0 * std::cos(lRad);
    const double rWrX = rElX + 100.0 * std::sin(rRad);
    const double rWrY = rElY - 100.0 * std::cos(rRad);

    // Thighs point vertically down (length 120), shins rotated to match kneeDeg.
    const double lKnX = lHipX, lKnY = lHipY + 120.0;
    const double rKnX = rHipX, rKnY = rHipY + 120.0;
    const double lKRad = leftKneeDeg * kPi / 180.0;
    const double rKRad = rightKneeDeg * kPi / 180.0;
    const double lAnX = lKnX - 120.0 * std::sin(lKRad);
    const double lAnY = lKnY - 120.0 * std::cos(lKRad);
    const double rAnX = rKnX + 120.0 * std::sin(rKRad);
    const double rAnY = rKnY - 120.0 * std::cos(rKRad);

    st_set_sample(&sample.frame, kL + ST_SHOULDER, STSample{lShX, lShY, 0.95f});
    st_set_sample(&sample.frame, kL + ST_ELBOW,    STSample{lElX, lElY, 0.95f});
    st_set_sample(&sample.frame, kL + ST_WRIST,    STSample{lWrX, lWrY, 0.95f});
    st_set_sample(&sample.frame, kL + ST_HIP,      STSample{lHipX, lHipY, 0.95f});
    st_set_sample(&sample.frame, kL + ST_KNEE,     STSample{lKnX, lKnY, 0.95f});
    st_set_sample(&sample.frame, kL + ST_ANKLE,    STSample{lAnX, lAnY, 0.95f});

    st_set_sample(&sample.frame, kR + ST_SHOULDER, STSample{rShX, rShY, 0.95f});
    st_set_sample(&sample.frame, kR + ST_ELBOW,    STSample{rElX, rElY, 0.95f});
    st_set_sample(&sample.frame, kR + ST_WRIST,    STSample{rWrX, rWrY, 0.95f});
    st_set_sample(&sample.frame, kR + ST_HIP,      STSample{rHipX, rHipY, 0.95f});
    st_set_sample(&sample.frame, kR + ST_KNEE,     STSample{rKnX, rKnY, 0.95f});
    st_set_sample(&sample.frame, kR + ST_ANKLE,    STSample{rAnX, rAnY, 0.95f});
    return sample;
}

void testAngularVelocityAndCom() {
    STKinematicsAnalyzer analyzer;
    st_kinematics_init(&analyzer, nullptr);

    // Sweep left elbow at exact +90 deg/s (60 -> 150 deg over 1.0s @ 30fps)
    // and translate whole body horizontally at +1.5 torso heights/s (300 px/s, torso = 200 px).
    const double fps = 30.0;
    bool allVelMatch = true;
    bool allComMatch = true;
    for (int i = 0; i <= 30; ++i) {
        const double t = i / fps;
        const double deg = 60.0 + 90.0 * t;
        const double shiftX = 300.0 * t;
        STActivitySample s = makeStandingFrame(t, 0.0, shiftX, deg, 160.0);
        STKinematicsState st = st_kinematics_update(&analyzer, &s, i == 0);
        if (i == 0) {
            expect(st.validFrame && std::isnan(st.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]) &&
                   std::isnan(st.comSpeedTorsoPerSec),
                   "first frame has NaN derivatives");
        } else {
            const double vel = st.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW];
            if (!std::isfinite(vel) || std::fabs(vel - 90.0) > 1e-3) allVelMatch = false;
            if (!std::isfinite(st.comVxTorsoPerSec) || std::fabs(st.comVxTorsoPerSec - 1.5) > 1e-3 ||
                std::fabs(st.comSpeedTorsoPerSec - 1.5) > 1e-3) {
                allComMatch = false;
            }
        }
    }
    expect(allVelMatch, "constant 90 deg/s elbow angular velocity exact");
    expect(allComMatch, "torso-normalized CoM velocity exact (1.5 torso/s)");
}

void testSuspectBendsNoVelocitySpike() {
    STKinematicsAnalyzer analyzer;
    st_kinematics_init(&analyzer, nullptr);

    STActivitySample s0 = makeStandingFrame(0.00, 0.0, 0.0, 150.0, 150.0);
    STActivitySample s1 = makeStandingFrame(0.03, 0.0, 0.0, 140.0, 140.0);
    // Occluded left elbow with fake angle 35 deg flagged in suspectBends.
    STActivitySample s2 = makeStandingFrame(0.06, 0.0, 0.0, 35.0, 130.0, 175.0, 175.0, 1, 1u << (kL + ST_ELBOW));
    // Clean return on next frame at 120 deg — must NOT emit fake velocity spike across occlusion!
    STActivitySample s3 = makeStandingFrame(0.09, 0.0, 0.0, 120.0, 120.0);
    // Second clean frame at 110 deg -> valid derivative (-10 / 0.03 = -333.33 deg/s).
    STActivitySample s4 = makeStandingFrame(0.12, 0.0, 0.0, 110.0, 110.0);

    st_kinematics_update(&analyzer, &s0, true);
    STKinematicsState r1 = st_kinematics_update(&analyzer, &s1, false);
    STKinematicsState r2 = st_kinematics_update(&analyzer, &s2, false);
    STKinematicsState r3 = st_kinematics_update(&analyzer, &s3, false);
    STKinematicsState r4 = st_kinematics_update(&analyzer, &s4, false);

    expect(std::isfinite(r1.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]), "clean pre-occlusion velocity finite");
    expect(std::isnan(r2.jointAnglesDeg[ST_KIN_LEFT_ELBOW]) &&
           std::isnan(r2.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]) &&
           std::isnan(r2.pairSymmetry[ST_KIN_PAIR_ELBOW]) &&
           std::isfinite(r2.jointAnglesDeg[ST_KIN_RIGHT_ELBOW]),
           "suspectBends withholds left elbow angle, velocity, and elbow symmetry while keeping right elbow");
    expect(std::isfinite(r3.jointAnglesDeg[ST_KIN_LEFT_ELBOW]) &&
           std::isnan(r3.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]),
           "first frame returning from occlusion emits finite angle and NaN velocity (no spike)");
    expect(std::isfinite(r4.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]) &&
           std::fabs(r4.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW] - (-10.0 / 0.03)) < 1e-2,
           "second clean frame resumes exact angular velocity");
}

void testSymmetry() {
    STKinematicsAnalyzer analyzer;
    st_kinematics_init(&analyzer, nullptr);

    STActivitySample sym = makeStandingFrame(0.0, 0.0, 0.0, 140.0, 140.0, 120.0, 120.0);
    STKinematicsState rSym = st_kinematics_update(&analyzer, &sym, true);
    expect(std::fabs(rSym.pairSymmetry[ST_KIN_PAIR_ELBOW] - 1.0) < 1e-6 &&
           std::fabs(rSym.pairSymmetry[ST_KIN_PAIR_KNEE] - 1.0) < 1e-6 &&
           std::fabs(rSym.overallSymmetry - 1.0) < 1e-3,
           "symmetric pose scores ~1.0");

    STActivitySample asym = makeStandingFrame(0.03, 0.0, 0.0, 160.0, 70.0, 90.0, 170.0);
    STKinematicsState rAsym = st_kinematics_update(&analyzer, &asym, false);
    expect(std::fabs(rAsym.pairAngleDiffDeg[ST_KIN_PAIR_ELBOW] - 90.0) < 1e-3 &&
           std::fabs(rAsym.pairSymmetry[ST_KIN_PAIR_ELBOW] - 0.5) < 1e-3 &&
           std::fabs(rAsym.pairAngleDiffDeg[ST_KIN_PAIR_KNEE] - 80.0) < 1e-3 &&
           rAsym.overallSymmetry < rSym.overallSymmetry - 0.15,
           "asymmetric pose accurately drops bilateral symmetry");
}

void testJumpPhysicsAndAntiFalsePositive() {
    STKinematicsAnalyzer analyzer;
    st_kinematics_init(&analyzer, nullptr);

    const double fps = 50.0; // dt = 0.02s
    bool sawAirborne = false;
    bool landedOnce = false;
    STKinematicsState last{};

    // 0.00..0.28s grounded (15 frames), 0.30..0.78s airborne (0.50s flight, landing at t=0.80s).
    for (int i = 0; i <= 50; ++i) {
        const double t = i / fps;
        double liftPx = 0.0;
        if (t >= 0.30 - 1e-9 && t < 0.80 - 1e-9) {
            const double u = (t - 0.30) / 0.50; // 0..1 parabolic arc
            // Peak lift = 60 px (0.30 torso heights), at least 30 px (>0.12 torso) at boundaries.
            liftPx = 30.0 + 40.0 * std::sin(u * kPi);
        }
        STActivitySample s = makeStandingFrame(t, liftPx);
        last = st_kinematics_update(&analyzer, &s, i == 0);
        if (last.isAirborne) sawAirborne = true;
        if (last.justLanded) landedOnce = true;
    }

    const double expectedHeight = 9.80665 * 0.50 * 0.50 / 8.0; // ~0.306458 m
    expect(sawAirborne && landedOnce && last.jumpCount == 1u &&
           std::isfinite(last.lastAirborneSec) && std::fabs(last.lastAirborneSec - 0.50) <= 0.025 &&
           std::isfinite(last.lastJumpHeightMeters) &&
           std::fabs(last.lastJumpHeightMeters - expectedHeight) <= 0.03,
           "0.50s vertical jump computes accurate flight time and height (~0.306m)");

    // Single-frame glitch spike must NOT count a jump.
    STActivitySample g0 = makeStandingFrame(1.02, 0.0);
    STActivitySample g1 = makeStandingFrame(1.04, 60.0);
    STActivitySample g2 = makeStandingFrame(1.06, 0.0);
    st_kinematics_update(&analyzer, &g0, false);
    st_kinematics_update(&analyzer, &g1, false);
    STKinematicsState gEnd = st_kinematics_update(&analyzer, &g2, false);
    expect(gEnd.jumpCount == 1u && !gEnd.isAirborne, "1-frame lift glitch rejected");
}

void testStreamResets() {
    STKinematicsAnalyzer analyzer;
    st_kinematics_init(&analyzer, nullptr);

    STActivitySample a0 = makeStandingFrame(0.00, 0.0, 0.0, 150.0, 150.0);
    STActivitySample a1 = makeStandingFrame(0.03, 0.0, 0.0, 140.0, 140.0);
    st_kinematics_update(&analyzer, &a0, true);
    STKinematicsState r1 = st_kinematics_update(&analyzer, &a1, false);
    expect(std::isfinite(r1.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]), "continuous frame has velocity");

    // Time gap > 0.15s resets derivative history.
    STActivitySample gap = makeStandingFrame(0.30, 0.0, 0.0, 120.0, 120.0);
    STKinematicsState rGap = st_kinematics_update(&analyzer, &gap, false);
    expect(std::isnan(rGap.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]) &&
           std::isnan(rGap.comSpeedTorsoPerSec),
           ">150ms gap resets derivatives");

    // Lock change resets derivative history.
    STActivitySample c1 = makeStandingFrame(0.33, 0.0, 0.0, 110.0, 110.0, 175.0, 175.0, 1);
    STActivitySample c2 = makeStandingFrame(0.36, 0.0, 0.0, 100.0, 100.0, 175.0, 175.0, 2);
    st_kinematics_update(&analyzer, &c1, false);
    STKinematicsState rLock = st_kinematics_update(&analyzer, &c2, false);
    expect(std::isnan(rLock.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW]), "lockID change resets derivatives");

    // Lock loss clears validFrame and resets.
    STKinematicsState rLoss = st_kinematics_update(&analyzer, nullptr, false);
    expect(!rLoss.validFrame && !rLoss.isAirborne, "lock loss clears state");
}

void testRealFixtures(const std::string &dir) {
    // 1. squat.json: grounded (0 jumps) + high bilateral knee symmetry.
    {
        auto frames = loadFixture(dir + "/squat.json", 25.0);
        STKinematicsAnalyzer analyzer;
        st_kinematics_init(&analyzer, nullptr);
        double kneeSymSum = 0.0;
        int kneeSymN = 0;
        uint32_t jumps = 0;
        bool sawVel = false;
        for (size_t i = 0; i < frames.size(); ++i) {
            STKinematicsState st = st_kinematics_update(&analyzer, &frames[i], i == 0);
            if (std::isfinite(st.pairSymmetry[ST_KIN_PAIR_KNEE])) {
                kneeSymSum += st.pairSymmetry[ST_KIN_PAIR_KNEE];
                ++kneeSymN;
            }
            if (std::isfinite(st.jointVelocitiesDegPerSec[ST_KIN_LEFT_KNEE])) sawVel = true;
            jumps = st.jumpCount;
        }
        const double meanKneeSym = kneeSymN > 0 ? kneeSymSum / kneeSymN : 0.0;
        expect(!frames.empty() && jumps == 0u && sawVel && meanKneeSym > 0.90,
               "real squat.json: grounded 0 jumps, finite velocities, high knee symmetry (>0.90)");
    }

    // 2. fourth.json (lunge): grounded (0 jumps) + noticeably lower knee symmetry at bottom than squat.
    {
        auto frames = loadFixture(dir + "/fourth.json", 30000.0 / 1001.0);
        STKinematicsAnalyzer analyzer;
        st_kinematics_init(&analyzer, nullptr);
        double minKneeSym = 1.0;
        uint32_t jumps = 0;
        for (size_t i = 0; i < frames.size(); ++i) {
            STKinematicsState st = st_kinematics_update(&analyzer, &frames[i], i == 0);
            if (std::isfinite(st.pairSymmetry[ST_KIN_PAIR_KNEE])) {
                minKneeSym = std::min(minKneeSym, st.pairSymmetry[ST_KIN_PAIR_KNEE]);
            }
            jumps = st.jumpCount;
        }
        expect(!frames.empty() && jumps == 0u && minKneeSym < 0.80,
               "real fourth.json (lunge): grounded 0 jumps, captures lunge knee asymmetry (<0.80)");
    }

    // 3. sixth.json (bicep curl with 7 suspectBends frames f66-70, 72-73):
    // flagged elbow must output NaN angle & velocity, and next clean frame must not spike!
    {
        auto frames = loadFixture(dir + "/sixth.json", 30000.0 / 1001.0);
        STKinematicsAnalyzer analyzer;
        st_kinematics_init(&analyzer, nullptr);
        int checkedSuspect = 0;
        bool suspectClean = true;
        bool prevLeftSuspect = false;
        bool prevRightSuspect = false;
        bool returnNoSpike = true;
        for (size_t i = 0; i < frames.size(); ++i) {
            const uint32_t sb = frames[i].suspectBends;
            const bool lSus = (sb & (1u << (kL + ST_ELBOW))) != 0u;
            const bool rSus = (sb & (1u << (kR + ST_ELBOW))) != 0u;
            STKinematicsState st = st_kinematics_update(&analyzer, &frames[i], i == 0);
            if (lSus) {
                ++checkedSuspect;
                if (!std::isnan(st.jointAnglesDeg[ST_KIN_LEFT_ELBOW]) ||
                    !std::isnan(st.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW])) {
                    suspectClean = false;
                }
            } else if (prevLeftSuspect) {
                if (!std::isnan(st.jointVelocitiesDegPerSec[ST_KIN_LEFT_ELBOW])) returnNoSpike = false;
            }
            if (rSus) {
                ++checkedSuspect;
                if (!std::isnan(st.jointAnglesDeg[ST_KIN_RIGHT_ELBOW]) ||
                    !std::isnan(st.jointVelocitiesDegPerSec[ST_KIN_RIGHT_ELBOW])) {
                    suspectClean = false;
                }
            } else if (prevRightSuspect) {
                if (!std::isnan(st.jointVelocitiesDegPerSec[ST_KIN_RIGHT_ELBOW])) returnNoSpike = false;
            }
            prevLeftSuspect = lSus;
            prevRightSuspect = rSus;
        }
        expect(checkedSuspect >= 7 && suspectClean && returnNoSpike,
               "real sixth.json (curl): all suspectBends frames withhold angle/velocity with zero return spike");
    }
}

} // namespace

int main(int argc, char **argv) {
    const std::string dir = argc > 1 ? std::string(argv[1]) : "Tools/TrackerWeb";
    testAngularVelocityAndCom();
    testSuspectBendsNoVelocitySpike();
    testSymmetry();
    testJumpPhysicsAndAntiFalsePositive();
    testStreamResets();
    testRealFixtures(dir);
    if (gFailures == 0) {
        std::printf("kinematics PASS\n");
        return 0;
    }
    std::printf("kinematics FAIL (%d)\n", gFailures);
    return 1;
}
