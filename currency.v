// Module currency provides an explicit-policy ISO 4217 currency registry and exact
// monetary quantization over SHA-256 verified tables with half-open validity intervals
// [valid_from, valid_until). Zero floating-point operations; supports default GC and -gc none.
module currency

import base.errors
import kernels.bytes as kbytes
import kernels.decimal

// version is the semantic release version of module currency (matches v.mod).
pub const version = '0.1.0'

// table_format_v1 is the canonical text table format version supported by open_table.
pub const table_format_v1 = u16(1)

// min_civil_year and max_civil_year bound valid proleptic Gregorian ISO 8601 years.
pub const min_civil_year = i32(1)
pub const max_civil_year = i32(9999)

// max_edition_len and max_provenance_len bound metadata token lengths in table v1.
pub const max_edition_len = 128
pub const max_provenance_len = 256

// digest_len is the required SHA-256 digest length in bytes.
pub const digest_len = 32

// Shortest canonical entry line: "AAA 0001-01-01 - 0 p\n" = 21 bytes.
const min_entry_line_bytes = 21

// Local stable error codes for module currency (270000..270099; repo allocation 270000..271999).
pub const err_invalid_day = 270001
pub const err_invalid_table = 270002
pub const err_digest_mismatch = 270003
pub const err_limit_exceeded = 270004
pub const err_uninitialized = 270005
pub const err_unknown_currency = 270006
pub const err_outside_validity = 270007
pub const err_minor_units_not_applicable = 270008
pub const err_invalid_rounding = 270009
pub const err_currency_mismatch = 270010
pub const err_buffer_too_small = 270011

// CivilDay represents a verified proleptic Gregorian calendar date in 0001-01-01..9999-12-31.
// Value type (0 heap allocations). Zero value CivilDay{} is invalid (is_valid() == false).
pub struct CivilDay {
	y     i32
	m     u8
	d     u8
	valid bool
}

// is_leap_year reports whether year is a leap year under exact proleptic Gregorian 4/100/400 rules.
pub fn is_leap_year(year i32) bool {
	return (year % 4 == 0) && ((year % 100 != 0) || (year % 400 == 0))
}

// days_in_month returns the number of days in (year, month), or 0 if month is outside 1..12.
pub fn days_in_month(year i32, month u8) u8 {
	return match month {
		1, 3, 5, 7, 8, 10, 12 { u8(31) }
		4, 6, 9, 11 { u8(30) }
		2 {
			if is_leap_year(year) { u8(29) } else { u8(28) }
		}
		else { u8(0) }
	}
}

fn validate_civil_day(year i32, month u8, day u8) CivilDay {
	if year < min_civil_year || year > max_civil_year {
		return CivilDay{}
	}
	if month < 1 || month > 12 {
		return CivilDay{}
	}
	max_d := days_in_month(year, month)
	if day < 1 || day > max_d {
		return CivilDay{}
	}
	return CivilDay{
		y:     year
		m:     month
		d:     day
		valid: true
	}
}

// new_civil_day validates and constructs a proleptic Gregorian CivilDay.
// Fails closed with err_invalid_day for out-of-range years, invalid months, or invalid leap days.
pub fn new_civil_day(year i32, month u8, day u8) !CivilDay {
	cd := validate_civil_day(year, month, day)
	if !cd.valid {
		return errors.new_literal(err_invalid_day, .invalid_input, 'invalid proleptic Gregorian civil day')
	}
	return cd
}

