#!/usr/bin/env python3
"""Scores search ranking on the 20-file sample folder with bench/search-eval.json.

For each "label|embed model[|legacy]" spec it indexes the sample folder with that embedding
model, runs every question through sheaf-cli search-eval, and reports
  recall@1, recall@3, recall@5   share of questions with a correct file in the top 1, 3, 5
  MRR                            mean of 1 / rank of the first correct file (0 if not in top 5)
overall and per question kind (paraphrase, exact, hard). A third field "legacy" reproduces
the old prompts (only nomic got its prefix) so the effect of the fix can be measured.

Usage: python3 bench/search-eval.py "nomic|nomic-embed-text" "gemma fixed|embeddinggemma" "gemma legacy|embeddinggemma|legacy"
Results go to bench/search-eval-results.json. Needs the models installed in Ollama.
"""
import json, os, re, shutil, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.environ.get("SHEAF_CLI") or os.path.join(ROOT, ".build/debug/sheaf-cli")
EVAL = os.path.join(ROOT, "bench/search-eval.json")
OUT = os.path.join(ROOT, "bench/search-eval-results.json")
QUERIES = json.load(open(EVAL))["queries"]

def sh(args, env, timeout=1500):
    p = subprocess.run(args, capture_output=True, text=True, env=env, timeout=timeout)
    return p.stdout + p.stderr

def score(rows):
    out = {}
    for kind in ["all"] + sorted({q["kind"] for q in QUERIES}):
        sel = [r for r in rows if kind == "all" or r["kind"] == kind]
        n = len(sel) or 1
        def rank(r):
            for i, name in enumerate(r["top"]):
                if name in r["want"]: return i + 1
            return None
        ranks = [rank(r) for r in sel]
        out[kind] = {"n": len(sel),
                     "recall@1": round(sum(1 for x in ranks if x == 1) / n, 3),
                     "recall@3": round(sum(1 for x in ranks if x and x <= 3) / n, 3),
                     "recall@5": round(sum(1 for x in ranks if x) / n, 3),
                     "mrr": round(sum(1 / x for x in ranks if x) / n, 3)}
    return out

def run(label, embed, legacy):
    work = "/tmp/sheaf-seval-" + re.sub(r"[^a-z0-9]+", "-", label.lower())
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    shutil.copytree(os.path.join(ROOT, "Fixtures/messy-folder"), work + "/messy")
    db = work + "/e.sqlite"
    env = dict(os.environ, SHEAF_EMBED_MODEL=embed)
    if legacy: env["SHEAF_LEGACY_EMBED_PROMPTS"] = "1"
    base = [CLI, "--db", db]
    sh(base + ["add-root", work + "/messy"], env); sh(base + ["scan"], env)
    t = time.time(); idx = sh(base + ["index"], env); index_s = round(time.time() - t)
    lines = sh(base + ["search-eval", EVAL], env)
    got = {}
    for l in lines.splitlines():
        try: j = json.loads(l); got[j["q"]] = j
        except Exception: pass
    rows = [{"q": q["q"], "kind": q["kind"], "want": q["want"], "top": got.get(q["q"], {}).get("top", [])} for q in QUERIES]
    ms = [got[q["q"]]["ms"] for q in QUERIES if q["q"] in got]
    return {"label": label, "embed_model": embed, "legacy_prompts": legacy, "index_seconds": index_s,
            "answered": len(got), "median_query_ms": sorted(ms)[len(ms) // 2] if ms else None,
            "scores": score(rows), "misses": [r["q"] for r in rows if not any(n in r["want"] for n in r["top"][:1])],
            "date": time.strftime("%Y-%m-%d"), "machine": "MacBook Air M2, 8 GB"}

if __name__ == "__main__":
    results = json.load(open(OUT)) if os.path.exists(OUT) else []
    for spec in sys.argv[1:]:
        parts = spec.split("|")
        label, embed, legacy = parts[0], parts[1], len(parts) > 2 and parts[2] == "legacy"
        print(">>", label, flush=True)
        try: r = run(label, embed, legacy)
        except Exception as e: r = {"label": label, "embed_model": embed, "error": str(e)}
        results = [x for x in results if x.get("label") != label] + [r]
        json.dump(results, open(OUT, "w"), indent=1)
        print(json.dumps({k: v for k, v in r.items() if k != "misses"}), flush=True)
