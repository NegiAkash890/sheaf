#!/usr/bin/env python3
"""Builds site/benchmarks.html from bench/results.json. Usage: python3 bench/make-page.py"""
import html, json, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
rs = [r for r in json.load(open(os.path.join(ROOT, "bench/results.json"))) if "error" not in r]
failed = [r for r in json.load(open(os.path.join(ROOT, "bench/results.json"))) if "error" in r]
e = html.escape
def rows():
    out = ""
    best_t = min(r["total_seconds"] for r in rs); best_f = max(r["pair_f1"] for r in rs)
    for r in sorted(rs, key=lambda r: r["total_seconds"]):
        b = lambda v, best: f"<b>{v}</b>" if v == best else str(v)
        out += (f'<tr><td>{e(r["chat_model"])}<br><span class="m">{e(r["chat_info"].get("download",""))}</span></td>'
                f'<td>{e(r["embed_model"])}<br><span class="m">{e(r["embed_info"].get("download",""))}</span></td>'
                f'<td class="n">{r["read_seconds"]} s</td><td class="n">{r["group_seconds"]} s</td><td class="n">{r["names_seconds"]} s</td>'
                f'<td class="n">{b(r["total_seconds"], best_t)} s</td><td class="n">{b(r["pair_f1"], best_f)}</td>'
                f'<td class="n">{r["pair_precision"]} / {r["pair_recall"]}</td><td class="n">{r["search_top1"]} / {r["search_total"]}</td>'
                f'<td class="n">{r["unnamed_groups"]}</td></tr>\n')
    return out
def labels():
    return "".join(f'<tr><td>{e(r["chat_model"])} + {e(r["embed_model"])}</td><td>{e(", ".join(l or "(no name)" for l in r["group_labels"]))}</td></tr>\n' for r in sorted(rs, key=lambda r: r["total_seconds"]))
fail_note = ("<p class='warn'>Could not be run: " + "; ".join(e(f'{r["chat_model"]} + {r["embed_model"]} ({r["error"][:120]})') for r in failed) + "</p>") if failed else ""
page = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Model benchmarks · Sheaf</title><link rel="stylesheet" href="style.css">
<style>td.n{{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}} .m{{color:var(--muted);font-size:13px}} .scroll{{overflow-x:auto}} th{{width:auto;white-space:nowrap}}</style></head><body>
<header class="nav"><div class="wrap"><a class="brand" href="./">Sheaf</a><a href="docs.html">Docs</a><a href="benchmarks.html">Benchmarks</a><a href="privacy.html">Privacy</a><a href="changelog.html">Changelog</a><a href="roadmap.html">Roadmap</a><a class="keep" href="https://github.com/NegiAkash890/sheaf">GitHub</a></div></header>
<div class="wrap doc" style="max-width:1060px">
<h1>Model benchmarks</h1>
<p>Which local models suit Sheaf on a small Mac? Each row is the real Sheaf pipeline run end to end on the same 20-file sample folder that ships in the repository, on a {e(rs[0]["machine"])}, with models served by Ollama. Measured {e(rs[0]["date"])}.</p>
<div class="scroll"><table>
<tr><th>Reasoning model</th><th>Embedding model</th><th>Read 20 files</th><th>Group and name</th><th>Suggest file names</th><th>Total</th><th>Grouping F1</th><th>Precision / recall</th><th>Search, right file first</th><th>Groups left unnamed</th></tr>
{rows()}</table></div>
{fail_note}
<h2>What the columns mean</h2>
<ul>
<li><b>Read 20 files</b>: extract text and embed every file. Depends on the embedding model only.</li>
<li><b>Group and name</b>: find relationships, form groups, and have the reasoning model name each group (one call per group).</li>
<li><b>Suggest file names</b>: one short reasoning call per grouped file.</li>
<li><b>Grouping F1</b>: the sample files were labelled by hand into seven themes. For every pair of files we check whether Sheaf put them together when the labels say they belong together. 1.0 is a perfect match. Grouping depends on the embedding model, not the reasoning model.</li>
<li><b>Search</b>: eight plain-language questions, each with one correct file. The score is how many returned that file first.</li>
</ul>
<h2>Group names each model produced</h2>
<p>Naming quality is a judgement call, so here are the names as written.</p>
<div class="scroll"><table><tr><th>Models</th><th>Group names</th></tr>
{labels()}</table></div>
<h2>Caveats</h2>
<ul>
<li>One run per configuration on one machine, with 20 short English text files. Treat differences of a few seconds or a few points of F1 as noise.</li>
<li>Models were loaded before timing started, so first-use load time is not included.</li>
<li>Reproduce with <code>python3 bench/run.py "label|chat model|embedding model"</code>. The hand labels are in <code>bench/truth.json</code>.</li>
</ul>
</div></body></html>
"""
open(os.path.join(ROOT, "site/benchmarks.html"), "w").write(page)
print("wrote site/benchmarks.html with", len(rs), "rows")
