# Verification Evidence

This document describes what each local and CI gate actually proves — and what
it does not claim.

## What Is Proven
- **Import & zero-float isolation (`make check-imports`):** verifies `v.mod`
  dependencies (`base`, `kernels`), production import allow-list
  (`base.errors`, `kernels.decimal`, `kernels.bytes`), acyclic graph, and
  absence of `f32`/`f64` tokens in production `.v` sources.
- **Documentation & Quick Start parity (`make check-docs`):** verifies version
  parity (`v.mod`, `currency.v`, `.v-version`, `vlint.toml`, `README.md`),
  DRIFT contract/case counts, internal Markdown links/anchors, and compiles the
  README Quick Start snippet under `-W -gc none -check`.
- **Memory & UB safety (`make lsan`):** executes `currency_test.v`,
  `currency_laws_test.v`, and `examples/basic/main.v` under `-gc none` with
  ASan, LSan (`exitcode=23`), and UBSan (`halt_on_error=1`) verifying `0`
  leaks and `0` undefined-behaviour traps on exercised paths.
- **Static policy (`make lint`):** checks all `.v` files and `Makefile` against
  all 72 rules in `vlint.toml` with `--fail-on-warn`.
- **External packaging & consumer isolation (`make ext-probe`, `make package`):**
  compiles and executes an isolated external consumer outside the repository
  tree under both default GC and `-gc none`, and builds a deterministic source
  archive (`currency-0.1.0.tar.gz` + `SHA256SUMS`) free of `.drift/` and test
  artifacts.
- **Contract & mutation oracle (`make drift-gate`, `make bridge-provenance`):**
  verifies vendored bridge checksums, executes all 13 contract cases under
  `-gc none`, and checks contract-mutant discrimination (`0` survived mutants).

## Explicit Claim Limits
- Tests and DRIFT gates verify the synthetic fixtures and invariants in this
  repository; they do **not** certify the accuracy of any third-party ISO 4217
  data file supplied by an application.
- Linux ASan/LSan/UBSan and cross-check builds do not replace running
  Windows-native tests in CI (`windows-latest` matrix job).
- No claim is made for automatic FX conversion, real-time WCET certification,
  or regulatory compliance certification.
