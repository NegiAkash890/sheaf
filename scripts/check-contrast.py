#!/usr/bin/env python3
"""Works out, from the numbers in Theme.swift, whether every colour for words can be read on every background it is used on."""
import re, sys, pathlib
src = (pathlib.Path(__file__).parent.parent / "Sources/SheafApp/Shell/Theme.swift").read_text()
num = r"\(([\d.]+), ([\d.]+), ([\d.]+)\)"
colour = {m[1]: (tuple(map(float, m.groups()[1:4])), tuple(map(float, m.groups()[4:7])))
          for m in re.finditer(r"static let (\w+) = adaptive\(" + num + ", " + num + r"\)", src)}
for m in re.finditer(r"static let (\w+) = Color\(red: ([\d.]+), green: ([\d.]+), blue: ([\d.]+)\)", src):
    colour[m[1]] = (tuple(map(float, m.groups()[1:])),) * 2
accent = re.findall(r"NSColor\(srgbRed: ([\d.]+), green: ([\d.]+), blue: ([\d.]+), alpha: 1\)", src)[:2]
colour["accent"] = tuple(tuple(map(float, c)) for c in reversed(accent))
colour["white"] = ((1.0, 1.0, 1.0),) * 2
def light(c):
    r, g, b = (v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4 for v in c)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
def contrast(a, b):
    hi, lo = sorted((light(a), light(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)
paper = ["page", "sidebar", "card", "board", "sage"]
pairs = [(w, b) for w in ("ink", "link", "soft", "rustText") for b in paper]
pairs += [("markText", "mark"), ("onInk", "deep"), ("white", "deep"), ("white", "accent"), ("white", "tab"), ("white", "rust"), ("deep", "cream"), ("labelNote", "cream")]
bad = 0
for word, back in pairs:
    for i, mode in enumerate(("light", "dark")):
        c = contrast(colour[word][i], colour[back][i])
        if c < 4.5: bad += 1; print(f"too faint: {word} on {back} in {mode}, {c:.1f} to 1")
# A yellow slip always uses the light colours.
for word in ("ink", "link", "soft", "rustText"):
    c = contrast(colour[word][0], colour["mark"][0])
    if c < 4.5: bad += 1; print(f"too faint: {word} on mark, {c:.1f} to 1")
print("every colour can be read" if not bad else f"{bad} to fix"); sys.exit(1 if bad else 0)
