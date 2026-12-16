module currency

import base.errors
import kernels.bytes as kbytes
import kernels.decimal

struct OracleEntry {
	curr_code       [3]u8
	valid_from      CivilDay
	valid_until     CivilDay
	has_valid_until bool
	has_minor_units bool
	minor_units     u8
	prov_tag        u8
}

fn append_str_bytes(mut dst []u8, s string) {
	for i in 0 .. s.len {
		dst << s[i]
	}
}

fn append_day_bytes(mut dst []u8, d CivilDay) {
	mut tmp := [10]u8{}
	tmp[0] = u8(`0` + (d.year() / 1000) % 10)
	tmp[1] = u8(`0` + (d.year() / 100) % 10)
	tmp[2] = u8(`0` + (d.year() / 10) % 10)
	tmp[3] = u8(`0` + d.year() % 10)
	tmp[4] = `-`
	tmp[5] = u8(`0` + d.month() / 10)
	tmp[6] = u8(`0` + d.month() % 10)
	tmp[7] = `-`
	tmp[8] = u8(`0` + d.day() / 10)
	tmp[9] = u8(`0` + d.day() % 10)
	for i in 0 .. 10 {
		dst << tmp[i]
	}
}

fn build_500_entry_synthetic_table() ([]u8, []OracleEntry) {
	// 100 synthetic currencies x 5 historical intervals each = 500 sorted non-overlapping entries.
	// Mixes contiguous transitions, historical gaps, retired currencies, open-ended currencies,
	// and scales 0, 2, 3, 6, 18, and NA.
	scales := [u8(0), 2, 3, 6, 18, 255]! // 255 encodes NA
	mut oracle := []OracleEntry{cap: 500}
	mut buf := []u8{cap: 32768}
	append_str_bytes(mut buf, 'CURRTBL 1\nedition synthetic-500-hist\nentries 500\n')

	for c_idx in 0 .. 100 {
		// Distinct strictly ascending 3-letter codes starting at 'AAA' with gaps between some codes.
		code_num := c_idx * 2 + 1
		b0 := u8(`A` + (code_num / (26 * 26)) % 26)
		b1 := u8(`A` + (code_num / 26) % 26)
		b2 := u8(`A` + code_num % 26)
		code_arr := [b0, b1, b2]!

		for era in 0 .. 5 {
			y_from := i32(1950 + era * 15)
			// Era 0->1 contiguous [1950,1965)+[1965,1980); Era 1->2 gap [1965,1978)+[1980,1995);
			// Era 4 is open-ended for even currencies and retired at 2025-01-01 for odd currencies.
			mut has_until := true
			mut y_until := y_from + 15
			if era == 1 {
				y_until = y_from + 13
			}
			if era == 4 && (c_idx % 2 == 0) {
				has_until = false
			}
			vf := new_civil_day(y_from, 1, 1) or { panic('vf') }
			vu := if has_until {
				new_civil_day(y_until, 1, 1) or { panic('vu') }
			} else {
				CivilDay{}
			}
			sc := scales[(c_idx + era) % scales.len]
			has_mu := sc != u8(255)
			mu := if has_mu { sc } else { u8(0) }
			tag := u8(`a` + era)

			oracle << OracleEntry{
				curr_code:       code_arr
				valid_from:      vf
				valid_until:     vu
				has_valid_until: has_until
				has_minor_units: has_mu
				minor_units:     mu
				prov_tag:        tag
			}

			buf << b0
			buf << b1
			buf << b2
			buf << ` `
			append_day_bytes(mut buf, vf)
			buf << ` `
			if has_until {
				append_day_bytes(mut buf, vu)
			} else {
				buf << `-`
			}
			buf << ` `
			if !has_mu {
				buf << `N`
				buf << `A`
			} else if mu < 10 {
				buf << u8(`0` + mu)
			} else {
				buf << `1`
				buf << u8(`0` + (mu - 10))
			}
			buf << ` `
			append_str_bytes(mut buf, 'syn:era:')
			buf << tag
			buf << `\n`
		}
	}
	return buf, oracle
}

struct LinearResult {
	hit        bool
	found_curr bool
	entry      OracleEntry
}

