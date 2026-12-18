# Testing

## Suites & Verification Layers

1. **Unit & Lifecycle Tests (`currency_test.v`):**
   - `CivilDay` 4/100/400 leap rules, `parse_civil_day`, `format_into`,
     `next_day`/`prev_day`, and zero-value rejection.
   - `open_table` SHA-256 verification, 1-bit tamper rejection, wrong-length
     digest rejection, deep-copy independence, `max_entries` bounds, empty
     table, and 25 malformed/overlapping/unknown-coverage table fixtures.
   - `Registry.lookup` half-open `[valid_from, valid_until)` boundaries,
     contiguous and gapped multi-era currencies, `err_unknown_currency` on
     valid `[A-Z]{3}` codes absent from the registry, and zero/destroyed
     fail-closed paths.
   - `quantize` across scales `0`, `2`, `3`, `N.A.` rejection, `.unset`
     rounding, currency mismatch, `.exact` inexactness, scale-up overflow, and
     negative `-0.01 / 3` split conservation.
   - Repeated lifecycle + error-teardown + idempotent double `destroy()` LSan
     probe (`vlang/v#33697`, `#32124`).
2. **Mathematical Laws & Oracle Tests (`currency_laws_test.v`):**
   - Calendar bijection/round-trip across 400-year leap boundaries.
   - 500-entry synthetic historical table `O(log N)` binary search vs
     brute-force linear oracle equivalence.
   - Quantization idempotence, ordering, sign symmetry, and `min_i64`.
   - Split conservation across scales `0`/`2`/`3` and `1..11` parts.
   - Exhaustive single-bit flip avalanche across every byte of a table.
3. **Offline Converter Tests (`tools/test_compile_currency_table.py`):**
   - Stdlib `unittest` suite using strictly synthetic CSV and SIX A.1/A.3 XML
     fixtures (determinism, deduplication, conflict rejection, unknown
     historical coverage rejection, overlap rejection, XXE/DOCTYPE rejection,
     `--verify` integrity).
4. **Sanitizer, Lint, External Consumer & DRIFT Gates:**
   - `make lsan`: all `*_test.v` suites and `examples/basic/main.v` compiled
     with `-nocache -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined'`.
   - `make lint`: `vlint` against all 72 rules in `vlint.toml`.
   - `make ext-probe`: isolated external temp-dir consumer under both GC
     default and `-gc none`.
   - `make drift-check` and `make drift-gate`: 13 cases + contract mutants.
   - `make bench`: 500-entry binary search vs linear scan throughput benchmark.

## ThreadSanitizer (`make tsan` / `make check-ci`)

- `make tsan` compiles and executes `currency_test.v currency_laws_test.v` under `-gc none -cc gcc -fsanitize=thread` (with `setarch "$(uname -m)" -R` and `TSAN_OPTIONS=halt_on_error=1:second_deadlock_stack=1`) exercising concurrent `spawn` workers with `0` data races.
- `make check-ci` runs `make check` followed by `make tsan` (matching Linux CI `run_tsan: true`).