fn parse_civil_day_bytes(data []u8, off int, length int) CivilDay {
	if length != 10 || off < 0 || off > data.len - 10 {
		return CivilDay{}
	}
	if data[off + 4] != `-` || data[off + 7] != `-` {
		return CivilDay{}
	}
	d0 := data[off]
	d1 := data[off + 1]
	d2 := data[off + 2]
	d3 := data[off + 3]
	d5 := data[off + 5]
	d6 := data[off + 6]
	d8 := data[off + 8]
	d9 := data[off + 9]
	if d0 < `0` || d0 > `9` || d1 < `0` || d1 > `9` || d2 < `0` || d2 > `9` || d3 < `0` || d3 > `9`
		|| d5 < `0` || d5 > `9` || d6 < `0` || d6 > `9` || d8 < `0` || d8 > `9` || d9 < `0`
		|| d9 > `9` {
		return CivilDay{}
	}
	year := i32(d0 - `0`) * 1000 + i32(d1 - `0`) * 100 + i32(d2 - `0`) * 10 + i32(d3 - `0`)
	month := u8((d5 - `0`) * 10 + (d6 - `0`))
	day := u8((d8 - `0`) * 10 + (d9 - `0`))
	return validate_civil_day(year, month, day)
}

// parse_civil_day parses a strict 10-byte canonical YYYY-MM-DD civil date.
pub fn parse_civil_day(text string) !CivilDay {
	if text.len != 10 {
		return errors.new_literal(err_invalid_day, .invalid_input, 'civil day must be YYYY-MM-DD')
	}
	if text[4] != `-` || text[7] != `-` {
		return errors.new_literal(err_invalid_day, .invalid_input, 'civil day must be YYYY-MM-DD')
	}
	d0 := text[0]
	d1 := text[1]
	d2 := text[2]
	d3 := text[3]
	d5 := text[5]
	d6 := text[6]
	d8 := text[8]
	d9 := text[9]
	if d0 < `0` || d0 > `9` || d1 < `0` || d1 > `9` || d2 < `0` || d2 > `9` || d3 < `0` || d3 > `9`
		|| d5 < `0` || d5 > `9` || d6 < `0` || d6 > `9` || d8 < `0` || d8 > `9` || d9 < `0`
		|| d9 > `9` {
		return errors.new_literal(err_invalid_day, .invalid_input, 'invalid digit in civil day')
	}
	year := i32(d0 - `0`) * 1000 + i32(d1 - `0`) * 100 + i32(d2 - `0`) * 10 + i32(d3 - `0`)
	month := u8((d5 - `0`) * 10 + (d6 - `0`))
	day := u8((d8 - `0`) * 10 + (d9 - `0`))
	return new_civil_day(year, month, day)
}

// is_valid reports whether d was constructed as a valid CivilDay.
pub fn (d CivilDay) is_valid() bool {
	return d.valid
}

// year returns the Gregorian year (0 if invalid).
pub fn (d CivilDay) year() i32 {
	return d.y
}

// month returns the month 1..12 (0 if invalid).
pub fn (d CivilDay) month() u8 {
	return d.m
}

// day returns the day of month 1..31 (0 if invalid).
pub fn (d CivilDay) day() u8 {
	return d.d
}

@[inline]
fn (d CivilDay) ordinal_key() u32 {
	if !d.valid {
		return 0
	}
	return (u32(d.y) << 9) | (u32(d.m) << 5) | u32(d.d)
}

// equals reports whether d and other are both valid and represent the same Gregorian date.
pub fn (d CivilDay) equals(other CivilDay) bool {
	return d.valid && other.valid && d.y == other.y && d.m == other.m && d.d == other.d
}

// compare returns -1, 0, or +1 under chronological ordering (invalid sorts before all valid dates).
pub fn (d CivilDay) compare(other CivilDay) int {
	a := d.ordinal_key()
	b := other.ordinal_key()
	if a < b {
		return -1
	}
	if a > b {
		return 1
	}
	return 0
}

// next_day returns the immediately following Gregorian CivilDay, failing on invalid or 9999-12-31.
pub fn (d CivilDay) next_day() !CivilDay {
	if !d.valid {
		return errors.new_literal(err_invalid_day, .invalid_input, 'uninitialized civil day')
	}
	max_d := days_in_month(d.y, d.m)
	if d.d < max_d {
		return CivilDay{
			y:     d.y
			m:     d.m
			d:     d.d + 1
			valid: true
		}
	}
	if d.m < 12 {
		return CivilDay{
			y:     d.y
			m:     d.m + 1
			d:     1
			valid: true
		}
	}
	if d.y >= max_civil_year {
		return errors.new_literal(err_invalid_day, .invalid_input, 'civil day overflow past 9999-12-31')
	}
	return CivilDay{
		y:     d.y + 1
		m:     1
		d:     1
		valid: true
	}
}

