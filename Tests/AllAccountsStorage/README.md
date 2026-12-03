# Storage aggregation regression checks

Run from the repository root:

```sh
python3 Tests/AllAccountsStorage/run.py
```

The harness compiles the production aggregation and account-routing functions with the production storage statistics models. Account contexts and peer/message identities use small stand-ins. It checks duplicate caches, disjoint categories and peers, supplied-account scope, ownership, unchanged inputs, device-space readings, and empty/single inputs.

It also executes the production visibility map body against successive account/settings snapshots: hidden accounts are excluded, the current hidden account remains accessible, changing the live primary removes the previously current hidden account, and a missing primary is inserted. The actual production collector runs with synchronous Signal stand-ins that record which accounts' statistics are requested, verifying that filtered accounts are never read. This does not exercise real asynchronous subscriptions or the UI.
