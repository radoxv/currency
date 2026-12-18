module currency

import base.errors
import kernels.bytes as kbytes
import kernels.decimal

fn to_owned_bytes(s string) []u8 {
	mut out := []u8{len: s.len, cap: s.len}
	for i in 0 .. s.len {
		out[i] = s[i]
	}
	return out
}

fn sha256_slice(data []u8) []u8 {
	d := kbytes.sha256(data)
	mut out := []u8{len: digest_len, cap: digest_len}
	for i in 0 .. digest_len {
		out[i] = d[i]
	}
	return out
}

fn open_synthetic_table(text string, max_entries int) !Registry {
	mut raw := to_owned_bytes(text)
	defer {
		unsafe { raw.free() }
	}
	mut dig := sha256_slice(raw)
	defer {
		unsafe { dig.free() }
	}
	return open_table(raw, dig, max_entries)
}

fn synthetic_core_table() string {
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

fn test_civil_day_gregorian_leap_and_bounds() {
	assert version == '0.1.1'
	assert is_leap_year(2000)
	assert is_leap_year(2024)
	assert is_leap_year(1600)
	assert is_leap_year(2400)
	assert !is_leap_year(1900)
	assert !is_leap_year(2100)
	assert !is_leap_year(2023)
	assert is_leap_year(min_i32)
	assert days_in_month(min_i32, 2) == 29

	assert days_in_month(2000, 2) == 29
	assert days_in_month(1900, 2) == 28
	assert days_in_month(2026, 0) == 0
	assert days_in_month(2026, 13) == 0
	assert days_in_month(2026, 255) == 0

	d_min := new_civil_day(1, 1, 1) or { panic('unexpected') }
	assert d_min.is_valid() && d_min.year() == 1 && d_min.month() == 1 && d_min.day() == 1
	d_max := new_civil_day(9999, 12, 31) or { panic('unexpected') }
	assert d_max.is_valid() && d_max.compare(d_min) == 1
	assert d_min.compare(d_max) == -1
	assert d_min.equals(d_min)

	d_leap := new_civil_day(2000, 2, 29) or { panic('unexpected') }
	assert d_leap.is_valid()
	d_next := d_leap.next_day() or { panic('unexpected') }
	assert d_next.equals(new_civil_day(2000, 3, 1) or { panic('unexpected') })
	d_prev := d_next.prev_day() or { panic('unexpected') }
	assert d_prev.equals(d_leap)

	d_nonleap_feb := new_civil_day(1900, 2, 28) or { panic('unexpected') }
	d_nonleap_mar := d_nonleap_feb.next_day() or { panic('unexpected') }
	assert d_nonleap_mar.equals(new_civil_day(1900, 3, 1) or { panic('unexpected') })
	assert (d_nonleap_mar.prev_day() or { panic('unexpected') }).equals(d_nonleap_feb)

	d_yearend := new_civil_day(2025, 12, 31) or { panic('unexpected') }
	d_newyear := d_yearend.next_day() or { panic('unexpected') }
	assert d_newyear.equals(new_civil_day(2026, 1, 1) or { panic('unexpected') })
	assert (d_newyear.prev_day() or { panic('unexpected') }).equals(d_yearend)

	mut buf := []u8{len: 14}
	defer {
		unsafe { buf.free() }
	}
	for i in 0 .. buf.len {
		buf[i] = `S`
	}
	n := d_leap.format_into(mut buf) or { panic('unexpected') }
	assert n == 10
	assert buf[0] == `2` && buf[3] == `0` && buf[4] == `-` && buf[5] == `0` && buf[6] == `2`
		&& buf[7] == `-` && buf[8] == `2` && buf[9] == `9`
	// Oversized buffer suffix remains untouched.
	for i in 10 .. 14 {
		assert buf[i] == `S`
	}

	// All small buffer sizes 0..9 fail atomically leaving every sentinel byte untouched.
	for sz in 0 .. 10 {
		mut small := []u8{len: sz}
		for i in 0 .. sz {
			small[i] = u8(`A` + i)
		}
		if _ := d_leap.format_into(mut small) {
			assert false
		} else {
			assert errors.code_of(err) == err_buffer_too_small
			errors.destroy_error(err)
		}
		for i in 0 .. sz {
			assert small[i] == u8(`A` + i)
		}
		if small.cap > 0 {
			unsafe { small.free() }
		}
	}

	parsed := parse_civil_day('2024-02-29') or { panic('unexpected') }
	assert parsed.year() == 2024 && parsed.month() == 2 && parsed.day() == 29

	// Zero value and out-of-range dates fail closed with err_invalid_day.
	zero := CivilDay{}
	assert !zero.is_valid()
	assert !zero.equals(zero)
	assert zero.compare(d_min) == -1
	if _ := zero.next_day() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
	if _ := zero.prev_day() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
	if _ := zero.format_into(mut buf) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
	// Invalid CivilDay precedence over small buffer, leaving sentinel bytes untouched.
	mut tiny_buf := []u8{len: 4}
	defer {
		unsafe { tiny_buf.free() }
	}
	for i in 0 .. tiny_buf.len {
		tiny_buf[i] = `Q`
	}
	if _ := zero.format_into(mut tiny_buf) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
	for i in 0 .. tiny_buf.len {
		assert tiny_buf[i] == `Q`
	}
	// Extreme valid dates 0001-01-01 and 9999-12-31 format with exact leading zeros.
	assert (d_min.format_into(mut buf) or { panic('u') }) == 10
	assert unsafe { tos(&u8(buf.data), 10) } == '0001-01-01'
	assert (d_max.format_into(mut buf) or { panic('u') }) == 10
	assert unsafe { tos(&u8(buf.data), 10) } == '9999-12-31'

	if _ := d_min.prev_day() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
	if _ := d_max.next_day() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}

	invalid_years := [min_i32, i32(0), -1, -400, 10000, max_i32]!
	for y in invalid_years {
		if _ := new_civil_day(y, 1, 1) {
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_day
			errors.destroy_error(err)
		}
	}
	invalid_triples := [
		[i32(1900), 2, 29]!,
		[i32(2100), 2, 29]!,
		[i32(2023), 2, 29]!,
		[i32(2026), 0, 1]!,
		[i32(2026), 13, 1]!,
		[i32(2026), 4, 31]!,
		[i32(2026), 6, 31]!,
		[i32(2026), 9, 31]!,
		[i32(2026), 11, 31]!,
		[i32(2026), 1, 0]!,
		[i32(2026), 1, 32]!,
	]!
	for t in invalid_triples {
		if _ := new_civil_day(t[0], u8(t[1]), u8(t[2])) {
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_day
			errors.destroy_error(err)
		}
	}
	bad_strings := ['', '2026-1-01', '2026-01', '2026/01/01', '2023-02-29', '0000-01-01', 'abcd-01-01']!
	for s in bad_strings {
		if _ := parse_civil_day(s) {
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_day
			errors.destroy_error(err)
		}
	}
}

