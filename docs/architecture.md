# Architecture & Import DAG

## Design Principles

`radoxv/currency` is a pure mechanism library for ISO 4217 currency metadata
lookup and exact monetary quantization. It strictly separates mechanism from
proprietary data policy:

1. **Zero redistributed SIX tables:** Applications supply their own currency
   tables (compiled offline via `tools/compile_currency_table.py` from
   user-supplied SIX ISO 4217 XML or normalized CSV) together with an explicit
   32-byte SHA-256 digest.
2. **Zero floating-point monetary arithmetic:** All quantization delegates to
   `kernels.decimal`'s exact 128-bit integer decimal arithmetic. `tools/check_imports.py`
   rejects `f32`/`f64` tokens in production `.v` files.
3. **Zero automatic FX conversion:** `currency` validates currency metadata and
   minor-unit scales only; cross-currency operations fail closed with
   `err_currency_mismatch`.
4. **Fail-closed temporal validity:** Every table entry uses a strict half-open
   interval `[valid_from, valid_until)` over verified proleptic Gregorian
   `CivilDay` values. Partial dates, missing `valid_from`, and overlapping
   intervals are rejected at load time.

## Dependency Graph (Strictly Acyclic)

```text
radoxv/base (base.errors)
        ▲
        │
radoxv/kernels (kernels.decimal, kernels.bytes)
        ▲
        │
radoxv/currency (currency)
```

Enforced by `python3 tools/check_imports.py`:
- `v.mod` may declare only `https://github.com/radoxv/base` and
  `https://github.com/radoxv/kernels`.
- Production module `currency` may import only `base.errors`,
  `kernels.decimal`, and `kernels.bytes` (zero `vlib` imports, zero `drift_v`
  imports, zero `f32`/`f64` types).

## Table Format (`CURRTBL 1`)

The canonical table wire format is a strict, deterministic, LF-only ASCII text
encoding designed for auditable diffs and zero-allocation parsing:

```text
CURRTBL 1
edition <edition_id>
entries <count>
<CCC> <valid_from> <valid_until|-> <minor_units|NA> <provenance>
...
```

- `edition_id`: `1..128` printable non-whitespace ASCII bytes (`0x21..0x7E`).
- `count`: canonical non-negative base-10 integer checked against `max_entries`
  before allocating entry storage.
- Entry lines: exactly 5 single-space-separated fields, sorted strictly
  ascending by `(CCC, valid_from)` with non-overlapping intervals
  (`prev.valid_until <= cur.valid_from` for identical `CCC`, and no entry after
  an open-ended `-` interval).
- `minor_units`: canonical base-10 `0..18` or exact literal `NA`.
- `provenance`: `1..256` printable non-whitespace ASCII bytes (`0x21..0x7E`).

## Lookup Complexity

Each verified entry stores a precomputed 64-bit sort key:
`sort_key = (u64(currency_key) << 32) | u64(valid_from_ordinal_key)`.
`Registry.lookup(c, day)` executes a single `O(log N)` upper-bound binary
search over the contiguous `[]TableEntry` array, inspecting at most two
adjacent indices to distinguish a match (`EntryView`), `err_outside_validity`,
and `err_unknown_currency` in constant extra memory.
