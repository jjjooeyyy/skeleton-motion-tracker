#ifndef SKELETON_MOTION_TRACKER_ACTIVITY_DETECTOR_H
#define SKELETON_MOTION_TRACKER_ACTIVITY_DETECTOR_H

#include "TrackerCore.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    ST_ACTIVITY_UNKNOWN = 0,
    ST_ACTIVITY_SQUAT,
    ST_ACTIVITY_PUSH_UP,
    ST_ACTIVITY_BICEP_CURL,
    ST_ACTIVITY_LUNGE,
    ST_ACTIVITY_SHOULDER_PRESS,
    ST_ACTIVITY_JUMPING_JACK
} STActivityKind;

enum {
    ST_ACTIVITY_SIDE_LEFT = 1u << 0,
    ST_ACTIVITY_SIDE_RIGHT = 1u << 1,
    ST_ACTIVITY_STREAM_CAPACITY = 180
};

typedef struct {
    STFrame frame;
    uint64_t lockID;       // 0 means unlocked / miss
    uint32_t suspectBends; // bitmask matching STDecision.suspectBends
} STActivitySample;

typedef struct {
    STActivityKind kind;
    unsigned primaryLandmark; // ST_KNEE, ST_ELBOW, ST_SHOULDER, or ST_LANDMARK_COUNT when unknown
    uint32_t sides;           // bitmask of ST_ACTIVITY_SIDE_LEFT | ST_ACTIVITY_SIDE_RIGHT
    size_t windowFrames;      // frames evaluated in the slice or active sliding window
} STActivityResult;

typedef struct {
    double windowDuration; // seconds of history retained in streaming mode (default 5.0)
    double maxGap;         // seconds before stream resets on time gap (default 0.15)
    size_t maxFrames;      // frame cap <= ST_ACTIVITY_STREAM_CAPACITY (default 180)
} STActivityStreamConfig;

typedef struct {
    double x[2 * ST_LANDMARK_COUNT];
    double y[2 * ST_LANDMARK_COUNT];
    double timestamp;
    uint64_t lockID;
    uint32_t present;
    uint32_t suspectBends;
} STActivityStoredSample;

typedef struct {
    STActivityStreamConfig config;
    STActivityStoredSample ring[ST_ACTIVITY_STREAM_CAPACITY];
    size_t head;
    size_t count;
    uint64_t lockID;
    double width;
    double height;
    double lastTimestamp;
    bool hasLast;
} STActivityStream;

// Classify an entire sequence of samples using the same rules and thresholds as Tools/TrackerWeb/activity.js.
STActivityResult st_activity_classify(const STActivitySample *samples, size_t count);

// Default streaming configuration: 5.0s window, 0.15s max gap, 180-frame cap.
STActivityStreamConfig st_activity_stream_default_config(void);

// Initialize or reset a streaming detector. Passing NULL for config uses defaults.
void st_activity_stream_init(STActivityStream *stream, const STActivityStreamConfig *config);
void st_activity_stream_reset(STActivityStream *stream);

// Feed one tracking tick into the sliding-window detector and return the current verdict.
// Resets on lock loss (lockID == 0), acquired state, lockID change, dimension change,
// non-advancing timestamps or gaps over maxGap.
STActivityResult st_activity_stream_update(STActivityStream *stream, const STActivitySample *sample, bool acquired);

#ifdef __cplusplus
}
#endif
#endif