fn cmp_ymd_tuple(a CivilDay, b CivilDay) int {
	if a.year() < b.year() {
		return -1
	}
	if a.year() > b.year() {
		return 1
	}
	if a.month() < b.month() {
		return -1
	}
	if a.month() > b.month() {
		return 1
	}
	if a.day() < b.day() {
		return -1
	}
	if a.day() > b.day() {
		return 1
	}
	return 0
}

fn linear_oracle_lookup(oracle []OracleEntry, code [3]u8, day CivilDay) LinearResult {
	mut found_curr := false
	for i in 0 .. oracle.len {
		e := oracle[i]
		if e.curr_code[0] == code[0] && e.curr_code[1] == code[1] && e.curr_code[2] == code[2] {
			found_curr = true
			if cmp_ymd_tuple(day, e.valid_from) >= 0
				&& (!e.has_valid_until || cmp_ymd_tuple(day, e.valid_until) < 0) {
				return LinearResult{
					hit:        true
					found_curr: true
					entry:      e
				}
			}
		}
	}
	return LinearResult{
		hit:        false
		found_curr: found_curr
	}
}

fn test_law_civil_day_roundtrip_and_full_400_year_cycle() {
	// Exhaustively walk a full 400-year proleptic Gregorian cycle [1600-01-01, 2000-01-01):
	// exact mathematical length = 400*365 + 100 - 4 + 1 = 146,097 days.
	start := new_civil_day(1600, 1, 1) or { panic('start') }
	end := new_civil_day(2000, 1, 1) or { panic('end') }
	mut cur := start
	mut steps := 0
	mut buf := []u8{len: 10}
	defer {
		unsafe { buf.free() }
	}
	for !cur.equals(end) {
		// Verify round-trip formatting/parsing on every boundary day (month start/end and Feb).
		if cur.day() == 1 || cur.day() >= 28 || cur.month() == 2 {
			n := cur.format_into(mut buf) or { panic('fmt') }
			assert n == 10
			rt := parse_civil_day(unsafe { tos(&u8(buf.data), 10) }) or { panic('parse') }
			assert rt.equals(cur)
			assert cur.compare(rt) == 0
		}
		nxt := cur.next_day() or { panic('next') }
		assert cur.compare(nxt) == -1
		assert nxt.compare(cur) == 1
		back := nxt.prev_day() or { panic('prev') }
		assert back.equals(cur)
		cur = nxt
		steps++
	}
	assert steps == 146097

	// Walk back 146,097 days to verify prev_day exact inverse over the full 400-year period.
	mut back_steps := 0
	for !cur.equals(start) {
		cur = cur.prev_day() or { panic('prev full') }
		back_steps++
	}
	assert back_steps == 146097
}

