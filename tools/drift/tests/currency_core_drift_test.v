module main

import base.errors
import currency
import drift_v
import kernels.bytes as kbytes
import kernels.decimal
import x.json2

fn core_table_str() string {
	return 'CURRTBL 1\n' + 'edition synthetic-core-2026\n' + 'entries 9\n' +
		'DEM 1948-06-21 2002-03-01 2 synthetic:dem-retired\n' +
		'EUR 1999-01-01 - 2 synthetic:eur-active\n' +
		'JPY 1953-01-01 - 0 synthetic:jpy-scale0\n' +
		'KWD 1961-04-01 - 3 synthetic:kwd-scale3\n' +
		'SYN 1990-01-01 2005-01-01 2 synthetic:syn-era1\n' +
		'SYN 2005-01-01 2020-06-01 0 synthetic:syn-era2\n' +
		'SYN 2021-01-01 - 3 synthetic:syn-era3\n' +
		'USD 1792-04-02 - 2 synthetic:usd-active\n' +
		'XAU 1978-01-01 - NA synthetic:xau-metal\n'
}

fn str_to_bytes(s string) []u8 {
	mut out := []u8{len: s.len, cap: s.len}
	for i in 0 .. s.len {
		out[i] = s[i]
	}
	return out
}

fn sha_slice(data []u8) []u8 {
	d := kbytes.sha256(data)
	mut out := []u8{len: currency.digest_len, cap: currency.digest_len}
	for i in 0 .. currency.digest_len {
		out[i] = d[i]
	}
	return out
}

fn open_with_auto_digest(text string, max_entries int) !currency.Registry {
	mut raw := str_to_bytes(text)
	defer {
		unsafe { raw.free() }
	}
	mut dig := sha_slice(raw)
	defer {
		unsafe { dig.free() }
	}
	return currency.open_table(raw, dig, max_entries)
}

fn open_err_code(text string, max_entries int) int {
	if mut reg := open_with_auto_digest(text, max_entries) {
		reg.destroy()
		return 0
	} else {
		code := errors.code_of(err)
		errors.destroy_error(err)
		return code
	}
}

