#!/usr/bin/env python3
"""Optional curated radoxv/currency mutation probe (manual review only, not a release gate)."""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MUTANTS = {
    'half_open_includes_valid_until': (
        'currency.v',
        'if !cand.has_valid_until || target_dk < cand.valid_until_key {',
        'if !cand.has_valid_until || target_dk <= cand.valid_until_key {',
    ),
    'na_defaults_to_zero': (
        'currency.v',
        'if !e.has_minor_units {\n\t\treturn errors.new_literal(err_minor_units_not_applicable',
        'if false && !e.has_minor_units {\n\t\treturn errors.new_literal(err_minor_units_not_applicable',
    ),
    'skip_digest_verify': (
        'currency.v',
        'if !constant_time_digest_eq(actual, expected_digest) {',
        'if false && !constant_time_digest_eq(actual, expected_digest) {',
    ),
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--run', action='store_true', help='execute baseline and mutants with installed V')
    a = p.parse_args()
    if not a.run:
        print(json.dumps(MUTANTS, indent=2))
        return
    if not shutil.which('v'):
        raise SystemExit('V is required')
    for rel, old, _ in MUTANTS.values():
        code = (ROOT / rel).read_text(encoding='utf-8')
        if code.count(old) != 1:
            raise SystemExit(f'Mutant anchor not unique in {rel}: review curated mutations')
    vmodules = os.pathsep.join(
        p for p in [os.environ.get('VMODULES', ''), str(ROOT.parent), str(Path.home() / '.vmodules')] if p
    )
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED='1', VMODULES=vmodules)
    baseline = subprocess.run(['python3', 'tools/test.py'], cwd=ROOT, env=env)
    if baseline.returncode:
        raise SystemExit('Baseline failed; no mutation result')
    (ROOT / '.drift-work').mkdir(exist_ok=True)
    result_dir = Path(tempfile.mkdtemp(prefix='mutation.', dir=ROOT / '.drift-work'))
    results = []
    copy_items = ['v.mod', 'currency.v', 'currency_test.v', 'currency_laws_test.v', 'examples', 'tools']
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / 'currency'
        target.mkdir()
        for item in copy_items:
            src = ROOT / item
            if src.is_dir():
                shutil.copytree(src, target / item)
            elif src.is_file():
                shutil.copyfile(src, target / item)
        for name, (rel, old, new) in MUTANTS.items():
            path = target / rel
            orig = path.read_text(encoding='utf-8')
            path.write_text(orig.replace(old, new, 1), encoding='utf-8')
            try:
                proc = subprocess.run(
                    ['python3', 'tools/test.py'],
                    cwd=target,
                    env=env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    timeout=180,
                )
                (result_dir / (name + '.log')).write_bytes(proc.stdout)
                status = 'survived' if proc.returncode == 0 else 'nonzero_unclassified'
                results.append({'mutant': name, 'status': status, 'exit_code': proc.returncode})
            except subprocess.TimeoutExpired:
                results.append({'mutant': name, 'status': 'timeout_unclassified'})
            finally:
                path.write_text(orig, encoding='utf-8')
    (result_dir / 'results.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    print(result_dir)
    print('Review nonzero outcomes manually; do not infer a mutation score.')
    if any(x['status'] == 'survived' for x in results):
        raise SystemExit(1)
    raise SystemExit('Manual classification required; no release verdict')


if __name__ == '__main__':
    main()
