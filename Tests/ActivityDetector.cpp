// Pure C++17 tests for ActivityDetector (batch + streaming parity against real fixtures).

#include "ActivityDetector.h"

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

// Minimal recursive-descent parser for the fixture JSON files (arrays of 12 [x,y]|null points,
// or {"frames": [...], "suspect": {"66": [1], ...}}).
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
                    const unsigned j = static_cast<unsigned>(parseNumber());
                    if (j < 2 * ST_LANDMARK_COUNT) mask |= (1u << j);
                    consume(',');
                }
            }
            if (!key.empty()) out[static_cast<size_t>(std::stoul(key))] = mask;
            consume(',');
        }
        return out;
    }
};

std::vector<STActivitySample> loadFixture(const std::string &path, double fps) {
    std::ifstream in(path);
    std::ostringstream buf;
    buf << in.rdbuf();
    const std::string text = buf.str();
    Parser p{text, 0};
    p.skipWs();
    if (p.pos < text.size() && text[p.pos] == '[') {
        return p.parseFrameArray(fps);
    }
    std::vector<STActivitySample> samples;
    std::unordered_map<size_t, uint32_t> suspect;
    if (p.consume('{')) {
        while (p.pos < text.size()) {
            p.skipWs();
            if (p.consume('}')) break;
            const std::string key = p.parseString();
            p.consume(':');
            if (key == "frames") {
                samples = p.parseFrameArray(fps);
            } else if (key == "suspect") {
                suspect = p.parseSuspectMap();
            }
            p.consume(',');
        }
    }
    for (const auto &kv : suspect) {
        if (kv.first < samples.size()) samples[kv.first].suspectBends = kv.second;
    }
    return samples;
}

STActivitySample scaleAndMirror(const STActivitySample &s) {
    STActivitySample out = s;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if ((out.frame.present & (1u << j)) == 0u) continue;
        out.frame.samples[j].x = 300.0 - out.frame.samples[j].x * 2.0;
        out.frame.samples[j].y = out.frame.samples[j].y * 2.0;
    }
    return out;
}

STActivitySample toNormalized(const STActivitySample &s, double width, double height) {
    STActivitySample out = s;
    out.frame.width = width;
    out.frame.height = height;
    for (unsigned j = 0; j < 2 * ST_LANDMARK_COUNT; ++j) {
        if ((out.frame.present & (1u << j)) == 0u) continue;
        out.frame.samples[j].x /= width;
        out.frame.samples[j].y /= height;
    }
    return out;
}

} // namespace

