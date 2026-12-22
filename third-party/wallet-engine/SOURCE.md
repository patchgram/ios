# Where wallet-engine comes from

`wallet-engine/` is a modified copy of [gettele/money](https://github.com/gettele/money) (Wallet Engine, Apache-2.0 or
MIT; both licence texts are kept inside). It is stored as plain files, because the commit upstream Telegram-iOS pins
(`8ea18aa65c5cb3b49440661c06369f914276fe72`) cannot be fetched from there. It was rebuilt from:

1. commit `90df967` of that repository;
2. the Rust changes under `src/` of its commit `88df18f892`, merged in;
3. `patches/raw-key-rotation.patch`.

Files that differ from `90df967`:

- `src/lib.rs`, `src/domain/send.rs`, `src/ton_connect_tlb.rs` (added)
- `src/engine/`: `dns.rs`, `encrypted_comment.rs`, `key_rotation.rs`, `prepare_transfer.rs`, `preview.rs`
- `src/wallet/`: `key_rotation.rs`, `mod.rs`, `private_key.rs`, `transfer.rs`
- `tests/scenarios/wallet_lifecycle.rs`, `tests/support/wallet_lifecycle_scenario.rs`

The upstream `examples/` folder (demo apps) is left out; the build does not use it.
