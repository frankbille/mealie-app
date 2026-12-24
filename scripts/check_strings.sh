#!/bin/sh
# Fails on strings without a Danish translation, catalog keys no longer in code and mismatched format specifiers.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
# Exporting rewrites the catalogs to match the code (adding and marking keys stale), so it runs on a copy.
mkdir "$tmp/src"
rsync -a --exclude .build --exclude .swiftpm App TimerWidget UITests Packages project.yml "$tmp/src/"
(cd "$tmp/src" && xcodegen generate --quiet && xcodebuild -exportLocalizations -project Mealie.xcodeproj \
  -localizationPath "$tmp/out" -exportLanguage en -exportLanguage da >"$tmp/log" 2>&1) || { tail -30 "$tmp/log"; exit 1; }
python3 -I - "$tmp/src" <<'P'
import glob, json, os, re, sys
root = sys.argv[1]
SPEC = re.compile(r"%(?:(\d+)\$)?[-+0#']*\d*(?:\.\d+)?((?:hh|h|ll|l|q|z)?[@dioux XfFeEgGcsp%])".replace(" ", ""))

def specifiers(text):
    found, position = [], 0
    for number, kind in SPEC.findall(text):
        if kind == "%": continue
        position += 1
        found.append((int(number or position), kind))
    return sorted(found)

def units(node):
    if "stringUnit" in node: yield node["stringUnit"]
    for key, child in node.items():
        if key != "stringUnit" and isinstance(child, dict): yield from units(child)

problems, checked = [], 0
catalogs = glob.glob(f"{root}/App/**/*.xcstrings", recursive=True) + glob.glob(f"{root}/TimerWidget/*.xcstrings") + glob.glob(f"{root}/Packages/*/Sources/**/*.xcstrings", recursive=True)
for path in catalogs:
    name = os.path.relpath(path, root)
    for key, entry in json.load(open(path))["strings"].items():
        if entry.get("extractionState") == "stale":
            problems.append(f"{name}: not in code any more: {key!r}")
            continue
        if entry.get("shouldTranslate") is False: continue
        checked += 1
        localizations = entry.get("localizations", {})
        danish = list(units(localizations.get("da", {})))
        if not danish or any(u["state"] != "translated" or not u["value"] for u in danish):
            problems.append(f"{name}: no Danish translation: {key!r}")
            continue
        english = next(units(localizations.get("en", {})), {}).get("value", key)
        for unit in danish:
            if specifiers(unit["value"]) != specifiers(english):
                problems.append(f"{name}: format specifiers differ: {key!r} -> {unit['value']!r}")
if len(catalogs) < 4: problems.append(f"expected at least 4 string catalogs, found {len(catalogs)}")
print("\n".join(sorted(problems)) or f"{checked} strings, all translated to Danish")
sys.exit(1 if problems else 0)
P