int main(int argc, char **argv) {
    if (argc < 2) {
        std::fprintf(stderr, "Usage: %s <Tools/TrackerWeb dir>\n", argv[0]);
        return 2;
    }
    const std::string dir = argv[1];

    struct FixtureCase {
        const char *name;
        const char *file;
        double fps;
        STActivityKind expectedKind;
        unsigned expectedLandmark;
        uint32_t expectedBatchSides;
    };
    const FixtureCase cases[] = {
        {"squat", "squat.json", 25.0, ST_ACTIVITY_SQUAT, ST_KNEE, ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT},
        {"pushUp", "second.json", 30.0, ST_ACTIVITY_PUSH_UP, ST_ELBOW, ST_ACTIVITY_SIDE_RIGHT},
        {"jumpingJack", "third.json", 30000.0 / 1001.0, ST_ACTIVITY_JUMPING_JACK, ST_SHOULDER, ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT},
        {"lunge", "fourth.json", 30000.0 / 1001.0, ST_ACTIVITY_LUNGE, ST_KNEE, ST_ACTIVITY_SIDE_LEFT},
        {"shoulderPress", "fifth.json", 30.0, ST_ACTIVITY_SHOULDER_PRESS, ST_ELBOW, ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT},
        {"bicepCurl", "sixth.json", 30000.0 / 1001.0, ST_ACTIVITY_BICEP_CURL, ST_ELBOW, ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT},
    };

    std::vector<STActivitySample> squatClip, pushUpClip, pressClip, curlClip;

    for (const auto &c : cases) {
        auto clip = loadFixture(dir + "/" + c.file, c.fps);
        expect(!clip.empty(), c.name, "failed to load fixture");
        if (std::string(c.name) == "squat") squatClip = clip;
        if (std::string(c.name) == "pushUp") pushUpClip = clip;
        if (std::string(c.name) == "shoulderPress") pressClip = clip;
        if (std::string(c.name) == "bicepCurl") curlClip = clip;

        // 1. Exact batch parity
        const auto batch = st_activity_classify(clip.data(), clip.size());
        expect(batch.kind == c.expectedKind && batch.primaryLandmark == c.expectedLandmark &&
                   batch.sides == c.expectedBatchSides,
               (std::string("batch_") + c.name).c_str(),
               "kind=" + std::to_string(batch.kind) + " sides=" + std::to_string(batch.sides));

        // 2. Normalized non-square aspect ratio invariance (1920x1080)
        std::vector<STActivitySample> norm;
        norm.reserve(clip.size());
        for (const auto &s : clip) norm.push_back(toNormalized(s, 1920.0, 1080.0));
        const auto normRes = st_activity_classify(norm.data(), norm.size());
        expect(normRes.kind == c.expectedKind && normRes.sides == c.expectedBatchSides,
               (std::string("normalized_") + c.name).c_str());

        // 3. Mirror & scale invariance
        std::vector<STActivitySample> mirrored;
        mirrored.reserve(clip.size());
        for (const auto &s : clip) mirrored.push_back(scaleAndMirror(s));
        const auto mirrorRes = st_activity_classify(mirrored.data(), mirrored.size());
        expect(mirrorRes.kind == c.expectedKind, (std::string("mirror_") + c.name).c_str());

        // 4. Stillness rejected
        std::vector<STActivitySample> still = clip;
        for (auto &s : still) {
            s.frame.present = clip[0].frame.present;
            std::copy(std::begin(clip[0].frame.samples), std::end(clip[0].frame.samples), std::begin(s.frame.samples));
        }
        expect(st_activity_classify(still.data(), still.size()).kind == ST_ACTIVITY_UNKNOWN,
               (std::string("still_") + c.name).c_str());

        // 5. Streaming sliding window hits expected kind and ends on expected kind
        STActivityStream stream{};
        st_activity_stream_init(&stream, nullptr);
        STActivityResult last{};
        bool hit = false;
        for (size_t i = 0; i < norm.size(); ++i) {
            last = st_activity_stream_update(&stream, &norm[i], i == 0);
            if (last.kind == c.expectedKind) hit = true;
        }
        expect(hit && last.kind == c.expectedKind && last.primaryLandmark == c.expectedLandmark,
               (std::string("stream_") + c.name).c_str(),
               "endKind=" + std::to_string(last.kind));
    }

    // Single lift into overhead stance without rack return must remain unknown
    expect(pressClip.size() >= 90 &&
               st_activity_classify(pressClip.data(), 90).kind == ST_ACTIVITY_UNKNOWN,
           "press_single_lift_rejected");

    // Close-up curl missing hips must remain unknown
    {
        auto noHips = curlClip;
        for (auto &s : noHips) {
            s.frame.present &= ~((1u << ST_HIP) | (1u << (ST_LANDMARK_COUNT + ST_HIP)));
        }
        expect(st_activity_classify(noHips.data(), noHips.size()).kind == ST_ACTIVITY_UNKNOWN,
               "curl_missing_hips_rejected");
    }

    // All elbows marked suspect on curl must remain unknown
    {
        auto badElbows = curlClip;
        for (auto &s : badElbows) {
            s.suspectBends |= (1u << ST_ELBOW) | (1u << (ST_LANDMARK_COUNT + ST_ELBOW));
        }
        expect(st_activity_classify(badElbows.data(), badElbows.size()).kind == ST_ACTIVITY_UNKNOWN,
               "curl_all_suspect_elbows_rejected");
    }

    // Front-view bilateral curl with suspect elbows only during wrist crossing
    {
        std::vector<STActivitySample> front(40);
        for (size_t i = 0; i < 40; ++i) {
            const double depth = std::max(0.1, std::min(1.0, 1.0 - (static_cast<double>(i) - 12.0) * 0.06));
            auto &s = front[i];
            s.frame.width = 1.0;
            s.frame.height = 1.0;
            s.frame.timestamp = static_cast<double>(i) / 30.0;
            s.lockID = 1;
            if (i >= 14 && i <= 25) {
                s.suspectBends = (1u << ST_ELBOW) | (1u << (ST_LANDMARK_COUNT + ST_ELBOW));
            }
            const double dirs[2] = {1.0, -1.0};
            for (unsigned side = 0; side < 2; ++side) {
                const unsigned base = side * ST_LANDMARK_COUNT;
                const double d = dirs[side];
                st_set_sample(&s.frame, base + ST_SHOULDER, STSample{30.0 * d, 0.0, 0.9f});
                st_set_sample(&s.frame, base + ST_ELBOW, STSample{35.0 * d, 50.0, 0.9f});
                st_set_sample(&s.frame, base + ST_WRIST, STSample{40.0 * d, 100.0 * depth, 0.9f});
                st_set_sample(&s.frame, base + ST_HIP, STSample{25.0 * d, 100.0, 0.9f});
            }
        }
        expect(st_activity_classify(front.data(), front.size()).kind == ST_ACTIVITY_BICEP_CURL,
               "front_bilateral_curl");
    }

    // Streaming reset on >150ms gap, lockID change, dimension change, and lock loss
    {
        STActivityStream stream{};
        st_activity_stream_init(&stream, nullptr);
        for (size_t i = 0; i < pushUpClip.size(); ++i) {
            st_activity_stream_update(&stream, &pushUpClip[i], i == 0);
        }
        expect(stream.count == pushUpClip.size(), "stream_populated_before_reset");

        // > 150ms gap resets window to 1
        auto gapped = pushUpClip.back();
        gapped.frame.timestamp += 0.25;
        auto res = st_activity_stream_update(&stream, &gapped, false);
        expect(res.kind == ST_ACTIVITY_UNKNOWN && res.windowFrames == 1, "stream_reset_on_gap");

        // Re-populate then change lockID
        for (size_t i = 0; i < pushUpClip.size(); ++i) {
            auto s = pushUpClip[i];
            s.frame.timestamp = 10.0 + static_cast<double>(i) / 30.0;
            st_activity_stream_update(&stream, &s, i == 0);
        }
        auto newLock = pushUpClip.back();
        newLock.frame.timestamp = 10.0 + static_cast<double>(pushUpClip.size()) / 30.0;
        newLock.lockID = 2;
        res = st_activity_stream_update(&stream, &newLock, false);
        expect(res.kind == ST_ACTIVITY_UNKNOWN && res.windowFrames == 1, "stream_reset_on_lock_change");

        // Dimension change resets window
        auto resized = newLock;
        resized.frame.timestamp += 1.0 / 30.0;
        resized.frame.width = 2.0;
        res = st_activity_stream_update(&stream, &resized, false);
        expect(res.kind == ST_ACTIVITY_UNKNOWN && res.windowFrames == 1, "stream_reset_on_resize");

        // Lock loss (lockID == 0) clears window completely
        auto lost = resized;
        lost.lockID = 0;
        res = st_activity_stream_update(&stream, &lost, false);
        expect(res.kind == ST_ACTIVITY_UNKNOWN && res.windowFrames == 0, "stream_reset_on_lock_loss");
    }

    // Streaming exercise transition: squat -> pushUp
    {
        STActivityStream stream{};
        st_activity_stream_init(&stream, nullptr);
        bool sawSquat = false;
        bool sawTransitionUnknown = false;
        bool switchedToPushUp = false;
        STActivityResult last{};
        for (size_t i = 0; i < 120 && i < squatClip.size(); ++i) {
            auto s = squatClip[i];
            s.frame.timestamp = static_cast<double>(i) / 30.0;
            last = st_activity_stream_update(&stream, &s, i == 0);
            if (last.kind == ST_ACTIVITY_SQUAT) sawSquat = true;
        }
        for (size_t i = 0; i < 160; ++i) {
            auto s = pushUpClip[i % pushUpClip.size()];
            s.frame.timestamp = static_cast<double>(120 + i) / 30.0;
            last = st_activity_stream_update(&stream, &s, false);
            if (last.kind == ST_ACTIVITY_UNKNOWN) sawTransitionUnknown = true;
            if (last.kind == ST_ACTIVITY_PUSH_UP) switchedToPushUp = true;
        }
        expect(sawSquat && sawTransitionUnknown && switchedToPushUp && last.kind == ST_ACTIVITY_PUSH_UP,
               "stream_transition_squat_to_pushup");
    }

    return gFailures == 0 ? 0 : 1;
}
