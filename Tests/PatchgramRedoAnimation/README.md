# Redo recipe animation regressions

Run on macOS with Xcode command line tools:

```sh
python3 Tests/PatchgramRedoAnimation/run.py
```

The first pass compiles the actual Foundation-only recipe schema and exercises bounded
validation and rest-relative transform values. The second compiles the real SceneKit
scene builder, mesh loader and animation installer with warnings as errors, loading
the bundled Redo OBJ. It checks named targets, outline parenting, degrees-to-radians
conversion, cubic easing, looping and one-shot final-pose retention. Hierarchy checks
cover transform-only groups, forward parent references, composed local transforms,
missing parents and cycles. Envelope checks cover the authored initial pose, rotating
children, root motion, between-sample key peaks, cubic interpolation and unchanged rest
nodes. The camera envelope samples 33 uniform times plus all keys; it is a bounded
estimate rather than an exact continuous swept-volume guarantee.

The lifecycle harness extracts the production reset, playback and removal methods,
using real SceneKit nodes with plain fields standing in for UIKit view state. It checks
that drag resets and repeated visibility updates preserve custom animation players,
background/offscreen playback pauses, legacy models retain their generic loop, and
model removal clears old tracks. It does not render GPU frames, drive real gestures,
or replace the full iOS application build.

Poster regressions also check that deferred rendering uses the authored first pose
without mutating the cached rest model or adding animation players to the poster.
