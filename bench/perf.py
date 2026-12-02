#!/usr/bin/env python3
"""Speed and accuracy benchmark for search and indexing, run before and after a change.

  1. Sample folder (20 text files): time to read and embed; search quality on bench/search-eval.json.
  2. Demo folder (45 files, 16 photos named IMG_xxxx, no vision model): time to read; photo search
     quality on bench/photo-eval.json.
  3. Large library: the sample library copied 500 times (10,000 files) to measure query latency
     at scale. Only speed is measured there.

Usage: python3 bench/perf.py <label>    Results are added to bench/perf-results.json.
"""
import json, os, re, shutil, sqlite3, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, ".build/debug/sheaf-cli")
OUT = os.path.join(ROOT, "bench/perf-results.json")
EMBED = os.environ.get("PERF_EMBED", "embeddinggemma")
ENV = dict(os.environ, SHEAF_EMBED_MODEL=EMBED)

def sh(args, timeout=900):
    p = subprocess.run(args, capture_output=True, text=True, env=ENV, timeout=timeout)
    return p.stdout + p.stderr

def setup(name, src):
    work = f"/tmp/sheaf-perf-{name}"
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    shutil.copytree(src, work + "/f")
    db = work + "/p.sqlite"
    sh([CLI, "--db", db, "add-root", work + "/f"]); sh([CLI, "--db", db, "scan"])
    return db

def index(db, runs_dir=None):
    t = time.time(); out = sh([CLI, "--db", db, "index"]); wall = time.time() - t
    m = re.search(r"indexed (\d+), failed (\d+) in ([\d.]+)s", out)
    return {"read_embed_s": float(m.group(3)) if m else None, "index_wall_s": round(wall, 1),
            "indexed": int(m.group(1)) if m else 0}

def evaluate(db, path):
    qs = json.load(open(path))["queries"]
    got = {}
    for l in sh([CLI, "--db", db, "search-eval", path]).splitlines():
        try: j = json.loads(l); got[j["q"]] = j
        except Exception: pass
    def rank(q):
        for i, n in enumerate(got.get(q["q"], {}).get("top", [])):
            if n in q["want"]: return i + 1
    ranks = [rank(q) for q in qs]; n = len(qs)
    ms = [got[q["q"]]["ms"] for q in qs if q["q"] in got]
    return {"n": n, "recall@1": round(sum(r == 1 for r in ranks) / n, 3),
            "recall@3": round(sum(bool(r and r <= 3) for r in ranks) / n, 3),
            "mrr": round(sum(1 / r for r in ranks if r) / n, 3),
            "first_query_ms": ms[0] if ms else None, "median_query_ms": sorted(ms)[len(ms) // 2] if ms else None,
            "misses": [q["q"] for q, r in zip(qs, ranks) if r != 1]}

def scale(db, times):
    big = db.replace(".sqlite", "-big.sqlite")
    shutil.copy(db, big)
    con = sqlite3.connect(big)
    fcols = [r[1] for r in con.execute("PRAGMA table_info(files)") if r[1] != "id"]
    ccols = [r[1] for r in con.execute("PRAGMA table_info(chunks)") if r[1] not in ("id", "file_id")]
    files = con.execute(f"SELECT id, {','.join(fcols)} FROM files WHERE status='indexed'").fetchall()
    chunks = {}
    for row in con.execute(f"SELECT file_id, {','.join(ccols)} FROM chunks"): chunks.setdefault(row[0], []).append(row[1:])
    pi = fcols.index("path")
    with con:
        for k in range(1, times):
            for f in files:
                vals = list(f[1:]); vals[pi] = f"{vals[pi]}#{k}"
                cur = con.execute(f"INSERT INTO files({','.join(fcols)}) VALUES({','.join('?' * len(fcols))})", vals)
                for c in chunks.get(f[0], []):
                    con.execute(f"INSERT INTO chunks(file_id,{','.join(ccols)}) VALUES(?,{','.join('?' * len(ccols))})", (cur.lastrowid, *c))
    n_files = con.execute("SELECT count(*) FROM files").fetchone()[0]; n_chunks = con.execute("SELECT count(*) FROM chunks").fetchone()[0]
    con.close()
    return big, n_files, n_chunks

if __name__ == "__main__":
    label = sys.argv[1]
    sh([CLI, "--db", "/tmp/sheaf-perf-warm.sqlite", "search", "warm up"])      # load the embedding model once
    r = {"label": label, "embed_model": EMBED, "date": time.strftime("%Y-%m-%d %H:%M"), "machine": "MacBook Air M2, 8 GB"}
    db = setup("sample", os.path.join(ROOT, "Fixtures/messy-folder"))
    r["sample_index"] = index(db)
    r["sample_search"] = evaluate(db, os.path.join(ROOT, "bench/search-eval.json"))
    demo = setup("demo", os.path.join(ROOT, ".agent/demo/Downloads"))
    r["demo_index"] = index(demo)
    r["photo_search"] = evaluate(demo, os.path.join(ROOT, "bench/photo-eval.json"))
    big, nf, nc = scale(db, 500)
    r["large_library"] = {"files": nf, "chunks": nc, **{k: v for k, v in evaluate(big, os.path.join(ROOT, "bench/search-eval.json")).items()
                                                       if k in ("first_query_ms", "median_query_ms")}}
    res = json.load(open(OUT)) if os.path.exists(OUT) else []
    res = [x for x in res if x["label"] != label] + [r]
    json.dump(res, open(OUT, "w"), indent=1)
    print(json.dumps(r, indent=1))
