# Cache settings override regression checks

Run from the repository root:

```sh
python3 Tests/CacheStorageSettingsOverrides/run.py
```

The harness compiles the production cache settings models and coding keys with a small PeerId stand-in. It checks legacy settings, Codable round trips, per-field inheritance after global changes, account isolation, and resets that preserve peer exceptions. It does not exercise Postbox subscriptions or disk eviction; those require the full application build and runtime.
