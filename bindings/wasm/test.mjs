import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  ActivityKind,
  ActivitySide,
  Joint,
  Landmark,
  RepPhase,
  TrackingState,
  loadTrackerCore,
} from "./index.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WEB_DIR = path.resolve(__dirname, "../../Tools/TrackerWeb");

function loadFixture(filename, fps) {
  const raw = JSON.parse(fs.readFileSync(path.join(WEB_DIR, filename), "utf8"));
  const rawFrames = Array.isArray(raw) ? raw : raw.frames;
  const suspectMap = new Map();
  if (!Array.isArray(raw) && raw.suspect) {
    for (const [k, joints] of Object.entries(raw.suspect)) {
      let mask = 0;
      for (const j of joints) mask |= 1 << Number(j);
      suspectMap.set(Number(k), mask >>> 0);
    }
  }
  const frames = rawFrames.map((pts, idx) => {
    const joints = {};
    for (let j = 0; j < pts.length && j < 12; j++) {
      const pt = pts[j];
      if (pt) joints[j] = { x: Number(pt[0]), y: Number(pt[1]), confidence: 0.9 };
    }
    return { width: 1000, height: 1000, timestamp: idx / fps, joints };
  });
  const suspects = rawFrames.map((_, idx) => suspectMap.get(idx) ?? 0);
  return { frames, suspects };
}

function makeElbowFrame(timestamp, leftDeg, rightDeg, { includeLeft = true, includeRight = true } = {}) {
  const joints = {};
  const addArm = (base, sx, deg) => {
    const sy = 0.3;
    const ex = sx;
    const ey = 0.5;
    const rad = (deg * Math.PI) / 180;
    const wx = ex + 0.18 * Math.sin(rad);
    const wy = ey - 0.18 * Math.cos(rad);
    joints[base + Landmark.SHOULDER] = { x: sx, y: sy, confidence: 0.95 };
    joints[base + Landmark.ELBOW] = { x: ex, y: ey, confidence: 0.95 };
    joints[base + Landmark.WRIST] = { x: wx, y: wy, confidence: 0.95 };
    joints[base + Landmark.HIP] = { x: sx, y: 0.7, confidence: 0.95 };
  };
  if (includeLeft) addArm(0, 0.4, leftDeg);
  if (includeRight) addArm(6, 0.6, rightDeg);
  return { width: 1000, height: 1000, timestamp, joints };
}

const core = await loadTrackerCore();
const { SubjectTracker, ActivityDetector, RepCounter, classifyActivity, lossGrace } = core;

assert.ok(lossGrace() > 0, "lossGrace must be positive");

// 1. 6/6 real fixtures: batch & streaming activity + rep counts
const cases = [
  ["squat.json", 30.0, ActivityKind.SQUAT, 1],
  ["second.json", 30.0, ActivityKind.PUSH_UP, 0],
  ["third.json", 30.0, ActivityKind.JUMPING_JACK, 1],
  ["fourth.json", 30000 / 1001, ActivityKind.LUNGE, 1],
  ["fifth.json", 30.0, ActivityKind.SHOULDER_PRESS, 1],
  ["sixth.json", 30000 / 1001, ActivityKind.BICEP_CURL, 0],
];

for (const [filename, fps, expectedKind, expectedReps] of cases) {
  const { frames, suspects } = loadFixture(filename, fps);
  const batch = classifyActivity(frames, { suspectBends: suspects });
  assert.equal(batch.kind, expectedKind, `batch ${filename}`);

  const detector = new ActivityDetector();
  const counter = new RepCounter(expectedKind);
  let lastVerdict = null;
  let lastRep = null;
  for (let i = 0; i < frames.length; i++) {
    lastVerdict = detector.updateFrame(frames[i], { lockId: 1, suspectBends: suspects[i], acquired: i === 0 });
    lastRep = counter.updateFrame(frames[i], { lockId: 1, suspectBends: suspects[i], acquired: i === 0 });
  }
  assert.equal(lastVerdict.kind, expectedKind, `stream ${filename}`);
  assert.equal(lastRep.reps, expectedReps, `reps ${filename}`);
  detector.dispose();
  counter.dispose();
}

