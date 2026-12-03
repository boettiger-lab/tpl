#!/usr/bin/env python3
"""Keep the largest 200 projects in precomputed nationwide project lists over 1,000 rows.

The projects query returns one row per project, with the area's totals on every
row. Nationwide that is 56,000 rows (44 MB) for the All set; the page needs the
totals and the first rows of the table only. Run after `precompute statewide`.
"""
import json
from pathlib import Path

KEEP = 200
for f in sorted((Path(__file__).resolve().parent.parent / 'data' / 'statewide').glob('*.json')):
    d = json.loads(f.read_text())
    rows = d['results'].get('projects', {}).get('projects')
    if rows and len(rows) > 1000:
        d['results']['projects']['projects'] = rows[:KEEP]
        f.write_text(json.dumps(d))
        print(f'{f.name}: {len(rows)} -> {KEEP} project rows, {f.stat().st_size // 1024} KB')
