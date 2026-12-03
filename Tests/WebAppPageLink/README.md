# Mini-app page link regression

Run `python3 Tests/WebAppPageLink/run.py` on macOS with Xcode.

The runner compiles the production Foundation-only page-link resolver. Fixtures
cover current/redirected URLs, the resolved launch URL while loading, unsupported
schemes, embedded credentials, Telegram launch parameters in query/hash routes,
and preservation of ordinary routes, duplicate parameters and percent encoding.

This verifies URL selection and sanitization. It does not exercise WKWebView
navigation, the context-menu renderer or the system clipboard on a device.
