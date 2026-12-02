#!/usr/bin/env python3
"""Noise-floor calibration: for each golden query, the z-score of the right file and of the wrong files
in the top 5, so a cut-off can be picked that keeps right answers and drops noise."""
import json, os, subprocess, sys
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CLI = os.path.join(ROOT, ".build/debug/sheaf-cli")
G = json.load(open(os.path.join(ROOT, "bench/golden/golden.json")))
db = sys.argv[1]
qs = {"queries": [{"q": q} for q, _, _ in G["queries"]]}
json.dump(qs, open("/tmp/zcal-q.json", "w"))
env = dict(os.environ, SHEAF_EMBED_MODEL="embeddinggemma-2:270m-q8_0-text")
out = subprocess.run([CLI, "--db", db, "search-eval", "/tmp/zcal-q.json"], capture_output=True, text=True, env=env).stdout
got = {}
for l in out.splitlines():
    try: j = json.loads(l); got[j["q"]] = j
    except Exception: pass
right, wrong = [], []
for q, want, kind in G["queries"]:
    j = got.get(q); 
    if not j: continue
    wb = {os.path.basename(w) for w in want}
    for name, z, lex in zip(j["top"], j["z"], j["lexical"]):
        (right if name in wb else wrong).append((z, lex, kind, q, name))
def show(label, rows):
    sem = sorted(z for z, lex, *_ in rows if not lex)
    print(label, "meaning-only:", len(sem), "z:", [round(z, 1) for z in sem])
show("RIGHT", right); show("WRONG", wrong)
for cut in (1.5, 2.0, 2.5, 3.0, 3.5):
    kr = sum(1 for z, lex, *_ in right if lex or z >= cut); dw = sum(1 for z, lex, *_ in wrong if not lex and z < cut)
    print(f"cut {cut}: keeps {kr}/{len(right)} right answers, drops {dw}/{len(wrong)} wrong ones")
print("right answers lost at 2.5:", [(q, n, round(z,1)) for z, lex, k, q, n in right if not lex and z < 2.5])
