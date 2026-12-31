module main

import base.errors
import currency
import kernels.bytes as kbytes
import kernels.decimal

fn run_demo() ! {
	table_text := 'CURRTBL 1\nedition synthetic-demo-2026\nentries 4\nEUR 1999-01-01 - 2 synthetic:eu-1999\nJPY 1953-01-01 - 0 synthetic:jp-1953\nKWD 1961-04-01 - 3 synthetic:kw-1961\nXAU 1978-01-01 - NA synthetic:metal-xau\n'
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

	mut reg := currency.open_table(data, digest_slice, 64)!
	defer {
		reg.destroy()
	}

	day := currency.new_civil_day(2026, 6, 15)!
	jpy := decimal.new_currency('JPY')!
	eur := decimal.new_currency('EUR')!
	kwd := decimal.new_currency('KWD')!
	xau := decimal.new_currency('XAU')!

	jpy_entry := reg.lookup(jpy, day)!
	eur_entry := reg.lookup(eur, day)!
	kwd_entry := reg.lookup(kwd, day)!
	xau_entry := reg.lookup(xau, day)!

	q_jpy := currency.quantize(decimal.new_money(decimal.parse('100.5')!, jpy)!, jpy_entry,
		.half_even)!
	quantized := currency.quantize(decimal.new_money(decimal.parse('12.345')!, eur)!,
		eur_entry, .half_even)!
	q_kwd := currency.quantize(decimal.new_money(decimal.parse('1.2')!, kwd)!, kwd_entry,
		.exact)!
	if q_jpy.amount().mantissa() != 100 || q_jpy.amount().scale() != 0 {
		return error('expected JPY quantization to produce 100 with scale 0')
	}
	if q_kwd.amount().mantissa() != 1200 || q_kwd.amount().scale() != 3 {
		return error('expected KWD quantization to produce 1.200 with scale 3')
	}

	// N.A. entries fail closed with err_minor_units_not_applicable.
	xau_money := decimal.new_money(decimal.parse('1.50')!, xau)!
	if _ := currency.quantize(xau_money, xau_entry, .half_even) {
		return error('expected N.A. currency quantization to fail')
	} else {
		code := errors.code_of(err)
		errors.destroy_error(err)
		if code != currency.err_minor_units_not_applicable {
			return error('expected N.A. quantization to return err_minor_units_not_applicable')
		}
	}

	mut parts := []decimal.Money{len: 3}
	defer {
		unsafe { parts.free() }
	}
	quantized.split_equal_into(mut parts)!

	mut buf := []u8{len: 48}
	defer {
		unsafe { buf.free() }
	}
	n := quantized.format_into(mut buf)!
	if n != 9 {
		return error('expected formatted EUR amount to occupy 9 bytes')
	}
	if reg.edition() != 'synthetic-demo-2026' {
		return error('unexpected demo table edition')
	}
	if reg.entry_count() != 4 {
		return error('expected four demo table entries')
	}
	if parts[0].amount().mantissa() + parts[1].amount().mantissa() +
		parts[2].amount().mantissa() != quantized.amount().mantissa() {
		return error('expected the split to preserve the quantized mantissa')
	}
}

fn main() {
	run_demo() or {
		msg := errors.format_safe(err)
		errors.destroy_error(err)
		eprintln(msg)
		unsafe { msg.free() }
		exit(1)
	}
}
