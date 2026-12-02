#!/usr/bin/env python3
"""Benchmarks local models on the bundled 20-file sample folder.

For each configuration it runs the real Sheaf pipeline (read, embed, relate, group,
name groups, suggest file names, search) with the given Ollama models and scores:
  - seconds for each stage
  - grouping quality: pairwise precision / recall / F1 against bench/truth.json
  - search: how many of 8 questions return the right file first
  - reliability: reasoning calls that did not produce a usable name

Usage: python3 bench/run.py "<label>|<chat model>|<embed model>" ...
Results are appended to bench/results.json. Run with nothing else using the models.
"""
import itertools, json, os, re, shutil, sqlite3, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, ".build/debug/sheaf-cli")
TRUTH = json.load(open(os.path.join(ROOT, "bench/truth.json")))
OUT = os.path.join(ROOT, "bench/results.json")

def sh(args, env, timeout=1500):
    t = time.time()
    p = subprocess.run(args, capture_output=True, text=True, env=env, timeout=timeout)
    return p.stdout + p.stderr, time.time() - t

def model_info(name):
    try:
        out = subprocess.run(["ollama", "show", name], capture_output=True, text=True, timeout=30).stdout
        g = lambda k: (re.search(k + r"\s+(.+)", out) or [None, ""])[1].strip()
        size = next((l.split()[2] + " " + l.split()[3] for l in subprocess.run(["ollama", "list"], capture_output=True, text=True).stdout.splitlines() if l.split() and l.split()[0] in (name, name + ":latest")), "")
        return {"parameters": g("parameters"), "quantization": g("quantization"), "download": size}
    except Exception:
        return {}

def run(label, chat, embed):
    work = "/tmp/sheaf-bench-" + re.sub(r"[^a-z0-9]+", "-", label.lower())
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    shutil.copytree(os.path.join(ROOT, "Fixtures/messy-folder"), work + "/messy")
    db = work + "/b.sqlite"
    env = dict(os.environ, SHEAF_CHAT_MODEL=chat, SHEAF_EMBED_MODEL=embed)
    base = [CLI, "--db", db]
    # Load both models first so no stage pays the one-time load cost.
    sh(base + ["search", "warm up"], env)
    subprocess.run(["curl", "-s", "-m", "300", "http://127.0.0.1:11434/api/chat", "-d",
                    json.dumps({"model": chat, "stream": False, "messages": [{"role": "user", "content": "hi"}], "options": {"num_predict": 1}})],
                   capture_output=True)
    sh(base + ["add-root", work + "/messy"], env); sh(base + ["scan"], env)
    out, t_index = sh(base + ["index"], env)
    m = re.search(r"indexed (\d+), failed (\d+) in ([\d.]+)s", out)
    g = re.search(r"relationships \+ groups in (\d+)s", out)
    read_s = round(float(m.group(3))) if m else None
    group_s = int(g.group(1)) if g else None
    out, names_s = sh(base + ["plan", "--rename"], env)
    moves = int((re.search(r"plan \d+: (\d+) proposed", out) or [0, 0])[1])

    con = sqlite3.connect(db)
    name_of = dict(con.execute("select id, name from files"))
    cluster_of = {name_of[f]: c for c, f in con.execute("select cluster_id, file_id from cluster_members")}
    labels = [r[0] for r in con.execute("select label from clusters order by label")]
    unnamed = sum(1 for l in labels if not l.strip())
    named_files = con.execute("select count(*) from files where suggested_name is not null and suggested_name<>''").fetchone()[0]
    grouped = con.execute("select count(distinct file_id) from cluster_members").fetchone()[0]
    theme_of = {f: t for t, fs in TRUTH["themes"].items() for f in fs}
    tp = fp = fn = 0
    for a, b in itertools.combinations(sorted(theme_of), 2):
        same_truth = theme_of[a] == theme_of[b]
        same_pred = a in cluster_of and cluster_of.get(a) == cluster_of.get(b)
        tp += same_truth and same_pred; fp += (not same_truth) and same_pred; fn += same_truth and (not same_pred)
    prec = tp / (tp + fp) if tp + fp else 0.0
    rec = tp / (tp + fn) if tp + fn else 0.0
    f1 = 2 * prec * rec / (prec + rec) if prec + rec else 0.0

    hits = 0; t0 = time.time()
    for q, want in TRUTH["queries"]:
        o, _ = sh(base + ["search", q], env)
        first = re.search(r"^\s+[\d.]+\s+(.+?)\s+—", o, re.M)
        hits += bool(first and first.group(1).strip() == want)
    search_s = (time.time() - t0) / len(TRUTH["queries"])

    return {"label": label, "chat_model": chat, "embed_model": embed, "chat_info": model_info(chat), "embed_info": model_info(embed),
            "files": int(m.group(1)) if m else 0, "failed": int(m.group(2)) if m else None,
            "read_seconds": read_s, "group_seconds": group_s, "names_seconds": round(names_s), "search_seconds": round(search_s, 2),
            "total_seconds": (read_s or 0) + (group_s or 0) + round(names_s),
            "groups": len(labels), "group_labels": labels, "unnamed_groups": unnamed, "grouped_files": grouped,
            "proposed_moves": moves, "files_given_names": named_files,
            "pair_precision": round(prec, 3), "pair_recall": round(rec, 3), "pair_f1": round(f1, 3),
            "search_top1": hits, "search_total": len(TRUTH["queries"]),
            "date": time.strftime("%Y-%m-%d"), "machine": "MacBook Air M2, 8 GB"}

if __name__ == "__main__":
    results = json.load(open(OUT)) if os.path.exists(OUT) else []
    for spec in sys.argv[1:]:
        label, chat, embed = spec.split("|")
        print(">>", label, flush=True)
        try:
            r = run(label, chat, embed)
        except Exception as e:
            r = {"label": label, "chat_model": chat, "embed_model": embed, "error": str(e)}
        results = [x for x in results if x.get("label") != label] + [r]
        json.dump(results, open(OUT, "w"), indent=1)
        print(json.dumps({k: v for k, v in r.items() if k not in ("group_labels", "chat_info", "embed_info")}), flush=True)
