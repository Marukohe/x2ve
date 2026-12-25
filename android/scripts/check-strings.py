"""Checks that every text passed to tr() has all translations, with the same number of blanks, and that none is unused."""
import json, pathlib, re, sys

app = pathlib.Path(__file__).resolve().parent.parent / "app/src/main"
strings = json.loads((app / "assets/strings.json").read_text())
code = "\n".join(p.read_text() for p in app.glob("kotlin/**/*.kt"))
literal = r'"((?:[^"\\\n]|\\.)*)"'
used = {json.loads(f'"{key}"') for key in re.findall(r"\btr\(\s*(?:if \([^\n]*?\) )?" + literal, code)}
everything = set(re.findall(literal, code))
problems = [f"Missing: {key}" for key in sorted(used - strings.keys())]
for key, value in strings.items():
    for language in ("zh-Hans", "zh-Hant"):
        text = value.get(language)
        if not text: problems.append(f"No {language}: {key}")
        elif text.count("%s") != key.count("%s"): problems.append(f"Blanks differ in {language}: {key}")
    if json.dumps(key, ensure_ascii=False)[1:-1] not in everything: problems.append(f"Unused: {key}")
for path in app.glob("kotlin/**/*.kt"):
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if re.search(r"[\u4e00-\u9fff]", line) and path.name not in ("Strings.kt", "NodeIcon.kt"): problems.append(f"Interface text in code: {path.name}:{number}")
print("\n".join(problems) or f"{len(strings)} texts, all translated")
sys.exit(bool(problems))
