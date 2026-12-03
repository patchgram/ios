# Editable-row reveal regressions

Run `python3 Tests/LegacyItemListReveal/run.py` from the repository root.

The runner compiles the production separator visibility/state methods, renderer factory,
legacy measure/motion/render/layout/hit-test methods, reveal motion model, and host
full-swipe completion branch. UIKit nodes and transition boundaries are replaced by
frame-recording stand-ins. The gift-cart full-swipe policy is extracted from its actual
override.

Checks cover legacy/modern separator alpha (including the preceding row), renderer
selection, full-height rectangular legacy strips without pill spacing, both reveal
directions, safe insets, partial/open/armed/closed motion, tap boundaries, and full-swipe
selection for ordinary and protected gift rows, starting closed or already open and
including cancelled gestures.

This host test verifies state, geometry and action policy; it does not render UIKit.
