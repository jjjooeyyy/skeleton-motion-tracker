"""Zero-dependency Python bindings for Skeleton Motion Tracker (C++17 core)."""

from .api import (
    ActivityAssessment,
    ActivityDetector,
    ActivityKind,
    ActivitySide,
    Frame,
    Joint,
    Landmark,
    Region,
    RepCombineMode,
    RepCounter,
    RepPhase,
    RepRuleSpec,
    RepUpdate,
    Sample,
    SubjectTracker,
    TrackingReason,
    TrackingResult,
    TrackingState,
    classify_activity,
    loss_grace,
)

__all__ = [
    "ActivityAssessment",
    "ActivityDetector",
    "ActivityKind",
    "ActivitySide",
    "Frame",
    "Joint",
    "Landmark",
    "Region",
    "RepCombineMode",
    "RepCounter",
    "RepPhase",
    "RepRuleSpec",
    "RepUpdate",
    "Sample",
    "SubjectTracker",
    "TrackingReason",
    "TrackingResult",
    "TrackingState",
    "classify_activity",
    "loss_grace",
]

__version__ = "0.2.0"
