# Licensing

This is an inventory of what the repository uses and what the licensing
position is today. It is not legal advice, and it does not choose a licence for
you. Items that could not be verified from the repository are marked
**unverified** with a note on how to check them.

## Status at a glance

| Question | Answer | Evidence |
| --- | --- | --- |
| Is there a `LICENSE` file? | No. The tracked root holds `.gitignore`, `CMakeLists.txt`, `Package.swift`, `README.md`, `Sources`, `Tests`, `Tools`. | `git ls-files` |
| Do source files carry copyright or SPDX headers? | No. A case-insensitive search for `copyright`, `spdx` and `licen[sc]e` across `Sources`, `Tests`, `Tools`, `Package.swift`, `CMakeLists.txt`, `README.md` and `.gitignore` returns nothing. | Repository search |
| Does the README state licence terms? | No. | `README.md:1-119` |
| Is there a `NOTICE`, `CONTRIBUTING` or third-party notices file? | No. | Root listing |
| Is there a CI workflow? | No `.github` directory. | Root listing |
| Does the shipped library link third-party code? | No. See the inventory below. | Source imports |
| Is the GitHub repository public or private? | **Unverified.** The task brief says private; `gh repo view` could not resolve the repository from this machine. | `gh` returned "Could not resolve to a Repository" |

Without a licence file, the default position in most jurisdictions is that the
author keeps all rights and no one else has permission to copy, modify or
redistribute the code. That is a statement about the absence of a grant, not a
recommendation.

## First-party code

| Component | Path | Notes |
| --- | --- | --- |
| Tracker core | `Sources/TrackerCore/TrackerCore.cpp`, `Sources/TrackerCore/include/TrackerCore.h` | C++17 behind a C ABI |
| Swift interface | `Sources/SkeletonMotionTracker/Tracker.swift` | Imports only `TrackerCore` (`Tracker.swift:1`) |
| Replay CLI | `Tests/Replay.cpp` | Reads a fixture, asserts expectations |
| Swift test | `Tests/TrackerTests/ReplayTests.swift` | Imports `Foundation`, `SkeletonMotionTracker`, `XCTest` (`ReplayTests.swift:1-3`) |
| Replay fixture | `Tests/TrackerTests/replay.txt` | 19 ticks, hand-set coordinates |
| Evaluation tool | `Tools/TrackerEval/Sources/TrackerEval/*.swift` | macOS CLI, not shipped in an app |
| Build manifests | `Package.swift`, `CMakeLists.txt`, `Tools/TrackerEval/Package.swift` | |

## Third-party components

None. The library and the tool have no third-party source, binary, model or
package dependency.

| Area | What is used | Evidence |
| --- | --- | --- |
| C++ core | `<algorithm>`, `<cmath>`, `<limits>` only | `TrackerCore.cpp:3-5` |
| C header | `<stdbool.h>`, `<stddef.h>`, `<stdint.h>` only | `TrackerCore.h:4-6` |
| Replay CLI | `<algorithm>`, `<fstream>`, `<iostream>`, `<vector>` | `Tests/Replay.cpp:3-6` |
| Swift package | No `dependencies:` entry; targets are local | `Package.swift:1-17` |
| CMake | Links only `tracker-core` | `CMakeLists.txt:4-9` |
| Evaluation tool package | One dependency, the repository root by path | `Tools/TrackerEval/Package.swift:8-16` |
| MediaPipe, TensorFlow, TFLite, Core ML, OpenCV, ONNX | Not present. A search for these names across `Sources`, `Tests` and `Tools` returns nothing. | Repository search |

No model weights are bundled. The only pose model in use is the one inside the
operating system, reached through Vision (`Detector.swift:51`). Whether any
other detector was ever evaluated outside this repository is **unverified**.

## Build tools and toolchain

These are used to build and test. They are not redistributed by this repository,
but their terms matter if you ship binaries built with them.

| Tool | Where it is required | Licence | Status |
| --- | --- | --- | --- |
| CMake 3.16 or newer | `CMakeLists.txt:1` | BSD-3-Clause (CMake project) | Version used locally **unverified** |
| Swift toolchain, swift-tools-version 5.9 | `Package.swift:1`, `Tools/TrackerEval/Package.swift:1` | Apple terms | Exact terms **unverified** |
| C++ standard library | Linked into every binary | Depends on platform and toolchain | **Unverified**; check the toolchain you ship with |
| Xcode | Needed for the evaluation tool and iOS builds | Apple terms | Exact terms **unverified** |

The core uses only standard headers, so the standard library is the one
external runtime the binaries carry. If you distribute a Linux or Windows
build, check the runtime library terms of that toolchain.

## Apple system frameworks

