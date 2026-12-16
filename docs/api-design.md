# API Design

## Public Surface (`module currency`)

All public symbols live in root module `currency` (`currency.v`):

```v
pub const version = '0.1.0'
pub const table_format_v1 = u16(1)
pub const min_civil_year = i32(1)
pub const max_civil_year = i32(9999)
pub const max_edition_len = 128
pub const max_provenance_len = 256
pub const digest_len = 32

pub struct CivilDay { ... }
pub struct EntryView { ... }
pub struct Registry { ... }

pub fn is_leap_year(year i32) bool
pub fn days_in_month(year i32, month u8) u8
pub fn new_civil_day(year i32, month u8, day u8) !CivilDay
pub fn parse_civil_day(text string) !CivilDay
pub fn open_table(data []u8, expected_digest []u8, max_entries int) !Registry
pub fn (r &Registry) lookup(c decimal.Currency, day CivilDay) !EntryView
pub fn quantize(m decimal.Money, e EntryView, mode decimal.RoundingMode) !decimal.Money
pub fn (mut r Registry) destroy()
```

## Error Codes (`270000..270099`)

Repository allocation: `270000..271999`. Control flow must match numeric error
codes or `base.errors.Code` categories rather than diagnostic text.

| Constant | Code | `base.errors.Code` | Trigger |
| :--- | :---: | :--- | :--- |
| `err_invalid_day` | `270001` | `.invalid_input` | Invalid Gregorian date, malformed `YYYY-MM-DD`, date underflow/overflow, or zero-value `CivilDay{}` |
| `err_invalid_table` | `270002` | `.invalid_input` | Malformed header/body, CRLF, trailing bytes, unknown/partial dates, inverted/empty/overlapping intervals, unsorted entries, invalid scale/currency/provenance |
| `err_digest_mismatch` | `270003` | `.corrupt` | `expected_digest.len != 32` or constant-time SHA-256 mismatch |
| `err_limit_exceeded` | `270004` | `.limit_exceeded` | `max_entries <= 0` or declared table entries exceed `max_entries` |
| `err_uninitialized` | `270005` | `.invalid_input` | Zero-value or destroyed `Registry`, zero-value `EntryView{}`, zero-value `decimal.Currency{}`, or zero-value `decimal.Money{}` |
| `err_unknown_currency` | `270006` | `.not_found` | Valid `[A-Z]{3}` currency absent from this `Registry` |
| `err_outside_validity` | `270007` | `.not_found` | Currency present in `Registry`, but `day` falls outside every `[valid_from, valid_until)` interval (including `day == valid_until`) |
| `err_minor_units_not_applicable` | `270008` | `.unsupported` | `quantize` called on an entry with `has_minor_units == false` (e.g. `NA` metals/funds) |
| `err_invalid_rounding` | `270009` | `.invalid_input` | `mode == .unset` or out-of-range `decimal.RoundingMode` |
| `err_currency_mismatch` | `270010` | `.conflict` | `m.currency()` differs from `e.currency` in `quantize` |
| `err_buffer_too_small` | `270011` | `.invalid_input` | Output buffer shorter than 10 bytes in `CivilDay.format_into` |

Additionally, `quantize` propagates exact arithmetic errors from
`kernels.decimal`: `decimal.err_overflow` (`20704`) on scale-up/rounding
overflow and `decimal.err_inexact` (`20706`) when `.exact` rounding encounters
non-zero dropped fractional digits.

### Design Notes on Grouping & Integrity
- **Error-code grouping:** `currency` deliberately follows the Roadmap error
  taxonomy: `err_digest_mismatch` covers both wrong-length digests (`!= 32`)
  and SHA-256 mismatch; `err_limit_exceeded` covers both `max_entries <= 0` and
  table entries exceeding `max_entries`; `err_invalid_table` covers all wire,
  overlap, ordering, and unknown-coverage rejections; and `err_uninitialized`
  covers zero-value/destroyed handles and altered `EntryView` copies.
- **`EntryView` tamper resistance:** `EntryView` retains private `verified_*`
  fields stamped exclusively by `Registry.lookup`. Even if external V code
  uses struct-update syntax to alter any public policy or metadata field
  (`currency`, `valid_from`, `valid_until` including on open-ended entries,
  `has_valid_until`, `has_minor_units`, `minor_units`, or `provenance`, which
  is identity-checked by pointer and length against the owning `Registry`
  buffer), `is_valid()` detects the divergence in `O(1)` and `quantize()`
  fails closed with `err_uninitialized`.
- **`open_table` allocation safety:** `open_table` copies `data` into private
  owned storage before hashing (so verified bytes equal parsed/stored bytes)
  and rejects declared `entries` exceeding `(body_bytes / 21)` before
  allocating `[]TableEntry`.

## Validation Precedence

- **`open_table(data, expected_digest, max_entries)`:**
  1. `max_entries <= 0` → `err_limit_exceeded`
  2. `expected_digest.len != 32` or SHA-256 mismatch → `err_digest_mismatch`
  3. Declared `entries` exceeds `max_entries` → `err_limit_exceeded`
  4. Header, syntax, dates, ordering, and interval invariants → `err_invalid_table`
- **`Registry.lookup(c, day)`:**
  1. `!r.is_valid()` or `!c.is_valid()` → `err_uninitialized`
  2. `!day.is_valid()` → `err_invalid_day`
  3. Currency absent → `err_unknown_currency`
  4. Day outside all `[valid_from, valid_until)` intervals → `err_outside_validity`
- **`quantize(m, e, mode)`:**
  1. `!m.is_valid()` or `!e.is_valid()` → `err_uninitialized`
  2. Invalid or `.unset` `mode` → `err_invalid_rounding`
  3. `!m.currency().equals(e.currency)` → `err_currency_mismatch`
  4. `!e.has_minor_units` → `err_minor_units_not_applicable`
  5. `decimal.Decimal.round` (`decimal.err_overflow`, `decimal.err_inexact`)