fn test_open_table_digest_copy_and_limits() {
	text := synthetic_core_table()
	mut raw := to_owned_bytes(text)
	mut dig := sha256_slice(raw)
	defer {
		unsafe { dig.free() }
	}

	mut reg := open_table(raw, dig, 16) or { panic('open_table failed') }
	defer {
		reg.destroy()
	}

	// Mutate and free caller's buffer immediately to prove Registry owns a deep copy.
	for i in 0 .. raw.len {
		raw[i] = `Z`
	}
	unsafe { raw.free() }

	assert reg.is_valid()
	assert reg.edition() == 'synthetic-core-2026'
	assert reg.entry_count() == 9
	assert reg.table_format_version() == table_format_v1
	// Cryptographic parity with tools/compile_currency_table.py (same canonical SHA-256).
	expected_core_sha := [
		u8(0x46),
		0x2f,
		0xd3,
		0x69,
		0xc9,
		0x01,
		0x33,
		0x90,
		0x5c,
		0x5d,
		0xcc,
		0xc8,
		0xfb,
		0xf3,
		0x24,
		0x2c,
		0x86,
		0x37,
		0x62,
		0x3b,
		0x23,
		0xe6,
		0x9a,
		0x43,
		0x51,
		0x86,
		0xf1,
		0xb2,
		0x80,
		0x54,
		0xb5,
		0x52,
	]!
	got_dig := reg.digest()
	for i in 0 .. digest_len {
		assert got_dig[i] == dig[i]
		assert got_dig[i] == expected_core_sha[i]
	}

	// 1-bit flipped data fails with err_digest_mismatch.
	mut tampered := to_owned_bytes(text)
	defer {
		unsafe { tampered.free() }
	}
	tampered[tampered.len - 2] ^= u8(1)
	if _ := open_table(tampered, dig, 16) {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		assert errors.category_of(err) == .corrupt
		errors.destroy_error(err)
	}

	// Wrong-length digest fails with err_digest_mismatch.
	mut orig := to_owned_bytes(text)
	defer {
		unsafe { orig.free() }
	}
	mut short_dig := []u8{len: 31}
	defer {
		unsafe { short_dig.free() }
	}
	if _ := open_table(orig, short_dig, 16) {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		assert errors.category_of(err) == .corrupt
		errors.destroy_error(err)
	}
	mut long_dig := []u8{len: 33}
	defer {
		unsafe { long_dig.free() }
	}
	if _ := open_table(orig, long_dig, 16) {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}

	// max_entries <= 0 and exceeded limits fail closed with err_limit_exceeded.
	if _ := open_table(orig, dig, 0) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		assert errors.category_of(err) == .limit_exceeded
		errors.destroy_error(err)
	}
	if _ := open_table(orig, dig, -5) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	if _ := open_table(orig, dig, 8) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Huge entry count exceeding max_entries fails with err_limit_exceeded without overflow.
	huge := 'CURRTBL 1\nedition huge\nentries 99999999999999999999\n'
	if _ := open_synthetic_table(huge, 100) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Declared count within permissive max_entries but exceeding feasible body bytes fails closed
	// with err_invalid_table without allocating a huge TableEntry array.
	infeasible := 'CURRTBL 1\nedition inf\nentries 5000000\n'
	if _ := open_synthetic_table(infeasible, 10000000) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	// Precedence: max_entries <= 0 beats bad digest and malformed body; bad digest beats malformed body.
	mut bad_body := to_owned_bytes('NOT_A_TABLE')
	defer {
		unsafe { bad_body.free() }
	}
	if _ := open_table(bad_body, short_dig, 0) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	if _ := open_table(bad_body, short_dig, 10) {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}

	// Empty valid table loads cleanly and reports err_unknown_currency on lookup.
	mut empty_reg := open_synthetic_table('CURRTBL 1\nedition empty-2026\nentries 0\n',
		10) or { panic('empty table failed') }
	defer {
		empty_reg.destroy()
	}
	assert empty_reg.is_valid() && empty_reg.entry_count() == 0
	eur := decimal.new_currency('EUR') or { panic('unexpected') }
	day := new_civil_day(2026, 1, 1) or { panic('unexpected') }
	if _ := empty_reg.lookup(eur, day) {
		assert false
	} else {
		assert errors.code_of(err) == err_unknown_currency
		errors.destroy_error(err)
	}
}

