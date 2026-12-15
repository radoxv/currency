# Changelog

All notable changes to `radoxv/currency` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## 0.1.0

### Added
- Root module `currency` (`v0.1.0`) with allocated stable error-code range `270000..270099` (`err_invalid_day` through `err_buffer_too_small`).
- Verified proleptic Gregorian `CivilDay` (`0001-01-01..9999-12-31`) with exact 4/100/400 leap rules, `new_civil_day`, `parse_civil_day`, `next_day`, `prev_day`, `format_into`, `compare`, and fail-closed zero value.
- Canonical deterministic `CURRTBL 1` table loader `open_table(data, expected_digest, max_entries) !Registry` with constant-time 32-byte SHA-256 verification via `kernels.bytes.sha256`, deep-copy ownership, edition/digest/format metadata accessors, and fail-closed validation of sorted non-overlapping half-open intervals `[valid_from, valid_until)` and explicit historical coverage.
- `O(log N)` binary-search `Registry.lookup(currency, day) !EntryView` returning non-owning views and distinctly separating `err_uninitialized`, `err_invalid_day`, `err_unknown_currency`, and `err_outside_validity`.
- Zero-float exact `quantize(money, entry, mode) !decimal.Money` backed by `kernels.decimal`, rejecting `N.A.` minor-unit entries with `err_minor_units_not_applicable`, `.unset` rounding with `err_invalid_rounding`, and currency mismatch with `err_currency_mismatch`, while propagating exact overflow and `.exact` inexact errors.
- Offline stdlib-only Python converter `tools/compile_currency_table.py` (with synthetic unit test suite `tools/test_compile_currency_table.py`) for user-supplied SIX ISO 4217 XML (Table A.1/A.3) and normalized CSV tables, with zero redistributed SIX files.
- Unit tests (`currency_test.v`), mathematical law and 500-entry linear-oracle equivalence tests (`currency_laws_test.v`), lookup benchmark (`tools/bench/lookup_bench.v`), runnable example (`examples/basic/main.v`), DRIFT behaviour contract (`currency-core.toml`), and full documentation under `docs/`.
