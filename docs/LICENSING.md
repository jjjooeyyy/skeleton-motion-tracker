# SDK licensing

The SDK uses the [MIT License](../LICENSE). Keep the copyright and permission
notice with copies and substantial portions of the software. The copyright
name uses the repository author's Git handle. Confirm the attribution and the
origin of the historical replay fixture before publishing.

## Distribution boundary

- The C++17 core and Swift wrapper have no model or third-party package dependency.
- TrackerEval uses Apple system frameworks locally. The source archive contains
  no Apple SDK, compiled framework or model.
- Tools/Bench contains Python adapters. Their optional runtimes, model weights,
  videos, detector caches and MM-Fit files are separate external resources.
  Obtain each from its provider under its own terms. See [benchmarks](BENCHMARKS.md).
- The MIT file applies to this repository's original code. LiftWise is a
  separate app. Keep its assets, recordings, account data and source outside
  this archive. Review notices when bundling the tracker with an app.