fn test_open_table_rejects_malformed_overlaps_and_unknown_coverage() {
	bad_tables := [
		'',
		'CURRTBL 2\nedition e\nentries 0\n',
		'CURRTBL 1\r\nedition e\r\nentries 0\r\n',
		'CURRTBL 1\nedition \nentries 0\n',
		'CURRTBL 1\nedition bad space\nentries 0\n',
		'CURRTBL 1\nedition e\nentries 01\nEUR 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\n',
		'CURRTBL 1\nedition e\nentries 0\nEUR 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEU 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\neur 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR - - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR UNKNOWN - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 2002-03 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 UNKNOWN 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 2005-01-01 2005-01-01 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 2005-01-02 2005-01-01 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 19 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 02 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - N.A. p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 2 p extra\n',
		'CURRTBL 1\nedition e\nentries 2\nUSD 1900-01-01 - 2 p\nEUR 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 2\nEUR 2000-01-01 2010-01-01 2 p\nEUR 2009-12-31 2020-01-01 2 p\n',
		'CURRTBL 1\nedition e\nentries 2\nEUR 2000-01-01 - 2 p\nEUR 2010-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 2\nEUR 2010-01-01 2020-01-01 2 p\nEUR 2000-01-01 2005-01-01 2 p\n',
		'CURRTBL 1\nedition e\nentries 0',
		'CURRTBL 1\nedition e\nentries 0\n\n',
		'CURRTBL 1\nedition e\nentries -1\n',
		'CURRTBL 1\nedition e\nentries +1\nEUR 1999-01-01 - 2 p\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 2 p',
		'CURRTBL 1\nedition e\x00x\nentries 0\n',
		'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 2 p\x00q\n',
	]!
	for t in bad_tables {
		if _ := open_synthetic_table(t, 16) {
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_table
			assert errors.category_of(err) == .invalid_input
			errors.destroy_error(err)
		}
	}

	// Direct negative max_entries guard on internal parse_entry_count helper.
	mut cnt_sample := to_owned_bytes('1')
	defer {
		unsafe { cnt_sample.free() }
	}
	assert !parse_entry_count(cnt_sample, 0, 1, -1).ok

	// Direct span-validation guard on internal split_five_space_fields helper.
	mut sample_line := to_owned_bytes('EUR 1999-01-01 - 2 p')
	defer {
		unsafe { sample_line.free() }
	}
	assert !split_five_space_fields(sample_line, -1, 5).ok
	assert !split_five_space_fields(sample_line, 5, 5).ok
	assert !split_five_space_fields(sample_line, 6, 5).ok
	assert !split_five_space_fields(sample_line, 0, sample_line.len + 1).ok
	assert split_five_space_fields(sample_line, 0, sample_line.len).ok

	// Token length & printable-ASCII boundaries: edition 128/129, provenance 256/257, 0x7f control.
	mut ed_ok_buf := []u8{cap: 512}
	defer {
		unsafe { ed_ok_buf.free() }
	}
	hdr1 := 'CURRTBL 1\nedition '
	for i in 0 .. hdr1.len {
		ed_ok_buf << hdr1[i]
	}
	for _ in 0 .. max_edition_len {
		ed_ok_buf << `E`
	}
	hdr_tail := '\nentries 1\nEUR 1999-01-01 - 2 '
	for i in 0 .. hdr_tail.len {
		ed_ok_buf << hdr_tail[i]
	}
	for _ in 0 .. max_provenance_len {
		ed_ok_buf << `P`
	}
	ed_ok_buf << `\n`
	mut dig_ok := sha256_slice(ed_ok_buf)
	defer {
		unsafe { dig_ok.free() }
	}
	mut reg_ok := open_table(ed_ok_buf, dig_ok, 4) or { panic('max token len failed') }
	assert reg_ok.edition().len == max_edition_len
	e_max := reg_ok.lookup(decimal.new_currency('EUR') or { panic('u') }, new_civil_day(2026,
		1, 1) or { panic('u') }) or { panic('u') }
	assert e_max.provenance.len == max_provenance_len
	reg_ok.destroy()

	// Edition length 129 rejected.
	mut ed_129 := []u8{cap: 200}
	defer {
		unsafe { ed_129.free() }
	}
	for i in 0 .. hdr1.len {
		ed_129 << hdr1[i]
	}
	for _ in 0 .. max_edition_len + 1 {
		ed_129 << `E`
	}
	tail_zero := '\nentries 0\n'
	for i in 0 .. tail_zero.len {
		ed_129 << tail_zero[i]
	}
	mut dig_129 := sha256_slice(ed_129)
	defer {
		unsafe { dig_129.free() }
	}
	if _ := open_table(ed_129, dig_129, 4) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	// Provenance length 257 and DEL (0x7f) byte rejected.
	mut prov_257 := []u8{cap: 360}
	defer {
		unsafe { prov_257.free() }
	}
	p_hdr := 'CURRTBL 1\nedition e\nentries 1\nEUR 1999-01-01 - 2 '
	for i in 0 .. p_hdr.len {
		prov_257 << p_hdr[i]
	}
	for _ in 0 .. max_provenance_len + 1 {
		prov_257 << `P`
	}
	prov_257 << `\n`
	mut dig_257 := sha256_slice(prov_257)
	defer {
		unsafe { dig_257.free() }
	}
	if _ := open_table(prov_257, dig_257, 4) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut prov_del := []u8{cap: 80}
	defer {
		unsafe { prov_del.free() }
	}
	for i in 0 .. p_hdr.len {
		prov_del << p_hdr[i]
	}
	prov_del << `p`
	prov_del << u8(0x7f)
	prov_del << `\n`
	mut dig_del := sha256_slice(prov_del)
	defer {
		unsafe { dig_del.free() }
	}
	if _ := open_table(prov_del, dig_del, 4) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}
}

