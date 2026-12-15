# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.1.x` | Yes |

## Reporting a Vulnerability

Do not disclose vulnerabilities in public issues, discussions, or pull requests.
Use one of these private channels:

1. [GitHub Private Vulnerability Reporting](https://github.com/radoxv/currency/security/advisories/new).
2. Email `rad-ox@users.noreply.github.com` with `[SECURITY] currency` in the subject.

Include the affected version, OS and architecture, V version (`v version`),
a minimal reproduction, and the impact and conditions needed to trigger it.

## Security Model and Verification

- **Minimal acyclic dependencies.** Runtime production code imports only
  `base.errors`, `kernels.decimal`, and `kernels.bytes` (enforced by
  `python3 tools/check_imports.py`), with zero floating-point operations on
  monetary paths.
- **Fail-closed table integrity and boundaries.** `open_table` verifies a
  32-byte SHA-256 digest in constant time before parsing, rejects unknown
  historical coverage and overlapping intervals, and enforces explicit
  `max_entries` bounds. `N.A.` minor-unit entries never default to scale `0`.
- **Manual-memory safety.** `make lsan` compiles and runs every test suite and
  example under `-gc none` with ASan, LSan, and UBSan (`0` leaks).
- **Offline verification.** The Makefile exports
  `V_C_ERROR_BUG_REPORT_DISABLED=1` so V compiler checks do not send compile
  snippets externally. `make bridge-provenance` checks the vendored MIT DRIFT V
  bridge against `tools/drift/bridges/drift_v/PROVENANCE.sha256`.
