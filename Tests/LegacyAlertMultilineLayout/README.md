# Legacy multiline alert layout regression

Run `python3 Tests/LegacyAlertMultilineLayout/run.py` on macOS with Xcode.

The harness executes the actual multiline-alert sizing and frame calculations,
plus TextFieldComponent's actual height clamp. It checks that long comments stay
inside the legacy background instead of overlapping the title and following row.
Controls cover short legacy input, the glass layout, optional/small maximum
heights, and long input that requires a bounded scrolling viewport.

This is a host geometry regression, not a device screenshot or keyboard/scroll
interaction test. Dependency objects are reduced to the maximum-height input;
UIKit text measurement is supplied as a measured-height fixture. Production
layout formulas are extracted rather than copied. A full app build remains
necessary to verify integration.