// prev_day returns the immediately preceding Gregorian CivilDay, failing on invalid or 0001-01-01.
pub fn (d CivilDay) prev_day() !CivilDay {
	if !d.valid {
		return errors.new_literal(err_invalid_day, .invalid_input, 'uninitialized civil day')
	}
	if d.d > 1 {
		return CivilDay{
			y:     d.y
			m:     d.m
			d:     d.d - 1
			valid: true
		}
	}
	if d.m > 1 {
		prev_m := d.m - 1
		return CivilDay{
			y:     d.y
			m:     prev_m
			d:     days_in_month(d.y, prev_m)
			valid: true
		}
	}
	if d.y <= min_civil_year {
		return errors.new_literal(err_invalid_day, .invalid_input, 'civil day underflow before 0001-01-01')
	}
	return CivilDay{
		y:     d.y - 1
		m:     12
		d:     31
		valid: true
	}
}

// format_into writes YYYY-MM-DD into buf (0 heap allocations, atomic on small buffer).
pub fn (d CivilDay) format_into(mut buf []u8) !int {
	if !d.valid {
		return errors.new_literal(err_invalid_day, .invalid_input, 'uninitialized civil day')
	}
	if buf.len < 10 {
		return errors.new_literal(err_buffer_too_small, .invalid_input, 'buffer too small for YYYY-MM-DD')
	}
	buf[0] = u8(`0` + (d.y / 1000) % 10)
	buf[1] = u8(`0` + (d.y / 100) % 10)
	buf[2] = u8(`0` + (d.y / 10) % 10)
	buf[3] = u8(`0` + d.y % 10)
	buf[4] = `-`
	buf[5] = u8(`0` + d.m / 10)
	buf[6] = u8(`0` + d.m % 10)
	buf[7] = `-`
	buf[8] = u8(`0` + d.d / 10)
	buf[9] = u8(`0` + d.d % 10)
	return 10
}

// EntryView is a non-owning read-only view of a verified currency registry entry.
// Valid only while the owning Registry remains alive and undestroyed (no destroy() method).
// Zero value EntryView{} and struct-updated copies with altered policy or metadata fields fail closed in quantize().
pub struct EntryView {
	valid                bool
	verified_curr_key    u32
	verified_from_key    u32
	verified_until_key   u32
	verified_has_until   bool
	verified_has_minor   bool
	verified_minor_units u8
	verified_prov_ptr    &u8 = unsafe { nil }
	verified_prov_len    int
pub:
	currency        decimal.Currency
	valid_from      CivilDay
	valid_until     CivilDay
	has_valid_until bool
	has_minor_units bool
	minor_units     u8
	provenance      string
}

// is_valid reports whether e is an unmodified verified view produced by Registry.lookup.
pub fn (e EntryView) is_valid() bool {
	if !e.valid || !e.currency.is_valid() || !e.valid_from.is_valid() {
		return false
	}
	if currency_key(e.currency) != e.verified_curr_key {
		return false
	}
	if e.valid_from.ordinal_key() != e.verified_from_key {
		return false
	}
	if e.has_valid_until != e.verified_has_until {
		return false
	}
	if e.has_valid_until {
		if !e.valid_until.is_valid() || e.valid_until.ordinal_key() != e.verified_until_key
			|| e.valid_from.compare(e.valid_until) >= 0 {
			return false
		}
	} else if e.valid_until.is_valid() || e.verified_until_key != 0 {
		return false
	}
	if e.has_minor_units != e.verified_has_minor || e.minor_units != e.verified_minor_units {
		return false
	}
	if e.has_minor_units {
		if e.minor_units > decimal.max_decimal_scale {
			return false
		}
	} else if e.minor_units != 0 {
		return false
	}
	if e.verified_prov_ptr == unsafe { nil } || e.verified_prov_len <= 0
		|| e.provenance.len != e.verified_prov_len || e.provenance.str != e.verified_prov_ptr {
		return false
	}
	return true
}

