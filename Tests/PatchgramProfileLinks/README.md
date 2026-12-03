# Profile links

Run on macOS with Swift available:

```sh
python3 Tests/PatchgramProfileLinks/run.py
python3 Tests/PatchgramProfileLinks/publish-json.py
```

The first runner extracts the production Foundation-only URL helpers, share/paste parsing,
and the custom-scheme entity scan. It checks the current `bg`/`patchgram` routes and bot
share link, pasted-code compatibility, sentence punctuation, and existing entity overlaps.
Historical `pg`/`patchgram` schemes stay unsupported as clickable app routes.

The second exercises the service's JSON conversion with the production Appearance Codable
type and a small payload fixture. It checks portable Appearance encoding, v1 null/array
compatibility, and exclusion of local resource data. Full payload sanitization belongs to
the settings-profile tests.

These checks do not replace an iOS build or exercise UIKit navigation.
