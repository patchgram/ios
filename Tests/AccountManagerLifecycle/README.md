# AccountManager suspension regressions

Run from the repository root:

```sh
python3 Tests/AccountManagerLifecycle/run.py
python3 Tests/AccountStateStorage/run.py
```

The first runner compiles the actual AccountManager transaction scheduling body, transaction queue
helper, SwiftSignalKit, and cross-process file-lock implementation. It uses temporary synthetic
files. Its fixture replaces the transaction payload (JSON/SQLite/account mutation), so this checks
admission, cancellation, FIFO, fairness and unlock-before-barrier, not the full AccountManager.

It also compiles the production wakeup lifecycle methods with controlled storage-barrier and
application-task boundaries. Checks cover zero accounts, both storage barriers, external wakeup
validation, denied grants, submitted versus launched BG requests, foreground/audio/location rights,
early timer drain, zero-budget renewal, exactly-once completion, and bounded OS expiration cleanup.
Fresh reply/fetch/PushKit event regressions cover reopening an expired window only after a new
grant, both sibling-expiry orders, denied grants, late retired callbacks, and post-grant timing.
Real SwiftSignalKit timers and queues run on macOS. The original scheduling produced seven failures;
the original wakeup methods produced six failures. Separate regressions caught immediate renewal at
the early deadline and skipping cleanup when the remaining-time estimate was zero.

Natural completion drains asynchronously before relinquishing the final execution grant. UIKit OS
expiration waits for raw storage barriers for at most 0.5 seconds, then ends exactly once before
returning. This is a cleanup bound, not a request for more execution time. A transaction stuck on
another process or waiting for the main thread can outlive that bound; an arbitrary hard system
suspension cannot be guaranteed safe. Apple describes the expiry-handler contract in
[UIApplication Background Task Notes](https://developer.apple.com/forums/thread/85066).

These checks do not launch iOS, exercise the actual UIKit/BGTaskScheduler callbacks, or compile the
full app. The full build and device background/foreground, cold background push, upload completion,
and extension-concurrency regressions remain necessary. Existing account-state storage tests cover
the unchanged encryption, migration and multi-process commit logic separately.
