# Patchgram local crash capture

Restores the local crash reporting flow removed in `d60ef95779`. The SettingsUI
archive and list derive from that commit's parent; the unsafe Swift fatal-signal
writer is replaced with this native collector.

Reports contain fatal signal/code/address and time; the interrupted thread's
registers (including ARM64 exception and SIMD state); best-effort states and
frame-pointer stacks of other threads; raw and PAC-stripped code addresses;
image-relative offsets and unslid addresses; all tracked image UUIDs, executable
ranges and ASLR slides; app/build/OS/device details; and the last pre-crash memory,
main-thread heartbeat, lifecycle and thermal sample.

No network transport, account identifiers, MTProto logs, general application logs,
stdout or stderr capture are connected to this reporter. The restored Settings →
Crash Logs screen exports or deletes local files. Confirmed reports are kept until manually deleted and archived in Application Support/patchgram-crash-archive-v2. Pending sessions
have separate files in patchgram-crash-pending. Both directories are excluded from
backup. Reports are archived on the next launch, before installing the recorder.
Unconfirmed terminations are not presented as crashes. The new archive does not
reuse legacy reports that could contain network logs.

Signal capture uses a preopened descriptor, fixed storage and bounded kernel
memory reads rather than Swift, Foundation or symbol lookup. Mach APIs are best
effort and do not carry a POSIX async-signal-safety guarantee. Other threads are
not suspended and their snapshots are explicitly non-atomic. Limits: 512 thread
snapshots, 128 frame records per thread and 2048 image records; truncation/read
failures are recorded. Frame-pointer unwinding cannot recover every optimized or
corrupted frame. The alternate signal stack protects only the installing thread.
SIGKILL, jetsam, watchdog and some stack-corruption cases cannot be caught. The
previous Objective-C exception handler is chained and fatal signals are re-raised
with their default disposition so the system can produce its own crash report.

For symbolication, keep the exact build's binaries/dSYMs. Match the report's image
UUID against `dwarfdump --uuid`, then use `atos -arch arm64 -o <DWARF binary>
-l <image load address> <frame address>`. Different builds' symbols are not
interchangeable. See Tests/PatchgramCrashCapture for isolated host crash tests.
