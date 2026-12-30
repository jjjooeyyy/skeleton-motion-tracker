export declare const JOINT_COUNT: 19;
export declare const LANDMARK_COUNT: 6;

export declare const Landmark: {
  readonly SHOULDER: 0;
  readonly ELBOW: 1;
  readonly WRIST: 2;
  readonly HIP: 3;
  readonly KNEE: 4;
  readonly ANKLE: 5;
};
export type LandmarkId = (typeof Landmark)[keyof typeof Landmark];

export declare const Joint: {
  readonly LEFT_SHOULDER: 0;
  readonly LEFT_ELBOW: 1;
  readonly LEFT_WRIST: 2;
  readonly LEFT_HIP: 3;
  readonly LEFT_KNEE: 4;
  readonly LEFT_ANKLE: 5;
  readonly RIGHT_SHOULDER: 6;
  readonly RIGHT_ELBOW: 7;
  readonly RIGHT_WRIST: 8;
  readonly RIGHT_HIP: 9;
  readonly RIGHT_KNEE: 10;
  readonly RIGHT_ANKLE: 11;
  readonly NOSE: 12;
  readonly NECK: 13;
  readonly ROOT: 14;
  readonly LEFT_EYE: 15;
  readonly RIGHT_EYE: 16;
  readonly LEFT_EAR: 17;
  readonly RIGHT_EAR: 18;
};
export type JointId = (typeof Joint)[keyof typeof Joint];

export declare const TrackingState: {
  readonly SEARCHING: 0;
  readonly ACQUIRED: 1;
  readonly TRACKING: 2;
  readonly WITHHELD: 3;
  readonly LOST: 4;
};
export type TrackingStateValue = (typeof TrackingState)[keyof typeof TrackingState];

export declare const TrackingReason: {
  readonly SELECTED: 0;
  readonly INVALID_INPUT: 1;
  readonly NO_DETECTIONS: 2;
  readonly INSUFFICIENT_JOINTS: 3;
  readonly LOW_QUALITY: 4;
  readonly GEOMETRY_REJECTED: 5;
  readonly AMBIGUOUS: 6;
};
export type TrackingReasonValue = (typeof TrackingReason)[keyof typeof TrackingReason];

export declare const ActivityKind: {
  readonly UNKNOWN: 0;
  readonly SQUAT: 1;
  readonly PUSH_UP: 2;
  readonly BICEP_CURL: 3;
  readonly LUNGE: 4;
  readonly SHOULDER_PRESS: 5;
  readonly JUMPING_JACK: 6;
};
export type ActivityKindValue = (typeof ActivityKind)[keyof typeof ActivityKind];

export declare const ActivitySide: {
  readonly NONE: 0;
  readonly LEFT: 1;
  readonly RIGHT: 2;
  readonly BOTH: 3;
};
export type ActivitySideMask = number;

export declare const RepPhase: {
  readonly UNKNOWN: 0;
  readonly READY: 1;
  readonly APPROACHING: 2;
  readonly PEAK: 3;
  readonly RETURNING: 4;
};
export type RepPhaseValue = (typeof RepPhase)[keyof typeof RepPhase];

export declare const RepCombineMode: {
  readonly MIN: 0;
  readonly MEAN: 1;
  readonly MAX: 2;
};
export type RepCombineModeValue = (typeof RepCombineMode)[keyof typeof RepCombineMode];
export type JointRef = JointId | string;

export declare const KinematicsJoint: {
  readonly LEFT_ELBOW: 0;
  readonly RIGHT_ELBOW: 1;
  readonly LEFT_KNEE: 2;
  readonly RIGHT_KNEE: 3;
  readonly LEFT_SHOULDER: 4;
  readonly RIGHT_SHOULDER: 5;
  readonly LEFT_HIP: 6;
  readonly RIGHT_HIP: 7;
};
export type KinematicsJointId = (typeof KinematicsJoint)[keyof typeof KinematicsJoint];

export declare const SymmetryPair: {
  readonly ELBOW: 0;
  readonly KNEE: 1;
  readonly SHOULDER: 2;
  readonly HIP: 3;
};
export type SymmetryPairId = (typeof SymmetryPair)[keyof typeof SymmetryPair];

export interface RepRuleSpec {
  name?: string;
  description?: string;
  leftTriplet?: readonly [JointRef, JointRef, JointRef] | null;
  rightTriplet?: readonly [JointRef, JointRef, JointRef] | null;
  leftSuspectJoints?: readonly JointRef[] | number;
  rightSuspectJoints?: readonly JointRef[] | number;
  inverted?: boolean;
  readyAngleDeg: number;
  enterApproachDeg?: number | null;
  peakAngleDeg: number;
  exitPeakDeg?: number | null;
  minRomDeg?: number;
  combineMode?: RepCombineModeValue | "min" | "mean" | "max";
  allowedSides?: ActivitySideMask | readonly ("left" | "right" | "both")[];
}

