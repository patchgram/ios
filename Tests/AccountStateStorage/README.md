# Account storage regression checks

Run on macOS with Xcode selected:

```sh
python3 Tests/AccountStateStorage/run.py
```

The runner compiles the actual Foundation/CryptoKit storage implementation and uses temporary,
synthetic data. It never opens the app container, real account databases, or Keychain.

Coverage:

- Wrong/missing keys and damaged ciphertext cannot silently load an old plaintext account list.
- Only absent files are classified as a fresh installation; read errors remain errors.
- Plaintext migration survives reopen and removes the plaintext copy.
- Successful updates, including removals, survive reopen.
- Missing keys and filesystem write failures cannot create a plaintext fallback.
- Existing account directories are recognized when the index is missing.
- Four independent processes commit 160 updates through the real file lock without losing any.

The read regression failed against the original implementation before the fix. Removing the
production lock in a temporary compilation makes the concurrency checks fail.

These checks do not exercise iOS Keychain/Secure Enclave, Postbox, UIKit, or signing. The full
application must also build using the repository's local signing instructions. Device verification
should include a fresh login, repeated relaunches, background/foreground transitions, reboot and
first unlock, and (in a build containing extensions) simultaneous extension use. A fault-injection
build can interrupt login between the authorized Postbox commit and the account-index commit:
the next launch should finish registration of that same account, without allocating a new login.

On an index/key error, the app now preserves storage and asks the user to reopen it. An account
manager transaction cannot report a write failure through its existing `NoError` API, so a runtime
write failure stops the process before publishing account changes. This is data-preserving, not a
new in-process recovery UI. Older application/extension binaries do not participate in the new
file lock; do not use rollback to an older build as a recovery procedure.

Supported migration starts with a readable `atomic-state` (including Telegram 12.9.2) or a valid
`atomic-state.enc`. Missing indexes are never reconstructed automatically from legacy SQL tables,
because those tables may be stale. Ancient pre-atomic-state installations require explicit recovery.
