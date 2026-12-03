# App Attest client behavioral regression harness

Run on a Mac with Xcode selected:

```sh
python3 tests/AppAttestClient/run.py
python3 tests/AppAttestClient/run.py --timeouts
```

The optional timeout cases take an additional 30 seconds and exercise the real Apple-preparation watchdog. Other watchdog tests use the production queue's injected scheduling boundary and execute immediately.

The harness compiles the actual production `PatchgramAppAttest.swift`, `PatchgramPremiumManager.swift`, `PatchgramPremiumRequestQueue.swift`, and TelegramCore's `PatchgramPremiumLease.swift`, with warnings treated as errors. It does not rewrite, extract, or mirror their implementations. Temporary dynamic libraries replace DeviceCheck and SwiftSignalKit external boundaries; the network is a controlled URLSession-shaped boundary. The runtime projection boundary invokes the real lease verifier with an ephemeral test signing root. Runtime gates, shared-file authorization, extension revocation and monotonic clock edge cases have their own `tests/PatchgramPremiumLease` harness.

Tests use isolated UserDefaults suites and an injected ephemeral P-256 device key. No user's Keychain identity, production defaults, server, Apple service, or TLS settings are changed. Test replies carry real Ed25519 signatures bound to the original request ID/method/path. Envelope payload assertions decrypt the actual X25519/HKDF/AES-GCM request body. The harness does not replace real-device App Attest validation or the full supported iOS build.

Coverage:

- Legacy key adoption; session-scoped active and pending identities; promotion only after matching acknowledgments; pending activation assertion selection.
- Transient Apple failures, persisted repair and enrollment inputs, invalid-key handling, stale callbacks, missing callbacks, and relaunch.
- Apple-valid/server-mismatched legacy-key recovery; pending repair priority over old valid keys; persisted exponential fresh-key backoff after invalid/conflict; separate verified grant before reset.
- Whole assertion/send/response serialization across request kinds; timeout cancellation and one completion; no network dispatch or grant from late callbacks.
- Refresh coalescing; one fresh nonce/assertion retry for a signed stale-counter 409; no retry loop.
- Actual encrypted repair challenge/repair flow; proof-only recovery; no lease from repair; matching-key acknowledgment before promotion; fresh lease after repair.
- Ambiguous repair acknowledgment, retry after original challenge expiry, signed wrong-key acknowledgment, authenticated conflict cleanup.
- Signed refresh and request-start lease anchoring; unsigned 401 preservation without repair; signed invalid assertion suspension and repair; delayed/expired responses; stale generations after deactivation.
- Natural expiry closes access without emitting explicit revocation, allowing an independently fresh in-flight renewal; explicit deactivation still revokes.
- Prewarming/activation overlap; lost enrollment response recovery through the known challenge; pending-key bound polling; persisted activation resumption; old-session revocation racing replacement activation.

The initial executable tests against the old production App Attest implementation failed on all three targeted defects: prewarming replaced the active key, a transient Apple error deleted it, and an old callback erased a newly installed key. Additional failing behavioral tests exposed and then verified fixes for enrollment retry material, activation resumption after relaunch, and old-session revocation racing replacement activation.
