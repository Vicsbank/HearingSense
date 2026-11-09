#!/usr/bin/env python3
"""Window 10 group D attribution experiments (Mac, SYNTHETIC dialogs): builds input variants of
results/window10_summary_attribution/attribution/cases.json.
  oracle  the script lines with the true speaker name in front (upper bound; the app has no labels)
  marked  each address term ("Hi Theo,", "..., Owen.") moved to a "(said to NAME)" prefix
  noname  address-only names removed from the lines
Usage: python3 tools/summary_attribution/make_variants.py OUT_DIR   (writes OUT_DIR/cases_<variant>.json)
"""
import json, re, sys, csv
R = 'results/window10_summary_attribution/attribution'
base = json.load(open(f'{R}/cases.json'))
SPEAKERS = {  # gold: voice -> name per dialog (for the oracle only)
    'w10d': {'Samantha': 'Priya', 'Daniel': 'Marcus'},
    'w10e': {'Daniel': 'Owen', 'Samantha': 'Nadia'},
    'w10f': {'Samantha': 'Leila', 'Daniel': 'Jonah'},
    'w10g': {'Samantha': 'Ruth', 'Daniel': 'Theo'},
}
GREET = r"(?:Hi|Hey|Hello|Thanks|Thank you|Sure|Yes|Yeah|Okay|OK|Almost|No|Sorry|Great|Good morning|Morning)"
START = re.compile(rf"^({GREET}),? ([A-Z][a-z]+)([,.!?])\s*")
END = re.compile(r",\s([A-Z][a-z]+)([.!?])(?=\s|$)")
TITLES = {"Dr", "Mr", "Mrs", "Ms"}
def mark(line):
    m = START.match(line)
    if m and m.group(2) not in TITLES:
        rest = line[m.end():]
        return f"(said to {m.group(2)}) {m.group(1)}{m.group(3)} {rest}".strip(), m.group(2)
    m = END.search(line)
    if m and m.group(1) not in TITLES:
        return f"(said to {m.group(1)}) {line[:m.start()]}{m.group(2)}{line[m.end():]}", m.group(1)
    return line, None
def oracle_lines(d):
    rows = list(csv.reader(open(f'tools/summary_attribution/dialog_{d}.tsv'), delimiter='\t'))[1:]
    return [f"{SPEAKERS[d][r[1]]}: {r[2]}" for r in rows]
out = {k: {'recaps': [], 'continues': []} for k in ['oracle', 'marked', 'noname']}
for c in base['recaps']:
    d = c['id'][:4]
    if c['id'].endswith('script'):
        o = dict(c); o['id'] += '-oracle'; o['lines'] = oracle_lines(d); out['oracle']['recaps'].append(o)
    m = dict(c); m['id'] += '-marked'; m['lines'] = [mark(l)[0] for l in c['lines']]; out['marked']['recaps'].append(m)
    names = {mark(l)[1] for l in c['lines']} - {None}
    n = dict(c); n['id'] += '-noname'
    lines = [mark(l)[0] for l in c['lines']]
    n['lines'] = [re.sub(r"^\(said to \w+\) ", "", re.sub(r"(\w+)([,.!?]) (?=\S)", r"\1\2 ", l)) for l in lines]
    for nm in names: n['lines'] = [re.sub(rf",? {nm}\b", "", l) for l in n['lines']]
    out['noname']['recaps'].append(n)
    print(c['id'], 'vocatives:', sorted(names))
for k, v in out.items(): json.dump(v, open(f'{sys.argv[1]}/cases_{k}.json', 'w'), indent=1)
for k in ['marked','noname']:
    print('---', k); [print('  ', l) for l in out[k]['recaps'][7]['lines'][:5]]
