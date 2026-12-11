// Synthetic checks for TrackerCore after TASK-C-01.
// An upper-body curl locks, a one-frame jump does not, a dropped-frame gap
// allows a larger shift, and the grace-expiry tick can acquire.

#include "TrackerCore.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

namespace {

constexpr unsigned kRight = ST_LANDMARK_COUNT;
const STRegion kCrop{0, 0, 1, 1};
const STRegion kInterior{0.01, 0.01, 0.98, 0.98};
const unsigned kRequired[] = {ST_SHOULDER, ST_HIP, ST_KNEE};

struct Point {
    unsigned joint;
    double x, y;
};

int gFailures = 0;

void expect(bool ok, const char *name, const std::string &detail) {
    if (ok) {
        std::printf("ok %s\n", name);
        return;
    }
    std::printf("FAIL %s: %s\n", name, detail.c_str());
    ++gFailures;
}

STFrame makeFrame(double width, double height, double timestamp, const std::vector<Point> &points,
                  float confidence = 0.9f) {
    STFrame frame{};
    frame.width = width;
    frame.height = height;
    frame.timestamp = timestamp;
    for (const auto &point : points) st_set_sample(&frame, point.joint, STSample{point.x, point.y, confidence});
    return frame;
}

std::vector<Point> standing(double dx) {
    return {
        {ST_SHOULDER, 0.36 + dx, 0.42},
        {ST_SHOULDER + kRight, 0.44 + dx, 0.42},
        {ST_HIP, 0.37 + dx, 0.52},
        {ST_HIP + kRight, 0.43 + dx, 0.52},
        {ST_KNEE, 0.375 + dx, 0.60},
        {ST_KNEE + kRight, 0.425 + dx, 0.60},
    };
}

std::vector<Point> upperBody(double dx) {
    return {
        {ST_SHOULDER, 0.36 + dx, 0.42},
        {ST_SHOULDER + kRight, 0.44 + dx, 0.42},
        {ST_ELBOW, 0.35 + dx, 0.50},
        {ST_ELBOW + kRight, 0.45 + dx, 0.50},
        {ST_WRIST, 0.34 + dx, 0.58},
        {ST_WRIST + kRight, 0.46 + dx, 0.58},
    };
}

std::vector<Point> arms(double dx) {
    return {
        {ST_ELBOW, 0.35 + dx, 0.50},
        {ST_ELBOW + kRight, 0.45 + dx, 0.50},
        {ST_WRIST, 0.34 + dx, 0.58},
        {ST_WRIST + kRight, 0.46 + dx, 0.58},
    };
}

std::vector<Point> swappedArms(const std::vector<Point> &source) {
    std::vector<Point> out;
    out.reserve(source.size());
    for (const auto &point : source) {
        unsigned joint = point.joint;
        if (joint < ST_LANDMARK_COUNT) joint += kRight;
        else if (joint < 2 * ST_LANDMARK_COUNT) joint -= kRight;
        out.push_back({joint, point.x, point.y});
    }
    return out;
}

bool inside(const std::vector<Point> &points) {
    for (const auto &point : points) {
        if (!st_sample_is_visible(STSample{point.x, point.y, 0.9f}, kInterior)) return false;
    }
    return true;
}

ptrdiff_t select(STLock &lock, const std::vector<STFrame> &frames, double now) {
    return st_select(&lock, frames.empty() ? nullptr : frames.data(), frames.size(),
                     kRequired, 3, kCrop, kInterior, now);
}

bool torsoJoint(unsigned joint) {
    return joint == ST_SHOULDER || joint == ST_HIP || joint == ST_SHOULDER + kRight
        || joint == ST_HIP + kRight;
}

struct Box {
    double minX, minY, maxX, maxY;
};

Box torsoPixels(const std::vector<Point> &points, double width, double height) {
    Box box{1e300, 1e300, -1e300, -1e300};
    for (const auto &point : points) {
        if (!torsoJoint(point.joint)) continue;
        const double x = point.x * width;
        const double y = point.y * height;
        box.minX = std::min(box.minX, x);
        box.minY = std::min(box.minY, y);
        box.maxX = std::max(box.maxX, x);
        box.maxY = std::max(box.maxY, y);
    }
    return box;
}

double diagonal(const Box &box) { return std::hypot(box.maxX - box.minX, box.maxY - box.minY); }

std::vector<Point> shifted(const std::vector<Point> &source, double width, double height, double diagonals) {
    const Box box = torsoPixels(source, width, height);
    const double dx = diagonals * diagonal(box) / width;
    std::vector<Point> out;
    out.reserve(source.size());
    for (const auto &point : source) out.push_back({point.joint, point.x + dx, point.y});
    return out;
}

std::vector<Point> jumped(const std::vector<Point> &source, double width, double height) {
    const Box box = torsoPixels(source, width, height);
    const double cx = (box.minX + box.maxX) / 2;
    const double cy = (box.minY + box.maxY) / 2;
    const double shift = 1.298 * diagonal(box);
    std::vector<Point> out;
    out.reserve(source.size());
    for (const auto &point : source) {
        const double px = point.x * width;
        const double py = point.y * height;
        out.push_back({point.joint, (cx + (px - cx) * 1.757 + shift) / width,
                       (cy + (py - cy) * 1.757) / height});
    }
    return out;
}

void testUpperBodyCurlLocks() {
    STLock lock{};
    int selected = 0;
    bool visible = true;
    const double end = 3.039;
    for (int i = 0; i < 92; ++i) {
        const double now = end * i / 91.0;
        const auto points = upperBody(0.002 * std::sin(now * 6));
        visible = visible && inside(points);
        const STFrame frame = makeFrame(320, 240, now, points);
        if (select(lock, {frame}, now) != -1) selected += 1;
    }
    expect(visible && selected == 92 && lock.matchedJoints != 0,
           "upper-body curl locks",
           "92 upper-body frames at 320x240, like the curl opening, must lock");
}

void testLargeJumpRejected() {
    const double width = 640;
    const double height = 480;
    const auto before = standing(0);
    const auto after = jumped(before, width, height);
    const Box beforeBox = torsoPixels(before, width, height);
    const Box afterBox = torsoPixels(after, width, height);
    const double beforeDiag = diagonal(beforeBox);
    const double ratio = diagonal(afterBox) / beforeDiag;
    const double shift = std::hypot((afterBox.minX + afterBox.maxX) / 2 - (beforeBox.minX + beforeBox.maxX) / 2,
                                    (afterBox.minY + afterBox.maxY) / 2 - (beforeBox.minY + beforeBox.maxY) / 2)
        / beforeDiag;
    STLock lock{};
    const STFrame base = makeFrame(width, height, 0, before);
    const STFrame moved = makeFrame(width, height, 0.033, after);
    const STFrame recovered = makeFrame(width, height, 0.066, before);
    const auto acquired = select(lock, {base}, 0);
    const auto jumpedIndex = select(lock, {moved}, 0.033);
    const bool kept = lock.matchedJoints != 0;
    const auto resumed = select(lock, {recovered}, 0.066);
    const bool magnitudes = std::abs(ratio - 1.757) < 1e-9 && std::abs(shift - 1.298) < 1e-9 && inside(after);
    expect(magnitudes && acquired == 0 && jumpedIndex == -1 && kept && resumed == 0,
           "33ms centre and scale jump is rejected",
           "a 1.298 centre shift and 1.757 scale ratio at 33ms must not be selected");

    STLock slowed{};
    const auto movedFar = shifted(before, width, height, 0.70);
    const STFrame soon = makeFrame(width, height, 0.033, movedFar);
    const STFrame later = makeFrame(width, height, 0.10, movedFar);
    expect(inside(movedFar) && select(slowed, {base}, 0) == 0 && select(slowed, {soon}, 0.033) == -1,
           "0.70 diagonal shift at 33ms is rejected",
           "motion above 0.45 of the body must wait for a longer timestamp gap");
    STLock paced{};
    expect(select(paced, {base}, 0) == 0 && select(paced, {later}, 0.10) == 0,
           "0.70 diagonal shift at 0.10s is followed",
           "the same shift must be selected once the gap covers a dropped frame");
}

void testOcclusionRelock() {
    const double grace = st_loss_grace();
    STLock lock{};
    const STFrame body = makeFrame(640, 480, 0, standing(0));
    const auto acquired = select(lock, {body}, 0);
    int holes = 0;
    for (double now : {0.23, 0.47, 0.70}) {
        if (select(lock, {}, now) == -1) ++holes;
    }
    const bool held = lock.matchedJoints != 0;
    const STFrame back = makeFrame(640, 480, 0.733, standing(0));
    const auto relocked = select(lock, {back}, 0.733);

    STLock expired{};
    const auto armed = select(expired, {body}, 0);
    const STFrame atGrace = makeFrame(640, 480, grace, standing(0));
    const auto dropped = select(expired, {atGrace}, grace);
    const bool cleared = expired.matchedJoints == 0;
    const STFrame following = makeFrame(640, 480, grace + 1.0 / 30.0, standing(0));
    const auto reacquired = select(expired, {following}, grace + 1.0 / 30.0);

    expect(grace == 0.75 && acquired == 0 && holes == 3 && held && relocked == 0 && armed == 0
               && dropped == 0 && !cleared && reacquired == 0,
           "short occlusion holds and the grace-expiry tick acquires",
           "a 0.70s hole keeps the lock; a body on the 0.75s tick is selected");
}

void testFrameSizes() {
    const double sizes[][2] = {{1280, 720}, {640, 480}, {320, 240}, {360, 640}};
    bool ok = true;
    for (const auto &size : sizes) {
        const double width = size[0];
        const double height = size[1];
        const auto nearPoints = standing(0.02);
        const auto farPoints = standing(0.30);
        if (!inside(standing(0)) || !inside(nearPoints) || !inside(farPoints)) ok = false;
        STLock lock{};
        const STFrame first = makeFrame(width, height, 0, standing(0));
        const STFrame second = makeFrame(width, height, 0.05, standing(0.01));
        const STFrame kept = makeFrame(width, height, 0.10, nearPoints);
        const STFrame other = makeFrame(width, height, 0.10, farPoints);
        ok = ok && select(lock, {first}, 0) == 0 && select(lock, {second}, 0.05) == 0
            && select(lock, {kept, other}, 0.10) == 0 && lock.matchedJoints != 0;
    }
    expect(ok, "selection agrees at 1280x720, 640x480, 320x240, and 360x640",
           "the same normalized body must keep the same index at every listed size");
}

void testMirroredArmsStayLocked() {
    const auto body = arms(0);
    const auto flipped = swappedArms(body);
    STLock lock{};
    const STFrame first = makeFrame(320, 240, 0, body);
    const STFrame second = makeFrame(320, 240, 0.033, flipped);
    const STFrame third = makeFrame(320, 240, 0.066, body);
    const bool kept = select(lock, {first}, 0) == 0 && select(lock, {second}, 0.033) == 0
        && select(lock, {third}, 0.066) == 0;
    const double leftWrist = lock.previous.samples[ST_WRIST].x;
    expect(inside(body) && inside(flipped) && kept && std::abs(leftWrist - 0.34) < 1e-9,
           "mirrored arms stay locked",
           "a full left/right exchange must match and the stored left wrist must stay put");
}

void testGraceRejectsDiscontinuousBody() {
    const double grace = st_loss_grace();
    const auto body = standing(0);
    const auto other = jumped(body, 640, 480);
    STLock lock{};
    const STFrame first = makeFrame(640, 480, 0, body);
    const STFrame atGrace = makeFrame(640, 480, grace, other);
    const bool rejected = select(lock, {first}, 0) == 0 && select(lock, {atGrace}, grace) == -1
        && lock.matchedJoints == 0;
    const STFrame later = makeFrame(640, 480, grace + 1.0 / 30.0, other);
    const bool acquired = select(lock, {later}, grace + 1.0 / 30.0) == 0 && lock.matchedJoints != 0;
    expect(inside(other) && rejected && acquired,
           "grace expiry rejects a discontinuous body",
           "a 1.298/1.757 jump on the grace tick must clear the lock and wait for the next tick");
}

void testConfidenceHysteresisAndReset() {
    STLock lock{};
    const STFrame body = makeFrame(640, 480, 0, standing(0));
    const STFrame soft = makeFrame(640, 480, 0.033, standing(0), 0.32f);
    const bool acquired = select(lock, {body}, 0) == 0;
    const bool heldSoft = select(lock, {soft}, 0.033) == 0 && lock.matchedJoints != 0;
    const bool stillHeld = select(lock, {}, 0.773) == -1 && lock.matchedJoints != 0;
    STLock fresh{};
    const bool refused = select(fresh, {soft}, 0) == -1 && fresh.matchedJoints == 0;

    STLock resetLock{};
    const STFrame jumpedFrame = makeFrame(640, 480, 0.033, jumped(standing(0), 640, 480));
    const bool locked = select(resetLock, {body}, 0) == 0;
    const bool rejected = select(resetLock, {jumpedFrame}, 0.033) == -1;
    st_reset(&resetLock);
    const bool cleared = resetLock.matchedJoints == 0 && !resetLock.hasUsableTime;
    const STFrame reacquire = makeFrame(640, 480, 0.066, jumped(standing(0), 640, 480));
    const bool again = select(resetLock, {reacquire}, 0.066) == 0;

    STLock slow{};
    bool cadence = select(slow, {body}, 0) == 0;
    cadence = cadence && select(slow, {makeFrame(640, 480, 0.5, standing(0))}, 0.5) == 0;
    cadence = cadence && select(slow, {makeFrame(640, 480, 1.0, standing(0))}, 1.0) == 0;
    const bool gapHeld = select(slow, {}, 2.2) == -1 && slow.matchedJoints != 0;
    const bool gapCleared = select(slow, {}, 2.6) == -1 && slow.matchedJoints == 0;

    expect(acquired && heldSoft && stillHeld && refused && locked && rejected && cleared && again
               && cadence && gapHeld && gapCleared,
           "confidence hysteresis, reset, and low-fps grace",
           "0.32 holds a lock but does not acquire; reset clears; 2 fps grace survives 1.2s");
}

} // namespace

int main() {
    testUpperBodyCurlLocks();
    testLargeJumpRejected();
    testOcclusionRelock();
    testMirroredArmsStayLocked();
    testGraceRejectsDiscontinuousBody();
    testFrameSizes();
    testConfidenceHysteresisAndReset();
    return gFailures == 0 ? 0 : 1;
}
