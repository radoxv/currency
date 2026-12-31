SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
export V_C_ERROR_BUG_REPORT_DISABLED := 1

# Verified compiler baseline is pinned in .v-version and tools/v-commit.
# If bootstrapping a local compiler archive under .toolchain/v, verify its
# SHA-256 before extraction and remove .toolchain/v/AGENTS.md after unzipping.
V ?= $(or $(wildcard .toolchain/v/v),$(shell command -v v))
VLINT ?= $(shell command -v vlint)
DRIFT ?= $(shell command -v drift)
VERSION := $(shell sed -n "s/^[[:space:]]*version: '\(.*\)'[[:space:]]*$$/\1/p" v.mod)
EPOCH := $(shell git log -1 --format=%ct 2>/dev/null || date +%s)
OUT ?= .build/dist
BIN ?=
FMT_TARGETS := $(wildcard *.v) examples
VMOD_ROOT := $(CURDIR)/.build/vmodules
VMODULES_PATH := $(VMOD_ROOT):$(shell dirname '$(CURDIR)'):$(HOME)/.vmodules

.PHONY: vmod-shim test test-tools coverage fmt vet lsan tsan check-ci lint check-imports check-docs ext-probe bench drift-check drift-gate bridge-provenance check package clean

vmod-shim:
	@mkdir -p '$(VMOD_ROOT)'
	@ln -sfn '$(CURDIR)' '$(VMOD_ROOT)/currency'

test: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/test.py

coverage: vmod-shim
	rm -rf -- .build/cover
	mkdir -p .build/cover
	VMODULES='$(VMODULES_PATH)' '$(V)' -coverage .build/cover test $(wildcard *_test.v)
	'$(V)' cover --json .build/cover/report.json .build/cover
	@path=$$(realpath -e -- currency.v); \
	python3 tools/check_v_coverage.py .build/cover/report.json --fail-under 90 --expect "$$path"

test-tools:
	python3 -m unittest tools/test_compile_currency_table.py

fmt:
	'$(V)' fmt -verify $(FMT_TARGETS)

vet: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/test.py --vet

