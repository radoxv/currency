#!/usr/bin/env python3
"""Unit tests for tools/compile_currency_table.py using strictly synthetic fixtures."""

from __future__ import annotations

import hashlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_imports
import compile_currency_table as cct


# Matches synthetic_core_table() in currency_test.v byte-for-byte.
EXPECTED_CORE_SHA256 = '462fd369c90133905c5dccc8fbf3242c8637623b23e69a435186f1b28054b552'

SYNTHETIC_CORE_CSV = """currency,valid_from,valid_until,minor_units,provenance
XAU,1978-01-01,-,N.A.,synthetic:xau-metal
USD,1792-04-02,-,2,synthetic:usd-active
SYN,2021-01-01,-,3,synthetic:syn-era3
SYN,1990-01-01,2005-01-01,2,synthetic:syn-era1
SYN,2005-01-01,2020-06-01,0,synthetic:syn-era2
KWD,1961-04-01,-,3,synthetic:kwd-scale3
JPY,1953-01-01,-,0,synthetic:jpy-scale0
EUR,1999-01-01,-,2,synthetic:eur-active
DEM,1948-06-21,2002-03-01,2,synthetic:dem-retired
"""

SYNTHETIC_CSV_A = """currency,valid_from,valid_until,minor_units,provenance
XAU,1978-01-01,-,N.A.,synthetic:metal-xau
EUR,1999-01-01,-,2,synthetic:eur-active
JPY,1953-01-01,-,0,synthetic:jpy-scale0
KWD,1961-04-01,-,3,synthetic:kwd-scale3
SYN,2005-01-01,2020-06-01,0,synthetic:syn-era2
SYN,1990-01-01,2005-01-01,2,synthetic:syn-era1
SYN,2021-01-01,-,3,synthetic:syn-era3
"""

SYNTHETIC_CSV_REORDERED = """currency,valid_from,valid_until,minor_units,provenance
SYN,2021-01-01,-,3,synthetic:syn-era3
KWD,1961-04-01,-,3,synthetic:kwd-scale3
SYN,1990-01-01,2005-01-01,2,synthetic:syn-era1
JPY,1953-01-01,-,0,synthetic:jpy-scale0
EUR,1999-01-01,-,2,synthetic:eur-active
SYN,2005-01-01,2020-06-01,0,synthetic:syn-era2
XAU,1978-01-01,-,NA,synthetic:metal-xau
"""

SYNTHETIC_SIX_A1_XML = """<?xml version="1.0" encoding="UTF-8"?>
<ISO_4217 Pblshd="2026-01-01">
  <CcyTbl>
    <CcyNtry>
      <CtryNm>SYNTHETIC LAND A</CtryNm>
      <CcyNm>Synthetic Euro</CcyNm>
      <Ccy>EUR</Ccy>
      <CcyMnrUnts>2</CcyMnrUnts>
    </CcyNtry>
    <CcyNtry>
      <CtryNm>SYNTHETIC LAND B</CtryNm>
      <CcyNm>Synthetic Euro</CcyNm>
      <Ccy>EUR</Ccy>
      <CcyMnrUnts>2</CcyMnrUnts>
    </CcyNtry>
    <CcyNtry>
      <CtryNm>SYNTHETIC POLAR ZONE</CtryNm>
      <CcyNm>No universal currency</CcyNm>
    </CcyNtry>
    <CcyNtry>
      <CtryNm>SYNTHETIC METAL</CtryNm>
      <CcyNm>Synthetic Gold</CcyNm>
      <Ccy>XAU</Ccy>
      <CcyMnrUnts>N.A.</CcyMnrUnts>
    </CcyNtry>
  </CcyTbl>
</ISO_4217>
"""


