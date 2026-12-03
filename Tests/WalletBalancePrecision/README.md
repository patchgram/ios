Run the host regression test with:

```sh
python3 tests/WalletBalancePrecision/run.py
```

The harness compiles the production GRAM formatter, balance precision enum, and
balance-formatting expressions from the wallet card and collapsed navigation
header. It substitutes only the UI container and presentation settings. Both
normal and optimized Swift builds run on the host; no application build or
simulator is involved.

Cases cover balances below the selected precision, exact precision thresholds,
truncation, full precision when disabled, missing/zero balances, large integer
amounts, localized separators, and preservation of small transaction amounts.
Before the fix, ten assertions fail because both balance components expand tiny
values back to nine decimal places.
