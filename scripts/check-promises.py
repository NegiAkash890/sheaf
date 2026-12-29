#!/usr/bin/env python3
"""Yes or no: does the setup guide describe the app as it is, and does the first run keep its promises?"""
import re, sys, pathlib
root = pathlib.Path(__file__).parent.parent
read = lambda p: (root / p).read_text()
app = "\n".join(p.read_text() for p in (root / "Sources").rglob("*.swift"))
guide, setup, readme = read("docs/INSTALL.md"), read("Sources/SheafApp/Setup/OnboardingView.swift"), read("README.md")
steps = guide[guide.index("## 4."):guide.index("## Updating")]
others = {"History > Undo"}                      # a place in the app, not one label
checks = {f"the app has something called {b}": b in app for b in re.findall(r"\*\*(.+?)\*\*", steps) if b not in others}
start = re.search(r"\*\*Start\*\* \(([\d.]+ GB)", readme)[1]
checks |= {
    f"{p} gives the same size for the first download as the README": start in read(p) for p in ("docs/INSTALL.md", "docs/MODELS.md", "site/index.html", "site/docs.html")}
checks |= {
    "no page still names a button that is gone": not any("Get the AI" in read(p) for p in ("README.md", "docs/INSTALL.md", "docs/MODELS.md", "site/docs.html", "site/privacy.html")),
    "the first screen says nothing is moved": "moved" in setup[setup.index("var folder"):][:3000] or "moves" in setup[setup.index("var folder"):][:3000],
    "the screen with the Trash button says nothing has moved": "Nothing has moved" in setup,
    "no question about updates on the first day": "86_400" in read("Sources/SheafApp/Services/Updater.swift"),
    "loose files are left out of a plan until ticked": "c.weakIDs.contains(f.id)" in read("Sources/SheafCore/Organise/Organizer.swift")}
bad = [c for c, ok in checks.items() if not ok]
print("\n".join("NO: " + c for c in bad) or f"all {len(checks)} promises kept"); sys.exit(1 if bad else 0)
