#!/usr/bin/env python3
"""Names lab: replays Sheaf's per-file rename call for every golden file, straight against Ollama.
Minutes per variant instead of a full pipeline run. Grouping is not involved.
Usage: names_lab.py <golden run dir> <ollama base url> <spec file>   spec lines: label|model|variant|concurrency
Variants: cur (today's prompt), nocur, fewshot, fewshot400 (fewshot on a 400-character excerpt)."""
import json, os, re, sqlite3, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
G = json.load(open(os.path.join(ROOT, "bench/golden/golden.json")))
run_dir, host, spec_file = sys.argv[1:4]
con = sqlite3.connect(os.path.join(run_dir, "g.sqlite"))
cols = {r[1] for r in con.execute("pragma table_info(files)")}
meth = "extract_method" if "extract_method" in cols else None
files = []
for fid, path, name, m in con.execute(f"select id, path, name, {meth or 'null'} from files"):
    rel = os.path.relpath(path, os.path.join(run_dir, "files"))
    if rel not in G["file_names"] or m == "metadata": continue
    text, n = "", 0
    for (t,) in con.execute("select text from chunks where file_id=? order by idx", (fid,)):
        text += ("\n" if text else "") + (t or "")
        if len(text) >= 900: break
    if text: files.append((rel, name, text[:900]))
S0 = "Suggest a clear, human-friendly name for this file, at most 6 words, without extension, based only on its content. Reply in JSON."
S1 = ("Name a file from its content. Say what the document is and who or what it is about: the issuer, company, place or subject, "
      "the kind of document, and the month and year when the content gives them. 2 to 6 words, Title Case, no file extension. "
      "Never include account numbers, ID numbers, phone numbers or email addresses. Reply in JSON.")
SHOTS = [("LIC of India. Premium due notice. Policy holder: A. Verma. Policy no 48XXXX21. Premium Rs 12,400 due 15 Aug 2026.", "LIC Premium Notice Aug 2026"),
         ("Invoice #2231 from FitZone Gym, Koramangala. Quarterly membership Jul-Sep 2026. Amount Rs 7,500. Paid by UPI.", "FitZone Gym Invoice Q3 2026"),
         ("Guest list - Ananya and Kabir wedding. Family: 42, friends: 31, office: 12. RSVP by 1 Dec.", "Ananya Kabir Wedding Guest List")]
S2 = S1 + " If the content is in another language, still write the name in English. For a table, name what the table records, not its numbers."
SHOTS2 = SHOTS + [("date,amount,category,merchant\n2026-03-02,450,food,Swiggy\n2026-03-04,1200,travel,Uber", "Spending Log March 2026"),
                  ("राजमा चावल बनाने की विधि\nराजमा को रात भर भिगोएँ, फिर प्याज़ टमाटर के मसाले में पकाएँ।", "Rajma Chawal Recipe"),
                  ("THE BLUE DOOR CAFE\nIndiranagar\nCappuccino 180\nCroissant 150\nTOTAL Rs. 330\n12/03/2026", "Blue Door Cafe Bill Mar 2026")]
GENERIC = {"animal", "bird", "raptor", "plant", "flower", "recreation", "sport", "sports equipment", "outdoor", "grass", "land", "sky",
           "blue sky", "document", "printed page", "screenshot", "people", "adult", "structure", "building", "food", "vehicle", "water"}
def photo_rule(text):   # content is only Vision labels: name it from the most specific label, no model call
    lines = text.strip().split("\n")
    if len(lines) != 1 or not lines[0].startswith("Shows:"): return None
    labels = [l.strip() for l in lines[0][6:].split(",") if l.strip()]
    specific = [l for l in labels if l.lower() not in GENERIC]
    return specific[0].title() if specific else ""          # "" = nothing to say: keep the current name
def messages(variant, name, text):
    if variant == "cur": return S0, [{"role": "user", "content": f"Current name: {name}\n\nContent:\n{text}"}]
    if variant == "nocur": return S0, [{"role": "user", "content": f"Content:\n{text}"}]
    t = text[:400] if variant == "fewshot400" else text
    if variant == "v2": t = "\n".join(l for l in text.split("\n") if not l.startswith("Shows:")) or text
    m = []
    for c, a in (SHOTS2 if variant == "v2" else SHOTS): m += [{"role": "user", "content": f"Content:\n{c}"}, {"role": "assistant", "content": json.dumps({"name": a})}]
    return (S2 if variant == "v2" else S1), m + [{"role": "user", "content": f"Content:\n{t}"}]