fn test_law_binary_search_matches_linear_oracle_on_500_entries() {
	mut table_bytes, mut oracle := build_500_entry_synthetic_table()
	defer {
		unsafe { table_bytes.free() }
		unsafe { oracle.free() }
	}
	dig := kbytes.sha256(table_bytes)
	mut dig_slice := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { dig_slice.free() }
	}
	for i in 0 .. digest_len {
		dig_slice[i] = dig[i]
	}

	mut reg := open_table(table_bytes, dig_slice, 500) or { panic('open 500 failed') }
	defer {
		reg.destroy()
	}
	assert reg.entry_count() == 500

	// Probe dates covering every era boundary (1950, 1965, 1978, 1980, 1995, 2010, 2025).
	probe_dates := [
		[i32(1949), 12, 31]!,
		[i32(1950), 1, 1]!,
		[i32(1964), 12, 31]!,
		[i32(1965), 1, 1]!,
		[i32(1977), 12, 31]!,
		[i32(1978), 1, 1]!,
		[i32(1979), 6, 15]!,
		[i32(1980), 1, 1]!,
		[i32(1994), 12, 31]!,
		[i32(1995), 1, 1]!,
		[i32(2009), 12, 31]!,
		[i32(2010), 1, 1]!,
		[i32(2024), 12, 31]!,
		[i32(2025), 1, 1]!,
		[i32(2030), 6, 15]!,
	]!

	// Test every code_num in 0..204 (all 100 present currencies + all interleaved/outer absent codes).
	mut code_buf := [3]u8{}
	for code_num := 0; code_num <= 204; code_num++ {
		code_buf[0] = u8(`A` + (code_num / (26 * 26)) % 26)
		code_buf[1] = u8(`A` + (code_num / 26) % 26)
		code_buf[2] = u8(`A` + code_num % 26)
		curr := decimal.new_currency(unsafe { tos(&code_buf[0], 3) }) or { panic('curr') }

		for pd in probe_dates {
			day := new_civil_day(pd[0], u8(pd[1]), u8(pd[2])) or { panic('pd') }
			exp := linear_oracle_lookup(oracle, code_buf, day)
			if got := reg.lookup(curr, day) {
				assert exp.hit
				assert got.currency.equals(curr)
				assert got.has_minor_units == exp.entry.has_minor_units
				assert got.minor_units == exp.entry.minor_units
				assert got.has_valid_until == exp.entry.has_valid_until
				assert got.valid_from.equals(exp.entry.valid_from)
				if exp.entry.has_valid_until {
					assert got.valid_until.equals(exp.entry.valid_until)
				}
				assert got.provenance.len == 9
				assert got.provenance[8] == exp.entry.prov_tag
				assert got.contains_day(day)
			} else {
				assert !exp.hit
				expected_code := if exp.found_curr {
					err_outside_validity
				} else {
					err_unknown_currency
				}
				assert errors.code_of(err) == expected_code
				errors.destroy_error(err)
			}
		}
	}

	// Singleton table spanning the full extreme civil calendar range [0001-01-01, 9999-12-31).
	ext_txt := 'CURRTBL 1\nedition extreme-bounds\nentries 1\nEXT 0001-01-01 9999-12-31 2 syn:ext\n'
	mut ext_raw := []u8{len: ext_txt.len, cap: ext_txt.len}
	defer {
		unsafe { ext_raw.free() }
	}
	for i in 0 .. ext_txt.len {
		ext_raw[i] = ext_txt[i]
	}
	ext_d := kbytes.sha256(ext_raw)
	mut ext_dig := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { ext_dig.free() }
	}
	for i in 0 .. digest_len {
		ext_dig[i] = ext_d[i]
	}
	mut ext_reg := open_table(ext_raw, ext_dig, 1) or { panic('ext open') }
	defer {
		ext_reg.destroy()
	}
	ext_c := decimal.new_currency('EXT') or { panic('u') }
	e_min := ext_reg.lookup(ext_c, new_civil_day(1, 1, 1) or { panic('u') }) or { panic('u') }
	assert e_min.currency.equals(ext_c)
	e_penult := ext_reg.lookup(ext_c, new_civil_day(9999, 12, 30) or { panic('u') }) or {
		panic('u')
	}
	assert e_penult.minor_units == 2
	if _ := ext_reg.lookup(ext_c, new_civil_day(9999, 12, 31) or { panic('u') }) {
		assert false
	} else {
		assert errors.code_of(err) == err_outside_validity
		errors.destroy_error(err)
	}
}

