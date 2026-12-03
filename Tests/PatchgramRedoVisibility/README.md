# Redo pane visibility regression

Run from the repository root:

```sh
python3 Tests/PatchgramRedoVisibility/run.py
```

The runner executes the actual profile container's pane-positioning/visibility branch,
Gifts pane/list visibility propagation, new-cell visibility application, and Redo's
playback decisions. UIKit/SceneKit and component storage use lightweight stand-ins;
CoreGraphics supplies actual rectangle intersections. The runner does not build the app.

It covers preloaded neighboring tabs, new cells created while offscreen, partial swipes
from both sides, cancelled swipes, settled selection, app backgrounding, view detachment,
and standalone gift lists. Before the fix, four assertions failed because offscreen
cells remained playing. The full iOS build must still check module integration; this
runner does not measure SceneKit CPU/GPU cost or exercise UIKit lifecycle callbacks.