// is_open_ended reports whether e is valid and has no upper retirement date ([valid_from, +inf)).
pub fn (e EntryView) is_open_ended() bool {
	return e.is_valid() && !e.has_valid_until
}

// contains_day reports whether day lies inside e's half-open interval [valid_from, valid_until).
pub fn (e EntryView) contains_day(day CivilDay) bool {
	if !e.is_valid() || !day.is_valid() {
		return false
	}
	if day.compare(e.valid_from) < 0 {
		return false
	}
	if e.has_valid_until && day.compare(e.valid_until) >= 0 {
		return false
	}
	return true
}

struct TableEntry {
	sort_key        u64
	curr_key        u32
	valid_from_key  u32
	valid_until_key u32
	currency        decimal.Currency
	valid_from      CivilDay
	valid_until     CivilDay
	has_valid_until bool
	has_minor_units bool
	minor_units     u8
	prov_off        int
	prov_len        int
}

struct RegistryState {
	format_version u16
	digest         [32]u8
	edition_off    int
	edition_len    int
mut:
	raw     []u8
	entries []TableEntry
}

// Registry owns a verified, immutable copy of a currency table.
// Single owner; release via idempotent destroy() under -gc none.
// Zero value Registry{} is invalid (is_valid() == false) and fails closed on lookup().
pub struct Registry {
mut:
	state &RegistryState = unsafe { nil }
}

@[inline]
fn currency_key(c decimal.Currency) u32 {
	b := c.code_bytes()
	return (u32(b[0]) << 16) | (u32(b[1]) << 8) | u32(b[2])
}

@[inline]
fn make_sort_key(curr_key u32, day_key u32) u64 {
	return (u64(curr_key) << 32) | u64(day_key)
}

fn is_printable_token(data []u8, off int, length int, max_len int) bool {
	if length <= 0 || length > max_len || off < 0 || off > data.len - length {
		return false
	}
	for i in 0 .. length {
		b := data[off + i]
		if b < 0x21 || b > 0x7e {
			return false
		}
	}
	return true
}

fn bytes_match_literal(data []u8, off int, length int, lit string) bool {
	if length != lit.len || off < 0 || off > data.len - length {
		return false
	}
	for i in 0 .. length {
		if data[off + i] != lit[i] {
			return false
		}
	}
	return true
}

struct LineSpan {
	start int
	end   int
	next  int
	ok    bool
}

fn next_lf_line(data []u8, pos int) LineSpan {
	if pos < 0 || pos >= data.len {
		return LineSpan{}
	}
	mut i := pos
	for i < data.len {
		b := data[i]
		if b == `\r` {
			return LineSpan{}
		}
		if b == `\n` {
			return LineSpan{
				start: pos
				end:   i
				next:  i + 1
				ok:    true
			}
		}
		i++
	}
	return LineSpan{}
}

struct ParsedCount {
	value    int
	ok       bool
	exceeded bool
}

fn parse_entry_count(data []u8, off int, length int, max_entries int) ParsedCount {
	if max_entries < 0 || length <= 0 || off < 0 || off > data.len - length {
		return ParsedCount{}
	}
	if length > 1 && data[off] == `0` {
		return ParsedCount{}
	}
	for i in 0 .. length {
		b := data[off + i]
		if b < `0` || b > `9` {
			return ParsedCount{}
		}
	}
	max_u := u64(max_entries)
	mut val := u64(0)
	for i in 0 .. length {
		d := u64(data[off + i] - `0`)
		if d > max_u || val > (max_u - d) / 10 {
			return ParsedCount{
				ok:       true
				exceeded: true
			}
		}
		val = val * 10 + d
	}
	return ParsedCount{
		value: int(val)
		ok:    true
	}
}

