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

export const RepCombineMode = Object.freeze({
  MIN: 0,
  MEAN: 1,
  MAX: 2,
});

export const KinematicsJoint = Object.freeze({
  LEFT_ELBOW: 0,
  RIGHT_ELBOW: 1,
  LEFT_KNEE: 2,
  RIGHT_KNEE: 3,
  LEFT_SHOULDER: 4,
  RIGHT_SHOULDER: 5,
  LEFT_HIP: 6,
  RIGHT_HIP: 7,
});

export const SymmetryPair = Object.freeze({
  ELBOW: 0,
  KNEE: 1,
  SHOULDER: 2,
  HIP: 3,
});

const JOINT_NAME_MAP = Object.freeze({
  leftShoulder: Joint.LEFT_SHOULDER,
  leftElbow: Joint.LEFT_ELBOW,
  leftWrist: Joint.LEFT_WRIST,
  leftHip: Joint.LEFT_HIP,
  leftKnee: Joint.LEFT_KNEE,
  leftAnkle: Joint.LEFT_ANKLE,
  rightShoulder: Joint.RIGHT_SHOULDER,
  rightElbow: Joint.RIGHT_ELBOW,
  rightWrist: Joint.RIGHT_WRIST,
  rightHip: Joint.RIGHT_HIP,
  rightKnee: Joint.RIGHT_KNEE,
  rightAnkle: Joint.RIGHT_ANKLE,
  nose: Joint.NOSE,
  neck: Joint.NECK,
  root: Joint.ROOT,
  leftEye: Joint.LEFT_EYE,
  rightEye: Joint.RIGHT_EYE,
  leftEar: Joint.LEFT_EAR,
  rightEar: Joint.RIGHT_EAR,
});

const COMBINE_NAME_MAP = Object.freeze({
  min: RepCombineMode.MIN,
  mean: RepCombineMode.MEAN,
  max: RepCombineMode.MAX,
});

function parseJointRef(v) {
  if (typeof v === "number" && Number.isInteger(v) && v >= 0 && v < JOINT_COUNT) return v;
  if (typeof v === "string") {
    if (Object.prototype.hasOwnProperty.call(JOINT_NAME_MAP, v)) return JOINT_NAME_MAP[v];
    const upper = v.toUpperCase();
    if (Object.prototype.hasOwnProperty.call(Joint, upper)) return Joint[upper];
  }
  throw new RangeError(`Unknown joint reference: ${String(v)}`);
}

function parseTriplet(triplet) {
  if (triplet == null) return [JOINT_COUNT, JOINT_COUNT, JOINT_COUNT];
  if (!Array.isArray(triplet) || triplet.length !== 3) {
    throw new RangeError("Joint triplet must be an array of 3 joints");
  }
  return [parseJointRef(triplet[0]), parseJointRef(triplet[1]), parseJointRef(triplet[2])];
}

function parseSuspectList(list) {
  if (list == null) return 0;
  if (typeof list === "number") return list >>> 0;
  let mask = 0;
  for (const item of list) {
    const j = parseJointRef(item);
    if (j >= 0 && j < JOINT_COUNT) mask |= 1 << j;
  }
  return mask >>> 0;
}

function parseSideMask(sides) {
  if (sides == null) return 0;
  if (typeof sides === "number") return (sides & ActivitySide.BOTH) >>> 0;
  let mask = 0;
  for (const item of sides) {
    const s = String(item).toLowerCase();
    if (s === "left") mask |= ActivitySide.LEFT;
    else if (s === "right") mask |= ActivitySide.RIGHT;
    else if (s === "both") mask |= ActivitySide.BOTH;
    else throw new RangeError(`Unknown side: ${String(item)}`);
  }
  return mask >>> 0;
}