class CompileCurrencyTableTests(unittest.TestCase):
    def run_cli(self, argv: list[str]) -> tuple[int, str, str]:
        out = io.StringIO()
        err = io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            rc = cct.main(argv)
        return rc, out.getvalue().strip(), err.getvalue().strip()

    def test_csv_deterministic_compilation_and_verify(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            csv1 = t / 'a.csv'
            csv2 = t / 'b.csv'
            out1 = t / 'out1.currtbl'
            out2 = t / 'out2.currtbl'
            csv1.write_text(SYNTHETIC_CSV_A, encoding='utf-8')
            csv2.write_text(SYNTHETIC_CSV_REORDERED, encoding='utf-8')

            rc1, stdout1, stderr1 = self.run_cli([
                '--input', str(csv1),
                '--edition', 'synthetic-2026-01',
                '--output', str(out1),
                '--json',
            ])
            self.assertEqual(rc1, 0, stderr1)
            meta1 = json.loads(stdout1)

            rc2, stdout2, stderr2 = self.run_cli([
                '--input', str(csv2),
                '--edition', 'synthetic-2026-01',
                '--output', str(out2),
                '--json',
            ])
            self.assertEqual(rc2, 0, stderr2)
            meta2 = json.loads(stdout2)

            self.assertEqual(out1.read_bytes(), out2.read_bytes())
            self.assertEqual(meta1['sha256'], meta2['sha256'])
            self.assertEqual(meta1['entry_count'], 7)
            self.assertEqual(meta1['sha256'], hashlib.sha256(out1.read_bytes()).hexdigest())
            self.assertNotIn(b'\r', out1.read_bytes())
            self.assertIn(b'XAU 1978-01-01 - NA synthetic:metal-xau\n', out1.read_bytes())

            # --verify succeeds on valid table and fails on 1-bit tamper.
            v_rc, v_out, v_err = self.run_cli([
                '--verify', str(out1),
                '--expected-sha256', meta1['sha256'],
            ])
            self.assertEqual(v_rc, 0, v_err)
            self.assertEqual(v_out, meta1['sha256'])

            tampered = bytearray(out1.read_bytes())
            tampered[-2] ^= 1
            bad_path = t / 'bad.currtbl'
            bad_path.write_bytes(bytes(tampered))
            b_rc, _, b_err = self.run_cli([
                '--verify', str(bad_path),
                '--expected-sha256', meta1['sha256'],
            ])
            self.assertEqual(b_rc, 1)
            self.assertIn('SHA-256 mismatch', b_err)

    def test_six_a1_xml_dedup_and_fail_closed_policies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            xml_path = t / 'a1.xml'
            out_path = t / 'a1.currtbl'
            xml_path.write_text(SYNTHETIC_SIX_A1_XML, encoding='utf-8')

            # Missing --provenance fails closed.
            rc, _, err = self.run_cli([
                '--input', str(xml_path),
                '--edition', 'syn-a1',
                '--output', str(out_path),
                '--use-published-as-valid-from',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('--provenance is required', err)

            # Missing explicit valid_from policy fails closed (no hidden historical coverage).
            rc, _, err = self.run_cli([
                '--input', str(xml_path),
                '--edition', 'syn-a1',
                '--output', str(out_path),
                '--provenance', 'synthetic:a1:2026',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('--active-valid-from', err)

            # Empty --active-valid-from alone fails closed with a date syntax error.
            rc, _, err = self.run_cli([
                '--input', str(xml_path),
                '--edition', 'syn-a1',
                '--output', str(out_path),
                '--active-valid-from', '',
                '--provenance', 'synthetic:a1:2026',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('expected YYYY-MM-DD', err)

            # Empty --active-valid-from paired with --use-published-as-valid-from fails closed.
            rc, _, err = self.run_cli([
                '--input', str(xml_path),
                '--edition', 'syn-a1',
                '--output', str(out_path),
                '--active-valid-from', '',
                '--use-published-as-valid-from',
                '--provenance', 'synthetic:a1:2026',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('not both', err)

            # Explicit --use-published-as-valid-from succeeds and deduplicates EUR.
            rc, out, err = self.run_cli([
                '--input', str(xml_path),
                '--edition', 'syn-a1',
                '--output', str(out_path),
                '--use-published-as-valid-from',
                '--provenance', 'synthetic:a1:2026',
                '--json',
            ])
            self.assertEqual(rc, 0, err)
            meta = json.loads(out)
            self.assertEqual(meta['entry_count'], 2)
            txt = out_path.read_text(encoding='ascii')
            self.assertIn('EUR 2026-01-01 - 2 synthetic:a1:2026\n', txt)
            self.assertIn('XAU 2026-01-01 - NA synthetic:a1:2026\n', txt)

    def test_six_a1_conflicting_minor_units_rejected(self) -> None:
        conflict_xml = """<ISO_4217 Pblshd="2026-01-01"><CcyTbl>
          <CcyNtry><Ccy>EUR</Ccy><CcyMnrUnts>2</CcyMnrUnts></CcyNtry>
          <CcyNtry><Ccy>EUR</Ccy><CcyMnrUnts>3</CcyMnrUnts></CcyNtry>
        </CcyTbl></ISO_4217>"""
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'conflict.xml'
            p.write_text(conflict_xml, encoding='utf-8')
            rc, _, err = self.run_cli([
                '--input', str(p),
                '--edition', 'conflict',
                '--output', str(Path(tmp) / 'out.currtbl'),
                '--active-valid-from', '2026-01-01',
                '--provenance', 'syn:a1',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('conflicting CcyMnrUnts', err)

    def test_six_a3_partial_or_unknown_historical_coverage_rejected(self) -> None:
        partial_a3 = """<ISO_4217 Pblshd="2026-01-01"><HstrcCcyTbl>
          <HstrcCcyNtry>
            <Ccy>DEM</Ccy>
            <ValidFrom>1948-06-21</ValidFrom>
            <WthdrwlDt>2002-03</WthdrwlDt>
            <CcyMnrUnts>2</CcyMnrUnts>
          </HstrcCcyNtry>
        </HstrcCcyTbl></ISO_4217>"""
        missing_vf_a3 = """<ISO_4217 Pblshd="2026-01-01"><HstrcCcyTbl>
          <HstrcCcyNtry>
            <Ccy>DEM</Ccy>
            <WthdrwlDt>2002-03-01</WthdrwlDt>
            <CcyMnrUnts>2</CcyMnrUnts>
          </HstrcCcyNtry>
        </HstrcCcyTbl></ISO_4217>"""
        complete_a3 = """<ISO_4217 Pblshd="2026-01-01"><HstrcCcyTbl>
          <HstrcCcyNtry>
            <Ccy>DEM</Ccy>
            <ValidFrom>1948-06-21</ValidFrom>
            <WthdrwlDt>2002-03-01</WthdrwlDt>
            <CcyMnrUnts>2</CcyMnrUnts>
          </HstrcCcyNtry>
        </HstrcCcyTbl></ISO_4217>"""
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            for name, content, snippet in (
                ('partial.xml', partial_a3, 'expected YYYY-MM-DD'),
                ('missing_vf.xml', missing_vf_a3, 'unknown historical coverage'),
            ):
                p = t / name
                p.write_text(content, encoding='utf-8')
                rc, _, err = self.run_cli([
                    '--input', str(p),
                    '--edition', 'hist',
                    '--output', str(t / 'out.currtbl'),
                    '--provenance', 'syn:a3',
                ])
                self.assertEqual(rc, 1)
                self.assertIn(snippet, err)

            p_ok = t / 'complete.xml'
            out_ok = t / 'complete.currtbl'
            p_ok.write_text(complete_a3, encoding='utf-8')
            rc, _, err = self.run_cli([
                '--input', str(p_ok),
                '--edition', 'hist-ok',
                '--output', str(out_ok),
                '--provenance', 'syn:a3',
            ])
            self.assertEqual(rc, 0, err)
            self.assertIn('DEM 1948-06-21 2002-03-01 2 syn:a3\n', out_ok.read_text(encoding='ascii'))

    def test_rejects_overlaps_invalid_dates_and_unsafe_xml(self) -> None:
        bad_csvs = [
            (
                'overlap.csv',
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,2000-01-01,2010-01-01,2,syn:1\n'
                'EUR,2009-12-31,2020-01-01,2,syn:2\n',
                'overlapping intervals',
            ),
            (
                'after_open.csv',
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,2000-01-01,-,2,syn:1\n'
                'EUR,2010-01-01,-,2,syn:2\n',
                'open-ended entry',
            ),
            (
                'inverted.csv',
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,2010-01-01,2010-01-01,2,syn:1\n',
                'inverted or empty interval',
            ),
            (
                'nonleap.csv',
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,1900-02-29,-,2,syn:1\n',
                'proleptic Gregorian',
            ),
            (
                'blank_until.csv',
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,2000-01-01,,2,syn:1\n',
                'expected YYYY-MM-DD',
            ),
        ]
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            for name, content, snippet in bad_csvs:
                p = t / name
                p.write_text(content, encoding='utf-8')
                rc, _, err = self.run_cli([
                    '--input', str(p),
                    '--edition', 'bad',
                    '--output', str(t / 'out.currtbl'),
                ])
                self.assertEqual(rc, 1, name)
                self.assertIn(snippet, err, name)

            xxe = t / 'xxe.xml'
            xxe.write_text(
                '<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY x "y">]><ISO_4217/>',
                encoding='utf-8',
            )
            rc, _, err = self.run_cli([
                '--input', str(xxe),
                '--edition', 'xxe',
                '--output', str(t / 'out.currtbl'),
                '--use-published-as-valid-from',
                '--provenance', 'syn:xxe',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('DOCTYPE/ENTITY', err)

    def test_cross_language_conformance_empty_singleton_and_multifile(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            core_csv = t / 'core.csv'
            core_out = t / 'core.currtbl'
            core_csv.write_text(SYNTHETIC_CORE_CSV, encoding='utf-8', newline='\n')
            rc, out, err = self.run_cli([
                '--input', str(core_csv),
                '--edition', 'synthetic-core-2026',
                '--output', str(core_out),
                '--json',
            ])
            self.assertEqual(rc, 0, err)
            meta = json.loads(out)
            self.assertEqual(meta['sha256'], EXPECTED_CORE_SHA256)
            self.assertEqual(meta['entry_count'], 9)

            # Empty table (0 entries) compiles and verifies cleanly.
            empty_csv = t / 'empty.csv'
            empty_out = t / 'empty.currtbl'
            empty_csv.write_text(
                'currency,valid_from,valid_until,minor_units,provenance\n',
                encoding='utf-8',
                newline='\n',
            )
            rc, out, err = self.run_cli([
                '--input', str(empty_csv),
                '--edition', 'empty-2026',
                '--output', str(empty_out),
            ])
            self.assertEqual(rc, 0, err)
            v_rc, _, v_err = self.run_cli(['--verify', str(empty_out), '--expected-sha256', out])
            self.assertEqual(v_rc, 0, v_err)

            # Multi-file determinism and duplicate-across-files rejection.
            part1 = t / 'p1.csv'
            part2 = t / 'p2.csv'
            part1.write_text(
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'EUR,1999-01-01,-,2,syn:eu\n',
                encoding='utf-8',
                newline='\n',
            )
            part2.write_text(
                'currency,valid_from,valid_until,minor_units,provenance\n'
                'JPY,1953-01-01,-,0,syn:jp\n',
                encoding='utf-8',
                newline='\n',
            )
            m1, m2 = t / 'm1.currtbl', t / 'm2.currtbl'
            rc1, d1, e1 = self.run_cli(['--input', str(part1), '--input', str(part2), '--edition', 'm', '--output', str(m1)])
            rc2, d2, e2 = self.run_cli(['--input', str(part2), '--input', str(part1), '--edition', 'm', '--output', str(m2)])
            self.assertEqual(rc1, 0, e1)
            self.assertEqual(rc2, 0, e2)
            self.assertEqual(d1, d2)
            self.assertEqual(m1.read_bytes(), m2.read_bytes())

            rc_dup, _, err_dup = self.run_cli([
                '--input', str(part1), '--input', str(part1), '--edition', 'dup', '--output', str(t / 'dup.currtbl'),
            ])
            self.assertEqual(rc_dup, 1)
            self.assertIn('overlapping interval', err_dup)

            # Edition 128/129 and provenance 256/257 boundaries.
            ed128 = 'E' * 128
            prov256 = 'P' * 256
            b_csv = t / 'bounds.csv'
            b_out = t / 'bounds.currtbl'
            b_csv.write_text(
                f'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,{prov256}\n',
                encoding='utf-8',
                newline='\n',
            )
            rc, d_b, err = self.run_cli(['--input', str(b_csv), '--edition', ed128, '--output', str(b_out)])
            self.assertEqual(rc, 0, err)
            self.assertEqual(self.run_cli(['--verify', str(b_out), '--expected-sha256', d_b])[0], 0)
            self.assertEqual(
                self.run_cli(['--input', str(b_csv), '--edition', 'E' * 129, '--output', str(t / 'b2.currtbl')])[0],
                1,
            )
            b_csv_257 = t / 'bounds257.csv'
            b_csv_257.write_text(
                f'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,{"P" * 257}\n',
                encoding='utf-8',
                newline='\n',
            )
            self.assertEqual(
                self.run_cli(['--input', str(b_csv_257), '--edition', 'ok', '--output', str(t / 'b3.currtbl')])[0],
                1,
            )

    def test_strict_csv_xml_decoding_and_programmatic_guards(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            # Strict CSV rejects embedded newlines, Unicode whitespace, tabs, unterminated quotes, header ws, bad UTF-8.
            strict_bad_csvs = [
                ('embedded_nl.csv', 'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,"syn\nline2"\n'),
                ('unicode_ws.csv', 'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,\u00a0syn:ok\t\n'),
                ('unterminated_q.csv', 'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,"syn:ok\n'),
                ('header_ws.csv', 'currency,valid_from,valid_until,minor_units,provenance \nEUR,1999-01-01,-,2,syn:ok\n'),
                ('huge_minor.csv', f'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,{ "9" * 5000 },syn:ok\n'),
            ]
            for name, content in strict_bad_csvs:
                p = t / name
                p.write_text(content, encoding='utf-8', newline='\n')
                rc, _, err = self.run_cli(['--input', str(p), '--edition', 'e', '--output', str(t / 'o.currtbl')])
                self.assertEqual(rc, 1, name)
                self.assertIn('compile_currency_table: error:', err, name)

            bad_utf8 = t / 'latin1.csv'
            bad_utf8.write_bytes(b'currency,valid_from,valid_until,minor_units,provenance\nEUR,1999-01-01,-,2,syn:\xff\n')
            rc, _, err = self.run_cli(['--input', str(bad_utf8), '--edition', 'e', '--output', str(t / 'o.currtbl')])
            self.assertEqual(rc, 1)
            self.assertIn('invalid UTF-8', err)

            # Oversized 5000-digit entries count in --verify returns TableError (not ValueError traceback).
            huge_tbl = t / 'huge.currtbl'
            huge_bytes = f'CURRTBL 1\nedition e\nentries {"9" * 5000}\n'.encode('ascii')
            huge_tbl.write_bytes(huge_bytes)
            rc, _, err = self.run_cli([
                '--verify', str(huge_tbl),
                '--expected-sha256', hashlib.sha256(huge_bytes).hexdigest(),
            ])
            self.assertEqual(rc, 1)
            self.assertIn('entries count mismatch', err)

            # Strict SIX XML rejects duplicate tags, nested markup, unexpected record/container tags, UTF-16 BOM.
            strict_bad_xmls = [
                (
                    'dup_mu.xml',
                    '<ISO_4217 Pblshd="2026-01-01"><CcyTbl><CcyNtry><Ccy>EUR</Ccy><CcyMnrUnts>2</CcyMnrUnts><CcyMnrUnts>3</CcyMnrUnts></CcyNtry></CcyTbl></ISO_4217>',
                    'duplicate <CcyMnrUnts>',
                ),
                (
                    'nested.xml',
                    '<ISO_4217 Pblshd="2026-01-01"><CcyTbl><CcyNtry><Ccy>EUR</Ccy><CcyMnrUnts>2<x/></CcyMnrUnts></CcyNtry></CcyTbl></ISO_4217>',
                    'nested markup',
                ),
                (
                    'bad_row_tag.xml',
                    '<ISO_4217 Pblshd="2026-01-01"><CcyTbl><CcyEntry><Ccy>EUR</Ccy><CcyMnrUnts>2</CcyMnrUnts></CcyEntry></CcyTbl></ISO_4217>',
                    'unexpected element <CcyEntry>',
                ),
                (
                    'bad_container.xml',
                    '<ISO_4217 Pblshd="2026-01-01"><CcyTabl/></ISO_4217>',
                    'unexpected container <CcyTabl>',
                ),
            ]
            for name, content, snippet in strict_bad_xmls:
                p = t / name
                p.write_text(content, encoding='utf-8', newline='\n')
                rc, _, err = self.run_cli([
                    '--input', str(p),
                    '--edition', 'e',
                    '--output', str(t / 'o.currtbl'),
                    '--use-published-as-valid-from',
                    '--provenance', 'syn:xml',
                ])
                self.assertEqual(rc, 1, name)
                self.assertIn(snippet, err, name)

            utf16_xml = t / 'utf16.xml'
            utf16_xml.write_bytes(SYNTHETIC_SIX_A1_XML.encode('utf-16'))
            rc, _, err = self.run_cli([
                '--input', str(utf16_xml), '--edition', 'e', '--output', str(t / 'o.currtbl'),
                '--use-published-as-valid-from', '--provenance', 'syn:xml',
            ])
            self.assertEqual(rc, 1)
            self.assertIn('UTF-16/UTF-32 BOM', err)

        # Programmatic Entry guards reject invalid dates (1900-02-29) and bool minor_units.
        with self.assertRaises(cct.TableError):
            cct.compile_table_bytes('e', [cct.Entry('EUR', (1900, 2, 29), None, 2, 'syn:1')])
        with self.assertRaises(cct.TableError):
            cct.compile_table_bytes('e', [cct.Entry('EUR', (2000, 1, 1), None, True, 'syn:1')])  # type: ignore[arg-type]

        # check_imports zero-float scanner detects both explicit types and inferred float literals.
        clean_code = check_imports.strip_v_comments_and_strings("pub const version = '0.1.0'\n// 1.5 f64\nx := 10\nfor i in 0 .. 10 {}")
        self.assertIsNone(check_imports.FLOAT_TOKEN.search(clean_code))
        self.assertIsNone(check_imports.FLOAT_LITERAL.search(clean_code))
        bad_lit = check_imports.strip_v_comments_and_strings('x := 0.5\ny := 1e-2\n')
        self.assertIsNotNone(check_imports.FLOAT_LITERAL.search(bad_lit))


if __name__ == '__main__':
    unittest.main()
