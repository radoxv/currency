# Mathematical Laws

All laws below are verified programmatically in `currency_laws_test.v` under
both default GC and `-gc none` ASan/LSan/UBSan (`make lsan`).

## 1. Proleptic Gregorian Calendar Bijection & Total Order
- `is_leap_year(y) ⟺ (y mod 4 = 0) ∧ ((y mod 100 ≠ 0) ∨ (y mod 400 = 0))`.
- Verified exhaustively across every day of a complete 400-year proleptic
  Gregorian cycle (`1600-01-01` through `2000-01-01`, exact mathematical length
  `400 * 365 + 97 = 146,097` days):
  - `d.compare(d.next_day()) == -1` and `d.next_day().compare(d) == 1`.
  - `d.next_day().prev_day().equals(d)`, and walking `prev_day()` 146,097 steps
    returns to `1600-01-01`.
  - `parse_civil_day(format_into(d))` equals `d` on month/leap boundaries.

## 2. Binary Search Equivalence (`O(log N)` vs Linear Oracle)
- For any valid sorted, non-overlapping table `T` (verified on a 500-entry
  synthetic table with 100 currencies × 5 eras including contiguous
  transitions, historical gaps, retired entries, and open-ended entries),
  `Registry.lookup(c, day)` produces the exact same match or exact error
  classification (`err_unknown_currency` vs `err_outside_validity`) as an
  exhaustive linear scan over `T`.

## 3. Half-Open Interval Membership
- An entry `[valid_from, valid_until)` contains `day` if and only if
  `valid_from <= day < valid_until`.
- Contiguous eras `[a, b)` and `[b, c)` assign `b` exclusively to `[b, c)`.
- Retired entries `[a, b)` with no subsequent era reject `day == b` with
  `err_outside_validity`.

## 4. Exact Monetary Quantization Laws
- **Idempotence:** for any valid `m`, `e` (`has_minor_units == true`), and
  valid rounding `mode`,
  `quantize(quantize(m, e, mode), e, .exact) == quantize(m, e, mode)`.
- **Rounding bounds:** `floor <= half_even <= ceiling`.
- **Sign symmetry:**
  - `quantize(-m, e, .half_even) == -quantize(m, e, .half_even)`
  - `quantize(-m, e, .floor) == -quantize(m, e, .ceiling)`
- **Exact `min_i64` handling:** same-scale quantization preserves `min_i64`,
  scale-down succeeds without signed negation UB, and scale-up fails closed
  with `decimal.err_overflow`.

## 5. Exact Split Conservation
- For any quantized `q = quantize(m, e, mode)` across scales `0`, `2`, `3` and
  split count `n >= 1`, `q.split_equal_into(mut parts)` satisfies:
  - `∑ parts[i] == q` exactly (including negative cent splits such as
    `-0.01 / 3 → [-0.01, 0.00, 0.00]`),
  - every part carries `e.currency` and `e.minor_units`,
  - `max(mantissa) - min(mantissa) <= 1`.

## 6. Digest Integrity Avalanche
- Flipping any single bit at any byte position of a valid `CURRTBL 1` table
  fails `open_table` with `err_digest_mismatch`.