// 2. sixth.json 7 suspectBends frames handled honestly (3 full occluded + 4 single-side fallback)
{
  const { frames, suspects } = loadFixture("sixth.json", 30000 / 1001);
  const counter = new RepCounter(ActivityKind.BICEP_CURL);
  let fullOccluded = 0;
  let leftRejected = 0;
  let rightRejected = 0;
  let last = null;
  for (let i = 0; i < frames.length; i++) {
    last = counter.updateFrame(frames[i], { lockId: 1, suspectBends: suspects[i], acquired: i === 0 });
    if (i >= 67 && i <= 69) {
      assert.equal(last.isOccluded, true);
      assert.equal(last.activeAngleDeg, null);
      assert.equal(last.occludedSides, ActivitySide.BOTH);
      fullOccluded++;
    } else if (i === 66 || i === 70) {
      assert.equal(last.isOccluded, false);
      assert.equal(last.activeSide, ActivitySide.RIGHT);
      assert.equal(last.occludedSides, ActivitySide.LEFT);
      leftRejected++;
    } else if (i === 72 || i === 73) {
      assert.equal(last.isOccluded, false);
      assert.equal(last.activeSide, ActivitySide.LEFT);
      assert.equal(last.occludedSides, ActivitySide.RIGHT);
      rightRejected++;
    }
  }
  assert.deepEqual([fullOccluded, leftRejected, rightRejected], [3, 2, 2]);
  assert.equal(last.reps, 0);
  assert.equal(last.phase, RepPhase.PEAK);
  counter.dispose();
}

// 3. Adversarial suspectBends spike 160 -> 35 -> 160 must count 0 ghost reps
{
  const angles = [
    ...Array(10).fill(160),
    ...Array(10).fill(35),
    ...Array(10).fill(160),
  ];
  const suspectBoth = (1 << Joint.LEFT_ELBOW) | (1 << Joint.RIGHT_ELBOW);
  const counter = new RepCounter(ActivityKind.BICEP_CURL);
  let last = null;
  for (let i = 0; i < angles.length; i++) {
    const frame = makeElbowFrame(i / 30, angles[i], angles[i]);
    const mask = i >= 10 && i < 20 ? suspectBoth : 0;
    last = counter.updateFrame(frame, { lockId: 1, suspectBends: mask, acquired: i === 0 });
  }
  assert.equal(last.reps, 0);
  counter.dispose();
}

// 4. End-to-end SubjectTracker -> ActivityDetector -> RepCounter over 2 squat cycles
{
  const { frames: raw } = loadFixture("squat.json", 30.0);
  const w = 1280;
  const h = 720;
  const seq = [];
  for (let loop = 0; loop < 2; loop++) {
    for (let i = 0; i < raw.length; i++) {
      const joints = {};
      for (const [j, s] of Object.entries(raw[i].joints)) {
        joints[j] = { x: s.x / w, y: s.y / h, confidence: s.confidence };
      }
      seq.push({ width: w, height: h, timestamp: (loop * raw.length + i) / 30, joints });
    }
  }
  const tracker = new SubjectTracker();
  const activity = new ActivityDetector();
  const autoReps = new RepCounter();
  const explicitReps = new RepCounter(ActivityKind.SQUAT);
  const crop = { x: 0, y: 0, width: 1, height: 1 };
  const interior = { x: 0.01, y: 0.01, width: 0.98, height: 0.98 };
  const requiring = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE];

  let sawAcquired = false;
  let lastVerdict = null;
  let lastAuto = null;
  let lastExplicit = null;
  for (const frame of seq) {
    const track = tracker.track([frame], { requiring, crop, interior, now: frame.timestamp });
    if (track.state === TrackingState.ACQUIRED) sawAcquired = true;
    assert.ok(track.state === TrackingState.ACQUIRED || track.state === TrackingState.TRACKING);
    lastVerdict = activity.update(track);
    lastAuto = autoReps.update(track, { activity: lastVerdict.kind });
    lastExplicit = explicitReps.update(track);
  }
  assert.equal(sawAcquired, true);
  assert.equal(lastVerdict.kind, ActivityKind.SQUAT);
  assert.equal(lastAuto.reps, 1);
  assert.equal(lastExplicit.reps, 2);
  assert.ok(lastAuto.lastRepMinAngleDeg !== null && lastAuto.lastRepMinAngleDeg < 65);

  tracker.dispose();
  activity.dispose();
  autoReps.dispose();
  explicitReps.dispose();
}

console.log("wasm bindings PASS");