fn test_law_quantize_idempotence_symmetry_and_min_i64() {
	table := 'CURRTBL 1\nedition law-quant\nentries 4\nEUR 1999-01-01 - 2 syn:eur\nJPY 1953-01-01 - 0 syn:jpy\nKWD 1961-04-01 - 3 syn:kwd\nMAX 2000-01-01 - 18 syn:max\n'
	mut raw := []u8{len: table.len, cap: table.len}
	defer {
		unsafe { raw.free() }
	}
	for i in 0 .. table.len {
		raw[i] = table[i]
	}
	d := kbytes.sha256(raw)
	mut dig := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { dig.free() }
	}
	for i in 0 .. digest_len {
		dig[i] = d[i]
	}
	mut reg := open_table(raw, dig, 16) or { panic('open') }
	defer {
		reg.destroy()
	}

	day := new_civil_day(2026, 6, 15) or { panic('day') }
	eur := decimal.new_currency('EUR') or { panic('eur') }
	jpy := decimal.new_currency('JPY') or { panic('jpy') }
	kwd := decimal.new_currency('KWD') or { panic('kwd') }
	e_eur := reg.lookup(eur, day) or { panic('e_eur') }
	e_jpy := reg.lookup(jpy, day) or { panic('e_jpy') }
	e_kwd := reg.lookup(kwd, day) or { panic('e_kwd') }

	modes := [
		decimal.RoundingMode.half_even,
		.half_up,
		.half_down,
		.floor,
		.ceiling,
		.trunc,
	]!
	samples := [
		'0.000',
		'0.005',
		'0.015',
		'0.025',
		'12.345',
		'12.355',
		'-0.005',
		'-0.015',
		'-0.025',
		'-12.345',
		'999.9999',
		'-999.9999',
	]!

	for s in samples {
		dec := decimal.parse(s) or { panic('parse') }
		m := decimal.new_money(dec, eur) or { panic('m') }
		neg_dec := dec.neg() or { panic('neg') }
		m_neg := decimal.new_money(neg_dec, eur) or { panic('m_neg') }

		// Idempotence: quantize(quantize(m, e, mode), e, .exact) == quantize(m, e, mode).
		for mode in modes {
			q := quantize(m, e_eur, mode) or { panic('q') }
			q2 := quantize(q, e_eur, .exact) or { panic('q2') }
			assert q2.amount().mantissa() == q.amount().mantissa()
			assert q2.amount().scale() == e_eur.minor_units
		}

		// Ordering law: floor <= ceiling, and exact sign symmetry for half_even and floor/ceiling.
		q_fl := quantize(m, e_eur, .floor) or { panic('fl') }
		q_ce := quantize(m, e_eur, .ceiling) or { panic('ce') }
		q_he := quantize(m, e_eur, .half_even) or { panic('he') }
		q_he_neg := quantize(m_neg, e_eur, .half_even) or { panic('he_neg') }
		q_fl_neg := quantize(m_neg, e_eur, .floor) or { panic('fl_neg') }
		q_ce_neg := quantize(m_neg, e_eur, .ceiling) or { panic('ce_neg') }

		assert q_fl.amount().compare(q_ce.amount()) <= 0
		assert q_fl.amount().compare(q_he.amount()) <= 0
		assert q_he.amount().compare(q_ce.amount()) <= 0
		assert q_he_neg.amount().mantissa() == -q_he.amount().mantissa()
		assert q_fl_neg.amount().mantissa() == -q_ce.amount().mantissa()
		assert q_ce_neg.amount().mantissa() == -q_fl.amount().mantissa()
	}

	// min_i64 boundary laws: same-scale identity, scale-down without UB, scale-up overflow.
	min_s0 := decimal.new_money(decimal.from_scaled_i64(min_i64, 0) or { panic('u') }, jpy) or {
		panic('u')
	}
	q_min_id := quantize(min_s0, e_jpy, .exact) or { panic('min id') }
	assert q_min_id.amount().mantissa() == min_i64 && q_min_id.amount().scale() == 0

	min_s3 := decimal.new_money(decimal.from_scaled_i64(min_i64, 3) or { panic('u') }, eur) or {
		panic('u')
	}
	q_min_down := quantize(min_s3, e_eur, .trunc) or { panic('min down') }
	assert q_min_down.amount().mantissa() == min_i64 / 10 && q_min_down.amount().scale() == 2

	min_eur_s0 := decimal.new_money(decimal.from_scaled_i64(min_i64, 0) or { panic('u') }, eur) or {
		panic('u')
	}
	if _ := quantize(min_eur_s0, e_eur, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_overflow
		errors.destroy_error(err)
	}

	// Scale-up to KWD (scale 3) preserves exact numeric value.
	m_kwd := decimal.new_money(decimal.parse('-7.5') or { panic('u') }, kwd) or { panic('u') }
	q_kwd := quantize(m_kwd, e_kwd, .exact) or { panic('u') }
	assert q_kwd.amount().mantissa() == -7500 && q_kwd.amount().scale() == 3

	// Scale-18 exact scale-up thresholds (+/-9 succeed at 10^18; +/-10 overflow i64).
	max_c := decimal.new_currency('MAX') or { panic('u') }
	e_max := reg.lookup(max_c, day) or { panic('u') }
	q_pos9 := quantize(decimal.new_money(decimal.from_i64(9), max_c) or { panic('u') },
		e_max, .exact) or { panic('pos9') }
	assert q_pos9.amount().mantissa() == i64(9000000000000000000) && q_pos9.amount().scale() == 18
	q_neg9 := quantize(decimal.new_money(decimal.from_i64(-9), max_c) or { panic('u') },
		e_max, .exact) or { panic('neg9') }
	assert q_neg9.amount().mantissa() == i64(-9000000000000000000) && q_neg9.amount().scale() == 18
	if _ := quantize(decimal.new_money(decimal.from_i64(10), max_c) or { panic('u') },
		e_max, .exact)
	{
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_overflow
		errors.destroy_error(err)
	}
	if _ := quantize(decimal.new_money(decimal.from_i64(-10), max_c) or { panic('u') },
		e_max, .exact)
	{
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_overflow
		errors.destroy_error(err)
	}
}

