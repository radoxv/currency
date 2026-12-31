module main

import base.errors
import currency
import kernels.bytes as kbytes
import kernels.decimal

fn open_verified(table_text string) !currency.Registry {
	mut data := []u8{len: table_text.len, cap: table_text.len}
	defer {
		unsafe { data.free() }
	}
	for i in 0 .. table_text.len {
		data[i] = table_text[i]
	}
	dig := kbytes.sha256(data)
	mut digest_slice := []u8{len: currency.digest_len, cap: currency.digest_len}
	defer {
		unsafe { digest_slice.free() }
	}
	for i in 0 .. currency.digest_len {
		digest_slice[i] = dig[i]
	}
	return currency.open_table(data, digest_slice, 64)
}

fn run_multi_era_demo() ! {
	// Edition 1: SYN is active with 2 minor units starting 2000-01-01.
	ed1_text := 'CURRTBL 1\nedition synthetic-2026-ed1\nentries 1\nSYN 2000-01-01 - 2 synthetic:syn-era1\n'
	mut reg1 := open_verified(ed1_text)!
	defer {
		reg1.destroy()
	}

	syn := decimal.new_currency('SYN')!
	era1_day := currency.new_civil_day(2004, 12, 31)!
	gap_day := currency.new_civil_day(2005, 6, 15)!
	era2_day := currency.new_civil_day(2006, 1, 1)!

	e1_old := reg1.lookup(syn, era1_day)!
	if e1_old.minor_units != 2 || e1_old.provenance != 'synthetic:syn-era1' {
		return error('unexpected era 1 metadata in edition 1')
	}
	q1 := currency.quantize(decimal.new_money(decimal.parse('19.995')!, syn)!, e1_old,
		.half_even)!
	if q1.amount().mantissa() != 2000 || q1.amount().scale() != 2 {
		return error('expected era 1 quantization to produce 20.00 with scale 2')
	}

	// Edition 2: closes era 1 at [2000-01-01, 2005-01-01), leaves a 1-year retirement gap,
	// and re-introduces the SAME code SYN at [2006-01-01, open) with 0 minor units.
	ed2_text := 'CURRTBL 1\nedition synthetic-2026-ed2\nentries 2\nSYN 2000-01-01 2005-01-01 2 synthetic:syn-era1\nSYN 2006-01-01 - 0 synthetic:syn-era2\n'
	mut reg2 := open_verified(ed2_text)!
	defer {
		reg2.destroy()
	}
	if reg2.edition() != 'synthetic-2026-ed2' {
		return error('unexpected edition 2 table identifier')
	}
	if reg2.entry_count() != 2 {
		return error('expected two entries in edition 2')
	}

	// Era 1 remains valid on its last day 2004-12-31.
	e2_era1 := reg2.lookup(syn, era1_day)!
	if e2_era1.minor_units != 2 || e2_era1.is_open_ended() {
		return error('expected a closed era 1 interval with two minor units')
	}

	// Date inside the [2005-01-01, 2006-01-01) gap fails closed with err_outside_validity.
	if _ := reg2.lookup(syn, gap_day) {
		return error('expected gap day lookup to fail closed')
	} else {
		code := errors.code_of(err)
		errors.destroy_error(err)
		if code != currency.err_outside_validity {
			return error('expected gap day lookup to return err_outside_validity')
		}
	}

	// Era 2 starts on 2006-01-01 with 0 minor units under the same currency code.
	e2_era2 := reg2.lookup(syn, era2_day)!
	if e2_era2.minor_units != 0 || !e2_era2.is_open_ended()
		|| e2_era2.provenance != 'synthetic:syn-era2' {
		return error('unexpected era 2 metadata in edition 2')
	}
	q2 := currency.quantize(decimal.new_money(decimal.parse('19.995')!, syn)!, e2_era2,
		.half_even)!
	if q2.amount().mantissa() != 20 || q2.amount().scale() != 0 {
		return error('expected era 2 quantization to produce 20 with scale 0')
	}
}

fn main() {
	run_multi_era_demo() or {
		msg := errors.format_safe(err)
		errors.destroy_error(err)
		eprintln(msg)
		unsafe { msg.free() }
		exit(1)
	}
}