struct ParsedMinorUnits {
	has_minor_units bool
	minor_units     u8
	ok              bool
}

fn parse_minor_units_bytes(data []u8, off int, length int) ParsedMinorUnits {
	if length <= 0 || off < 0 || off > data.len - length {
		return ParsedMinorUnits{}
	}
	if length == 2 && data[off] == `N` && data[off + 1] == `A` {
		return ParsedMinorUnits{
			has_minor_units: false
			minor_units:     0
			ok:              true
		}
	}
	if length == 1 {
		b0 := data[off]
		if b0 >= `0` && b0 <= `9` {
			return ParsedMinorUnits{
				has_minor_units: true
				minor_units:     b0 - `0`
				ok:              true
			}
		}
		return ParsedMinorUnits{}
	}
	if length == 2 {
		b0 := data[off]
		b1 := data[off + 1]
		if b0 == `1` && b1 >= `0` && b1 <= `8` {
			return ParsedMinorUnits{
				has_minor_units: true
				minor_units:     u8(10) + (b1 - `0`)
				ok:              true
			}
		}
	}
	return ParsedMinorUnits{}
}

struct EntryFields {
mut:
	off [5]int
	len [5]int
	ok  bool
}

fn split_five_space_fields(data []u8, start int, end int) EntryFields {
	if start < 0 || end <= start || end > data.len {
		return EntryFields{}
	}
	mut res := EntryFields{}
	mut field_idx := 0
	mut cur_start := start
	for i := start; i < end; i++ {
		if data[i] == ` ` {
			if field_idx >= 4 || i == cur_start {
				return EntryFields{}
			}
			res.off[field_idx] = cur_start
			res.len[field_idx] = i - cur_start
			field_idx++
			cur_start = i + 1
		}
	}
	if field_idx != 4 || cur_start >= end {
		return EntryFields{}
	}
	res.off[4] = cur_start
	res.len[4] = end - cur_start
	res.ok = true
	return res
}

struct ParsedHeader {
	edition_off int
	edition_len int
	entry_count int
	body_pos    int
	exceeded    bool
	ok          bool
}

fn parse_table_header(data []u8, max_entries int) ParsedHeader {
	line1 := next_lf_line(data, 0)
	if !line1.ok || !bytes_match_literal(data, line1.start, line1.end - line1.start, 'CURRTBL 1') {
		return ParsedHeader{}
	}
	line2 := next_lf_line(data, line1.next)
	if !line2.ok {
		return ParsedHeader{}
	}
	ed_prefix := 'edition '
	line2_len := line2.end - line2.start
	if line2_len <= ed_prefix.len
		|| !bytes_match_literal(data, line2.start, ed_prefix.len, ed_prefix) {
		return ParsedHeader{}
	}
	edition_off := line2.start + ed_prefix.len
	edition_len := line2_len - ed_prefix.len
	if !is_printable_token(data, edition_off, edition_len, max_edition_len) {
		return ParsedHeader{}
	}
	line3 := next_lf_line(data, line2.next)
	if !line3.ok {
		return ParsedHeader{}
	}
	cnt_prefix := 'entries '
	line3_len := line3.end - line3.start
	if line3_len <= cnt_prefix.len
		|| !bytes_match_literal(data, line3.start, cnt_prefix.len, cnt_prefix) {
		return ParsedHeader{}
	}
	cnt := parse_entry_count(data, line3.start + cnt_prefix.len, line3_len - cnt_prefix.len,
		max_entries)
	if !cnt.ok {
		return ParsedHeader{}
	}
	if cnt.exceeded {
		return ParsedHeader{
			exceeded: true
		}
	}
	return ParsedHeader{
		edition_off: edition_off
		edition_len: edition_len
		entry_count: cnt.value
		body_pos:    line3.next
		ok:          true
	}
}