export interface Region {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface Sample {
  x: number;
  y: number;
  confidence?: number;
}

export interface Frame {
  width: number;
  height: number;
  timestamp: number;
  joints: Partial<Record<JointId | number, Sample>> | Array<Sample | null | undefined>;
}

export interface TrackingResult {
  state: TrackingStateValue;
  reason: TrackingReasonValue;
  lockId: number | null;
  detectionIndex: number | null;
  pose: Frame | null;
  usable: boolean;
  complete: boolean;
  swapped: boolean;
  suspectBends: JointId[];
  suspectBendsMask: number;
}

export interface ActivityAssessment {
  kind: ActivityKindValue;
  primaryLandmark: LandmarkId | null;
  sides: ActivitySideMask;
  windowFrames: number;
}

export interface RepUpdate {
  activity: ActivityKindValue;
  phase: RepPhaseValue;
  reps: number;
  justCompletedRep: boolean;
  isOccluded: boolean;
  activeAngleDeg: number | null;
  activeSide: ActivitySideMask;
  occludedSides: ActivitySideMask;
  lastRepDurationSec: number | null;
  lastRepMinAngleDeg: number | null;
  lastRepMaxAngleDeg: number | null;
}

export interface JointKinematics {
  angleDeg: number | null;
  velocityDegPerSec: number | null;
}

export interface PairSymmetry {
  angleDiffDeg: number | null;
  score: number | null;
}

export interface JumpMetrics {
  isAirborne: boolean;
  justLanded: boolean;
  jumpCount: number;
  currentAirborneSec: number;
  lastAirborneSec: number | null;
  lastJumpHeightMeters: number | null;
}

export interface KinematicsUpdate {
  validFrame: boolean;
  joints: Record<KinematicsJointId, JointKinematics>;
  symmetry: Record<SymmetryPairId, PairSymmetry>;
  overallSymmetry: number | null;
  comX: number | null;
  comY: number | null;
  torsoHeightPx: number | null;
  comVxTorsoPerSec: number | null;
  comVyTorsoPerSec: number | null;
  comSpeedTorsoPerSec: number | null;
  jump: JumpMetrics;
}

export interface KinematicsOptions {
  maxGap?: number;
  takeoffLiftRatio?: number;
  landingToleranceRatio?: number;
  minHipLiftRatio?: number;
  minAirborneSec?: number;
  maxAirborneSec?: number;
}

export interface TrackOptions {
  requiring: readonly LandmarkId[];
  crop: Region;
  interior: Region;
  now: number;
}

export interface ActivityDetectorOptions {
  windowDuration?: number;
  maxGap?: number;
  maxFrames?: number;
}

export interface RepCounterOptions {
  maxGap?: number;
  maxOcclusionDuration?: number;
  minRepDuration?: number;
  minDwellFrames?: number;
  allowedSides?: ActivitySideMask;
}

export interface FrameUpdateOptions {
  lockId?: number;
  suspectBends?: number | readonly JointId[];
  acquired?: boolean;
  activity?: ActivityKindValue;
}

export interface SubjectTrackerInstance {
  track(frames: readonly Frame[], options: TrackOptions): TrackingResult;
  reset(): void;
  dispose(): void;
}

export interface ActivityDetectorInstance {
  update(result: TrackingResult): ActivityAssessment;
  updateFrame(frame: Frame, options?: FrameUpdateOptions): ActivityAssessment;
  reset(): void;
  dispose(): void;
}

export interface RepCounterInstance {
  update(result: TrackingResult, options?: { activity?: ActivityKindValue }): RepUpdate;
  updateFrame(frame: Frame, options?: FrameUpdateOptions): RepUpdate;
  setActivity(activity: ActivityKindValue): void;
  setCustomRule(rule: RepRuleSpec): void;
  reset(): void;
  dispose(): void;
}

export interface RepCounterConstructor {
  new (activity?: ActivityKindValue, options?: RepCounterOptions): RepCounterInstance;
  fromRule(rule: RepRuleSpec, options?: RepCounterOptions): RepCounterInstance;
}

export interface KinematicsAnalyzerInstance {
  update(result: TrackingResult): KinematicsUpdate;
  updateFrame(frame: Frame, options?: FrameUpdateOptions): KinematicsUpdate;
  reset(): void;
  dispose(): void;
}

export interface TrackerCoreModule {
  SubjectTracker: new () => SubjectTrackerInstance;
  ActivityDetector: new (options?: ActivityDetectorOptions) => ActivityDetectorInstance;
  RepCounter: RepCounterConstructor;
  KinematicsAnalyzer: new (options?: KinematicsOptions) => KinematicsAnalyzerInstance;
  classifyActivity(
    frames: readonly Frame[],
    options?: { lockIds?: readonly number[]; suspectBends?: readonly (number | readonly JointId[])[] },
  ): ActivityAssessment;
  validateRepRule(rule: RepRuleSpec): boolean;
  repRuleForActivity(activity: ActivityKindValue): RepRuleSpec | null;
  lossGrace(): number;
  Joint: typeof Joint;
  Landmark: typeof Landmark;
  TrackingState: typeof TrackingState;
  TrackingReason: typeof TrackingReason;
  ActivityKind: typeof ActivityKind;
  ActivitySide: typeof ActivitySide;
  RepPhase: typeof RepPhase;
  RepCombineMode: typeof RepCombineMode;
  KinematicsJoint: typeof KinematicsJoint;
  SymmetryPair: typeof SymmetryPair;
}

export declare function loadTrackerCore(moduleFactory?: () => Promise<unknown>): Promise<TrackerCoreModule>;
