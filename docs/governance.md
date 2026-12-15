# Governance

## Ownership & Approval Policy
- **Owner / Approver:** `Lukasz Radkiewicz` (declared in `.drift/config.toml`).
- **Contract Approval:** Behaviour contracts in `.drift/contracts/` require
  explicit owner review and `drift approve` before release. No automation or
  agent may approve contracts on behalf of the owner.
- **Trust Roots:** `.github/workflows/`, `.drift/config.toml`, `vlint.toml`,
  `tools/drift/cli-version`, `tools/drift/revision`, and
  `tools/drift/bridges/drift_v/PROVENANCE.sha256` are owner-governed pins.

## Data Licensing Policy (ISO 4217 / SIX)
- `radoxv/currency` redistributes **zero** SIX ISO 4217 XML/CSV tables.
- All fixtures in tests, examples, benchmarks, and docs are synthetic.
- End users convert their own lawfully obtained SIX ISO 4217 XML or internal
  CSV files offline with `tools/compile_currency_table.py` and pin the
  resulting SHA-256 digest in their application configuration.

## Repository Security & Hardening
- Branch/tag rulesets and vulnerability reporting follow the organization
  policy (`tools/harden-github-repo.sh` for maintainers, `.github/SECURITY.md`
  for private disclosure).