fn test_lookup_boundaries_unknown_and_validity() {
	mut reg := open_synthetic_table(synthetic_core_table(), 16) or { panic('open failed') }
	defer {
		reg.destroy()
	}

	// Valid [A-Z]{3} currency absent from registry fails closed with err_unknown_currency.
	xyz := decimal.new_currency('XYZ') or { panic('unexpected') }
	mid_day := new_civil_day(2026, 6, 15) or { panic('unexpected') }
	if _ := reg.lookup(xyz, mid_day) {
		assert false
	} else {
		assert errors.code_of(err) == err_unknown_currency
		assert errors.category_of(err) == .not_found
		errors.destroy_error(err)
	}

	// DEM: [1948-06-21, 2002-03-01) — verify all 4 boundary points.
	dem := decimal.new_currency('DEM') or { panic('unexpected') }
	dem_before := new_civil_day(1948, 6, 20) or { panic('unexpected') }
	dem_start := new_civil_day(1948, 6, 21) or { panic('unexpected') }
	dem_last := new_civil_day(2002, 2, 28) or { panic('unexpected') }
	dem_retire := new_civil_day(2002, 3, 1) or { panic('unexpected') }

	if _ := reg.lookup(dem, dem_before) {
		assert false
	} else {
		assert errors.code_of(err) == err_outside_validity
		assert errors.category_of(err) == .not_found
		errors.destroy_error(err)
	}
	e_start := reg.lookup(dem, dem_start) or { panic('start failed') }
	assert e_start.is_valid() && !e_start.is_open_ended()
	assert e_start.has_minor_units && e_start.minor_units == 2
	assert e_start.provenance == 'synthetic:dem-retired'
	assert e_start.contains_day(dem_start) && e_start.contains_day(dem_last)
	assert !e_start.contains_day(dem_before) && !e_start.contains_day(dem_retire)

	e_last := reg.lookup(dem, dem_last) or { panic('last day failed') }
	assert e_last.minor_units == 2 && e_last.provenance == 'synthetic:dem-retired'

	if _ := reg.lookup(dem, dem_retire) {
		assert false
	} else {
		assert errors.code_of(err) == err_outside_validity
		assert errors.category_of(err) == .not_found
		errors.destroy_error(err)
	}

	// Contiguous + gapped multi-interval SYN lookup.
	syn := decimal.new_currency('SYN') or { panic('unexpected') }
	syn_e1 := reg.lookup(syn, new_civil_day(2004, 12, 31) or { panic('u') }) or { panic('u') }
	assert syn_e1.minor_units == 2 && syn_e1.provenance == 'synthetic:syn-era1'
	syn_e2 := reg.lookup(syn, new_civil_day(2005, 1, 1) or { panic('u') }) or { panic('u') }
	assert syn_e2.minor_units == 0 && syn_e2.provenance == 'synthetic:syn-era2'
	if _ := reg.lookup(syn, new_civil_day(2020, 6, 1) or { panic('u') }) {
		assert false
	} else {
		assert errors.code_of(err) == err_outside_validity
		errors.destroy_error(err)
	}
	syn_e3 := reg.lookup(syn, new_civil_day(2021, 1, 1) or { panic('u') }) or { panic('u') }
	assert syn_e3.is_open_ended() && syn_e3.minor_units == 3 && syn_e3.provenance == 'synthetic:syn-era3'

	// Uninitialized inputs fail closed with distinct codes.
	zero_reg := Registry{}
	assert !zero_reg.is_valid() && zero_reg.edition() == '' && zero_reg.entry_count() == 0
		&& zero_reg.table_format_version() == 0
	if _ := zero_reg.lookup(dem, dem_start) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := reg.lookup(decimal.Currency{}, dem_start) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := reg.lookup(dem, CivilDay{}) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_day
		errors.destroy_error(err)
	}
}

