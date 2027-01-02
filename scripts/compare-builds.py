#!/usr/bin/env python3
"""Sheaf with Apple's libraries and without them, side by side, on the made-up folders in Fixtures: the time, the collections and the names.
Everything is written to a temporary folder. Nothing of the person's own is read."""
import collections, itertools, json, os, re, sqlite3, subprocess, tempfile, time

FOLDERS = ["unseen-1", "unseen-2", "blind-folder", "holdout", "golden-folder"]
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def build(portable):
    env = dict(os.environ, **({"SHEAF_PORTABLE": "1"} if portable else {}))
    where = ".build-portable" if portable else ".build"
    subprocess.run(["swift", "build", "-c", "release", "--product", "sheaf-cli", "--scratch-path", where], cwd=HERE, env=env, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return os.path.join(HERE, where, "release", "sheaf-cli")


def run(cli, db, *args, **env):
    t = time.time()
    # With no writing model, so that only the reader and the sorting are compared.
    out = subprocess.run([cli, "--db", db, *args], cwd=HERE, env=dict(os.environ, SHEAF_NAMER="keywords", SHEAF_NO_VISION="1", **env), capture_output=True, text=True)
    return out.stdout, time.time() - t


def books(db):
    c = sqlite3.connect(db)
    out = collections.defaultdict(set)
    for label, name in c.execute("select c.label, f.name from clusters c join cluster_members m on m.cluster_id=c.id join files f on f.id=m.file_id where m.tier<2"):
        out[label].add(name)
    return {k: v for k, v in out.items() if len(v) > 1}


def pairs(sets):
    return {p for s in sets for p in itertools.combinations(sorted(s), 2)}


def f1(a, b):
    both = len(a & b)
    return 2 * both / (len(a) + len(b)) if a or b else 1.0


clis = {"apple": build(False), "plain": build(True)}
with tempfile.TemporaryDirectory() as tmp:
    for f in FOLDERS:
        folder, got = os.path.join(HERE, "Fixtures", f), {}
        truth_file = os.path.join(HERE, "bench/golden", {"blind-folder": "blind", "golden-folder": "golden"}.get(f, f) + ".json")
        truth = json.load(open(truth_file)).get("themes") if os.path.exists(truth_file) else None
        for who, cli in clis.items():
            db = os.path.join(tmp, f"{f}-{who}.sqlite")
            run(cli, db, "add-root", folder)
            _, scan = run(cli, db, "scan")
            out, index = run(cli, db, "index")
            got[who] = books(db)
            score = f"F1 {f1(pairs(got[who].values()), pairs(truth.values())):.2f}" if truth else ""
            if truth:
                # Without the files that wait for Windows itself: text in pictures, and PDFs where there is no library for them.
                plain = lambda sets: [{n for n in s if n.lower().endswith((".txt", ".md", ".csv", ".json", ".docx", ".rtf", ".html", ".ics"))} for s in sets]
                score += f", texts only {f1(pairs(plain(got[who].values())), pairs(plain({os.path.basename(n) for n in s} for s in truth.values()))):.2f}"
            print(f"{f:14} {who}: {len(os.listdir(folder))} files, scan {scan:.1f} s, read and sorted {index:.1f} s, {len(got[who])} collections {score}")
            names, _ = run(cli, db, "names-in", folder)
            seen = collections.defaultdict(collections.Counter)
            for line in names.splitlines():
                for kind, n in json.loads(line)["names"]:
                    seen[kind][n] += 1
            for kind in ("person", "place", "organisation"):
                print(f"   {kind}: " + ", ".join(n for n, _ in seen[kind].most_common()))
        print(f"   the same pairs in both: F1 {f1(pairs(got['apple'].values()), pairs(got['plain'].values())):.2f}")
        for who in clis:
            print(f"   {who} books: " + "; ".join(f"{k} ({len(v)})" for k, v in sorted(got[who].items())))
    # Speed on a folder of a thousand texts, made of the same files over and over with a line of their own.
    big = os.path.join(tmp, "thousand"); os.mkdir(big)
    files = [os.path.join(HERE, "Fixtures", f, n) for f in FOLDERS for n in os.listdir(os.path.join(HERE, "Fixtures", f)) if n.endswith((".txt", ".md", ".csv"))]
    for i in range(1000):
        s = open(files[i % len(files)], encoding="utf8", errors="replace").read()
        open(os.path.join(big, f"{i:04} " + os.path.basename(files[i % len(files)])), "w").write(s + f"\nCopy number {i} of this page.\n")
    for who, cli in clis.items():
        for label, env in (("", {}), (" without the graphics part", {"SHEAF_NO_GRAPHICS": "1"})):
            if who == "plain" and label:
                continue
            db = os.path.join(tmp, f"big-{who}{len(label)}.sqlite")
            run(cli, db, "add-root", big); run(cli, db, "scan")
            out, t = run(cli, db, "index", **env)
            print(f"1,000 texts, {who}{label}: {t:.1f} s. " + " ".join(l for l in out.splitlines() if l.startswith(("looking", "indexed", "relationships +"))))
# The core as the window meets it: a folder added, read, asked about, and a clean end when the window goes.
with tempfile.TemporaryDirectory() as tmp:
    asks = [{"do": "state"}, {"do": "add", "path": os.path.join(HERE, "Fixtures/unseen-1")}, {"do": "check"}, {"do": "search", "text": "rent receipt"}, {"do": "people"}, {"do": "plan", "folder": 1}, {"do": "dispatch", "text": "job application"}]
    p = subprocess.Popen([clis["plain"], "--db", os.path.join(tmp, "s.sqlite"), "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=dict(os.environ, SHEAF_NAMER="keywords"))
    for i, a in enumerate(asks, 1):
        t, events = time.time(), 0
        p.stdin.write(json.dumps({**a, "id": i}) + "\n"); p.stdin.flush()
        while True:
            said = json.loads(p.stdout.readline())
            if said.get("id") == i: break
            events += 1
        ok = said.get("ok", {})
        print(f"window asks {a['do']}: {(time.time() - t) * 1000:.0f} ms, {events} events, " + (said.get("error") or ", ".join(f"{k} {len(v) if isinstance(v, (list, dict)) else v}" for k, v in ok.items() if k != "path")))
    p.stdin.close()
    print("window closes: the core ended with", p.wait(10))
print("compared")
