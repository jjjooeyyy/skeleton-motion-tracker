// ESM WebAssembly wrapper for Skeleton Motion Tracker (C++17 TrackerCore).
// Works in browsers, Web Workers, and Node.js >= 18.

export const JOINT_COUNT = 19;
export const LANDMARK_COUNT = 6;

export const Landmark = Object.freeze({
  SHOULDER: 0,
  ELBOW: 1,
  WRIST: 2,
  HIP: 3,
  KNEE: 4,
  ANKLE: 5,
});

export const Joint = Object.freeze({
  LEFT_SHOULDER: 0,
  LEFT_ELBOW: 1,
  LEFT_WRIST: 2,
  LEFT_HIP: 3,
  LEFT_KNEE: 4,
  LEFT_ANKLE: 5,
  RIGHT_SHOULDER: 6,
  RIGHT_ELBOW: 7,
  RIGHT_WRIST: 8,
  RIGHT_HIP: 9,
  RIGHT_KNEE: 10,
  RIGHT_ANKLE: 11,
  NOSE: 12,
  NECK: 13,
  ROOT: 14,
  LEFT_EYE: 15,
  RIGHT_EYE: 16,
  LEFT_EAR: 17,
  RIGHT_EAR: 18,
});

export const TrackingState = Object.freeze({
  SEARCHING: 0,
  ACQUIRED: 1,
  TRACKING: 2,
  WITHHELD: 3,
  LOST: 4,
});

export const TrackingReason = Object.freeze({
  SELECTED: 0,
  INVALID_INPUT: 1,
  NO_DETECTIONS: 2,
  INSUFFICIENT_JOINTS: 3,
  LOW_QUALITY: 4,
  GEOMETRY_REJECTED: 5,
  AMBIGUOUS: 6,
});

export const ActivityKind = Object.freeze({
  UNKNOWN: 0,
  SQUAT: 1,
  PUSH_UP: 2,
  BICEP_CURL: 3,
  LUNGE: 4,
  SHOULDER_PRESS: 5,
  JUMPING_JACK: 6,
});

export const ActivitySide = Object.freeze({
  NONE: 0,
  LEFT: 1 << 0,
  RIGHT: 1 << 1,
  BOTH: (1 << 0) | (1 << 1),
});

export const RepPhase = Object.freeze({
  UNKNOWN: 0,
  READY: 1,
  APPROACHING: 2,
  PEAK: 3,
  RETURNING: 4,
});

function optNumber(v) {
  return Number.isFinite(v) ? v : null;
}

function jointsToMask(suspectBends) {
  if (suspectBends == null) return 0;
  if (typeof suspectBends === "number") return suspectBends >>> 0;
  let mask = 0;
  for (const j of suspectBends) {
    if (j >= 0 && j < JOINT_COUNT) mask |= 1 << j;
  }
  return mask >>> 0;
}

function maskToJoints(mask) {
  const out = [];
  for (let j = 0; j < JOINT_COUNT; j++) {
    if ((mask & (1 << j)) !== 0) out.push(j);
  }
  return out;
}

function packFrame(frame) {
  let present = 0;
  const xyz = new Float64Array(JOINT_COUNT * 3);
  const joints = frame?.joints;
  if (Array.isArray(joints)) {
    const limit = Math.min(joints.length, JOINT_COUNT);
    for (let j = 0; j < limit; j++) {
      const sample = joints[j];
      if (!sample) continue;
      present |= 1 << j;
      const base = j * 3;
      xyz[base] = Number(sample.x);
      xyz[base + 1] = Number(sample.y);
      xyz[base + 2] = sample.confidence == null ? 1.0 : Number(sample.confidence);
    }
  } else if (joints && typeof joints === "object") {
    for (const [key, sample] of Object.entries(joints)) {
      const j = Number(key);
      if (!sample || !Number.isInteger(j) || j < 0 || j >= JOINT_COUNT) continue;
      present |= 1 << j;
      const base = j * 3;
      xyz[base] = Number(sample.x);
      xyz[base + 1] = Number(sample.y);
      xyz[base + 2] = sample.confidence == null ? 1.0 : Number(sample.confidence);
    }
  }
  return { present: present >>> 0, xyz };
}

function unpackFrame(width, height, timestamp, present, wasm, xyzPtr) {
  const joints = {};
  const f64 = wasm.HEAPF64;
  const baseIdx = xyzPtr >> 3;
  for (let j = 0; j < JOINT_COUNT; j++) {
    if ((present & (1 << j)) === 0) continue;
    const off = baseIdx + j * 3;
    joints[j] = {
      x: f64[off],
      y: f64[off + 1],
      confidence: f64[off + 2],
    };
  }
  return { width, height, timestamp, joints };
}