fn test_quantize_scales_na_errors_and_split_conservation() {
	mut reg := open_synthetic_table(synthetic_core_table(), 16) or { panic('open failed') }
	defer {
		reg.destroy()
	}
	day := new_civil_day(2026, 6, 15) or { panic('u') }
	jpy := decimal.new_currency('JPY') or { panic('u') }
	eur := decimal.new_currency('EUR') or { panic('u') }
	kwd := decimal.new_currency('KWD') or { panic('u') }
	xau := decimal.new_currency('XAU') or { panic('u') }

	e_jpy := reg.lookup(jpy, day) or { panic('u') }
	e_eur := reg.lookup(eur, day) or { panic('u') }
	e_kwd := reg.lookup(kwd, day) or { panic('u') }
	e_xau := reg.lookup(xau, day) or { panic('u') }

	assert e_jpy.has_minor_units && e_jpy.minor_units == 0
	assert e_eur.has_minor_units && e_eur.minor_units == 2
	assert e_kwd.has_minor_units && e_kwd.minor_units == 3
	assert !e_xau.has_minor_units && e_xau.minor_units == 0

	// Scale 0, 2, 3 quantization.
	q_jpy := quantize(decimal.new_money(decimal.parse('123.5') or { panic('u') }, jpy) or {
		panic('u')
	}, e_jpy, .half_even) or { panic('u') }
	assert q_jpy.amount().mantissa() == 124 && q_jpy.amount().scale() == 0

	q_eur := quantize(decimal.new_money(decimal.parse('-12.345') or { panic('u') }, eur) or {
		panic('u')
	}, e_eur, .half_even) or { panic('u') }
	assert q_eur.amount().mantissa() == -1234 && q_eur.amount().scale() == 2

	q_kwd := quantize(decimal.new_money(decimal.parse('1.2') or { panic('u') }, kwd) or {
		panic('u')
	}, e_kwd, .exact) or { panic('u') }
	assert q_kwd.amount().mantissa() == 1200 && q_kwd.amount().scale() == 3

	// Negative split conservation: -0.01 / 3 -> [-0.01, 0.00, 0.00], exact sum -0.01.
	neg_cent_raw := decimal.new_money(decimal.parse('-0.010') or { panic('u') }, eur) or {
		panic('u')
	}
	neg_cent := quantize(neg_cent_raw, e_eur, .exact) or { panic('u') }
	mut parts := []decimal.Money{len: 3}
	defer {
		unsafe { parts.free() }
	}
	neg_cent.split_equal_into(mut parts) or { panic('u') }
	assert parts[0].amount().mantissa() == -1 && parts[0].amount().scale() == 2
	assert parts[1].amount().mantissa() == 0 && parts[1].amount().scale() == 2
	assert parts[2].amount().mantissa() == 0 && parts[2].amount().scale() == 2
	ctx2 := decimal.new_context(2, .exact) or { panic('u') }
	s01 := parts[0].add(parts[1], ctx2) or { panic('u') }
	s_all := s01.add(parts[2], ctx2) or { panic('u') }
	assert s_all.amount().equals_numeric(neg_cent.amount())

	// N.A. fails with err_minor_units_not_applicable (never defaults to scale 0).
	m_xau := decimal.new_money(decimal.parse('1.2345') or { panic('u') }, xau) or { panic('u') }
	if _ := quantize(m_xau, e_xau, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_minor_units_not_applicable
		assert errors.category_of(err) == .unsupported
		errors.destroy_error(err)
	}

	// .unset and out-of-enum rounding fail with err_invalid_rounding.
	m_eur := decimal.new_money(decimal.parse('1.234') or { panic('u') }, eur) or { panic('u') }
	if _ := quantize(m_eur, e_eur, .unset) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_rounding
		errors.destroy_error(err)
	}
	raw_bad_mode := 99
	bad_mode := unsafe { decimal.RoundingMode(raw_bad_mode) }
	if _ := quantize(m_eur, e_eur, bad_mode) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_rounding
		errors.destroy_error(err)
	}

	// Competing failure precedence:
	// uninitialized > invalid_rounding > currency_mismatch > minor_units_not_applicable.
	if _ := quantize(decimal.Money{}, e_eur, .unset) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := quantize(m_eur, e_jpy, .unset) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_rounding
		errors.destroy_error(err)
	}
	if _ := quantize(m_eur, e_xau, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_currency_mismatch
		errors.destroy_error(err)
	}

	// Struct-updated EntryView tampering with policy fields fails closed with err_uninitialized.
	altered_na := EntryView{
		...e_xau
		has_minor_units: true
		minor_units:     0
	}
	assert !altered_na.is_valid()
	if _ := quantize(m_xau, altered_na, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	altered_scale := EntryView{
		...e_eur
		minor_units: 0
	}
	assert !altered_scale.is_valid()
	if _ := quantize(m_eur, altered_scale, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// Mismatched currency fails with err_currency_mismatch.
	if _ := quantize(m_eur, e_jpy, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_currency_mismatch
		assert errors.category_of(err) == .conflict
		errors.destroy_error(err)
	}

	// Zero-value Money{} and EntryView{} fail with err_uninitialized.
	if _ := quantize(decimal.Money{}, e_eur, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := quantize(m_eur, EntryView{}, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// .exact rejects inexact rounding with decimal.err_inexact.
	if _ := quantize(m_eur, e_eur, .exact) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_inexact
		errors.destroy_error(err)
	}

	// Scale-up overflow propagates decimal.err_overflow.
	big_eur := decimal.new_money(decimal.from_i64(max_i64), eur) or { panic('u') }
	if _ := quantize(big_eur, e_eur, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == decimal.err_overflow
		errors.destroy_error(err)
	}
}

fn test_lsan_lifecycle_idempotent_destroy_and_error_paths() {
	text := synthetic_core_table()
	eur := decimal.new_currency('EUR') or { panic('u') }
	xyz := decimal.new_currency('XYZ') or { panic('u') }
	xau := decimal.new_currency('XAU') or { panic('u') }
	day := new_civil_day(2026, 6, 15) or { panic('u') }
	amt := decimal.parse('42.555') or { panic('u') }
	m_eur := decimal.new_money(amt, eur) or { panic('u') }
	m_xau := decimal.new_money(amt, xau) or { panic('u') }

	for _ in 0 .. 16 {
		mut reg := open_synthetic_table(text, 32) or { panic('open failed') }
		ed := reg.edition()
		assert ed == 'synthetic-core-2026'
		dig := reg.digest()
		assert dig[0] != 0 || dig[1] != 0
		view := reg.lookup(eur, day) or { panic('lookup failed') }
		assert view.provenance == 'synthetic:eur-active'
		q := quantize(m_eur, view, .half_even) or { panic('quantize failed') }
		assert q.amount().mantissa() == 4256

		if _ := reg.lookup(xyz, day) {
			assert false
		} else {
			errors.destroy_error(err)
		}
		xau_view := reg.lookup(xau, day) or { panic('xau lookup failed') }
		if _ := quantize(m_xau, xau_view, .half_even) {
			assert false
		} else {
			errors.destroy_error(err)
		}

		// Idempotent double destroy() and post-destroy fail-closed lookup.
		reg.destroy()
		reg.destroy()
		assert !reg.is_valid()
		assert reg.edition() == ''
		assert reg.entry_count() == 0
		assert reg.table_format_version() == 0
		if _ := reg.lookup(eur, day) {
			assert false
		} else {
			assert errors.code_of(err) == err_uninitialized
			errors.destroy_error(err)
		}
	}
}

fn test_entry_view_tamper_resistance_all_public_fields() {
	mut reg := open_synthetic_table(synthetic_core_table(), 16) or { panic('open failed') }
	defer {
		reg.destroy()
	}
	day := new_civil_day(2026, 6, 15) or { panic('u') }
	other_day := new_civil_day(2020, 1, 1) or { panic('u') }
	dem_day := new_civil_day(1999, 6, 15) or { panic('u') }
	eur := decimal.new_currency('EUR') or { panic('u') }
	usd := decimal.new_currency('USD') or { panic('u') }
	dem := decimal.new_currency('DEM') or { panic('u') }

	e_eur := reg.lookup(eur, day) or { panic('u') }
	e_dem := reg.lookup(dem, dem_day) or { panic('u') }
	m_eur := decimal.new_money(decimal.parse('10.005') or { panic('u') }, eur) or { panic('u') }
	m_dem := decimal.new_money(decimal.parse('10.005') or { panic('u') }, dem) or { panic('u') }

	// Tampering valid_until on an open-ended entry must fail closed.
	altered_open_until := EntryView{
		...e_eur
		valid_until: other_day
	}
	assert !altered_open_until.is_valid()
	assert !altered_open_until.is_open_ended()
	assert !altered_open_until.contains_day(day)
	if _ := quantize(m_eur, altered_open_until, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// Tampering provenance (same-length spoof, byte-identical clone, different length, or empty) must fail closed.
	assert e_eur.provenance.len == 20
	altered_same_len_prov := EntryView{
		...e_eur
		provenance: 'synthetic:usd-active'
	}
	assert altered_same_len_prov.provenance.len == e_eur.provenance.len
	assert !altered_same_len_prov.is_valid()
	if _ := quantize(m_eur, altered_same_len_prov, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	mut cloned_prov := e_eur.provenance.clone()
	defer {
		unsafe { cloned_prov.free() }
	}
	altered_cloned_prov := EntryView{
		...e_eur
		provenance: cloned_prov
	}
	assert altered_cloned_prov.provenance == e_eur.provenance
	assert !altered_cloned_prov.is_valid()
	if _ := quantize(m_eur, altered_cloned_prov, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	altered_prov := EntryView{
		...e_eur
		provenance: 'forged:provenance'
	}
	assert !altered_prov.is_valid()
	if _ := quantize(m_eur, altered_prov, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	altered_empty_prov := EntryView{
		...e_eur
		provenance: ''
	}
	assert !altered_empty_prov.is_valid()
	if _ := quantize(m_eur, altered_empty_prov, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// Tampering currency, valid_from, valid_until (bounded), or has_valid_until must fail closed.
	altered_curr := EntryView{
		...e_eur
		currency: usd
	}
	assert !altered_curr.is_valid()
	altered_from := EntryView{
		...e_eur
		valid_from: other_day
	}
	assert !altered_from.is_valid()
	altered_bounded_until := EntryView{
		...e_dem
		valid_until: other_day
	}
	assert !altered_bounded_until.is_valid()
	if _ := quantize(m_dem, altered_bounded_until, .half_even) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	altered_has_until := EntryView{
		...e_dem
		has_valid_until: false
	}
	assert !altered_has_until.is_valid()
}

struct CurrencyTsanArg {
mut:
	reg_ptr   voidptr = unsafe { nil }
	worker_id int
	ok        bool
}

fn currency_tsan_worker(raw voidptr) bool {
	mut arg := unsafe { &CurrencyTsanArg(raw) }
	reg := unsafe { &Registry(arg.reg_ptr) }
	eur := decimal.new_currency('EUR') or {
		errors.destroy_error(err)
		return false
	}
	jpy := decimal.new_currency('JPY') or {
		errors.destroy_error(err)
		return false
	}
	day := new_civil_day(2026, 6, 15) or {
		errors.destroy_error(err)
		return false
	}
	amt := decimal.parse('123.455') or {
		errors.destroy_error(err)
		return false
	}
	m_eur := decimal.new_money(amt, eur) or {
		errors.destroy_error(err)
		return false
	}
	m_jpy := decimal.new_money(amt, jpy) or {
		errors.destroy_error(err)
		return false
	}
	for i := 0; i < 64; i++ {
		e_eur := reg.lookup(eur, day) or {
			errors.destroy_error(err)
			return false
		}
		q_eur := quantize(m_eur, e_eur, .half_even) or {
			errors.destroy_error(err)
			return false
		}
		if q_eur.amount().mantissa() != 12346 || q_eur.amount().scale() != 2 {
			return false
		}
		e_jpy := reg.lookup(jpy, day) or {
			errors.destroy_error(err)
			return false
		}
		q_jpy := quantize(m_jpy, e_jpy, .half_even) or {
			errors.destroy_error(err)
			return false
		}
		if q_jpy.amount().mantissa() != 123 || q_jpy.amount().scale() != 0 {
			return false
		}
	}
	arg.ok = true
	return true
}

fn test_concurrent_registry_lookup_and_quantize_tsan() {
	mut reg := &Registry{}
	unsafe {
		*reg = open_synthetic_table(synthetic_core_table(), 16) or {
			free(reg)
			errors.destroy_error(err)
			assert false
			return
		}
	}
	defer {
		reg.destroy()
		unsafe { free(reg) }
	}
	worker_count := 4
	mut args := []CurrencyTsanArg{len: worker_count, cap: worker_count}
	defer {
		unsafe { args.free() }
	}
	for i := 0; i < worker_count; i++ {
		args[i] = CurrencyTsanArg{
			reg_ptr:   voidptr(reg)
			worker_id: i
		}
	}
	mut threads := []thread bool{cap: worker_count}
	for i := 0; i < worker_count; i++ {
		threads << spawn currency_tsan_worker(voidptr(unsafe { &args[i] }))
	}
	mut results := threads.wait()
	defer {
		unsafe {
			threads.free()
			results.free()
		}
	}
	assert results.len == worker_count
	for i := 0; i < worker_count; i++ {
		assert results[i] && args[i].ok
	}
}