# Compile and run every test binary AND public example directly under
# -gc none + ASan/LSan/UBSan to verify 0 leaks without instrumenting vtest.
lsan: vmod-shim
	@mkdir -p .build/lsan
	@mapfile -t test_files < <(find . -maxdepth 2 \( -name '*_test.v' \) ! -path './tools/*' ! -path './.build/*' ! -path './.vendor/*' | sed 's|^\./||' | sort); \
	if [ "$${#test_files[@]}" -eq 0 ]; then echo "no *_test.v files found" >&2; exit 1; fi; \
	for f in "$${test_files[@]}"; do \
		slug="$${f%.v}"; \
		slug="$${slug//\//_}"; \
		out=".build/lsan/$$slug"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$f"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out"; \
	done
	@shopt -s nullglob; examples=(examples/*/main.v); \
	if [ "$${#examples[@]}" -eq 0 ]; then echo "no examples/*/main.v files found" >&2; exit 1; fi; \
	for f in "$${examples[@]}"; do \
		dir="$${f%/main.v}"; \
		out=".build/lsan/$${dir//\//_}"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$dir"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out" >/dev/null; \
	done


TSAN_TESTS := currency_test.v currency_laws_test.v

tsan: vmod-shim
	@mkdir -p .build/tsan
	@for f in $(TSAN_TESTS); do \
		slug="$${f%.v}"; \
		out=".build/tsan/$${slug//\//_}"; \
		echo "[tsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O1 -g -fno-omit-frame-pointer -fsanitize=thread' -o "$$out" "$$f"; \
		TSAN_OPTIONS=halt_on_error=1:second_deadlock_stack=1 setarch "$$(uname -m)" -R "$$out"; \
	done

# Verify an isolated external VMODULES consumer can import and run currency
# under both GC default and -gc none without relying on repository ancestry,
# including external EntryView struct-update rejection.
ext-probe: vmod-shim
	@tmp="$$(mktemp -d "$${TMPDIR:-/tmp}/currency-ext-probe.XXXXXX")"; \
	trap 'rm -rf "$$tmp"' EXIT; \
	printf "Module { name: 'ext_probe' }\n" > "$$tmp/v.mod"; \
	printf 'module main\nimport base.errors\nimport currency\nimport kernels.bytes as kbytes\nimport kernels.decimal\nfn assert_uninit(m decimal.Money, e currency.EntryView) ! {\n\tassert !e.is_valid()\n\tif _ := currency.quantize(m, e, .half_even) {\n\t\treturn error(\x27altered EntryView must fail closed\x27)\n\t} else {\n\t\tassert errors.code_of(err) == currency.err_uninitialized\n\t\terrors.destroy_error(err)\n\t}\n}\nfn probe() ! {\n\tassert currency.version == \x27$(VERSION)\x27\n\ttable_str := \x27CURRTBL 1\\nedition ext-probe-1\\nentries 2\\nEUR 1999-01-01 - 2 synthetic:eu\\nXAU 1978-01-01 - NA synthetic:metal\\n\x27\n\tmut raw := []u8{len: table_str.len, cap: table_str.len}\n\tdefer { unsafe { raw.free() } }\n\tfor i in 0 .. table_str.len { raw[i] = table_str[i] }\n\tdig := kbytes.sha256(raw)\n\tmut dig_slice := []u8{len: 32, cap: 32}\n\tdefer { unsafe { dig_slice.free() } }\n\tfor i in 0 .. 32 { dig_slice[i] = dig[i] }\n\tmut reg := currency.open_table(raw, dig_slice, 16)!\n\tdefer { reg.destroy() }\n\tassert reg.entry_count() == 2\n\tassert reg.table_format_version() == currency.table_format_v1\n\tassert reg.edition() == \x27ext-probe-1\x27\n\teur := decimal.new_currency(\x27EUR\x27)!\n\txau := decimal.new_currency(\x27XAU\x27)!\n\tday := currency.new_civil_day(2026, 6, 15)!\n\tentry := reg.lookup(eur, day)!\n\txau_entry := reg.lookup(xau, day)!\n\tamt := decimal.parse(\x2712.345\x27)!\n\tm := decimal.new_money(amt, eur)!\n\tmx := decimal.new_money(amt, xau)!\n\tq := currency.quantize(m, entry, .half_even)!\n\tassert q.amount().mantissa() == 1234 && q.amount().scale() == 2\n\tassert_uninit(mx, currency.EntryView{ ...xau_entry, has_minor_units: true, minor_units: 0 })!\n\tassert_uninit(m, currency.EntryView{ ...entry, minor_units: 0 })!\n\tassert_uninit(m, currency.EntryView{ ...entry, currency: xau })!\n\tassert_uninit(m, currency.EntryView{ ...entry, valid_from: day })!\n\tassert_uninit(m, currency.EntryView{ ...entry, valid_until: day })!\n\tassert_uninit(m, currency.EntryView{ ...entry, has_valid_until: true })!\n\tassert_uninit(m, currency.EntryView{ ...entry, provenance: \x27synthetic:xx\x27 })!\n}\nfn main() {\n\tprobe() or {\n\t\terrors.destroy_error(err)\n\t\teprintln(\x27ext-probe failed\x27)\n\t\texit(1)\n\t}\n}\n' > "$$tmp/ext_probe.v"; \
	(cd "$$tmp" && VMODULES='$(VMODULES_PATH)' '$(V)' -W run ext_probe.v && VMODULES='$(VMODULES_PATH)' '$(V)' -W -gc none run ext_probe.v)

bench: vmod-shim
	@mkdir -p .build
	VMODULES='$(VMODULES_PATH)' '$(V)' -prod -cc gcc -cflags '-fno-lto -ffp-contract=off' -o .build/lookup_bench tools/bench/lookup_bench.v
	.build/lookup_bench

lint:
	@test -n '$(VLINT)' || { echo 'vlint not found in PATH' >&2; exit 2; }
	'$(VLINT)' check-config --config vlint.toml .
	'$(VLINT)' --config vlint.toml --fail-on-warn --check-suppressions .

check-imports:
	python3 tools/check_imports.py

check-docs: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/check_docs.py --check-snippets

drift-check:
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	'$(DRIFT)' check .drift

drift-gate: vmod-shim bridge-provenance
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	@rm -rf .build/events .build/mut-events .build/resolved
	@mkdir -p .build/resolved .build/events .build/mut-events
	'$(DRIFT)' show .drift/contracts --as json --out .build/resolved >/dev/null
	'$(DRIFT)' mutants .drift/contracts --out .build/mutants.json >/dev/null
	VJOBS=1 VMODULES='$(VMODULES_PATH):$(CURDIR)/tools/drift/bridges' DRIFT_CLI='$(DRIFT)' \
		DRIFT_RESOLVED=.build/resolved DRIFT_EVENTS=.build/events \
		DRIFT_MUTANTS=.build/mutants.json DRIFT_MUTATION_EVENTS=.build/mut-events \
		'$(V)' -W -gc none test tools/drift/tests
	'$(DRIFT)' gate .drift/contracts --events .build/events \
		--mutants .build/mutants.json --mutation-events .build/mut-events --explain

bridge-provenance:
	sha256sum -c --quiet tools/drift/bridges/drift_v/PROVENANCE.sha256

check: check-imports check-docs ext-probe fmt vet test test-tools lsan lint drift-check drift-gate bridge-provenance

check-ci: check tsan

package:
	tools/package.sh currency '$(VERSION)' '$(EPOCH)' '$(OUT)' $(if $(BIN),'$(BIN)')

clean:
	rm -rf .build dist