fn test_law_quantize_split_equal_conservation_across_scales() {
	table := 'CURRTBL 1\nedition law-split\nentries 3\nEUR 1999-01-01 - 2 syn:eur\nJPY 1953-01-01 - 0 syn:jpy\nKWD 1961-04-01 - 3 syn:kwd\n'
	mut raw := []u8{len: table.len, cap: table.len}
	defer {
		unsafe { raw.free() }
	}
	for i in 0 .. table.len {
		raw[i] = table[i]
	}
	d := kbytes.sha256(raw)
	mut dig := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { dig.free() }
	}
	for i in 0 .. digest_len {
		dig[i] = d[i]
	}
	mut reg := open_table(raw, dig, 16) or { panic('open') }
	defer {
		reg.destroy()
	}

	day := new_civil_day(2026, 6, 15) or { panic('day') }
	codes := ['JPY', 'EUR', 'KWD']!
	amounts := ['-0.01', '0.01', '-10.00', '10.00', '-1.005', '123.4567', '0.00']!

	for code in codes {
		c := decimal.new_currency(code) or { panic('c') }
		e := reg.lookup(c, day) or { panic('e') }
		ctx := decimal.new_context(e.minor_units, .exact) or { panic('ctx') }

		for a_str in amounts {
			raw_m := decimal.new_money(decimal.parse(a_str) or { panic('p') }, c) or { panic('m') }
			q := quantize(raw_m, e, .half_even) or { panic('q') }

			for n in 1 .. 12 {
				mut parts := []decimal.Money{len: n}
				q.split_equal_into(mut parts) or { panic('split') }
				mut acc := decimal.new_money(decimal.from_scaled_i64(0, e.minor_units) or {
					panic('z')
				}, c) or { panic('acc') }
				mut min_m := parts[0].amount().mantissa()
				mut max_m := parts[0].amount().mantissa()
				for i in 0 .. n {
					assert parts[i].currency().equals(c)
					assert parts[i].amount().scale() == e.minor_units
					pm := parts[i].amount().mantissa()
					if pm < min_m {
						min_m = pm
					}
					if pm > max_m {
						max_m = pm
					}
					acc = acc.add(parts[i], ctx) or { panic('add') }
				}
				assert acc.amount().mantissa() == q.amount().mantissa()
				assert acc.amount().equals_numeric(q.amount())
				assert max_m - min_m <= 1
				unsafe { parts.free() }
			}
		}
	}
}

