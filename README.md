# currency

[![CI](https://img.shields.io/github/actions/workflow/status/radoxv/currency/ci.yml?branch=main&label=CI&style=flat-square)](https://github.com/radoxv/currency/actions/workflows/ci.yml)
![V 0.5.3](https://img.shields.io/badge/V-0.5.3-5D87BF?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-455A64?style=flat-square)](LICENSE)
[![Sponsor](https://img.shields.io/badge/sponsor-rad--ox-EA4AAA?style=flat-square&logo=githubsponsors)](https://github.com/sponsors/rad-ox)

Explicit-policy ISO 4217 currency registry and exact monetary quantization for
V: SHA-256 verified currency tables, half-open validity intervals
`[valid_from, valid_until)`, fail-closed handling of `N.A.` minor units, and
zero-float quantization backed by `radoxv/kernels`.

- **Minimal acyclic dependencies:** runtime production code depends only on `radoxv/base` (`base.errors`) and `radoxv/kernels` (`kernels.decimal`, `kernels.bytes`), built on V 0.5.3 with zero floating-point types on monetary paths.
- **Mechanism without redistributed proprietary data:** ships pure table-loading and quantization mechanics in the library plus a repository-local offline Python converter (`tools/compile_currency_table.py`, available in git clones; not bundled in the minimal library source tarball) for user-supplied SIX ISO 4217 XML (Table A.1/A.3) or normalized CSV files; zero proprietary SIX tables are redistributed.
- **Fail-closed boundaries:** verifies 32-byte SHA-256 digests in constant time before parsing, rejects unknown historical coverage and overlapping intervals, separates unknown currencies from retired/out-of-range dates, and never defaults `N.A.` entries to scale `0`.
- **Default GC and `-gc none`:** `Registry` owns a deep copy of the verified table and releases it via idempotent `destroy()`; Linux CI checks `0` leaks under ASan/LSan/UBSan.

## Installation

Add `radoxv/currency` (with its acyclic dependencies) to your `v.mod`:

```v
Module {
	name: 'my_app'
	version: '0.1.0'
	dependencies: [
		'https://github.com/radoxv/base',
		'https://github.com/radoxv/kernels',
		'https://github.com/radoxv/currency',
	]
}
```

Or install into `VMODULES`:

```sh
v install https://github.com/radoxv/currency
```

Pinned CI dependency versions live in [`.github/workflows/ci.yml`](.github/workflows/ci.yml).
For verified multi-module installation from pinned release tarballs, see the
[organization distribution guide](https://github.com/radoxv/.github/blob/main/README.md#ecosystem-bill-of-materials-bom-and-clean-room-smoke-test).

## Quick Start

Load a SHA-256 verified table, look up an active currency on a verified
proleptic Gregorian `CivilDay`, quantize a `decimal.Money` amount, and split it
with exact conservation:

```v
module main

import base.errors
import currency
import kernels.bytes as kbytes
import kernels.decimal

fn run() ! {
	table_text := 'CURRTBL 1\nedition synthetic-qs-2026\nentries 3\nEUR 1999-01-01 - 2 synthetic:eu\nJPY 1953-01-01 - 0 synthetic:jp\nXAU 1978-01-01 - NA synthetic:metal\n'
	mut data := []u8{len: table_text.len, cap: table_text.len}
	defer {
		unsafe { data.free() }
	}
	for i in 0 .. table_text.len {
		data[i] = table_text[i]
	}

	dig := kbytes.sha256(data)
	mut expected := []u8{len: currency.digest_len, cap: currency.digest_len}
	defer {
		unsafe { expected.free() }
	}
	for i in 0 .. currency.digest_len {
		expected[i] = dig[i]
	}

	mut reg := currency.open_table(data, expected, 64)!
	defer {
		reg.destroy()
	}

	day := currency.new_civil_day(2026, 6, 15)!
	eur := decimal.new_currency('EUR')!
	entry := reg.lookup(eur, day)!

	raw := decimal.new_money(decimal.parse('12.345')!, eur)!
	quantized := currency.quantize(raw, entry, .half_even)!
	assert quantized.amount().mantissa() == 1234 && quantized.amount().scale() == 2

	mut parts := []decimal.Money{len: 3}
	defer {
		unsafe { parts.free() }
	}
	quantized.split_equal_into(mut parts)!
	assert parts[0].amount().mantissa() + parts[1].amount().mantissa() +
		parts[2].amount().mantissa() == 1234
}

fn main() {
	run() or {
		msg := errors.format_safe(err)
		errors.destroy_error(err)
		eprintln(msg)
		unsafe { msg.free() }
		exit(1)
	}
}
```

Runnable examples verified with `0` leaks under `-gc none` (`make lsan`):
- [`examples/basic/main.v`](examples/basic/main.v) — verified table loading, lookup across scales `0`/`2`/`3`/`NA`, quantization, and exact split conservation.
- [`examples/multi_era/main.v`](examples/multi_era/main.v) — updating a synthetic currency table across two editions with two half-open validity eras `[valid_from, valid_until)` and a fail-closed retirement gap for the same currency code.

## Modules

Root module `currency.v` (`import currency`) exposes the complete public API:

| Module | Import | Summary |
| :--- | :--- | :--- |
| [`currency`](docs/modules/currency.md) | `import currency` | `CivilDay`, `EntryView`, `Registry`, `open_table`, `Registry.lookup` (`O(log N)`), `quantize`, edition/digest metadata, and stable error codes `270001..270011` |

Offline table compiler (stdlib-only Python 3, mechanism-only, repository tool outside the library release tarball):
- [`tools/compile_currency_table.py`](tools/compile_currency_table.py) — compiles user-supplied SIX ISO 4217 XML (Table A.1/A.3) or normalized CSV into deterministic `CURRTBL 1` bytes and prints its SHA-256 digest.

## Documentation

- [Architecture & Import DAG](docs/architecture.md) · [API Design](docs/api-design.md) · [Module Specification (`currency`)](docs/modules/currency.md)
- [Ownership & Lifetime (`-gc none`)](docs/ownership-lifetime.md) · [Mathematical Laws](docs/laws.md)
- [Behaviour Contracts (DRIFT)](docs/contract.md) · [Testing](docs/testing.md) · [Governance](docs/governance.md) · [Evidence](docs/evidence.md) · [Release Checklist](docs/release.md)

## Verification & Development

Toolchain and analyzer pins live in [`.v-version`](.v-version),
[`tools/v-commit`](tools/v-commit), [`vlint.toml`](vlint.toml) (policy schema v2),
[`tools/drift/cli-version`](tools/drift/cli-version), and
[`tools/drift/revision`](tools/drift/revision) (1 contract / 13 cases).

```sh
V_C_ERROR_BUG_REPORT_DISABLED=1 make check   # full local verification gate
make package                                  # reproducible source archive and SHA256SUMS in .build/dist
```

<details>
<summary>Individual verification targets</summary>

```sh
make check-imports     # enforce strict runtime import allow-list and zero-float rule
make check-docs        # version parity, Markdown links, DRIFT counts, Quick Start check
make ext-probe         # isolated external VMODULES consumer build (GC default and -gc none)
make fmt               # verify V formatting
make vet               # reject any v vet diagnostic
make test              # run unit/law test suites + examples (GC default)
make test-tools        # run offline Python table compiler unit tests (synthetic fixtures)
make lsan              # run suites + examples under -gc none + ASan/LSan/UBSan
make tsan              # run concurrent suites under -gc none + GCC ThreadSanitizer
make check-ci          # full local verification gate + ThreadSanitizer
make lint              # run vlint against vlint.toml
make bench             # 500-entry O(log N) binary search vs linear scan benchmark
make drift-check       # validate .drift/ config, profile, and contract
make drift-gate        # run bridge suite + contract mutants + drift gate
make bridge-provenance # verify SHA-256 digests of vendored tools/drift/bridges/drift_v
```

</details>

Shared CI in [`radoxv/.github`](https://github.com/radoxv/.github) runs fast
docs checks on Markdown-only PRs and Linux/Windows tests, `ext-probe`, `lsan`,
`vlint`, DRIFT schema validation, and `bridge-provenance` on code PRs.
The mutation-backed DRIFT gate runs locally and on protected releases.

## Community & Support

- [Contributing](https://github.com/radoxv/.github/blob/main/CONTRIBUTING.md) · [Code of Conduct](https://github.com/radoxv/.github/blob/main/CODE_OF_CONDUCT.md)
- [Support](https://github.com/radoxv/.github/blob/main/SUPPORT.md) · [Security reporting](.github/SECURITY.md) · [Changelog](CHANGELOG.md)
- Sponsor development on GitHub Sponsors: [rad-ox](https://github.com/sponsors/rad-ox)

## License

MIT — see [`LICENSE`](LICENSE).
