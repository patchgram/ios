# Account-manager migration safety

Run on macOS with the Xcode command-line tools:

```sh
python3 Tests/AccountManagerMigrationSafety/run.py
```

The runner locates the repository from its own path, so it also works from another working directory. All generated binaries, databases and lock files stay in temporary directories. No user Keychain or app-container data is read or changed.

The startup fixture executes the production `AccountManagerImpl` index-loading and preparation block with the actual atomic-state encryption/storage implementation. It checks encrypted-only installations, missing keys, corrupt ciphertext, orphaned account directories, legacy account records, existing passcode metadata, fresh installation, and reopening the newly initialized encrypted index. Only a verified fresh installation may authorize secret cleanup.

The passcode fixture compiles the complete production `PasscodeCredentialStore`, cryptography and SwiftSignalKit sources with an in-memory Keychain adapter. It checks byte-exact legacy decomposed Unicode authentication followed by normalized credential verification; importing five failures and locking on the sixth; preventing digest verification during cooldown; retaining the remaining cooldown; idempotent imports after authentication; and preserving the lock across reboot. It configures a real temporary cross-process lock, so nested-lock regressions also fail the execution timeout.

`tests/AccountStateStorage/run.py` independently covers storage write failures and multi-process atomic-state concurrency.