fn constant_time_digest_eq(actual [32]u8, expected []u8) bool {
	if expected.len != digest_len {
		return false
	}
	mut diff := u8(0)
	for i in 0 .. digest_len {
		diff |= actual[i] ^ expected[i]
	}
	return diff == 0
}

fn parse_entry_line(raw []u8, line LineSpan) !TableEntry {
	fields := split_five_space_fields(raw, line.start, line.end)
	if !fields.ok {
		return errors.new_literal(err_invalid_table, .invalid_input, 'malformed currency table entry')
	}
	ccc_off := fields.off[0]
	ccc_len := fields.len[0]
	if ccc_len != 3 {
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid currency code in table')
	}
	b0 := raw[ccc_off]
	b1 := raw[ccc_off + 1]
	b2 := raw[ccc_off + 2]
	if b0 < `A` || b0 > `Z` || b1 < `A` || b1 > `Z` || b2 < `A` || b2 > `Z` {
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid currency code in table')
	}
	curr := decimal.new_currency(unsafe { tos(&u8(raw.data) + ccc_off, 3) }) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid currency code in table')
	}
	valid_from := parse_civil_day_bytes(raw, fields.off[1], fields.len[1])
	if !valid_from.is_valid() {
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid or unknown valid_from date in table')
	}
	mut has_valid_until := false
	mut valid_until := CivilDay{}
	if fields.len[2] == 1 && raw[fields.off[2]] == `-` {
		has_valid_until = false
	} else {
		valid_until = parse_civil_day_bytes(raw, fields.off[2], fields.len[2])
		if !valid_until.is_valid() {
			return errors.new_literal(err_invalid_table, .invalid_input, 'invalid or unknown valid_until date in table')
		}
		if valid_from.compare(valid_until) >= 0 {
			return errors.new_literal(err_invalid_table, .invalid_input, 'inverted or empty validity interval in table')
		}
		has_valid_until = true
	}
	mu := parse_minor_units_bytes(raw, fields.off[3], fields.len[3])
	if !mu.ok {
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid minor_units field in table')
	}
	prov_off := fields.off[4]
	prov_len := fields.len[4]
	if !is_printable_token(raw, prov_off, prov_len, max_provenance_len) {
		return errors.new_literal(err_invalid_table, .invalid_input, 'invalid provenance token in table')
	}
	ck := currency_key(curr)
	fk := valid_from.ordinal_key()
	uk := if has_valid_until { valid_until.ordinal_key() } else { u32(0) }
	return TableEntry{
		sort_key:        make_sort_key(ck, fk)
		curr_key:        ck
		valid_from_key:  fk
		valid_until_key: uk
		currency:        curr
		valid_from:      valid_from
		valid_until:     valid_until
		has_valid_until: has_valid_until
		has_minor_units: mu.has_minor_units
		minor_units:     mu.minor_units
		prov_off:        prov_off
		prov_len:        prov_len
	}
}

