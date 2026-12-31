#!/usr/bin/env python3
"""Runs Sheaf on Fixtures/golden-folder with one naming variant and scores it against bench/golden/golden.json.
Usage: python3 bench/golden/run.py "<label>" <chat model|keywords> [embed model]
Writes bench/golden/runs/<label>.json with every group, name and search result, for side-by-side review."""
import itertools, json, os, re, shutil, sqlite3, subprocess, sys, time
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CLI = os.environ.get("SHEAF_CLI") or os.path.join(ROOT, ".build/debug/sheaf-cli")
SET = os.environ.get("SHEAF_SET", "golden")   # "holdout" is a second made-up folder that nothing was tuned on
G = json.load(open(os.path.join(ROOT, "bench/golden", SET + ".json")))
label, chat = sys.argv[1], sys.argv[2]
embed = sys.argv[3] if len(sys.argv) > 3 else "embeddinggemma-2:270m-q8_0-text"
slug = re.sub(r"[^a-z0-9]+", "-", label.lower()).strip("-") + ("" if SET == "golden" else "-" + SET)
work = "/tmp/sheaf-golden-" + slug
shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
shutil.copytree(os.path.join(ROOT, "Fixtures/" + G.get("folder", "golden-folder")), work + "/files")
db = work + "/g.sqlite"
env = dict(os.environ, SHEAF_EMBED_MODEL=embed, SHEAF_CHAT_MODEL="granite3.3:2b" if chat == "keywords" else chat)
if chat == "keywords": env["SHEAF_NAMER"] = "keywords"
def sh(args):
    t = time.time(); p = subprocess.run(args, capture_output=True, text=True, env=env, timeout=3000)
    return p.stdout + p.stderr, time.time() - t
base = [CLI, "--db", db]
sh(base + ["search", "warm up"])
if chat != "keywords":
    subprocess.run(["curl", "-s", "-m", "300", "http://127.0.0.1:11434/api/chat", "-d", json.dumps({"model": chat, "stream": False,
        "messages": [{"role": "user", "content": "hi"}], "options": {"num_predict": 1}})], capture_output=True)
sh(base + ["add-root", work + "/files"]); sh(base + ["scan"])
out, t_index = sh(base + ["index"])
t_rename = 0
if chat != "keywords":
    _, t_rename = sh(base + ["plan", "--rename"])
mem_mb = None
try:
    ps = json.loads(subprocess.run(["curl", "-s", "-m", "5", "http://127.0.0.1:11434/api/ps"], capture_output=True, text=True).stdout or "{}")
    mem_mb = next((round(m.get("size", 0) / 1e6) for m in ps.get("models", []) if m.get("name", "").startswith(chat.split(":")[0]) or m.get("model") == chat), None)
except Exception: pass
con = sqlite3.connect(db)
name_of = {i: os.path.relpath(pth, work + "/files") for i, pth in con.execute("select id, path from files")}
groups = []
for cid, lab in con.execute("select id, label from clusters order by id"):
    groups.append({"label": lab, "files": sorted(name_of[f] for (f,) in con.execute("select file_id from cluster_members where cluster_id=? and tier < 2", (cid,)))})
    groups[-1]["all"] = [(name_of[f], t) for f, t in con.execute("select file_id, tier from cluster_members where cluster_id=?", (cid,))]
cluster_of = {f: i for i, g in enumerate(groups) for f in g["files"]}
theme_of = {f: t for t, fs in G["themes"].items() for f in fs}
# Confidence benchmark: for each tier, how often the file's theme matches its group's main theme.
# Loners ("alone" in golden.json) that got grouped count as wrong.
from collections import Counter
tiers = {0: [0, 0], 1: [0, 0], 2: [0, 0]}
for g in groups:
    main = Counter(theme_of[f] for f, _ in g["all"] if f in theme_of).most_common(1)
    main = main[0][0] if main else None
    for f, t in g["all"]:
        if f in theme_of or f in G["alone"]:
            tiers[t][1] += 1; tiers[t][0] += (theme_of.get(f) == main and main is not None)
tier_acc = {n: {"files": tiers[t][1], "right": tiers[t][0], "accuracy": round(tiers[t][0] / tiers[t][1], 3) if tiers[t][1] else None}
            for t, n in ((0, "strong"), (1, "weak"), (2, "very_weak_hidden"))}
tp = fp = fn = 0
for a, b in itertools.combinations(sorted(theme_of), 2):
    st, sp = theme_of[a] == theme_of[b], a in cluster_of and cluster_of.get(a) == cluster_of.get(b)
    tp += st and sp; fp += (not st) and sp; fn += st and not sp
