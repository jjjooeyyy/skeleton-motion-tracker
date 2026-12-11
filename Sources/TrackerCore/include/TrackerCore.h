#ifndef SKELETON_MOTION_TRACKER_CORE_H
#define SKELETON_MOTION_TRACKER_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    ST_SHOULDER, ST_ELBOW, ST_WRIST, ST_HIP, ST_KNEE, ST_ANKLE,
    ST_LANDMARK_COUNT,
    ST_NOSE = 2 * ST_LANDMARK_COUNT, ST_NECK, ST_ROOT,
    ST_LEFT_EYE, ST_RIGHT_EYE, ST_LEFT_EAR, ST_RIGHT_EAR,
    ST_JOINT_COUNT
};

typedef struct {
    double x, y;
    float confidence;
} STSample;

typedef struct {
    double width, height, timestamp;
    uint32_t present;
    STSample samples[ST_JOINT_COUNT];
} STFrame;

typedef struct {
    double x, y, width, height;
} STRegion;

typedef struct {
    STFrame previous;
    uint32_t matchedJoints;
    double lastUsableAt;
    double frameInterval;
    double lastCallAt;
    bool hasUsableTime;
    bool hasCallTime;
} STLock;

void st_set_sample(STFrame *frame, unsigned joint, STSample sample);
bool st_sample_is_visible(STSample sample, STRegion interior);
double st_loss_grace(void);
void st_reset(STLock *lock);

// Pass a normalized crop and its inset interior. Landmark IDs are side-relative.
// Use one monotonic clock for now. Returns a frame index or -1.
ptrdiff_t st_select(STLock *lock, const STFrame *frames, size_t count,
                    const unsigned *required, size_t requiredCount,
                    STRegion crop, STRegion interior, double now);

#ifdef __cplusplus
}
#endif
#endif
