"""Cuts the icon font down to the symbols the app uses: icons.py <folder with symbols.ttf and symbols.codepoints>

The two files are the variable font and code points of Material Symbols Outlined (Apache 2.0), from
https://github.com/google/material-design-icons/tree/master/variablefont. Needs fonttools.
"""
import pathlib, re, sys
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

source, main = pathlib.Path(sys.argv[1]), pathlib.Path(__file__).parents[1] / "app/src/main"
code = main / "kotlin/com/marukohe/x2ve"
points = dict(line.split() for line in (source / "symbols.codepoints").read_text().splitlines())
table = re.search(r'const val table = """(.*?)"""', (code / "NodeIcon.kt").read_text(), re.S)[1]
names = {line.split()[0] for line in table.strip().splitlines() if not line.strip().startswith("=")}
if missing := names - points.keys(): sys.exit(f"Not in the font: {sorted(missing)}")
# Any plain word in the code that is also a symbol; a few unused ones do no harm.
for file in code.glob("*.kt"):
    if file.name != "SymbolCodes.kt": names |= points.keys() & set(re.findall(r'"([a-z][a-z0-9_]*)"', file.read_text()))

font = TTFont(source / "symbols.ttf")
options = subset.Options(layout_features=[], notdef_outline=True)
cutter = subset.Subsetter(options)
cutter.populate(unicodes=[int(points[name], 16) for name in names])
cutter.subset(font)
# Thin lines like the rest of the app. FILL stays, for icons that show a state.
instancer.instantiateVariableFont(font, {"wght": 300, "opsz": 24, "GRAD": 0}, inplace=True)
font.save(main / "res/font/symbols.ttf")
lines = "\n".join(f'    "{name}" to 0x{points[name]},' for name in sorted(names))
(code / "SymbolCodes.kt").write_text(f"package com.marukohe.x2ve\n\n/** Written by scripts/icons.py. */\ninternal val symbolCodes = mapOf(\n{lines}\n)\n")
print(f"{len(names)} symbols")