P = tp / (tp + fp) if tp + fp else 0; Rc = tp / (tp + fn) if tp + fn else 0; F1 = 2 * P * Rc / (P + Rc) if P + Rc else 0
noise_grouped = [f for f in G["alone"] if f in cluster_of]
ambiguous = {f: next((g["label"] for g in groups if f in g["files"]), "(alone)") for f in G.get("ambiguous", {})}
STOP = {"and", "the", "of", "for", "photos", "photo", "pictures", "files", "documents", "notes"}
words = lambda s: {w for w in re.findall(r"[a-z0-9]+", (s or "").lower()) if w not in STOP and len(w) > 1}
names = []
for theme, fs in G["themes"].items():
    best = max(groups, key=lambda g: len(set(g["files"]) & set(fs)), default=None)
    lab = best["label"] if best and set(best["files"]) & set(fs) else ""
    gold = G["group_names"][theme]; accepted = [gold["ideal"]] + gold["ok"]
    exact = lab.lower() in [a.lower() for a in accepted]
    related = bool(words(lab) & set().union(*[words(a) for a in accepted]))
    names.append({"theme": theme, "golden": gold["ideal"], "got": lab, "words": len(lab.split()),
                  "verdict": "exact" if exact else ("related" if related else ("missing" if not lab else "off"))})
suggested = {os.path.relpath(pth, work + "/files"): sn for pth, sn in con.execute("select path, suggested_name from files")}
fnames = []
for f, ideal in G["file_names"].items():
    s = suggested.get(f)
    stem = os.path.splitext(f)[0]
    changed = bool(s) and words(s) != words(stem)
    good = (not changed) if f in G.get("keep_name", []) else (changed and bool(words(s) & words(ideal)))
    # A name that already says what the file is, as judged by hand, is right to keep: shown both, its owner mostly keeps it.
    good = good or (not changed and f in G.get("clear", []))
    fnames.append({"file": f, "golden": ideal, "got": s or "", "verdict": "good" if good else ("changed" if changed else "unchanged")})
qres = []
for q, want, kind in G["queries"]:
    o, _ = sh(base + ["search", q])
    top = [m.group(1).strip() for m in re.finditer(r"^\s+[\d.]+\s+(.+?)\s+—", o, re.M)][:5]
    wb = {os.path.basename(w) for w in want}
    rank = next((i + 1 for i, t in enumerate(top) if t in wb), None)
    qres.append({"q": q, "kind": kind, "want": want, "top": top, "rank": rank})
def sc(rs): return {"n": 0} if not rs else {"n": len(rs), "recall@1": round(sum(r["rank"] == 1 for r in rs) / len(rs), 3), "mrr": round(sum(1 / r["rank"] for r in rs if r["rank"]) / len(rs), 3)}
kinds = sorted({r["kind"] for r in qres})
res = {"label": label, "namer": chat, "embed": embed, "index_seconds": round(t_index), "rename_seconds": round(t_rename), "chat_ram_mb": mem_mb,
       "groups_found": len(groups), "pair_precision": round(P, 3), "pair_recall": round(Rc, 3), "pair_f1": round(F1, 3), "confidence": tier_acc, "loners_grouped": noise_grouped, "ambiguous_landed": ambiguous,
       "group_names": {v: sum(n["verdict"] == v for n in names) for v in ("exact", "related", "off", "missing")},
       "names_over_3_words": sum(n["words"] > 3 for n in names),
       "file_names": {v: sum(n["verdict"] == v for n in fnames) for v in ("good", "changed", "unchanged")} if chat != "keywords" else "n/a (no model)",
       "search": {"all": sc(qres), **{k: sc([r for r in qres if r["kind"] == k]) for k in kinds}},
       "detail": {"groups": groups, "names": names, "file_names": fnames, "queries": qres}}
edges = []
for f, what in G.get("edge_cases", {}).items():
    landed = next((g["label"] for g in groups if f in g["files"]), "(alone)")
    edges.append({"file": f, "case": what, "landed_in": landed, "name": suggested.get(f) or "", "golden_theme": theme_of.get(f) or ("alone" if f in G["alone"] else "either")})
res["detail"]["edges"] = edges
os.makedirs(os.path.join(ROOT, "bench/golden/runs"), exist_ok=True)
json.dump(res, open(os.path.join(ROOT, f"bench/golden/runs/{slug}.json"), "w"), indent=1, ensure_ascii=False)
print(json.dumps({k: v for k, v in res.items() if k != "detail"}))
for e in edges: print(f"  EDGE {e['file'][:28]:28} {e['case'][:34]:34} -> {e['landed_in'][:26]:26} | {e['name'][:30]}")
for n in names: print(f"  {n['theme']:14} golden {n['golden']!r:30} got {n['got']!r:36} {n['verdict']}")
