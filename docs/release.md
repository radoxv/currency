# Release Checklist

1. Confirm pinned toolchain and analyzer baselines (`.v-version`,
   `tools/v-commit`, `vlint.toml`, `tools/drift/cli-version`,
   `tools/drift/revision`) and version parity across `v.mod`, `currency.v`, and
   `CHANGELOG.md`.
2. Run the full local verification gate (`make check`), offline converter tests
   (`make test-tools`), Windows compile check, and `make package` (confirming
   only `currency-<version>.tar.gz` and `SHA256SUMS` are produced with zero
   `.drift/` files inside the archive).
3. Ensure the owner has explicitly reviewed (`drift review`) and approved
   (`drift approve`) `.drift/config.toml` and `.drift/contracts/currency-core.toml`
   so `make drift-gate` exits green.
4. Confirm zero proprietary SIX ISO 4217 files exist anywhere in the repository
   or release archive.
5. Wait for full GitHub Actions CI (`ci-gate` green across Linux and Windows)
   on `main` before creating the signed release tag `v<version>`.
