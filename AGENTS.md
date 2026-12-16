# AGENTS.md — radoxv/currency

Explicit-policy ISO 4217 currency registry and exact monetary quantization for
V 0.5.3 (`currency.v`). Depends strictly on `radoxv/base` (`base.errors`) and
`radoxv/kernels` (`kernels.decimal`, `kernels.bytes`). Supports default GC and
`-gc none` (`0` leaks under ASan/LSan/UBSan).

## Progressive reading (do NOT bulk-read `docs/` or all contracts)
- **Public API change:** read `docs/api-design.md` and `docs/modules/currency.md`.
- **Memory (`-gc none`) or lifetime:** read `docs/ownership-lifetime.md`.
- **Behaviour change on covered code:** read `.drift/contracts/currency-core.toml` and follow the DRIFT skill.
- **V compiler or `vlib` bugs:** follow the [upstream V guide](https://github.com/radoxv/.github/blob/main/docs/upstream-v.md).

## Hard invariants
- **Minimal acyclic imports & zero float:** production code imports only `base.errors`, `kernels.decimal`, and `kernels.bytes`, with zero `f32`/`f64` types (`make check-imports`).
- **Mechanism only:** never commit or redistribute proprietary SIX ISO 4217 files; tests and examples use strictly synthetic tables.
- **Error code range:** keep all local error codes inside `270000..271999` (`currency` root `270000..270099`).
- **Fail-closed semantics:** verify 32-byte SHA-256 digests in constant time before parsing; reject unknown/partial historical dates, overlaps, `.unset` rounding, and `N.A.` minor-unit quantization (never default `N.A.` to scale `0`).
- **Manual-memory safety (`-gc none`):** `Registry` releases heap buffers via idempotent `destroy()`; `EntryView` and `Registry.edition()` are borrowed views valid only while `Registry` lives; release `IError` via `errors.destroy_error(err)`; set `V_C_ERROR_BUG_REPORT_DISABLED=1`.
- **Honest evidence & human ownership:** verify completion and release claims against explicit evidence ([Assertide](https://github.com/rad-ox/assertide)); never weaken checks/oracles, fabricate receipts, or run `drift approve` / edit trust roots or workflows without explicit owner approval.
- **PR hygiene:** update `CHANGELOG.md` under `## [Unreleased]` for code/build/contract PRs (or apply `skip-changelog`).

## Verification commands
- Targeted: `make check-imports`, `make check-docs`, `make fmt`, `make vet`, `make test`, `make test-tools`, `make lsan`, `make lint`, `make ext-probe`
- Full gate: `make check` (includes `drift-check`, `drift-gate` with mutants, and `bridge-provenance`)