function packRuleSpec(rule) {
  if (!rule || typeof rule !== "object") throw new RangeError("RepRuleSpec must be an object");
  const left = parseTriplet(rule.leftTriplet ?? rule.left_triplet ?? null);
  const right = parseTriplet(rule.rightTriplet ?? rule.right_triplet ?? null);
  const leftSuspect = parseSuspectList(rule.leftSuspectJoints ?? rule.left_suspect_joints ?? null);
  const rightSuspect = parseSuspectList(rule.rightSuspectJoints ?? rule.right_suspect_joints ?? null);
  const inverted = rule.inverted ? 1 : 0;
  const ready = Number(rule.readyAngleDeg ?? rule.ready_angle_deg);
  const enterRaw = rule.enterApproachDeg ?? rule.enter_approach_deg;
  const peak = Number(rule.peakAngleDeg ?? rule.peak_angle_deg);
  const exitRaw = rule.exitPeakDeg ?? rule.exit_peak_deg;
  const minRom = Number(rule.minRomDeg ?? rule.min_rom_deg ?? 0);
  const rawCombine = rule.combineMode ?? rule.combine_mode ?? RepCombineMode.MIN;
  let combineMode;
  if (typeof rawCombine === "number") {
    combineMode = rawCombine | 0;
  } else {
    const key = String(rawCombine).toLowerCase();
    if (!Object.prototype.hasOwnProperty.call(COMBINE_NAME_MAP, key)) {
      throw new RangeError(`Unknown combineMode: ${String(rawCombine)}`);
    }
    combineMode = COMBINE_NAME_MAP[key];
  }
  const allowedSides = parseSideMask(rule.allowedSides ?? rule.allowed_sides ?? null);
  return {
    joints6: Uint32Array.from([...left, ...right]),
    suspect2: Uint32Array.from([leftSuspect, rightSuspect]),
    inverted,
    angles5: Float64Array.from([
      ready,
      enterRaw == null ? Number.NaN : Number(enterRaw),
      peak,
      exitRaw == null ? Number.NaN : Number(exitRaw),
      minRom,
    ]),
    combineMode,
    allowedSides,
  };
}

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
  const kinematicsFinalizer = createFinalizer((h) => wasm._st_ffi_kinematics_destroy(h));

  function alloc(bytes) {
    const ptr = wasm._malloc(Math.max(bytes, 8));
    if (!ptr) throw new Error("WASM allocation failed");
    return ptr;
  }

  function lossGrace() {
    return wasm._st_ffi_loss_grace();
  }

  function withPackedRule(rule, fn) {
    const packed = packRuleSpec(rule);
    const jointsPtr = alloc(6 * 4);
    const suspectPtr = alloc(2 * 4);
    const anglesPtr = alloc(5 * 8);
    try {
      wasm.HEAPU32.set(packed.joints6, jointsPtr >> 2);
      wasm.HEAPU32.set(packed.suspect2, suspectPtr >> 2);
      wasm.HEAPF64.set(packed.angles5, anglesPtr >> 3);
      return fn(jointsPtr, suspectPtr, packed.inverted, anglesPtr, packed.combineMode, packed.allowedSides);
    } finally {
      wasm._free(jointsPtr);
      wasm._free(suspectPtr);
      wasm._free(anglesPtr);
    }
  }

  function validateRepRule(rule) {
    try {
      return withPackedRule(rule, (j, s, inv, a, cm, sides) =>
        wasm._st_ffi_rep_validate_rule(j, s, inv, a, cm, sides) !== 0,
      );
    } catch {
      return false;
    }
  }

  function repRuleForActivity(activity) {
    const jointsPtr = alloc(6 * 4);
    const suspectPtr = alloc(2 * 4);
    const invPtr = alloc(4);
    const anglesPtr = alloc(5 * 8);
    const cmPtr = alloc(4);
    const sidesPtr = alloc(4);
    try {
      const ok = wasm._st_ffi_rep_rule_for_activity(
        activity,
        jointsPtr,
        suspectPtr,
        invPtr,
        anglesPtr,
        cmPtr,
        sidesPtr,
      );
      if (!ok) return null;
      const ju = jointsPtr >> 2;
      const su = suspectPtr >> 2;
      const ad = anglesPtr >> 3;
      const leftA = wasm.HEAPU32[ju + 0];
      const rightA = wasm.HEAPU32[ju + 3];
      return {
        leftTriplet: leftA < JOINT_COUNT ? [leftA, wasm.HEAPU32[ju + 1], wasm.HEAPU32[ju + 2]] : null,
        rightTriplet: rightA < JOINT_COUNT ? [rightA, wasm.HEAPU32[ju + 4], wasm.HEAPU32[ju + 5]] : null,
        leftSuspectJoints: maskToJoints(wasm.HEAPU32[su + 0]),
        rightSuspectJoints: maskToJoints(wasm.HEAPU32[su + 1]),
        inverted: wasm.HEAP32[invPtr >> 2] !== 0,
        readyAngleDeg: wasm.HEAPF64[ad + 0],
        enterApproachDeg: optNumber(wasm.HEAPF64[ad + 1]),
        peakAngleDeg: wasm.HEAPF64[ad + 2],
        exitPeakDeg: optNumber(wasm.HEAPF64[ad + 3]),
        minRomDeg: wasm.HEAPF64[ad + 4],
        combineMode: wasm.HEAP32[cmPtr >> 2],
        allowedSides: wasm.HEAPU32[sidesPtr >> 2],
      };
    } finally {
      wasm._free(jointsPtr);
      wasm._free(suspectPtr);
      wasm._free(invPtr);
      wasm._free(anglesPtr);
      wasm._free(cmPtr);
      wasm._free(sidesPtr);
    }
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

    static fromRule(
      rule,
      {
        maxGap = 0.15,
        maxOcclusionDuration = 0.50,
        minRepDuration = 0.35,
        minDwellFrames = 3,
        allowedSides = ActivitySide.NONE,
      } = {},
    ) {
      const handle = withPackedRule(rule, (j, s, inv, a, cm, ruleSides) =>
        wasm._st_ffi_rep_create_custom(
          j,
          s,
          inv,
          a,
          cm,
          ruleSides,
          maxGap,
          maxOcclusionDuration,
          minRepDuration,
          minDwellFrames,
          allowedSides,
        ),
      );
      if (!handle) throw new RangeError("Invalid RepRuleSpec");
      const inst = Object.create(RepCounter.prototype);
      inst._handle = handle;
      repFinalizer?.register(inst, handle, inst);
      return inst;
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

    setCustomRule(rule) {
      if (!this._handle) throw new Error("RepCounter has been disposed");
      const ok = withPackedRule(rule, (j, s, inv, a, cm, ruleSides) =>
        wasm._st_ffi_rep_set_custom_rule(this._handle, j, s, inv, a, cm, ruleSides),
      );
      if (!ok) throw new RangeError("Invalid RepRuleSpec");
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

  class KinematicsAnalyzer {
    constructor({
      maxGap = 0.15,
      takeoffLiftRatio = 0.12,
      landingToleranceRatio = 0.06,
      minHipLiftRatio = 0.04,
      minAirborneSec = 0.12,
      maxAirborneSec = 1.50,
    } = {}) {
      this._handle = wasm._st_ffi_kinematics_create(
        maxGap,
        takeoffLiftRatio,
        landingToleranceRatio,
        minHipLiftRatio,
        minAirborneSec,
        maxAirborneSec,
      );
      if (!this._handle) throw new Error("Failed to create KinematicsAnalyzer");
      kinematicsFinalizer?.register(this, this._handle, this);
    }

    dispose() {
      if (this._handle) {
        kinematicsFinalizer?.unregister(this);
        wasm._st_ffi_kinematics_destroy(this._handle);
        this._handle = 0;
      }
    }

    reset() {
      if (!this._handle) throw new Error("KinematicsAnalyzer has been disposed");
      wasm._st_ffi_kinematics_reset(this._handle);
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
      if (!this._handle) throw new Error("KinematicsAnalyzer has been disposed");
      const { present, xyz } = packFrame(frame);
      const xyzPtr = alloc(JOINT_COUNT * 3 * 8);
      const intsPtr = alloc(4 * 4);
      const doublesPtr = alloc(34 * 8);
      try {
        wasm.HEAPF64.set(xyz, xyzPtr >> 3);
        wasm._st_ffi_kinematics_update(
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
        const joints = {};
        for (let k = 0; k < 8; k++) {
          joints[k] = {
            angleDeg: optNumber(wasm.HEAPF64[d + k]),
            velocityDegPerSec: optNumber(wasm.HEAPF64[d + 8 + k]),
          };
        }
        const symmetry = {};
        for (let p = 0; p < 4; p++) {
          symmetry[p] = {
            angleDiffDeg: optNumber(wasm.HEAPF64[d + 16 + p]),
            score: optNumber(wasm.HEAPF64[d + 20 + p]),
          };
        }
        return {
          validFrame: wasm.HEAP32[i + 0] !== 0,
          joints,
          symmetry,
          overallSymmetry: optNumber(wasm.HEAPF64[d + 24]),
          comX: optNumber(wasm.HEAPF64[d + 25]),
          comY: optNumber(wasm.HEAPF64[d + 26]),
          torsoHeightPx: optNumber(wasm.HEAPF64[d + 27]),
          comVxTorsoPerSec: optNumber(wasm.HEAPF64[d + 28]),
          comVyTorsoPerSec: optNumber(wasm.HEAPF64[d + 29]),
          comSpeedTorsoPerSec: optNumber(wasm.HEAPF64[d + 30]),
          jump: {
            isAirborne: wasm.HEAP32[i + 1] !== 0,
            justLanded: wasm.HEAP32[i + 2] !== 0,
            jumpCount: wasm.HEAP32[i + 3],
            currentAirborneSec: wasm.HEAPF64[d + 31],
            lastAirborneSec: optNumber(wasm.HEAPF64[d + 32]),
            lastJumpHeightMeters: optNumber(wasm.HEAPF64[d + 33]),
          },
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
    KinematicsAnalyzer,
    classifyActivity,
    validateRepRule,
    repRuleForActivity,
    lossGrace,
    Joint,
    Landmark,
    TrackingState,
    TrackingReason,
    ActivityKind,
    ActivitySide,
    RepPhase,
    RepCombineMode,
    KinematicsJoint,
    SymmetryPair,
  };
}
