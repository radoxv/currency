# Ownership & Lifetime (`-gc none`)

`radoxv/currency` is verified for both default GC and `-gc none` (`0` leaks
under Linux ASan/LSan/UBSan via `make lsan`).

## Ownership Matrix

| Type / Return Value | Category | Lifetime & Teardown |
| :--- | :--- | :--- |
| `CivilDay` | Value type (`0` heap allocs) | Copy freely; no `destroy()` |
| `Registry` | Single-owner heap handle | Deep-copies input `data` during `open_table`; caller may mutate/free `data` and `expected_digest` immediately after `open_table` returns. Release via idempotent `reg.destroy()`. Never destroy shallow copies of `Registry`. |
| `EntryView` | Borrowed non-owning view | No `destroy()`. Its `provenance` string borrows directly from `Registry`'s owned raw buffer (`0` heap allocs on `lookup`). Valid only while the owning `Registry` remains alive and undestroyed. |
| `Registry.edition()` | Borrowed `string` view | Borrows directly from `Registry`'s owned raw buffer (`0` heap allocs). Must not be freed and must not be read after `reg.destroy()`. |
| `Registry.digest()` | Value `[32]u8` copy | Stack value (`0` heap allocs). |
| Returned `IError` | Owned `base.errors.StructuredError` | Release via `errors.destroy_error(err)` under `-gc none` (all module errors use static literal messages via `errors.new_literal`). |

## Internal Handle Design & V 0.5.3 Pitfalls

- `Registry` holds a single private pointer `state &RegistryState` initialized
  to `nil`. Wrapping the `[32]u8` digest and owned buffers inside
  `RegistryState` ensures:
  - Zero-value `Registry{}` is unambiguously invalid (`state == nil`).
  - `destroy()` is strictly idempotent (`entries.free()`, `raw.free()`,
    `free(state)`, `state = nil`).
  - No `[32]u8` fixed-array `memdup` receiver promotion occurs under V 0.5.3
    `-gc none` (`vlang/v#33697`).
- `open_table` guards multi-step initialization with
  `mut ok := false; defer { if !ok { ... } }` so every error return after
  allocating `raw`/`entries` frees both buffers cleanly with `0` leaked bytes.
- `EntryView` embeds `decimal.Currency` (`[3]u8`) and a borrowed `provenance`
  string view; `currency_test.v` explicitly exercises `lookup` + `EntryView` +
  `Registry.digest()` + error teardown + double `destroy()` loops under
  `make lsan` to verify `0` leaks against V 0.5.3 escape analysis
  (`vlang/v#32124`, `#33697`).

## Concurrency

- After `open_table` returns, `Registry` is completely immutable until
  `destroy()`. Concurrent read-only `lookup`, `edition`, `digest`,
  `entry_count`, and `table_format_version` calls from multiple threads are
  safe provided `destroy()` is synchronized strictly after all readers finish
  and all borrowed views (`EntryView`, `edition()`) have ended.