fn test_law_single_bit_flip_avalanche_rejected() {
	table := 'CURRTBL 1\nedition avalanche-1\nentries 2\nEUR 1999-01-01 - 2 syn:eu\nXAU 1978-01-01 - NA syn:metal\n'
	mut raw := []u8{len: table.len, cap: table.len}
	defer {
		unsafe { raw.free() }
	}
	for i in 0 .. table.len {
		raw[i] = table[i]
	}
	d := kbytes.sha256(raw)
	mut dig := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { dig.free() }
	}
	for i in 0 .. digest_len {
		dig[i] = d[i]
	}

	// Flipping every byte position by 1 bit MUST fail closed with err_digest_mismatch.
	for i in 0 .. raw.len {
		raw[i] ^= u8(1 << (i % 8))
		if _ := open_table(raw, dig, 16) {
			assert false
		} else {
			assert errors.code_of(err) == err_digest_mismatch
			errors.destroy_error(err)
		}
		raw[i] ^= u8(1 << (i % 8))
	}
	mut ok_reg := open_table(raw, dig, 16) or { panic('restored table failed') }
	ok_reg.destroy()
}

struct RoundingCase {
	input     string
	half_even i64
	half_up   i64
	half_down i64
	floor     i64
	ceiling   i64
	trunc     i64
}

