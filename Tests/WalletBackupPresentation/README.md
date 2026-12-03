# Wallet backup presentation regressions

Run `python3 Tests/WalletBackupPresentation/run.py` from the repository root.
This compiles a macOS fixture using the production presentation helper and the
actual import-screen Paste condition, private-key mode selector and input-field
configuration. UI containers and the wallet state are minimal synthetic stubs.

Checks cover:

- Paste is available for complete private-key backup confirmation; mnemonic
  word challenges keep their existing behavior.
- A known private-key wallet's recovery screen uses one secure-field mode rather
  than routing its backup into twelve mnemonic fields.
- An unrotated key has one copy action; confirmation after rotation only offers
  the complete backup. Separate signing-key export is restricted to viewing.
- Raw address/signing key pairs remain complete and in restoration order.
- Verified address-and-words backups and preflighted new rotations display and
  copy the wallet address with exactly twelve signing words. Unverified canonical
  backups retain the complete original address key plus twelve words.
- Only a fresh `.prepared` rotation may convert canonical recovery data for its
  UI preview. Pending/confirmed candidates retain their original anchor and words;
  the prepared transaction object remains unchanged.
- Resumed pending rotations with two raw keys keep legacy confirmation and
  completion text; their candidate is not presented as a twelve-word backup.
- The external address-and-words backup uses the same secure verification field
  and keeps signing-key-only export separate from backup verification.

The fixtures contain only synthetic values. No wallet RPC, clipboard access,
transaction submission, application build or simulator launch is performed.
These checks do not replace iOS compilation or runtime layout/paste verification.
