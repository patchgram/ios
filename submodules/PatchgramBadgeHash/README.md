# Patchgram public badge hashing

Fixed-parameter Argon2id v19: 8192 KiB, one pass, one lane, 32-byte result.
The 16-byte salt is public. This raises enumeration cost; it is not authorization
and does not prevent testing a known ID against a downloaded feed.

Reference C sources are vendored unchanged from P-H-C/phc-winner-argon2 tag
`20190702`, commit `62358ba2123abd17fccf2a108a301d4b52c01a7c`.
Source: https://github.com/P-H-C/phc-winner-argon2/tree/62358ba2123abd17fccf2a108a301d4b52c01a7c
License: CC0 or Apache-2.0 (upstream full license retained in Vendor/argon2/LICENSE).
Uses portable reference implementation and ARGON2_NO_THREADS. Only the small
fixed-parameter wrapper is exposed to Swift; no server-controlled resource settings.
Built with `-O2` in every configuration: at the `-O0` of `debug_*` one hash takes
20 ms instead of 2.6 (M5). Derived keys are stored per account, see
`docs/patchgram/public-badge-feed.md`.