function decodeActivity(wasm, outPtr) {
  const i32 = wasm.HEAP32;
  const idx = outPtr >> 2;
  const primary = i32[idx + 1];
  return {
    kind: i32[idx],
    primaryLandmark: primary >= 0 && primary < LANDMARK_COUNT ? primary : null,
    sides: i32[idx + 2],
    windowFrames: i32[idx + 3],
  };
}

function createFinalizer(destroyFn) {
  if (typeof FinalizationRegistry !== "function") return null;
  return new FinalizationRegistry((handle) => {
    if (handle) destroyFn(handle);
  });
}

/**
 * Load the compiled WebAssembly module and construct ergonomic tracker classes.
 * @param {(() => Promise<any>) | undefined} moduleFactory Optional Emscripten module factory override.
 */
export async function loadTrackerCore(moduleFactory) {
  let factory = moduleFactory;
  if (!factory) {
    const mod = await import("./dist/tracker_core.mjs");
    factory = mod.default;
  }
  const wasm = await factory();

  const trackerFinalizer = createFinalizer((h) => wasm._st_ffi_tracker_destroy(h));
  const activityFinalizer = createFinalizer((h) => wasm._st_ffi_activity_stream_destroy(h));
  const repFinalizer = createFinalizer((h) => wasm._st_ffi_rep_destroy(h));

  function alloc(bytes) {
    const ptr = wasm._malloc(Math.max(bytes, 8));
    if (!ptr) throw new Error("WASM allocation failed");
    return ptr;
  }

  function lossGrace() {
    return wasm._st_ffi_loss_grace();
  }

  function classifyActivity(frames, options = {}) {
    const count = frames.length;
    if (count === 0) {
      return { kind: ActivityKind.UNKNOWN, primaryLandmark: null, sides: ActivitySide.NONE, windowFrames: 0 };
    }
    const lockIds = options.lockIds;
    const suspectBends = options.suspectBends;
    const width = Number(frames[0].width);
    const height = Number(frames[0].height);

    const tsPtr = alloc(count * 8);
    const lockPtr = alloc(count * 8);
    const presentPtr = alloc(count * 4);
    const suspectPtr = alloc(count * 4);
    const xyzPtr = alloc(count * JOINT_COUNT * 3 * 8);
    const outPtr = alloc(4 * 4);

    try {
      for (let i = 0; i < count; i++) {
        const frame = frames[i];
        const { present, xyz } = packFrame(frame);
        wasm.HEAPF64[(tsPtr >> 3) + i] = Number(frame.timestamp);
        wasm.HEAPF64[(lockPtr >> 3) + i] = lockIds ? Number(lockIds[i]) : 1;
        wasm.HEAPU32[(presentPtr >> 2) + i] = present;
        wasm.HEAPU32[(suspectPtr >> 2) + i] = suspectBends ? jointsToMask(suspectBends[i]) : 0;
        wasm.HEAPF64.set(xyz, (xyzPtr >> 3) + i * JOINT_COUNT * 3);
      }
      wasm._st_ffi_activity_classify(
        tsPtr,
        lockPtr,
        presentPtr,
        suspectPtr,
        xyzPtr,
        count,
        width,
        height,
        outPtr,
      );
      return decodeActivity(wasm, outPtr);
    } finally {
      wasm._free(tsPtr);
      wasm._free(lockPtr);
      wasm._free(presentPtr);
      wasm._free(suspectPtr);
      wasm._free(xyzPtr);
      wasm._free(outPtr);
    }
  }

  class SubjectTracker {
    constructor() {
      this._handle = wasm._st_ffi_tracker_create();
      if (!this._handle) throw new Error("Failed to create SubjectTracker");
      trackerFinalizer?.register(this, this._handle, this);
    }

    dispose() {
      if (this._handle) {
        trackerFinalizer?.unregister(this);
        wasm._st_ffi_tracker_destroy(this._handle);
        this._handle = 0;
      }
    }

    reset() {
      if (!this._handle) throw new Error("SubjectTracker has been disposed");
      wasm._st_ffi_tracker_reset(this._handle);
    }

    track(frames, { requiring, crop, interior, now }) {
      if (!this._handle) throw new Error("SubjectTracker has been disposed");
      const count = frames.length;
      const reqCount = requiring.length;
      const width = count > 0 ? Number(frames[0].width) : 0;
      const height = count > 0 ? Number(frames[0].height) : 0;
      const timestamp = count > 0 ? Number(frames[0].timestamp) : Number(now);

      const presentPtr = alloc(Math.max(count, 1) * 4);
      const xyzPtr = alloc(Math.max(count, 1) * JOINT_COUNT * 3 * 8);
      const reqPtr = alloc(Math.max(reqCount, 1) * 4);
      const cropPtr = alloc(4 * 8);
      const interiorPtr = alloc(4 * 8);
      const metaPtr = alloc(7 * 4);
      const lockPtr = alloc(8);
      const outPresentPtr = alloc(4);
      const outXyzPtr = alloc(JOINT_COUNT * 3 * 8);

      try {
        for (let i = 0; i < count; i++) {
          const { present, xyz } = packFrame(frames[i]);
          wasm.HEAPU32[(presentPtr >> 2) + i] = present;
          wasm.HEAPF64.set(xyz, (xyzPtr >> 3) + i * JOINT_COUNT * 3);
        }
        for (let i = 0; i < reqCount; i++) {
          wasm.HEAPU32[(reqPtr >> 2) + i] = Number(requiring[i]) >>> 0;
        }
        wasm.HEAPF64.set([crop.x, crop.y, crop.width, crop.height], cropPtr >> 3);
        wasm.HEAPF64.set([interior.x, interior.y, interior.width, interior.height], interiorPtr >> 3);

        wasm._st_ffi_tracker_track(
          this._handle,
          count > 0 ? presentPtr : 0,
          count > 0 ? xyzPtr : 0,
          count,
          width,
          height,
          timestamp,
          reqCount > 0 ? reqPtr : 0,
          reqCount,
          cropPtr,
          interiorPtr,
          Number(now),
          metaPtr,
          lockPtr,
          outPresentPtr,
          outXyzPtr,
        );

        const m = metaPtr >> 2;
        const detIndex = wasm.HEAP32[m + 2];
        const lockIdVal = wasm.HEAPF64[lockPtr >> 3];
        const suspectMask = wasm.HEAP32[m + 6] >>> 0;
        const outPresent = wasm.HEAPU32[outPresentPtr >> 2];

        return {
          state: wasm.HEAP32[m + 0],
          reason: wasm.HEAP32[m + 1],
          lockId: lockIdVal > 0 ? lockIdVal : null,
          detectionIndex: detIndex >= 0 ? detIndex : null,
          pose: detIndex >= 0 ? unpackFrame(width, height, timestamp, outPresent, wasm, outXyzPtr) : null,
          usable: wasm.HEAP32[m + 3] !== 0,
          complete: wasm.HEAP32[m + 4] !== 0,
          swapped: wasm.HEAP32[m + 5] !== 0,
          suspectBends: maskToJoints(suspectMask),
          suspectBendsMask: suspectMask,
        };
      } finally {
        wasm._free(presentPtr);
        wasm._free(xyzPtr);
        wasm._free(reqPtr);
        wasm._free(cropPtr);
        wasm._free(interiorPtr);
        wasm._free(metaPtr);
        wasm._free(lockPtr);
        wasm._free(outPresentPtr);
        wasm._free(outXyzPtr);
      }
    }
  }

  class ActivityDetector {
    constructor({ windowDuration = 5.0, maxGap = 0.15, maxFrames = 180 } = {}) {
      this._handle = wasm._st_ffi_activity_stream_create(windowDuration, maxGap, maxFrames);
      if (!this._handle) throw new Error("Failed to create ActivityDetector");
      activityFinalizer?.register(this, this._handle, this);
    }

    dispose() {
      if (this._handle) {
        activityFinalizer?.unregister(this);
        wasm._st_ffi_activity_stream_destroy(this._handle);
        this._handle = 0;
      }
    }

    reset() {
      if (!this._handle) throw new Error("ActivityDetector has been disposed");
      wasm._st_ffi_activity_stream_reset(this._handle);
    }

    update(result) {
      if (!result?.pose || !result.lockId) {
        return this.updateFrame({ width: 0, height: 0, timestamp: 0, joints: {} }, { lockId: 0 });
      }
      return this.updateFrame(result.pose, {
        lockId: result.lockId,
        suspectBends: result.suspectBendsMask ?? result.suspectBends ?? 0,
        acquired: result.state === TrackingState.ACQUIRED,
      });
    }

    updateFrame(frame, { lockId = 1, suspectBends = 0, acquired = false } = {}) {
      if (!this._handle) throw new Error("ActivityDetector has been disposed");
      const { present, xyz } = packFrame(frame);
      const xyzPtr = alloc(JOINT_COUNT * 3 * 8);
      const outPtr = alloc(4 * 4);
      try {
        wasm.HEAPF64.set(xyz, xyzPtr >> 3);
        wasm._st_ffi_activity_stream_update(
          this._handle,
          Number(frame.width),
          Number(frame.height),
          Number(frame.timestamp),
          Number(lockId),
          present,
          jointsToMask(suspectBends),
          xyzPtr,
          acquired ? 1 : 0,
          outPtr,
        );
        return decodeActivity(wasm, outPtr);
      } finally {
        wasm._free(xyzPtr);
        wasm._free(outPtr);
      }
    }
  }

  class RepCounter {
    constructor(
      activity = ActivityKind.UNKNOWN,
      {
        maxGap = 0.15,
        maxOcclusionDuration = 0.50,
        minRepDuration = 0.35,
        minDwellFrames = 3,
        allowedSides = ActivitySide.NONE,
      } = {},
    ) {
      this._handle = wasm._st_ffi_rep_create(
        activity,
        maxGap,
        maxOcclusionDuration,
        minRepDuration,
        minDwellFrames,
        allowedSides,
      );
      if (!this._handle) throw new Error("Failed to create RepCounter");
      repFinalizer?.register(this, this._handle, this);
    }

    dispose() {
      if (this._handle) {
        repFinalizer?.unregister(this);
        wasm._st_ffi_rep_destroy(this._handle);
        this._handle = 0;
      }
    }

    reset() {
      if (!this._handle) throw new Error("RepCounter has been disposed");
      wasm._st_ffi_rep_reset(this._handle);
    }

    setActivity(activity) {
      if (!this._handle) throw new Error("RepCounter has been disposed");
      wasm._st_ffi_rep_set_activity(this._handle, activity);
    }

    update(result, { activity } = {}) {
      if (activity != null && activity !== ActivityKind.UNKNOWN) {
        this.setActivity(activity);
      }
      if (!result?.pose || !result.lockId) {
        return this.updateFrame({ width: 0, height: 0, timestamp: 0, joints: {} }, { lockId: 0 });
      }
      return this.updateFrame(result.pose, {
        lockId: result.lockId,
        suspectBends: result.suspectBendsMask ?? result.suspectBends ?? 0,
        acquired: result.state === TrackingState.ACQUIRED,
      });
    }

    updateFrame(frame, { lockId = 1, suspectBends = 0, acquired = false, activity } = {}) {
      if (!this._handle) throw new Error("RepCounter has been disposed");
      if (activity != null && activity !== ActivityKind.UNKNOWN) {
        this.setActivity(activity);
      }
      const { present, xyz } = packFrame(frame);
      const xyzPtr = alloc(JOINT_COUNT * 3 * 8);
      const intsPtr = alloc(7 * 4);
      const doublesPtr = alloc(4 * 8);
      try {
        wasm.HEAPF64.set(xyz, xyzPtr >> 3);
        wasm._st_ffi_rep_update(
          this._handle,
          Number(frame.width),
          Number(frame.height),
          Number(frame.timestamp),
          Number(lockId),
          present,
          jointsToMask(suspectBends),
          xyzPtr,
          acquired ? 1 : 0,
          intsPtr,
          doublesPtr,
        );
        const i = intsPtr >> 2;
        const d = doublesPtr >> 3;
        return {
          activity: wasm.HEAP32[i + 0],
          phase: wasm.HEAP32[i + 1],
          reps: wasm.HEAP32[i + 2],
          justCompletedRep: wasm.HEAP32[i + 3] !== 0,
          isOccluded: wasm.HEAP32[i + 4] !== 0,
          activeSide: wasm.HEAP32[i + 5],
          occludedSides: wasm.HEAP32[i + 6],
          activeAngleDeg: optNumber(wasm.HEAPF64[d + 0]),
          lastRepDurationSec: optNumber(wasm.HEAPF64[d + 1]),
          lastRepMinAngleDeg: optNumber(wasm.HEAPF64[d + 2]),
          lastRepMaxAngleDeg: optNumber(wasm.HEAPF64[d + 3]),
        };
      } finally {
        wasm._free(xyzPtr);
        wasm._free(intsPtr);
        wasm._free(doublesPtr);
      }
    }
  }

  return {
    SubjectTracker,
    ActivityDetector,
    RepCounter,
    classifyActivity,
    lossGrace,
    Joint,
    Landmark,
    TrackingState,
    TrackingReason,
    ActivityKind,
    ActivitySide,
    RepPhase,
  };
}