// open_table copies data into private storage, verifies its 32-byte SHA-256 digest in constant time,
// parses and validates canonical CURRTBL v1 syntax, enforces sorted non-overlapping half-open intervals
// and max_entries, and returns an owned Registry so the caller may drop data immediately.
pub fn open_table(data []u8, expected_digest []u8, max_entries int) !Registry {
	if max_entries <= 0 {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'max_entries must be positive')
	}
	if expected_digest.len != digest_len {
		return errors.new_literal(err_digest_mismatch, .corrupt, 'expected SHA-256 digest must be 32 bytes')
	}
	mut raw := []u8{}
	mut entries := []TableEntry{}
	mut ok := false
	defer {
		if !ok {
			if entries.cap > 0 {
				unsafe { entries.free() }
			}
			if raw.cap > 0 {
				unsafe { raw.free() }
			}
		}
	}
	if data.len > 0 {
		raw = []u8{len: data.len, cap: data.len}
		for i in 0 .. data.len {
			raw[i] = data[i]
		}
	}
	actual := kbytes.sha256(raw)
	if !constant_time_digest_eq(actual, expected_digest) {
		return errors.new_literal(err_digest_mismatch, .corrupt, 'currency table SHA-256 digest mismatch')
	}
	hdr := parse_table_header(raw, max_entries)
	if hdr.exceeded {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'currency table entry count exceeds max_entries')
	}
	if !hdr.ok {
		return errors.new_literal(err_invalid_table, .invalid_input, 'malformed currency table header')
	}
	body_bytes := raw.len - hdr.body_pos
	max_feasible := body_bytes / min_entry_line_bytes
	if hdr.entry_count > max_feasible
		|| u64(hdr.entry_count) > u64(max_int) / u64(sizeof(TableEntry)) {
		return errors.new_literal(err_invalid_table, .invalid_input, 'declared entry count exceeds table body size')
	}
	if hdr.entry_count > 0 {
		entries = []TableEntry{cap: hdr.entry_count}
	}
	mut pos := hdr.body_pos
	for idx in 0 .. hdr.entry_count {
		line := next_lf_line(raw, pos)
		if !line.ok {
			return errors.new_literal(err_invalid_table, .invalid_input, 'truncated currency table body')
		}
		entry := parse_entry_line(raw, line)!
		if idx > 0 {
			prev := entries[idx - 1]
			if entry.curr_key < prev.curr_key {
				return errors.new_literal(err_invalid_table, .invalid_input, 'currency table entries are not sorted')
			}
			if entry.curr_key == prev.curr_key {
				if !prev.has_valid_until {
					return errors.new_literal(err_invalid_table, .invalid_input, 'overlapping interval after open-ended entry')
				}
				if entry.valid_from_key < prev.valid_until_key {
					return errors.new_literal(err_invalid_table, .invalid_input, 'overlapping or unsorted validity intervals')
				}
			}
		}
		entries << entry
		pos = line.next
	}
	if pos != raw.len {
		return errors.new_literal(err_invalid_table, .invalid_input, 'unexpected trailing data in currency table')
	}
	state := &RegistryState{
		format_version: table_format_v1
		digest:         actual
		edition_off:    hdr.edition_off
		edition_len:    hdr.edition_len
		raw:            raw
		entries:        entries
	}
	ok = true
	return Registry{
		state: state
	}
}

// is_valid reports whether r holds an active, undestroyed verified currency table.
pub fn (r &Registry) is_valid() bool {
	return r != unsafe { nil } && r.state != unsafe { nil }
}

// edition returns a borrowed view of the table edition identifier (valid while Registry lives;
// empty string on an uninitialized or destroyed Registry).
pub fn (r &Registry) edition() string {
	if !r.is_valid() {
		return ''
	}
	return unsafe { tos(&u8(r.state.raw.data) + r.state.edition_off, r.state.edition_len) }
}

// digest returns a copy of the verified 32-byte SHA-256 digest (all zeros if uninitialized/destroyed).
pub fn (r &Registry) digest() [32]u8 {
	if !r.is_valid() {
		return [32]u8{}
	}
	return r.state.digest
}

// entry_count returns the number of verified interval entries in r (0 if uninitialized/destroyed).
pub fn (r &Registry) entry_count() int {
	if !r.is_valid() {
		return 0
	}
	return r.state.entries.len
}

// table_format_version returns the verified table format version (0 if uninitialized/destroyed).
pub fn (r &Registry) table_format_version() u16 {
	if !r.is_valid() {
		return 0
	}
	return r.state.format_version
}

fn (r &Registry) view_for(entry TableEntry) EntryView {
	prov_ptr := unsafe { &u8(r.state.raw.data) + entry.prov_off }
	return EntryView{
		valid:                true
		verified_curr_key:    entry.curr_key
		verified_from_key:    entry.valid_from_key
		verified_until_key:   entry.valid_until_key
		verified_has_until:   entry.has_valid_until
		verified_has_minor:   entry.has_minor_units
		verified_minor_units: entry.minor_units
		verified_prov_ptr:    prov_ptr
		verified_prov_len:    entry.prov_len
		currency:             entry.currency
		valid_from:           entry.valid_from
		valid_until:          entry.valid_until
		has_valid_until:      entry.has_valid_until
		has_minor_units:      entry.has_minor_units
		minor_units:          entry.minor_units
		provenance:           unsafe { tos(prov_ptr, entry.prov_len) }
	}
}

