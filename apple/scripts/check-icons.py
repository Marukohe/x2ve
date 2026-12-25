"""Checks the node icons: every symbol must exist in iOS 17 and no node may be listed twice. Runs on the Mac."""
import collections, glob, plistlib, re, sys

table = re.search(r'table = """\n(.*?)"""', open("X2VE/NodeIcon.swift").read(), re.S).group(1)
rows = [line.split() for line in table.splitlines() if line.strip()]
path = glob.glob("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")[0]
info = plistlib.load(open(path, "rb"))
problems = []
for icon, *nodes in rows:
    if icon.startswith("="): continue
    year = info["symbols"].get(icon)
    ios = info["year_to_release"].get(year, {}).get("iOS") if year else None
    if ios is None or float(ios.split(".")[0]) > 17: problems.append(f"{icon}: iOS {ios}")
count = collections.Counter(n for _, *nodes in rows for n in nodes)
problems += [f"listed twice: {n}" for n, c in count.items() if c > 1]
print("\n".join(problems) or f"{len(count)} nodes with icons, all available")
sys.exit(bool(problems))