fn run_currency_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut bool_out := false
	mut text_out := ''
	mut observed_writes := []string{}
	mut has_frame := false
	// Caller-visible sentinel buffer measured before/after non-writing operations.
	mut sentinel_out := []u8{len: 9}
	for i in 0 .. sentinel_out.len {
		sentinel_out[i] = u8(`S`)
	}
	defer {
		if sentinel_out.cap > 0 {
			unsafe { sentinel_out.free() }
		}
	}

	match op {
		'open_valid_metadata' {
			text := core_table_str()
			mut raw := str_to_bytes(text)
			defer {
				if raw.cap > 0 {
					unsafe { raw.free() }
				}
			}
			mut dig := sha_slice(raw)
			defer {
				unsafe { dig.free() }
			}
			mut reg := currency.open_table(raw, dig, 16)!
			defer {
				reg.destroy()
			}
			for i in 0 .. raw.len {
				raw[i] = `X`
			}
			unsafe { raw.free() }
			raw = []u8{}
			got_dig := reg.digest()
			mut dig_match := true
			for i in 0 .. currency.digest_len {
				if got_dig[i] != dig[i] {
					dig_match = false
				}
			}
			int_out = i64(reg.entry_count())
			bool_out = reg.is_valid() && dig_match
			text_out = 'v${reg.table_format_version()}:${reg.edition()}'
			has_frame = true
		}
		'open_digest_errors' {
			text := core_table_str()
			mut raw := str_to_bytes(text)
			defer {
				unsafe { raw.free() }
			}
			mut dig := sha_slice(raw)
			defer {
				unsafe { dig.free() }
			}
			raw[raw.len - 2] ^= u8(1)
			mut c1 := 0
			if _ := currency.open_table(raw, dig, 16) {
			} else {
				ok = false
				c1 = errors.code_of(err)
				err_code = '${c1}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			raw[raw.len - 2] ^= u8(1)

			mut short_d := []u8{len: 31}
			defer {
				unsafe { short_d.free() }
			}
			mut c2 := 0
			if _ := currency.open_table(raw, short_d, 16) {
			} else {
				c2 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut long_d := []u8{len: 33}
			defer {
				unsafe { long_d.free() }
			}
			mut c3 := 0
			if _ := currency.open_table(raw, long_d, 16) {
			} else {
				c3 = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'bitflip=${c1}|short=${c2}|long=${c3}'
			has_frame = true
		}
		'open_invalid_tables' {
			t_overlap := 'CURRTBL 1\nedition e\nentries 2\nEUR 2000-01-01 2010-01-01 2 p\nEUR 2009-12-31 2020-01-01 2 p\n'
			t_after := 'CURRTBL 1\nedition e\nentries 2\nEUR 2000-01-01 - 2 p\nEUR 2010-01-01 - 2 p\n'
			t_inv := 'CURRTBL 1\nedition e\nentries 1\nEUR 2010-01-01 2010-01-01 2 p\n'
			t_unk := 'CURRTBL 1\nedition e\nentries 1\nEUR UNKNOWN - 2 p\n'
			t_part := 'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 2002-03 2 p\n'

			mut c1 := 0
			if mut reg := open_with_auto_digest(t_overlap, 16) {
				reg.destroy()
			} else {
				ok = false
				c1 = errors.code_of(err)
				err_code = '${c1}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			c2 := open_err_code(t_after, 16)
			c3 := open_err_code(t_inv, 16)
			c4 := open_err_code(t_unk, 16)
			c5 := open_err_code(t_part, 16)
			text_out = 'overlap=${c1}|after_open=${c2}|inverted=${c3}|unknown_from=${c4}|partial_until=${c5}'
			has_frame = true
		}
		'open_limit_errors' {
			cap_arg := int(ctx.when_int(case_id, 'int_arg')!)
			text := core_table_str()
			mut c1 := 0
			if mut reg := open_with_auto_digest(text, 0) {
				reg.destroy()
			} else {
				ok = false
				c1 = errors.code_of(err)
				err_code = '${c1}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			c2 := open_err_code(text, cap_arg)
			text_out = 'zero_max=${c1}|exceeded=${c2}'
			has_frame = true
		}
		'lookup_unknown' {
			code := ctx.when_str(case_id, 'text_arg')!
			day_str := ctx.when_str(case_id, 'text_secondary')!
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			c := decimal.new_currency(code)!
			d := currency.parse_civil_day(day_str)!
			if _ := reg.lookup(c, d) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			has_frame = true
		}
		'lookup_boundaries' {
			code := ctx.when_str(case_id, 'text_arg')!
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			c := decimal.new_currency(code)!
			d_before := currency.new_civil_day(1948, 6, 20)!
			d_start := currency.new_civil_day(1948, 6, 21)!
			d_last := currency.new_civil_day(2002, 2, 28)!
			d_until := currency.new_civil_day(2002, 3, 1)!

			mut c_before := 0
			if _ := reg.lookup(c, d_before) {
			} else {
				c_before = errors.code_of(err)
				errors.destroy_error(err)
			}
			e_start := reg.lookup(c, d_start)!
			e_last := reg.lookup(c, d_last)!
			mut c_until := 0
			if _ := reg.lookup(c, d_until) {
			} else {
				c_until = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'before=${c_before}|start=${e_start.minor_units}|last=${e_last.minor_units}|until=${c_until}'
			has_frame = true
		}
		'lookup_uninit_destroyed' {
			eur := decimal.new_currency('EUR')!
			day := currency.new_civil_day(2026, 6, 15)!
			zero_reg := currency.Registry{}
			mut c1 := 0
			if _ := zero_reg.lookup(eur, day) {
			} else {
				c1 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			mut c3 := 0
			if _ := reg.lookup(decimal.Currency{}, day) {
			} else {
				c3 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c4 := 0
			if _ := reg.lookup(eur, currency.CivilDay{}) {
			} else {
				c4 = errors.code_of(err)
				errors.destroy_error(err)
			}
			reg.destroy()
			reg.destroy()
			mut c2 := 0
			if _ := reg.lookup(eur, day) {
			} else {
				c2 = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'zero_reg=${c1}|destroyed=${c2}|zero_curr=${c3}|zero_day=${c4}'
			has_frame = true
		}
		'civil_day_leap' {
			_ = currency.new_civil_day(2000, 2, 29)!
			_ = currency.new_civil_day(2024, 2, 29)!
			mut c1900 := 0
			if _ := currency.new_civil_day(1900, 2, 29) {
			} else {
				c1900 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c2100 := 0
			if _ := currency.new_civil_day(2100, 2, 29) {
			} else {
				c2100 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c2023 := 0
			if _ := currency.new_civil_day(2023, 2, 29) {
			} else {
				c2023 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c0 := 0
			if _ := currency.new_civil_day(0, 1, 1) {
			} else {
				c0 = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'y2000=ok|y2024=ok|y1900=${c1900}|y2100=${c2100}|y2023=${c2023}|y0=${c0}'
			has_frame = true
		}
		'quantize_and_split' {
			neg_str := ctx.when_str(case_id, 'text_arg')!
			n := int(ctx.when_int(case_id, 'int_arg')!)
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			day := currency.new_civil_day(2026, 6, 15)!
			jpy := decimal.new_currency('JPY')!
			eur := decimal.new_currency('EUR')!
			kwd := decimal.new_currency('KWD')!
			e_jpy := reg.lookup(jpy, day)!
			e_eur := reg.lookup(eur, day)!
			e_kwd := reg.lookup(kwd, day)!

			q_jpy := currency.quantize(decimal.new_money(decimal.parse('123.5')!, jpy)!,
				e_jpy, .half_even)!
			q_eur := currency.quantize(decimal.new_money(decimal.parse('-12.345')!, eur)!,
				e_eur, .half_even)!
			q_kwd := currency.quantize(decimal.new_money(decimal.parse('1.2')!, kwd)!,
				e_kwd, .exact)!

			neg_m := currency.quantize(decimal.new_money(decimal.parse(neg_str)!, eur)!,
				e_eur, .exact)!
			mut parts := []decimal.Money{len: n}
			defer {
				unsafe { parts.free() }
			}
			mut parts_before_valid := 0
			for i in 0 .. n {
				if parts[i].is_valid() {
					parts_before_valid++
				}
			}
			neg_m.split_equal_into(mut parts)!
			mut parts_after_valid := 0
			for i in 0 .. n {
				if parts[i].is_valid() {
					parts_after_valid++
				}
			}
			ctx2 := decimal.new_context(2, .exact)!
			sum01 := parts[0].add(parts[1], ctx2)!
			sum_all := sum01.add(parts[2], ctx2)!
			bool_out = sum_all.amount().equals_numeric(neg_m.amount())

			sj := q_jpy.amount().format()
			se := q_eur.amount().format()
			sk := q_kwd.amount().format()
			p0 := parts[0].amount().format()
			p1 := parts[1].amount().format()
			p2 := parts[2].amount().format()
			text_out = 'jpy=${sj}|eur=${se}|kwd=${sk}|split=${p0},${p1},${p2}'
			unsafe {
				sj.free()
				se.free()
				sk.free()
				p0.free()
				p1.free()
				p2.free()
			}
			if parts_after_valid != parts_before_valid {
				observed_writes = ['out']
			}
		}
		'quantize_na' {
			code := ctx.when_str(case_id, 'text_arg')!
			amt_str := ctx.when_str(case_id, 'text_secondary')!
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			day := currency.new_civil_day(2026, 6, 15)!
			c := decimal.new_currency(code)!
			e := reg.lookup(c, day)!
			m := decimal.new_money(decimal.parse(amt_str)!, c)!
			if _ := currency.quantize(m, e, .half_even) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			has_frame = true
		}
		'quantize_policy_errors' {
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			day := currency.new_civil_day(2026, 6, 15)!
			eur := decimal.new_currency('EUR')!
			jpy := decimal.new_currency('JPY')!
			e_eur := reg.lookup(eur, day)!
			e_jpy := reg.lookup(jpy, day)!
			m_eur := decimal.new_money(decimal.parse('1.234')!, eur)!

			mut c1 := 0
			if _ := currency.quantize(m_eur, e_eur, .unset) {
			} else {
				c1 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c2 := 0
			if _ := currency.quantize(m_eur, e_jpy, .half_even) {
			} else {
				c2 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c3 := 0
			if _ := currency.quantize(m_eur, currency.EntryView{}, .half_even) {
			} else {
				c3 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c4 := 0
			if _ := currency.quantize(decimal.Money{}, e_eur, .half_even) {
			} else {
				c4 = errors.code_of(err)
				errors.destroy_error(err)
			}
			xau := decimal.new_currency('XAU')!
			e_xau := reg.lookup(xau, day)!
			altered := currency.EntryView{
				...e_xau
				has_minor_units: true
				minor_units:     0
			}
			m_xau := decimal.new_money(decimal.parse('1.50')!, xau)!
			mut c5 := 0
			if _ := currency.quantize(m_xau, altered, .half_even) {
			} else {
				c5 = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'unset=${c1}|mismatch=${c2}|uninit_view=${c3}|uninit_money=${c4}|altered_view=${c5}'
			has_frame = true
		}
		'quantize_decimal_errors' {
			mut reg := open_with_auto_digest(core_table_str(), 16)!
			defer {
				reg.destroy()
			}
			day := currency.new_civil_day(2026, 6, 15)!
			eur := decimal.new_currency('EUR')!
			e_eur := reg.lookup(eur, day)!

			mut c1 := 0
			m_inex := decimal.new_money(decimal.parse('-1.234')!, eur)!
			if _ := currency.quantize(m_inex, e_eur, .exact) {
			} else {
				c1 = errors.code_of(err)
				errors.destroy_error(err)
			}
			mut c2 := 0
			m_big := decimal.new_money(decimal.from_i64(max_i64), eur)!
			if _ := currency.quantize(m_big, e_eur, .half_even) {
			} else {
				c2 = errors.code_of(err)
				errors.destroy_error(err)
			}
			text_out = 'inexact=${c1}|overflow=${c2}'
			has_frame = true
		}
		'format_into_atomicity' {
			day_str := ctx.when_str(case_id, 'text_arg')!
			d := currency.parse_civil_day(day_str)!
			if _ := d.format_into(mut sentinel_out) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut untouched := true
			for i in 0 .. sentinel_out.len {
				if sentinel_out[i] != u8(`S`) {
					untouched = false
				}
			}
			bool_out = untouched
			has_frame = true
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if has_frame {
		mut mutated := 0
		for i in 0 .. sentinel_out.len {
			if sentinel_out[i] != u8(`S`) {
				mutated++
			}
		}
		frame_json := '{"out": ${mutated}}'
		defer {
			unsafe { frame_json.free() }
		}
		ctx.check_frame(case_id, frame_json)!
	}

	mut obs_map := map[string]json2.Any{}
	obs_map['ok'] = json2.Any(ok)
	obs_map['error_code'] = json2.Any(err_code)
	obs_map['category'] = json2.Any(category)
	obs_map['int_output'] = json2.Any(int_out)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['text_output'] = json2.Any(text_out)
	obs := json2.Any(obs_map).json_str()
	defer {
		unsafe {
			obs.free()
			if err_code != '' {
				err_code.free()
			}
			if text_out != '' {
				text_out.free()
			}
		}
	}
	ctx.check_projection(case_id, obs)!
	if !ctx.in_mutation {
		payload := json2.decode[json2.Any](obs)!
		ctx.record_observation_with_writes(case_id, payload, observed_writes)
	}
}

fn test_currency_core_contract() ! {
	cases := [
		'open-table-valid-digest-and-metadata',
		'open-table-bitflip-and-bad-digest-rejected',
		'open-table-overlap-and-unknown-coverage-rejected',
		'open-table-limit-exceeded-rejected',
		'lookup-unknown-valid-currency-rejected',
		'lookup-half-open-validity-boundaries',
		'lookup-uninitialized-and-destroyed-fail-closed',
		'civil-day-gregorian-leap-rules',
		'quantize-scales-and-split-conservation',
		'quantize-na-minor-units-rejected',
		'quantize-unset-rounding-and-currency-mismatch-rejected',
		'quantize-exact-inexact-and-scaleup-overflow',
		'format-into-buffer-atomicity',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'currency-core'
		test:     'tools.drift.tests.currency_core_drift_test#test_currency_core_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_currency_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