// lookup performs an O(log N) binary search for currency c on proleptic Gregorian day.
// Returns a borrowed EntryView valid while r remains alive and undestroyed.
// Distinctly separates err_uninitialized, err_invalid_day, err_unknown_currency, and err_outside_validity.
pub fn (r &Registry) lookup(c decimal.Currency, day CivilDay) !EntryView {
	if !r.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized or destroyed currency registry')
	}
	if !c.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized currency')
	}
	if !day.is_valid() {
		return errors.new_literal(err_invalid_day, .invalid_input, 'uninitialized civil day')
	}
	entries := r.state.entries
	if entries.len == 0 {
		return errors.new_literal(err_unknown_currency, .not_found, 'currency absent from registry')
	}
	target_ck := currency_key(c)
	target_dk := day.ordinal_key()
	query_key := make_sort_key(target_ck, target_dk)

	// Upper bound: smallest lo in 0..entries.len with entries[lo].sort_key > query_key.
	mut lo := 0
	mut hi := entries.len
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if entries[mid].sort_key <= query_key {
			lo = mid + 1
		} else {
			hi = mid
		}
	}

	if lo > 0 && entries[lo - 1].curr_key == target_ck {
		cand := entries[lo - 1]
		if !cand.has_valid_until || target_dk < cand.valid_until_key {
			return r.view_for(cand)
		}
		return errors.new_literal(err_outside_validity, .not_found, 'currency outside validity interval on requested day')
	}
	if lo < entries.len && entries[lo].curr_key == target_ck {
		return errors.new_literal(err_outside_validity, .not_found, 'currency outside validity interval on requested day')
	}
	return errors.new_literal(err_unknown_currency, .not_found, 'currency absent from registry')
}

// destroy releases all heap storage owned by r idempotently under -gc none.
// Borrowed EntryView and edition() views must not be accessed after destroy().
pub fn (mut r Registry) destroy() {
	if r.state == unsafe { nil } {
		return
	}
	if r.state.entries.cap > 0 {
		unsafe { r.state.entries.free() }
	}
	if r.state.raw.cap > 0 {
		unsafe { r.state.raw.free() }
	}
	unsafe { free(r.state) }
	r.state = unsafe { nil }
}

fn is_valid_rounding_mode(mode decimal.RoundingMode) bool {
	return match mode {
		.half_even, .half_up, .half_down, .floor, .ceiling, .trunc, .exact { true }
		else { false }
	}
}

// quantize rescales m to the minor-unit scale declared by e using caller's explicit RoundingMode.
// Never uses floating-point arithmetic and never defaults N.A. entries to scale 0.
// Fails closed with err_uninitialized, err_invalid_rounding, err_currency_mismatch,
// err_minor_units_not_applicable, or exact overflow/inexact errors from kernels.decimal.
pub fn quantize(m decimal.Money, e EntryView, mode decimal.RoundingMode) !decimal.Money {
	if !m.is_valid() || !e.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized money or entry view')
	}
	if !is_valid_rounding_mode(mode) {
		return errors.new_literal(err_invalid_rounding, .invalid_input, 'invalid or unset rounding mode')
	}
	if !m.currency().equals(e.currency) {
		return errors.new_literal(err_currency_mismatch, .conflict, 'money currency does not match entry view')
	}
	if !e.has_minor_units {
		return errors.new_literal(err_minor_units_not_applicable, .unsupported, 'minor units not applicable for currency entry')
	}
	rounded := m.amount().round(e.minor_units, mode)!
	return decimal.new_money(rounded, m.currency())
}
