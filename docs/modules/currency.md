# Module `currency`

Import path: `import currency`

Root module providing verified proleptic Gregorian civil dates, SHA-256
verified currency table loading, `O(log N)` half-open interval lookup, and
exact zero-float monetary quantization.

## Constants

- `version = '0.1.0'`
- `table_format_v1 = u16(1)`
- `min_civil_year = i32(1)`, `max_civil_year = i32(9999)`
- `max_edition_len = 128`, `max_provenance_len = 256`
- `digest_len = 32`
- Error codes (`270001..270011`): `err_invalid_day`, `err_invalid_table`,
  `err_digest_mismatch`, `err_limit_exceeded`, `err_uninitialized`,
  `err_unknown_currency`, `err_outside_validity`,
  `err_minor_units_not_applicable`, `err_invalid_rounding`,
  `err_currency_mismatch`, `err_buffer_too_small`.

## Types & Functions

### `CivilDay`
- `is_leap_year(year i32) bool` — exact 4/100/400 proleptic Gregorian rule.
- `days_in_month(year i32, month u8) u8` — `28..31` for valid months, `0` otherwise.
- `new_civil_day(year i32, month u8, day u8) !CivilDay` — validates `0001-01-01..9999-12-31`.
- `parse_civil_day(text string) !CivilDay` — strict 10-byte `YYYY-MM-DD`.
- Methods: `is_valid() bool`, `year() i32`, `month() u8`, `day() u8`,
  `equals(other CivilDay) bool`, `compare(other CivilDay) int`,
  `next_day() !CivilDay`, `prev_day() !CivilDay`,
  `format_into(mut buf []u8) !int`.

### `EntryView`
Non-owning read-only view valid while the owning `Registry` remains alive and
undestroyed.
- Public read-only fields: `currency decimal.Currency`, `valid_from CivilDay`,
  `valid_until CivilDay`, `has_valid_until bool`, `has_minor_units bool`,
  `minor_units u8`, `provenance string`.
- Methods: `is_valid() bool`, `is_open_ended() bool`,
  `contains_day(day CivilDay) bool`.

### `Registry`
Single-owner verified currency table copy. Zero value `Registry{}` is invalid.
- `open_table(data []u8, expected_digest []u8, max_entries int) !Registry` —
  validates `max_entries > 0`, verifies 32-byte SHA-256 digest in constant time
  via `kernels.bytes.sha256`, parses canonical `CURRTBL 1`, enforces sorted
  non-overlapping half-open `[valid_from, valid_until)` intervals, and copies
  table bytes so the caller can drop `data` immediately.
- `(r &Registry) is_valid() bool`
- `(r &Registry) edition() string` — borrowed edition identifier view.
- `(r &Registry) digest() [32]u8` — copy of the verified SHA-256 digest.
- `(r &Registry) entry_count() int`
- `(r &Registry) table_format_version() u16`
- `(r &Registry) lookup(c decimal.Currency, day CivilDay) !EntryView` —
  `O(log N)` binary search returning a borrowed `EntryView`.
- `(mut r Registry) destroy()` — idempotent `-gc none` teardown.

### Quantization
- `quantize(m decimal.Money, e EntryView, mode decimal.RoundingMode) !decimal.Money` —
  rescales `m` to `e.minor_units` using `kernels.decimal.Decimal.round` (zero
  floating point). Rejects uninitialized values, `.unset`/invalid rounding,
  currency mismatch, and `has_minor_units == false` (`N.A.`) entries.

## Offline Table Compiler

Use `tools/compile_currency_table.py` to compile user-supplied SIX ISO 4217 XML
(Table A.1 / A.3) or normalized CSV files into canonical `CURRTBL 1` format and
obtain the 64-character SHA-256 hex digest:

```sh
python3 tools/compile_currency_table.py \
  --input my_currencies.csv \
  --edition my-org-2026-01 \
  --output my_currencies.currtbl \
  --json
```
