#!/usr/bin/env python3
"""Writes windows/licences.txt: the licences of the Rust crates in the window's program. Run again when Cargo.lock changes.
Usage: python3 windows/licences.py"""
import glob, hashlib, json, os, subprocess
here = os.path.dirname(os.path.abspath(__file__))
meta = json.loads(subprocess.run(["cargo", "metadata", "--format-version", "1", "--filter-platform", "x86_64-pc-windows-msvc"], cwd=here + "/shell", capture_output=True, text=True, check=True).stdout)
packages, nodes = {p["id"]: p for p in meta["packages"]}, {n["id"]: n for n in meta["resolve"]["nodes"]}
seen, todo = set(), [meta["resolve"]["root"]]
while todo:
    i = todo.pop()
    if i in seen: continue
    seen.add(i)
    # Only what ends up in the program: not what only builds or tests it.
    todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
texts, lines, without = {}, [], []
for p in sorted((packages[i] for i in seen if i != meta["resolve"]["root"]), key=lambda p: p["name"]):
    lines.append(f"{p['name']} {p['version']}  {p['license'] or 'see its text'}  {p['repository'] or ''}".rstrip())
    found = [f for f in glob.glob(os.path.dirname(p["manifest_path"]) + "/*") if os.path.isfile(f) and os.path.basename(f).lower().startswith(("license", "licence", "copying", "notice", "unlicense"))]
    if not found: without.append(p["name"])
    for f in sorted(found):
        t = open(f, errors="replace").read().strip()
        texts.setdefault(hashlib.sha1(" ".join(t.split()).encode()).hexdigest(), [t, []])[1].append(p["name"])
with open(here + "/licences.txt", "w", newline="\n") as o:
    o.write("The window of Sheaf for Windows is built with these Rust crates. Their licences follow, each text once.\n\n" + "\n".join(lines) + "\n")
    for t, names in texts.values(): o.write("\n" + "-" * 78 + "\n" + ", ".join(dict.fromkeys(names)) + "\n\n" + t + "\n")
print(len(lines), "crates,", len(texts), "texts; no text of their own:", ", ".join(without))
odd = [l for l in lines if not any(k in l for k in ("MIT", "Apache", "BSD", "Unicode", "Zlib", "ISC", "MPL", "CC0", "Unlicense", "0BSD"))]
print("to look at:", odd)
