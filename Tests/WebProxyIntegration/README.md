# Web proxy integration regression checks

Run `python3 Tests/WebProxyIntegration/run.py` on macOS with Xcode command-line tools. Paths resolve from the runner; generated files stay in a temporary directory. No proxy, account or Keychain is contacted.

The runner executes the existing upstream configuration/capability/path, framing/control, demand-lease and send-batching suites against their production sources. Additional tests execute the production lifecycle recovery state: brief background transitions preserve streams, long suspensions recover once, and network changes recover on foreground without starting a background carrier.

Cross-module assertions also require a single upstream transport, the matching view host, missing-record guards for authorized and unauthorized accounts, and demand-gated recovery. These checks do not replace the full app build or device checks of actual WebKit/network suspension.