def call(model, variant, name, text):
    if variant == "v2" and (r := photo_rule(text)) is not None: return (r or os.path.splitext(name)[0]), 0.0, 0, 0
    system, msgs = messages(variant, name, text)
    key = "suggested_filename" if variant in ("cur", "nocur") else "name"
    body = {"model": model, "stream": False, "keep_alive": "5m", "messages": [{"role": "system", "content": system}] + msgs,
            "format": {"type": "object", "properties": {key: {"type": "string"}}, "required": [key]},
            "options": {"temperature": 0, "num_ctx": 2048, "num_predict": 40, "seed": 7}}
    if model.startswith("qwen3"): body["think"] = False
    t = time.time()
    req = urllib.request.Request(host + "/api/chat", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    r = json.loads(urllib.request.urlopen(req, timeout=300).read())
    try: out = json.loads(r["message"]["content"]).get(key, "")
    except Exception: out = ""
    return out, time.time() - t, r.get("prompt_eval_count", 0), r.get("eval_count", 0)
STOP = {"and", "the", "of", "for", "photos", "photo", "pictures", "files", "documents", "notes"}
words = lambda s: {w for w in re.findall(r"[a-z0-9]+", (s or "").lower()) if w not in STOP and len(w) > 1}
def tidy(s):   # the formatting step the app would add: hyphens and underscores to spaces, lowercase words capitalised
    s = re.sub(r"[-_]+", " ", s or "").strip()
    ws = [w[:1].upper() + w[1:] if w.islower() else w for w in s.split()]
    ws = [w.title() if (w.isupper() and len(re.sub(r"[^A-Z]", "", w)) > 4) else w for w in ws]
    ws = [w for w in ws if w.lower() not in ("pvt", "ltd", "private", "limited")]
    return " ".join(ws[:6])
results = {}
for line in open(spec_file):
    line = line.strip()
    if not line: continue
    label, model, variant, conc = line.split("|"); conc = int(conc)
    try: call(model, variant, "warm.txt", "warm up")
    except Exception as e: print(f"== {label}: {e}"); continue
    t0 = time.time()
    with ThreadPoolExecutor(conc) as ex: outs = list(ex.map(lambda f: call(model, variant, f[1], f[2]), files))
    wall = time.time() - t0
    good = 0; rows = []
    for (rel, name, _), (s, dt, pin, pout) in zip(files, outs):
        s = tidy(s); stem = os.path.splitext(os.path.basename(rel))[0]
        changed = bool(s) and words(s) != words(stem)
        ok = (not changed) if rel in G.get("keep_name", []) else (changed and bool(words(s) & words(G["file_names"][rel])))
        good += ok; rows.append({"file": rel, "golden": G["file_names"][rel], "got": s, "good": ok})
    n = len(files)
    try: mem = [round(x["size"] / 1e6) for x in json.loads(urllib.request.urlopen(host + "/api/ps").read()).get("models", [])]
    except Exception: mem = []
    calls = sum(1 for o in outs if o[1] > 0)
    res = {"memory_mb": mem, "model_calls": calls, "model": model, "variant": variant, "concurrency": conc, "files": n, "good": good, "wall_s": round(wall, 1),
           "per_file_s": round(wall / n, 2), "avg_prompt_tokens": round(sum(o[2] for o in outs) / max(calls, 1)), "avg_output_tokens": round(sum(o[3] for o in outs) / max(calls, 1), 1)}
    results[label] = {**res, "rows": rows}
    print(f"== {label:24} good {good}/{n}  wall {res['wall_s']:6}s  per file {res['per_file_s']}s  prompt {res['avg_prompt_tokens']} tok  output {res['avg_output_tokens']} tok  calls {calls}  mem {mem}", flush=True)
    json.dump(results, open(os.path.join(ROOT, os.environ.get("LAB_OUT", "bench/lab/names-lab-results.json")), "w"), indent=1, ensure_ascii=False)
