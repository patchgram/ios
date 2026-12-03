Run `sh Tests/RoundVideoStabilization/run.sh` on macOS.

The harness exercises the production format selector using synthetic camera capabilities:
stable versus unstable formats, 60/30/high-speed frame-rate ranges, preferred 4:3 framing,
the 1280x960 preferred budget and 1920x1440 upper bound, and MultiCam compatibility.
These fixtures are not a measured iPhone 15 format inventory.

Round capture first prefers a format that supports Standard stabilization at the requested
rate. It retains the existing capture fallback if none is available. Non-round format
selection is unchanged. Stabilization is requested after FPS and zoom configuration;
Camera logs observe the actual connection mode after activation and camera changes.

Device verification: rear 1x, Force 60 FPS on/off, with and without Low Power Mode, then
switch front/back and check Force x0.5. Compare `Round stabilization` active mode and FPS
with the resulting recording. An active mode of 0 means off; 1 means Standard.