fn test_law_quantize_all_rounding_modes_midpoints_and_overflow_bounds() {
	table := 'CURRTBL 1\nedition law-bounds\nentries 3\nEUR 1999-01-01 - 2 syn:eur\nJPY 1953-01-01 - 0 syn:jpy\nKWD 1961-04-01 - 3 syn:kwd\n'
	mut raw := []u8{len: table.len, cap: table.len}
	defer {
		unsafe { raw.free() }
	}
	for i in 0 .. table.len {
		raw[i] = table[i]
	}
	d := kbytes.sha256(raw)
	mut dig := []u8{len: digest_len, cap: digest_len}
	defer {
		unsafe { dig.free() }
	}
	for i in 0 .. digest_len {
		dig[i] = d[i]
	}
	mut reg := open_table(raw, dig, 16) or { panic('open') }
	defer {
		reg.destroy()
	}

	day := new_civil_day(2026, 6, 15) or { panic('day') }
	eur := decimal.new_currency('EUR') or { panic('eur') }
	jpy := decimal.new_currency('JPY') or { panic('jpy') }
	kwd := decimal.new_currency('KWD') or { panic('kwd') }
	e_eur := reg.lookup(eur, day) or { panic('e_eur') }
	e_jpy := reg.lookup(jpy, day) or { panic('e_jpy') }
	e_kwd := reg.lookup(kwd, day) or { panic('e_kwd') }

	// All 7 rounding modes on positive/negative exact midpoints and sub/super-half fractions (scale 2).
	eur_cases := [
		RoundingCase{'0.005', 0, 1, 0, 0, 1, 0},
		RoundingCase{'-0.005', 0, -1, 0, -1, 0, 0},
		RoundingCase{'0.015', 2, 2, 1, 1, 2, 1},
		RoundingCase{'-0.015', -2, -2, -1, -2, -1, -1},
		RoundingCase{'0.025', 2, 3, 2, 2, 3, 2},
		RoundingCase{'-0.025', -2, -3, -2, -3, -2, -2},
		RoundingCase{'0.0001', 0, 0, 0, 0, 1, 0},
		RoundingCase{'-0.0001', 0, 0, 0, -1, 0, 0},
		RoundingCase{'0.0049', 0, 0, 0, 0, 1, 0},
		RoundingCase{'-0.0049', 0, 0, 0, -1, 0, 0},
		RoundingCase{'0.0051', 1, 1, 1, 0, 1, 0},
		RoundingCase{'-0.0051', -1, -1, -1, -1, 0, 0},
	]!
	for tc in eur_cases {
		m := decimal.new_money(decimal.parse(tc.input) or { panic('parse') }, eur) or {
			panic('money')
		}
		assert (quantize(m, e_eur, .half_even) or { panic('he') }).amount().mantissa() == tc.half_even
		assert (quantize(m, e_eur, .half_up) or { panic('hu') }).amount().mantissa() == tc.half_up
		assert (quantize(m, e_eur, .half_down) or { panic('hd') }).amount().mantissa() == tc.half_down
		assert (quantize(m, e_eur, .floor) or { panic('fl') }).amount().mantissa() == tc.floor
		assert (quantize(m, e_eur, .ceiling) or { panic('ce') }).amount().mantissa() == tc.ceiling
		assert (quantize(m, e_eur, .trunc) or { panic('tr') }).amount().mantissa() == tc.trunc
		if _ := quantize(m, e_eur, .exact) {
			assert false
		} else {
			assert errors.code_of(err) == decimal.err_inexact
			errors.destroy_error(err)
		}
	}

	// Scale 18 -> scale 0 exact midpoints (JPY) across all 7 modes.
	jpy_cases := [
		RoundingCase{'0.500000000000000000', 0, 1, 0, 0, 1, 0},
		RoundingCase{'-0.500000000000000000', 0, -1, 0, -1, 0, 0},
		RoundingCase{'1.500000000000000000', 2, 2, 1, 1, 2, 1},
		RoundingCase{'-1.500000000000000000', -2, -2, -1, -2, -1, -1},
	]!
	for tc in jpy_cases {
		m := decimal.new_money(decimal.parse(tc.input) or { panic('parse18') }, jpy) or {
			panic('m18')
		}
		assert (quantize(m, e_jpy, .half_even) or { panic('he') }).amount().mantissa() == tc.half_even
		assert (quantize(m, e_jpy, .half_up) or { panic('hu') }).amount().mantissa() == tc.half_up
		assert (quantize(m, e_jpy, .half_down) or { panic('hd') }).amount().mantissa() == tc.half_down
		assert (quantize(m, e_jpy, .floor) or { panic('fl') }).amount().mantissa() == tc.floor
		assert (quantize(m, e_jpy, .ceiling) or { panic('ce') }).amount().mantissa() == tc.ceiling
		assert (quantize(m, e_jpy, .trunc) or { panic('tr') }).amount().mantissa() == tc.trunc
		if _ := quantize(m, e_jpy, .exact) {
			assert false
		} else {
			assert errors.code_of(err) == decimal.err_inexact
			errors.destroy_error(err)
		}
	}

	// Exact zero scale-down and scale-up under .exact.
	z_down := quantize(decimal.new_money(decimal.parse('0.00000') or { panic('z') }, eur) or {
		panic('z')
	}, e_eur, .exact) or { panic('z_down') }
	assert z_down.amount().mantissa() == 0 && z_down.amount().scale() == 2
	z_up := quantize(decimal.new_money(decimal.from_i64(0), kwd) or { panic('z') }, e_kwd,
		.exact) or { panic('z_up') }
	assert z_up.amount().mantissa() == 0 && z_up.amount().scale() == 3

	// Exact i64 scale-up boundary for EUR (scale 0 -> scale 2): +/-92233720368547758 succeed; +/-92233720368547759 overflow.
	max_s0_jpy := quantize(decimal.new_money(decimal.from_i64(max_i64), jpy) or { panic('u') },
		e_jpy, .exact) or { panic('max jpy') }
	assert max_s0_jpy.amount().mantissa() == max_i64 && max_s0_jpy.amount().scale() == 0

	lim_ok_pos := quantize(decimal.new_money(decimal.from_i64(i64(92233720368547758)), eur) or {
		panic('u')
	}, e_eur, .exact) or { panic('lim pos') }
	assert lim_ok_pos.amount().mantissa() == i64(9223372036854775800)
	lim_ok_neg := quantize(decimal.new_money(decimal.from_i64(i64(-92233720368547758)), eur) or {
		panic('u')
	}, e_eur, .exact) or { panic('lim neg') }
	assert lim_ok_neg.amount().mantissa() == i64(-9223372036854775800)

	overflow_vals := [i64(92233720368547759), i64(-92233720368547759)]!
	for ov in overflow_vals {
		if _ := quantize(decimal.new_money(decimal.from_i64(ov), eur) or { panic('u') }, e_eur,
			.half_even)
		{
			assert false
		} else {
			assert errors.code_of(err) == decimal.err_overflow
			errors.destroy_error(err)
		}
	}

	// min_i64 at scale 3 (-9223372036854775.808) rounded to EUR scale 2 across all 7 modes.
	min_s3 := decimal.new_money(decimal.from_scaled_i64(min_i64, 3) or { panic('u') }, eur) or {
		panic('u')
	}
	assert (quantize(min_s3, e_eur, .trunc) or { panic('u') }).amount().mantissa() == i64(-922337203685477580)
	assert (quantize(min_s3, e_eur, .ceiling) or { panic('u') }).amount().mantissa() == i64(-922337203685477580)
	assert (quantize(min_s3, e_eur, .floor) or { panic('u') }).amount().mantissa() == i64(-922337203685477581)
	assert (quantize(min_s3, e_eur, .half_even) or { panic('u') }).amount().mantissa() == i64(-922337203685477581)
	assert (quantize(min_s3, e_eur, .half_up) or { panic('u') }).amount().mantissa() == i64(-922337203685477581)
	assert (quantize(min_s3, e_eur, .half_down) or { panic('u') }).amount().mantissa() == i64(-922337203685477581)
	if _ := quantize(min_s3, e_eur, .exact) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_inexact
		errors.destroy_error(err)
	}

	// min_i64 and max_i64 at scale 18 rounded to JPY scale 0 without signed UB.
	min_s18 := decimal.new_money(decimal.from_scaled_i64(min_i64, 18) or { panic('u') }, jpy) or {
		panic('u')
	}
	assert (quantize(min_s18, e_jpy, .floor) or { panic('u') }).amount().mantissa() == -10
	assert (quantize(min_s18, e_jpy, .ceiling) or { panic('u') }).amount().mantissa() == -9
	assert (quantize(min_s18, e_jpy, .trunc) or { panic('u') }).amount().mantissa() == -9
	assert (quantize(min_s18, e_jpy, .half_even) or { panic('u') }).amount().mantissa() == -9
	max_s18 := decimal.new_money(decimal.from_scaled_i64(max_i64, 18) or { panic('u') }, jpy) or {
		panic('u')
	}
	assert (quantize(max_s18, e_jpy, .ceiling) or { panic('u') }).amount().mantissa() == 10
	assert (quantize(max_s18, e_jpy, .floor) or { panic('u') }).amount().mantissa() == 9
	assert (quantize(max_s18, e_jpy, .trunc) or { panic('u') }).amount().mantissa() == 9

	// Division by zero on split_equal_into (0 parts) fails closed with decimal.err_division_by_zero.
	mut zero_parts := []decimal.Money{}
	if _ := lim_ok_pos.split_equal_into(mut zero_parts) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_division_by_zero
		errors.destroy_error(err)
	}

	// Extreme min_i64 and max_i64 quantized splits conserve exact totals without overflow/UB.
	extreme_totals := [min_i64, max_i64]!
	ctx2 := decimal.new_context(2, .exact) or { panic('u') }
	for extreme in extreme_totals {
		ext_eur_s2 := quantize(decimal.new_money(decimal.from_scaled_i64(extreme, 2) or {
			panic('u')
		}, eur) or { panic('u') }, e_eur, .exact) or { panic('u') }
		for n in 1 .. 4 {
			mut parts := []decimal.Money{len: n}
			ext_eur_s2.split_equal_into(mut parts) or { panic('split extreme') }
			mut acc := decimal.new_money(decimal.from_scaled_i64(0, 2) or { panic('u') }, eur) or {
				panic('u')
			}
			for i in 0 .. n {
				acc = acc.add(parts[i], ctx2) or { panic('add extreme') }
			}
			assert acc.amount().mantissa() == extreme && acc.amount().scale() == 2
			unsafe { parts.free() }
		}
	}

	// Multi-currency ledger isolation: cross-currency quantize and Money.add/sub fail closed.
	q_eur := quantize(decimal.new_money(decimal.parse('100.005') or { panic('u') }, eur) or {
		panic('u')
	}, e_eur, .half_even) or { panic('u') }
	q_jpy := quantize(decimal.new_money(decimal.parse('1000.5') or { panic('u') }, jpy) or {
		panic('u')
	}, e_jpy, .half_even) or { panic('u') }
	if _ := quantize(q_eur, e_jpy, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_currency_mismatch
		errors.destroy_error(err)
	}
	if _ := q_eur.add(q_jpy, ctx2) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_currency_mismatch
		errors.destroy_error(err)
	}
	if _ := q_eur.sub(q_jpy, ctx2) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_currency_mismatch
		errors.destroy_error(err)
	}
}
