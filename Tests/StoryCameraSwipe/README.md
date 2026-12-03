# Story-camera swipe regression

Run `python3 Tests/StoryCameraSwipe/run.py` on macOS with Xcode.

The harness extracts the actual chat-list gesture availability gate and common
camera-opening predicate. Input DTOs supply layout, folder selection, posting
availability, active-call state and gesture direction. It checks that disabling
the story swipe blocks camera start while retaining folder-switch gestures,
including the multiple-folder path that previously reached the unchecked began
branch. Availability controls keep the existing restrictions intact.

This is a decision-logic regression, not a physical gesture/camera interaction
test. Manual camera buttons and transition cleanup are outside the changed code.
