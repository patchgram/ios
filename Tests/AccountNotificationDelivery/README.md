Run from the repository root:

```sh
python3 Tests/AccountNotificationDelivery/run.py
```

The native Swift harness executes the production `willPresent` callback and the
socket-message/background-push suppression gates extracted from their sources.
It checks disabled/enabled accounts, record IDs versus user IDs, URL notifications,
and completion when the destination or application context is missing.

Reactive operators, account resolution, and platform types are synchronous test
doubles. These checks do not exercise APNs delivery, extension lifecycle, or
notification presentation on a physical device. A device build with extensions
disabled cannot validate the extension gate.
