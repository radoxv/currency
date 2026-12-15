# Behaviour Contracts (DRIFT)

`radoxv/currency` uses DRIFT Assurance (schema `0.3`) to bind public behaviour
contracts to executable `-gc none` verification tests and contract-mutation
oracles.

## Artifacts
- **Config:** [`.drift/config.toml`](../.drift/config.toml) (`pack = "core@1"`,
  `proof = "verified"`).
- **Profile:** [`.drift/profiles/currency-api@1.toml`](../.drift/profiles/currency-api@1.toml).
- **Contract:** [`.drift/contracts/currency-core.toml`](../.drift/contracts/currency-core.toml)
  (1 contract / 13 cases covering `CivilDay`, `open_table` digest/bounds/syntax,
  `Registry.lookup` boundaries/unknown/uninitialized, `quantize` scales,
  `N.A.` rejection, policy errors, decimal errors, split conservation, and
  `format_into` buffer atomicity).
- **Bridge & Test:** vendored MIT V bridge in
  `tools/drift/bridges/drift_v/` (checksum-pinned in `PROVENANCE.sha256`) and
  contract test suite in `tools/drift/tests/currency_core_drift_test.v`.

## Commands
```sh
make bridge-provenance   # verify vendored bridge SHA-256 digests
make drift-check         # schema and policy validation
make drift-gate          # fresh bridge run + contract mutant suite + gate --explain
```

Only the repository owner may review (`drift review`) and seal contracts
(`drift approve`). Never hand-edit `[approval]` blocks or `.jsonl` event files.