| Framework | Used for | Evidence |
| --- | --- | --- |
| Vision | `VNDetectHumanBodyPoseRequest`, `VNImageRequestHandler` | `Detector.swift:4`, `Detector.swift:102`, `Detector.swift:124` |
| AVFoundation | `AVURLAsset`, `AVAssetReader`, `AVAssetReaderTrackOutput` | `Detector.swift:1`, `Detector.swift:77-95` |
| CoreVideo | Pixel buffer access | `Detector.swift:2`, `Detector.swift:117-120` |
| Foundation | Everything else in the tool | `Detector.swift:3`, `Measure.swift:1`, `main.swift:1`, `Fixture.swift:1` |
| CoreGraphics | `CGAffineTransform` identity check | `Detector.swift:85` |
| XCTest | Test target only | `ReplayTests.swift:3` |

Apple frameworks are not open source. Their use is governed by the Apple
Developer Program License Agreement and the Xcode and Apple SDKs agreement, and
an app that ships them is subject to the App Store Review Guidelines. This
library itself uses none of them; only the evaluation tool and the consumer app
do.

Points to check against the current Apple texts, all **unverified** here:

- Camera permission. The consumer app declares `NSCameraUsageDescription` in
  `ai-trainer-app/AITrainer.xcodeproj/project.pbxproj`. Whether the wording
  satisfies the current review rules is not checked here.
- Privacy. Body pose data from a camera is personal data, and fitness use may
  bring health-data handling into scope. The required privacy policy, App Store
  privacy labels and any consent flow are not audited here.
- Attribution. No attribution is bundled today because there is no third-party
  component to attribute. If one is added, its licence decides what notices
  must ship in the app.

## Data and fixture provenance

| Item | Provenance | Status |
| --- | --- | --- |
| `Tests/TrackerTests/replay.txt` | Coordinates appear hand-set; the repository records no origin | **Unverified**; confirm with the author |
| Videos used with the evaluation tool | None are in the repository | Any clip you record must be cleared for use, including the consent of the people in it |
| Evaluation output | `tracker-eval-out/` is ignored by git (`.gitignore`) | Metrics contain no personal data beyond joint positions; treat a joint stream as personal data anyway |

## Gaps

1. **No licence.** There is no grant for anyone else, including future
   collaborators or a future company.
2. **No copyright line.** Nothing names the rights holder, in the README or in
   the sources.
3. **No SPDX headers.** Automated licence scanners will report the files as
   unknown.
4. **No third-party notices file.** Not needed today; add one when the first
   dependency arrives.
5. **No contributor terms.** No CLA or DCO. Only relevant if you accept outside
   contributions.
6. **No provenance note for the fixture.** See the table above.
7. **Repository visibility unverified.** Public versus private changes what
   "no licence" means in practice.
8. **The consumer repository has no licence either.** `ai-trainer-app` was
   checked read-only and holds no `LICENSE` file.

## Options for the first-party licence

These are options, not a recommendation. The choice is yours; this repository
was not changed.

| Option | What it grants | What it obliges you to do | Trade-off |
| --- | --- | --- | --- |
| Keep it proprietary | Nothing to others; you keep all rights | Add a short copyright line so the owner is named | Simplest. No reuse rights for anyone, including a future employer or acquirer without a separate agreement |
| MIT | Use, copy, modify, distribute, sublicense, sell | Keep the copyright and permission notice in every copy or substantial portion | Short and familiar. No explicit patent grant |
| Apache-2.0 | Same as MIT plus an explicit patent grant and patent retaliation clause | Keep the licence text, state changes, and carry forward any `NOTICE` content | Longer text and more to comply with; friendlier to contributors on patents |
| BSD-3-Clause | Similar to MIT | Keep notices; no use of the names for endorsement | Close to MIT, different wording |
| GPL-3.0 or AGPL-3.0 | Use, modify, share, with the same licence on derivatives | Release derivative source under the same licence | Copyleft reaches the app that links this library. Compatibility with App Store distribution is **unverified** and needs legal advice before you consider it |

Whichever you pick, the mechanical steps are the same: add a `LICENSE` file at
the root, add a one-line copyright and licence statement to `README.md`, and
optionally add SPDX headers to the sources.

## Obligations to expect once a licence exists

- Copies and distributions must carry the licence text and notices. For an iOS
  app this usually means an acknowledgements screen or a bundled notices file.
- Modified versions must be marked as changed under Apache-2.0.
- If you add a dependency, read its licence before shipping: attribution,
  source-availability and patent terms differ per licence, and a copyleft
  dependency can change the obligations of the whole app.
- Apple framework terms and App Store rules apply on top of the code licence.

## How to verify the open items

| Item | How to check |
| --- | --- |
| Repository visibility | Open the repository settings on GitHub, or authenticate `gh` and run `gh repo view jjjooeyyy/skeleton-motion-tracker --json visibility,licenseInfo` |
| Toolchain and standard library terms | Read the licence files shipped with the Swift toolchain and the C++ runtime you build against |
| Apple agreement and review rules | Read the current Apple Developer Program License Agreement, the Xcode and Apple SDKs agreement, and the App Store Review Guidelines on developer.apple.com |
| Fixture provenance | Ask the author of `Tests/TrackerTests/replay.txt` |
| Camera and privacy obligations for the app | Audit `ai-trainer-app` separately; this repository does not cover it |
