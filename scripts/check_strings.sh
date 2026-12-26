#!/bin/sh
# Makes the Release build, then fails on strings without a Danish translation, catalog keys no longer in code and mismatched
# format specifiers. The build is not optimised, which halves its time. While building, the compiler lists the strings it finds in the code (.stringsdata).
set -eu
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -quiet -project Mealie.xcodeproj -scheme Mealie -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .build/dd-release CODE_SIGNING_ALLOWED=NO SWIFT_OPTIMIZATION_LEVEL=-Onone GCC_OPTIMIZATION_LEVEL=0 build
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
python3 -I - "$tmp" <<'P'
import glob, json, os, re, shutil, subprocess, sys
problems, checked = [], 0

def catalog(path, target):
    """A copy of the catalog, updated to match the code: missing keys are added and unused ones marked stale."""
    copy = f"{sys.argv[1]}/{target}/{os.path.basename(path)}" # the tool goes by the file name
    os.makedirs(os.path.dirname(copy))
    shutil.copy(path, copy)
    if target:
        found = glob.glob(f".build/dd-release/Build/Intermediates.noindex/*/Release-iphoneos/{target}.build/Objects-normal/arm64/*.stringsdata")
        # Files that have been moved or deleted since an earlier build leave theirs behind.
        found = [f for f in found if os.path.exists(json.load(open(f))["source"])]
        if not found: sys.exit(f"the build has no strings for {target}")
        subprocess.run(["xcrun", "xcstringstool", "sync", copy, "--stringsdata", *found], check=True)
    return json.load(open(copy))["strings"]

catalogs = {
    "App/Resources/Localizable.xcstrings": "Mealie",
    "App/Resources/InfoPlist.xcstrings": None, # not used from code
    "TimerWidget/Localizable.xcstrings": "MealieTimers",
    "Packages/MealieKit/Sources/MealieKit/Resources/Localizable.xcstrings": "MealieKit*", # "MealieKit" with Xcode 26, "MealieKit-t" with 27
}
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

for name, target in catalogs.items():
    for key, entry in catalog(name, target).items():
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
known = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.xcstrings"], capture_output=True, text=True, check=True).stdout.split()
problems += [f"{name}: not checked, add it to scripts/check_strings.sh" for name in known if name not in catalogs]
print("\n".join(sorted(problems)) or f"{checked} strings, all translated to Danish")
sys.exit(1 if problems else 0)
P
