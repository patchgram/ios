# Peer-picker search selection limit

Run `python3 Tests/PeerSelectionSearchLimit/run.py` on macOS with Xcode.

The runner executes the actual search-result selection transaction with input
DTOs. It verifies that an extra result cannot grow a full selection or modify
its peer data, that deselection/replacement still works, and that single-select,
community and forum-container paths retain their behavior.

This does not render the picker or its limit tooltip. Full app compilation and
manual search/selection checks cover that integration separately.
