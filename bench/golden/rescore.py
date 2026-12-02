#!/usr/bin/env python3
"""Rescores saved golden runs' search results against the current golden.json (no rerun needed)."""
import json, os, glob
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
G = json.load(open(os.path.join(ROOT, "bench/golden/golden.json"))); want = {q: (w, k) for q, w, k in G["queries"]}
for f in sorted(glob.glob(os.path.join(ROOT, "bench/golden/runs/*.json"))):
    r = json.load(open(f)); qs = r["detail"]["queries"]
    for q in qs:
        w, k = want[q["q"]]; wb = {os.path.basename(x) for x in w}; q["want"] = w; q["kind"] = k
        q["rank"] = next((i + 1 for i, t in enumerate(q["top"]) if t in wb), None)
    sc = lambda rs: {"n": len(rs), "recall@1": round(sum(x["rank"] == 1 for x in rs) / len(rs), 3), "mrr": round(sum(1 / x["rank"] for x in rs if x["rank"]) / len(rs), 3)}
    r["search"] = {"all": sc(qs), **{k: sc([x for x in qs if x["kind"] == k]) for k in sorted({x["kind"] for x in qs})}}
    json.dump(r, open(f, "w"), indent=1, ensure_ascii=False)
    print(r["label"], json.dumps(r["search"]["all"]), "misses:", [q["q"] for q in qs if q["rank"] != 1])
