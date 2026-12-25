"""Checks that every tr("...") key is translated and that the catalog has no unused keys."""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "X2VE"
LANGUAGES = {"en", "zh-Hans", "zh-Hant"}
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|@)")


def literals(source):
    """Yields each tr("...") literal with interpolations replaced by a null character."""
    for match in re.finditer(r'\btr\(', source):
        for start in ternary_starts(source, match.end()):
            yield read(source, start)


def ternary_starts(source, i):
    if source[i] == '"':
        return [i + 1]
    depth, starts = 1, []
    while depth:
        depth += (source[i] == "(") - (source[i] == ")")
        if source[i] == '"':
            starts.append(i + 1)
            i = source.index('"', i + 1)
        i += 1
    return starts


def read(source, i):
    out = ""
    while source[i] != '"':
        if source.startswith("\\(", i):
            depth, i, out = 1, i + 2, out + "\0"
            while depth:
                depth += (source[i] == "(") - (source[i] == ")")
                i += 1
        else:
            out += source[i]
            i += 1
    return out


catalog = json.loads((ROOT / "Localizable.xcstrings").read_text())["strings"]
known = {SPEC.sub("\0", key): key for key in catalog}
used = {text for path in ROOT.rglob("*.swift") for text in literals(path.read_text())}
problems = [f"not in catalog: {text!r}" for text in sorted(used - set(known))]
problems += [f"unused: {known[text]!r}" for text in sorted(set(known) - used)]
for key, entry in catalog.items():
    missing = LANGUAGES - set(entry["localizations"])
    if missing:
        problems.append(f"missing {sorted(missing)}: {key!r}")
    for language in ("zh-Hans", "zh-Hant"):
        value = entry["localizations"].get(language, {}).get("stringUnit", {}).get("value", "")
        if SPEC.findall(value) != SPEC.findall(key):
            problems.append(f"placeholders differ in {language}: {key!r}")
print("\n".join(problems) or f"{len(catalog)} strings, all translated")
sys.exit(bool(problems))
