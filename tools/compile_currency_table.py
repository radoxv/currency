#!/usr/bin/env python3
"""Offline deterministic converter for user-supplied SIX ISO 4217 XML (A.1/A.3) or CSV tables.

Mechanism-only tool (Python 3 stdlib only, zero embedded or redistributed SIX data):
- Parses user-supplied normalized CSV or SIX ISO 4217 XML (Table A.1 active / Table A.3 historical).
- Fails closed on missing or partial dates (unknown historical coverage), conflicting minor units,
  inverted/empty intervals, overlapping intervals, and unsafe XML declarations.
- Emits canonical deterministic CURRTBL v1 bytes (LF-only) and prints the SHA-256 digest matching
  kernels.bytes.sha256 for currency.open_table().
"""

from __future__ import annotations

import argparse
import codecs
from dataclasses import dataclass
import csv
import hashlib
import hmac
import io
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

FORMAT_HEADER = 'CURRTBL 1'
MAX_EDITION_LEN = 128
MAX_PROVENANCE_LEN = 256
MAX_MINOR_UNITS = 18

CURRENCY_RE = re.compile(r'^[A-Z]{3}$')
DATE_RE = re.compile(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$')
MINOR_INT_RE = re.compile(r'^(?:0|[1-9]|1[0-8])$')
TOKEN_RE = re.compile(r'^[\x21-\x7e]+$')
SHA256_RE = re.compile(r'^[0-9a-f]{64}$')
UNSAFE_XML_RE = re.compile(r'<!(?:DOCTYPE|ENTITY)\b', re.I)
XML_ENC_RE = re.compile(r'^\s*<\?xml\b[^>]*\bencoding\s*=\s*["\']([^"\']+)["\']', re.I)

REQUIRED_CSV_COLUMNS = ('currency', 'valid_from', 'valid_until', 'minor_units', 'provenance')


class TableError(ValueError):
    """Raised when input currency metadata violates fail-closed table invariants."""


def is_leap_year(year: int) -> bool:
    return (year % 4 == 0) and ((year % 100 != 0) or (year % 400 == 0))


def days_in_month(year: int, month: int) -> int:
    if month in (1, 3, 5, 7, 8, 10, 12):
        return 31
    if month in (4, 6, 9, 11):
        return 30
    if month == 2:
        return 29 if is_leap_year(year) else 28
    return 0


def validate_civil_day_tuple(d: object, field_name: str) -> tuple[int, int, int]:
    if not isinstance(d, tuple) or len(d) != 3:
        raise TableError(f'invalid {field_name} date tuple: {d!r}')
    year, month, day = d
    if type(year) is not int or type(month) is not int or type(day) is not int:
        raise TableError(f'invalid {field_name} date component types: {d!r}')
    if year < 1 or year > 9999:
        raise TableError(f'{field_name} year out of range 0001..9999: {d!r}')
    if month < 1 or month > 12:
        raise TableError(f'{field_name} month out of range 01..12: {d!r}')
    max_d = days_in_month(year, month)
    if day < 1 or day > max_d:
        raise TableError(f'{field_name} day invalid for proleptic Gregorian calendar: {d!r}')
    return (year, month, day)


def parse_civil_day(text: str, field_name: str) -> tuple[int, int, int]:
    m = DATE_RE.fullmatch(text)
    if not m:
        raise TableError(f'invalid or non-exact {field_name} date {text!r} (expected YYYY-MM-DD)')
    return validate_civil_day_tuple((int(m[1]), int(m[2]), int(m[3])), field_name)


def format_civil_day(d: tuple[int, int, int]) -> str:
    return f'{d[0]:04d}-{d[1]:02d}-{d[2]:02d}'


def validate_token(text: str, field_name: str, max_len: int) -> str:
    if not text or len(text) > max_len or not TOKEN_RE.fullmatch(text):
        raise TableError(
            f'invalid {field_name} {text!r}: must be 1..{max_len} printable non-whitespace ASCII bytes'
        )
    return text


def validate_currency(code: str) -> str:
    if not CURRENCY_RE.fullmatch(code):
        raise TableError(f'invalid ISO 4217 currency code {code!r} (expected [A-Z]{{3}})')
    return code


def parse_minor_units(raw: str) -> int | None:
    if raw in ('NA', 'N.A.'):
        return None
    if MINOR_INT_RE.fullmatch(raw):
        return int(raw)
    raise TableError(f'invalid minor_units {raw!r} (expected canonical integer 0..{MAX_MINOR_UNITS} or NA/N.A.)')


@dataclass(frozen=True)
class Entry:
    currency: str
    valid_from: tuple[int, int, int]
    valid_until: tuple[int, int, int] | None
    minor_units: int | None
    provenance: str

    def format_line(self) -> str:
        vf = format_civil_day(self.valid_from)
        vu = '-' if self.valid_until is None else format_civil_day(self.valid_until)
        mu = 'NA' if self.minor_units is None else str(self.minor_units)
        return f'{self.currency} {vf} {vu} {mu} {self.provenance}'


def validate_and_sort_entries(entries: list[Entry]) -> list[Entry]:
    for e in entries:
        validate_currency(e.currency)
        vf = validate_civil_day_tuple(e.valid_from, f'{e.currency} valid_from')
        vu = (
            None
            if e.valid_until is None
            else validate_civil_day_tuple(e.valid_until, f'{e.currency} valid_until')
        )
        validate_token(e.provenance, 'provenance', MAX_PROVENANCE_LEN)
        if vu is not None and vf >= vu:
            raise TableError(
                f'inverted or empty interval for {e.currency}: '
                f'[{format_civil_day(vf)}, {format_civil_day(vu)})'
            )
        if e.minor_units is not None:
            if type(e.minor_units) is not int or not (0 <= e.minor_units <= MAX_MINOR_UNITS):
                raise TableError(f'minor_units out of range or non-int for {e.currency}: {e.minor_units!r}')

    ordered = sorted(entries, key=lambda e: (e.currency, e.valid_from))
    for i in range(1, len(ordered)):
        prev = ordered[i - 1]
        cur = ordered[i]
        if prev.currency == cur.currency:
            if prev.valid_until is None:
                raise TableError(
                    f'overlapping interval for {cur.currency}: open-ended entry from '
                    f'{format_civil_day(prev.valid_from)} followed by {format_civil_day(cur.valid_from)}'
                )
            if cur.valid_from < prev.valid_until:
                raise TableError(
                    f'overlapping intervals for {cur.currency}: '
                    f'[{format_civil_day(prev.valid_from)}, {format_civil_day(prev.valid_until)}) '
                    f'overlaps [{format_civil_day(cur.valid_from)}, '
                    f'{"-" if cur.valid_until is None else format_civil_day(cur.valid_until)})'
                )
    return ordered


def compile_table_bytes(edition: str, entries: list[Entry]) -> bytes:
    validate_token(edition, 'edition', MAX_EDITION_LEN)
    ordered = validate_and_sort_entries(entries)
    lines = [
        FORMAT_HEADER,
        f'edition {edition}',
        f'entries {len(ordered)}',
        *(e.format_line() for e in ordered),
    ]
    return ('\n'.join(lines) + '\n').encode('ascii')


def read_strict_utf8(path: Path) -> str:
    raw = path.read_bytes()
    if raw.startswith((codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE, codecs.BOM_UTF32_LE, codecs.BOM_UTF32_BE)):
        raise TableError(f'{path}: unsupported UTF-16/UTF-32 BOM; input must be UTF-8')
    try:
        return raw.decode('utf-8')
    except UnicodeDecodeError as exc:
        raise TableError(f'{path}: invalid UTF-8 input: {exc}') from exc


def parse_csv_file(path: Path) -> list[Entry]:
    raw_text = read_strict_utf8(path)
    if not raw_text:
        raise TableError(f'{path}: empty CSV file')
    stream = io.StringIO(raw_text, newline='')
    reader = csv.reader(stream, strict=True)
    try:
        header_row = next(reader, None)
    except csv.Error as exc:
        raise TableError(f'{path}: malformed CSV header: {exc}') from exc
    if header_row is None:
        raise TableError(f'{path}: empty CSV file')
    header = tuple(header_row)
    if header != REQUIRED_CSV_COLUMNS:
        raise TableError(
            f'{path}: CSV header must be exact {",".join(REQUIRED_CSV_COLUMNS)!r}, got {header!r}'
        )
    entries: list[Entry] = []
    row_num = 1
    try:
        for row in reader:
            row_num += 1
            if len(row) != len(REQUIRED_CSV_COLUMNS):
                raise TableError(
                    f'{path}:{row_num}: expected {len(REQUIRED_CSV_COLUMNS)} CSV columns, got {len(row)}'
                )
            ccy_raw, vf_raw, vu_raw, mu_raw, prov_raw = row
            ccy = validate_currency(ccy_raw)
            vf = parse_civil_day(vf_raw, f'{path}:{row_num} valid_from')
            if vu_raw == '-':
                vu = None
            else:
                vu = parse_civil_day(vu_raw, f'{path}:{row_num} valid_until')
            mu = parse_minor_units(mu_raw)
            prov = validate_token(prov_raw, f'{path}:{row_num} provenance', MAX_PROVENANCE_LEN)
            entries.append(Entry(ccy, vf, vu, mu, prov))
    except csv.Error as exc:
        raise TableError(f'{path}:{row_num}: malformed CSV row: {exc}') from exc
    return entries


def strip_ns(tag: str) -> str:
    if '}' in tag:
        return tag.split('}', 1)[1]
    return tag


def strip_ascii_xml_ws(text: str, field_name: str) -> str:
    stripped = text.strip(' \t\r\n')
    for ch in stripped:
        if ord(ch) < 0x20 or ord(ch) == 0x7f:
            raise TableError(f'{field_name}: control character forbidden in XML scalar {text!r}')
    return stripped


def unique_child_text(elem: ET.Element, name: str, context: str) -> str | None:
    matches = [child for child in elem if strip_ns(child.tag) == name]
    if len(matches) > 1:
        raise TableError(f'{context}: duplicate <{name}> element')
    if not matches:
        return None
    child = matches[0]
    if len(child) > 0:
        raise TableError(f'{context}: unexpected nested markup inside <{name}>')
    raw = '' if child.text is None else child.text
    return strip_ascii_xml_ws(raw, f'{context} <{name}>')


def parse_six_xml_file(
    path: Path,
    active_valid_from: str | None,
    use_published_as_valid_from: bool,
    provenance: str | None,
) -> list[Entry]:
    if not provenance:
        raise TableError(f'{path}: --provenance is required for SIX XML inputs (fail-closed policy)')
    prov = validate_token(provenance, 'provenance', MAX_PROVENANCE_LEN)

    raw_xml = read_strict_utf8(path)
    enc_m = XML_ENC_RE.match(raw_xml)
    if enc_m and enc_m[1].strip().lower() not in ('utf-8', 'utf8', 'us-ascii', 'ascii'):
        raise TableError(f'{path}: unsupported XML encoding {enc_m[1]!r}; input must be UTF-8')
    if UNSAFE_XML_RE.search(raw_xml):
        raise TableError(f'{path}: XML DOCTYPE/ENTITY declarations are forbidden')
    try:
        root = ET.fromstring(raw_xml)
    except ET.ParseError as exc:
        raise TableError(f'{path}: malformed XML: {exc}') from exc

    if strip_ns(root.tag) != 'ISO_4217':
        raise TableError(f'{path}: expected root element <ISO_4217>, got <{strip_ns(root.tag)}>')

    published_attr = root.attrib.get('Pblshd', '')
    entries: list[Entry] = []
    seen_tables = 0

    for container in root:
        cname = strip_ns(container.tag)
        if cname == 'CcyTbl':
            seen_tables += 1
            if active_valid_from is not None and use_published_as_valid_from:
                raise TableError('specify either --active-valid-from or --use-published-as-valid-from, not both')
            if active_valid_from is not None:
                vf_a1 = parse_civil_day(active_valid_from, '--active-valid-from')
            elif use_published_as_valid_from:
                if not published_attr:
                    raise TableError(f'{path}: missing Pblshd attribute on <ISO_4217>')
                vf_a1 = parse_civil_day(published_attr, 'ISO_4217@Pblshd')
            else:
                raise TableError(
                    f'{path}: SIX Table A.1 omits per-currency valid_from; pass explicit '
                    '--active-valid-from YYYY-MM-DD or --use-published-as-valid-from'
                )

            dedup: dict[str, int | None] = {}
            for idx, ntry in enumerate(container, start=1):
                ntag = strip_ns(ntry.tag)
                if ntag != 'CcyNtry':
                    raise TableError(f'{path}: unexpected element <{ntag}> inside <CcyTbl>')
                ctx = f'{path}:CcyNtry#{idx}'
                ccy_raw = unique_child_text(ntry, 'Ccy', ctx)
                ccy_nm = unique_child_text(ntry, 'CcyNm', ctx) or ''
                mu_raw = unique_child_text(ntry, 'CcyMnrUnts', ctx)
                if not ccy_raw:
                    if ccy_nm.lower() == 'no universal currency' and not mu_raw:
                        continue
                    raise TableError(f'{ctx}: missing <Ccy> element')
                ccy = validate_currency(ccy_raw)
                if mu_raw is None or mu_raw == '':
                    raise TableError(f'{ctx} ({ccy}): missing <CcyMnrUnts>')
                mu = parse_minor_units(mu_raw)
                if ccy in dedup and dedup[ccy] != mu:
                    raise TableError(
                        f'{path}: conflicting CcyMnrUnts for {ccy}: {dedup[ccy]!r} vs {mu!r}'
                    )
                dedup[ccy] = mu

            for ccy, mu in dedup.items():
                entries.append(Entry(ccy, vf_a1, None, mu, prov))

        elif cname == 'HstrcCcyTbl':
            seen_tables += 1
            for idx, ntry in enumerate(container, start=1):
                ntag = strip_ns(ntry.tag)
                if ntag != 'HstrcCcyNtry':
                    raise TableError(f'{path}: unexpected element <{ntag}> inside <HstrcCcyTbl>')
                ctx = f'{path}:HstrcCcyNtry#{idx}'
                ccy_raw = unique_child_text(ntry, 'Ccy', ctx)
                if not ccy_raw:
                    raise TableError(f'{ctx}: missing <Ccy>')
                ccy = validate_currency(ccy_raw)
                vf_raw = unique_child_text(ntry, 'ValidFrom', ctx)
                vu_raw = unique_child_text(ntry, 'WthdrwlDt', ctx)
                mu_raw = unique_child_text(ntry, 'CcyMnrUnts', ctx)
                if not vf_raw:
                    raise TableError(
                        f'{ctx} ({ccy}): missing exact <ValidFrom> '
                        '(unknown historical coverage rejected; supply exact normalized CSV)'
                    )
                if not vu_raw:
                    raise TableError(f'{ctx} ({ccy}): missing exact <WthdrwlDt>')
                if mu_raw is None or mu_raw == '':
                    raise TableError(f'{ctx} ({ccy}): missing <CcyMnrUnts>')
                vf = parse_civil_day(vf_raw, f'{ctx} ValidFrom')
                vu = parse_civil_day(vu_raw, f'{ctx} WthdrwlDt')
                mu = parse_minor_units(mu_raw)
                entries.append(Entry(ccy, vf, vu, mu, prov))
        else:
            raise TableError(f'{path}: unexpected container <{cname}> inside <ISO_4217>')

    if seen_tables == 0:
        raise TableError(f'{path}: <ISO_4217> contains neither <CcyTbl> nor <HstrcCcyTbl>')
    return entries


def verify_compiled_table(path: Path, expected_sha256: str) -> dict[str, object]:
    expected = expected_sha256.strip().lower()
    if not SHA256_RE.fullmatch(expected):
        raise TableError('expected SHA-256 must be 64 lowercase hexadecimal characters')
    raw = path.read_bytes()
    actual = hashlib.sha256(raw).hexdigest()
    if not hmac.compare_digest(actual, expected):
        raise TableError(f'SHA-256 mismatch: expected {expected}, actual {actual}')
    if b'\r' in raw:
        raise TableError('CRLF forbidden in CURRTBL v1')
    try:
        text = raw.decode('ascii')
    except UnicodeDecodeError as exc:
        raise TableError(f'non-ASCII byte in CURRTBL v1: {exc}') from exc
    if not text.endswith('\n'):
        raise TableError('CURRTBL v1 must end with LF')
    lines = text.split('\n')[:-1]
    if len(lines) < 3 or lines[0] != FORMAT_HEADER:
        raise TableError('invalid CURRTBL v1 header')
    if not lines[1].startswith('edition '):
        raise TableError('missing edition header')
    edition = validate_token(lines[1][len('edition '):], 'edition', MAX_EDITION_LEN)
    if not lines[2].startswith('entries '):
        raise TableError('missing entries header')
    cnt_str = lines[2][len('entries '):]
    if not re.fullmatch(r'0|[1-9][0-9]*', cnt_str):
        raise TableError(f'invalid entries count {cnt_str!r}')
    body = lines[3:]
    if cnt_str != str(len(body)):
        raise TableError(f'entries count mismatch: header declares {cnt_str}, body has {len(body)}')
    entries: list[Entry] = []
    for idx, line in enumerate(body, start=1):
        parts = line.split(' ')
        if len(parts) != 5:
            raise TableError(f'entry #{idx}: expected 5 space-separated fields')
        ccy = validate_currency(parts[0])
        vf = parse_civil_day(parts[1], f'entry#{idx} valid_from')
        vu = None if parts[2] == '-' else parse_civil_day(parts[2], f'entry#{idx} valid_until')
        if parts[3] == 'NA':
            mu = None
        elif MINOR_INT_RE.fullmatch(parts[3]):
            mu = int(parts[3])
        else:
            raise TableError(f'entry #{idx}: non-canonical minor_units {parts[3]!r}')
        prov = validate_token(parts[4], f'entry#{idx} provenance', MAX_PROVENANCE_LEN)
        entries.append(Entry(ccy, vf, vu, mu, prov))
    canonical = compile_table_bytes(edition, entries)
    if canonical != raw:
        raise TableError('table bytes are not in canonical sorted CURRTBL v1 form')
    return {
        'edition': edition,
        'format_version': 1,
        'entry_count': len(entries),
        'byte_length': len(raw),
        'sha256': actual,
    }


def detect_format(path: Path, explicit: str) -> str:
    if explicit != 'auto':
        return explicit
    suffix = path.suffix.lower()
    if suffix == '.csv':
        return 'csv'
    if suffix == '.xml':
        return 'six-xml'
    raise TableError(f'cannot infer format for {path}; pass --format csv or --format six-xml')


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input', action='append', type=Path, help='Input CSV or SIX XML path (repeatable)')
    parser.add_argument('--format', choices=('auto', 'csv', 'six-xml'), default='auto')
    parser.add_argument('--edition', help='Canonical table edition identifier (1..128 ASCII non-whitespace)')
    parser.add_argument('--output', type=Path, help='Destination path for compiled CURRTBL v1 file')
    parser.add_argument('--active-valid-from', help='Explicit YYYY-MM-DD valid_from for SIX Table A.1 active entries')
    parser.add_argument(
        '--use-published-as-valid-from',
        action='store_true',
        help='Explicitly use ISO_4217@Pblshd as valid_from for SIX Table A.1 entries',
    )
    parser.add_argument('--provenance', help='Explicit provenance token for SIX XML entries')
    parser.add_argument('--verify', type=Path, help='Verify an existing CURRTBL v1 file instead of compiling')
    parser.add_argument('--expected-sha256', help='Expected 64-hex SHA-256 digest for --verify')
    parser.add_argument('--json', action='store_true', help='Print JSON metadata summary to stdout')
    args = parser.parse_args(argv)

    try:
        if args.verify is not None:
            if not args.expected_sha256:
                raise TableError('--verify requires --expected-sha256')
            meta = verify_compiled_table(args.verify, args.expected_sha256)
            if args.json:
                print(json.dumps(meta, sort_keys=True))
            else:
                print(meta['sha256'])
            return 0

        if not args.input or not args.edition or not args.output:
            raise TableError('compilation requires --input, --edition, and --output')

        all_entries: list[Entry] = []
        for src in args.input:
            fmt = detect_format(src, args.format)
            if fmt == 'csv':
                all_entries.extend(parse_csv_file(src))
            else:
                all_entries.extend(
                    parse_six_xml_file(
                        src,
                        args.active_valid_from,
                        args.use_published_as_valid_from,
                        args.provenance,
                    )
                )

        compiled = compile_table_bytes(args.edition, all_entries)
        digest = hashlib.sha256(compiled).hexdigest()
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_bytes(compiled)
        meta = {
            'edition': args.edition,
            'format_version': 1,
            'entry_count': len(all_entries),
            'byte_length': len(compiled),
            'sha256': digest,
        }
        if args.json:
            print(json.dumps(meta, sort_keys=True))
        else:
            print(digest)
        return 0
    except (TableError, OSError) as exc:
        print(f'compile_currency_table: error: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
