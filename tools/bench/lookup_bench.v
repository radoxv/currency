module main

import base.errors
import currency
import kernels.bytes as kbytes
import kernels.decimal
import time

struct LinearRow {
	curr_key  u32
	from_key  u32
	until_key u32
	has_until bool
	minor     u8
}

@[inline]
fn curr_key(c decimal.Currency) u32 {
	b := c.code_bytes()
	return (u32(b[0]) << 16) | (u32(b[1]) << 8) | u32(b[2])
}

@[inline]
fn day_key(d currency.CivilDay) u32 {
	return (u32(d.year()) << 9) | (u32(d.month()) << 5) | u32(d.day())
}

fn append_str(mut dst []u8, s string) {
	for i in 0 .. s.len {
		dst << s[i]
	}
}

fn append_day(mut dst []u8, d currency.CivilDay) {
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

fn build_500_table() !([]u8, []LinearRow) {
	mut buf := []u8{cap: 32768}
	mut rows := []LinearRow{cap: 500}
	append_str(mut buf, 'CURRTBL 1\nedition bench-500-hist\nentries 500\n')
	for c_idx in 0 .. 100 {
		code_num := c_idx * 2 + 1
		b0 := u8(`A` + (code_num / (26 * 26)) % 26)
		b1 := u8(`A` + (code_num / 26) % 26)
		b2 := u8(`A` + code_num % 26)
		ck := (u32(b0) << 16) | (u32(b1) << 8) | u32(b2)
		for era in 0 .. 5 {
			y_from := i32(1950 + era * 15)
			has_until := era < 4
			vf := currency.new_civil_day(y_from, 1, 1)!
			vu := if has_until {
				currency.new_civil_day(y_from + 15, 1, 1)!
			} else {
				currency.CivilDay{}
			}
			mu := u8((c_idx + era) % 4)
			rows << LinearRow{
				curr_key:  ck
				from_key:  day_key(vf)
				until_key: if has_until { day_key(vu) } else { u32(0) }
				has_until: has_until
				minor:     mu
			}
			buf << b0
			buf << b1
			buf << b2
			buf << ` `
			append_day(mut buf, vf)
			buf << ` `
			if has_until {
				append_day(mut buf, vu)
			} else {
				buf << `-`
			}
			buf << ` `
			buf << u8(`0` + mu)
			append_str(mut buf, ' bench:syn\n')
		}
	}
	return buf, rows
}

@[noinline]
fn linear_lookup(rows []LinearRow, c decimal.Currency, d currency.CivilDay, mut probes &u64) int {
	ck := curr_key(c)
	dk := day_key(d)
	mut steps := u64(0)
	for i in 0 .. rows.len {
		steps++
		r := rows[i]
		if r.curr_key == ck && dk >= r.from_key && (!r.has_until || dk < r.until_key) {
			unsafe {
				*probes += steps
			}
			return int(r.minor)
		}
	}
	unsafe {
		*probes += steps
	}
	return -1
}

@[noinline]
fn binary_lookup(reg &currency.Registry, c decimal.Currency, d currency.CivilDay) int {
	if e := reg.lookup(c, d) {
		return int(e.minor_units)
	} else {
		errors.destroy_error(err)
		return -1
	}
}

fn run_workload(label string, reg &currency.Registry, rows []LinearRow, q_curr []decimal.Currency, q_day []currency.CivilDay, rounds int) {
	total_ops := i64(rounds) * i64(q_curr.len)
	n := q_curr.len

	mut sw_bin := time.new_stopwatch()
	mut bin_acc := i64(0)
	for r in 0 .. rounds {
		shift := (r * 31) % n
		for i in 0 .. n {
			idx := (i + shift) % n
			bin_acc += i64(binary_lookup(reg, q_curr[idx], q_day[idx]))
		}
	}
	bin_ns := sw_bin.elapsed().nanoseconds()

	mut sw_lin := time.new_stopwatch()
	mut lin_acc := i64(0)
	mut lin_probes := u64(0)
	for r in 0 .. rounds {
		shift := (r * 31) % n
		for i in 0 .. n {
			idx := (i + shift) % n
			lin_acc += i64(linear_lookup(rows, q_curr[idx], q_day[idx], mut &lin_probes))
		}
	}
	lin_ns := sw_lin.elapsed().nanoseconds()

	assert bin_acc == lin_acc
	bin_ns_op := f64(bin_ns) / f64(total_ops)
	lin_ns_op := f64(lin_ns) / f64(total_ops)
	bin_mops := if bin_ns > 0 { f64(total_ops) * 1e3 / f64(bin_ns) } else { 0.0 }
	lin_mops := if lin_ns > 0 { f64(total_ops) * 1e3 / f64(lin_ns) } else { 0.0 }
	avg_lin_probes := f64(lin_probes) / f64(total_ops)
	speedup := if bin_ns > 0 { f64(lin_ns) / f64(bin_ns) } else { 0.0 }
	println('[${label}] entries=500 ops=${total_ops} checksum=${bin_acc}')
	println('  binary_search: total_ms=${f64(bin_ns) / 1e6:.3f} ns_per_op=${bin_ns_op:.2f} Mops/s=${bin_mops:.2f} (O(log2 500) <= 9 probes)')
	println('  linear_scan:   total_ms=${f64(lin_ns) / 1e6:.3f} ns_per_op=${lin_ns_op:.2f} Mops/s=${lin_mops:.2f} (avg_probes=${avg_lin_probes:.1f})')
	println('  speedup=${speedup:.2f}x')
}

fn run_bench() ! {
	mut table_bytes, mut rows := build_500_table()!
	defer {
		unsafe { table_bytes.free() }
		unsafe { rows.free() }
	}
	dig := kbytes.sha256(table_bytes)
	mut dig_slice := []u8{len: currency.digest_len, cap: currency.digest_len}
	defer {
		unsafe { dig_slice.free() }
	}
	for i in 0 .. currency.digest_len {
		dig_slice[i] = dig[i]
	}
	mut reg := currency.open_table(table_bytes, dig_slice, 500)!
	defer {
		reg.destroy()
	}

	mut hit_curr := []decimal.Currency{cap: 1000}
	mut hit_day := []currency.CivilDay{cap: 1000}
	mut mix_curr := []decimal.Currency{cap: 1000}
	mut mix_day := []currency.CivilDay{cap: 1000}
	defer {
		unsafe { hit_curr.free() }
		unsafe { hit_day.free() }
		unsafe { mix_curr.free() }
		unsafe { mix_day.free() }
	}
	mut cbuf := [3]u8{}
	for i in 0 .. 1000 {
		h_num := ((i * 37) % 100) * 2 + 1
		cbuf[0] = u8(`A` + (h_num / (26 * 26)) % 26)
		cbuf[1] = u8(`A` + (h_num / 26) % 26)
		cbuf[2] = u8(`A` + h_num % 26)
		hit_curr << decimal.new_currency(unsafe { tos(&cbuf[0], 3) })!
		hit_day << currency.new_civil_day(i32(1950 + (i * 17) % 75), u8(1 + i % 12), u8(1 + i % 28))!

		m_num := (i * 37) % 205
		cbuf[0] = u8(`A` + (m_num / (26 * 26)) % 26)
		cbuf[1] = u8(`A` + (m_num / 26) % 26)
		cbuf[2] = u8(`A` + m_num % 26)
		mix_curr << decimal.new_currency(unsafe { tos(&cbuf[0], 3) })!
		mix_day << currency.new_civil_day(i32(1945 + (i * 13) % 90), u8(1 + i % 12), u8(1 + i % 28))!
	}

	run_workload('hits_only', &reg, rows, hit_curr, hit_day, 500)
	run_workload('mixed_hit_miss', &reg, rows, mix_curr, mix_day, 500)
}

fn main() {
	run_bench() or {
		errors.destroy_error(err)
		eprintln('bench failed')
		exit(1)
	}
}
