# Changelog

All notable changes to `radoxv/currency` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

- Add a fail-closed Linux CI gate requiring 90% line coverage in `currency.v`.

## 0.1.2

- **Examples:** keep the basic and multi-era demo checks active in `-prod` builds and report failures through the existing error cleanup path.
- **Tooling:** adopt the complete 96-rule `gc-none-v053` lint configuration, pin DRIFT 0.19.0, and update the reusable CI and release workflows to v1.0.11 with `radoxv/base` pinned to `v0.4.1`.
- **Examples (`examples/multi_era/main.v`, `README.md`):** add runnable `-gc none` LSan-verified example showing table edition updates across two validity eras `[from, until)` and a fail-closed gap under the same currency code.
- **Tooling (`vlint.toml`):** enable `vlint 0.3.6` rules `mem-spawn-stack-addr-leak = "error"` (`vlang/v#35004`) and `mem-uninit-voidptr-hazard = "warn"` (76/76 rules).
- **CI & Concurrency (`currency_test.v`, `Makefile`, `.github/workflows/ci.yml`, `docs/testing.md`, `README.md`):** add multi-threaded `spawn` ThreadSanitizer tests under `-gc none`, add `make tsan` and `make check-ci`, and enable `run_tsan: true` in CI.

## 0.1.1
### Fixed
- Hardened `EntryView.is_valid()` to detect struct-update tampering of `valid_until` on open-ended entries (`has_valid_until == false`) and `provenance` metadata (in addition to currency, validity bounds, and minor-unit fields), ensuring all tampered views fail closed with `err_uninitialized`.
- Added defensive `max_entries < 0` guard in `parse_entry_count`.
- Fixed `tools/compile_currency_table.py` to treat an explicit empty `--active-valid-from ""` as provided (failing closed instead of silently falling back to `--use-published-as-valid-from`) and switched `--verify` digest comparison to `hmac.compare_digest`.

### Changed
- Added `-fno-lto` alongside `-ffp-contract=off` on the `Makefile` `bench` target (`v -prod`), avoiding cross-TU LTO overhead on V's monolithic C output and clearing advisory `build-prod-lto-perf`.
- Added the `Assertide` evidence link to `AGENTS.md`.
- Expanded regression and mathematical law tests for all 7 `EntryView` public-field tamper paths (including same-length and cloned `provenance` and external consumer `ext-probe` coverage), all 7 rounding modes on negative amounts and exact midpoints, `min_i64`/`max_i64` overflow and split-conservation boundaries, division-by-zero rejection, multi-currency mismatch isolation, and `CivilDay`/`open_table` edge cases.

## 0.1.0

### Added
- Root module `currency` (`v0.1.0`) with allocated stable error-code range `270000..270099` (`err_invalid_day` through `err_buffer_too_small`).
- Verified proleptic Gregorian `CivilDay` (`0001-01-01..9999-12-31`) with exact 4/100/400 leap rules, `new_civil_day`, `parse_civil_day`, `next_day`, `prev_day`, `format_into`, `compare`, and fail-closed zero value.
- Canonical deterministic `CURRTBL 1` table loader `open_table(data, expected_digest, max_entries) !Registry` with constant-time 32-byte SHA-256 verification via `kernels.bytes.sha256`, deep-copy ownership, edition/digest/format metadata accessors, and fail-closed validation of sorted non-overlapping half-open intervals `[valid_from, valid_until)` and explicit historical coverage.
- `O(log N)` binary-search `Registry.lookup(currency, day) !EntryView` returning non-owning views and distinctly separating `err_uninitialized`, `err_invalid_day`, `err_unknown_currency`, and `err_outside_validity`.
- Zero-float exact `quantize(money, entry, mode) !decimal.Money` backed by `kernels.decimal`, rejecting `N.A.` minor-unit entries with `err_minor_units_not_applicable`, `.unset` rounding with `err_invalid_rounding`, and currency mismatch with `err_currency_mismatch`, while propagating exact overflow and `.exact` inexact errors.
- Offline stdlib-only Python converter `tools/compile_currency_table.py` (with synthetic unit test suite `tools/test_compile_currency_table.py`) for user-supplied SIX ISO 4217 XML (Table A.1/A.3) and normalized CSV tables, with zero redistributed SIX files.
- Unit tests (`currency_test.v`), mathematical law and 500-entry linear-oracle equivalence tests (`currency_laws_test.v`), lookup benchmark (`tools/bench/lookup_bench.v`), runnable example (`examples/basic/main.v`), DRIFT behaviour contract (`currency-core.toml`), and full documentation under `docs/`.
