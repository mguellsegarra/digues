#!/usr/bin/env python3
"""Sync Localizable.xcstrings with the strings in the last build and fail on any gap.

By default it reads build/dd only (macOS development is frozen): adds new iOS keys, preserves existing keys
(including Mac-only strings without marking them stale), and lists every key without a translated value in each
app language. Pass --include-mac to read both build/dd and build/dd-mac and prune unused keys.
"""

import argparse
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Shared/Localizable.xcstrings"
LANGUAGES = "ca es eu gl oc fr it ro pt de nl pl tr id vi hi zh-Hans zh-Hant ja uk ru ko ar fa".split()

parser = argparse.ArgumentParser(description="Sync and validate Shared/Localizable.xcstrings.")
parser.add_argument(
    "--include-mac",
    action="store_true",
    help="Include build/dd-mac .stringsdata and prune unused keys.",
)
args = parser.parse_args()

builds = ("build/dd", "build/dd-mac") if args.include_mac else ("build/dd",)
allowed_markers = ("/Digues.build/", "/Digues Mac.build/") if args.include_mac else ("/Digues.build/",)
stringsdata = [
    str(p)
    for build in builds
    for p in (ROOT / build).rglob("*.stringsdata")
    if any(marker in str(p) for marker in allowed_markers) and "/Debug" in str(p) and "Tests" not in str(p)
]
if args.include_mac:
    if not any("/Digues.build/" in p for p in stringsdata) or not any("/Digues Mac.build/" in p for p in stringsdata):
        sys.exit("Missing .stringsdata: build both apps (build/dd and build/dd-mac) first.")
elif not any("/Digues.build/" in p for p in stringsdata):
    sys.exit("Missing .stringsdata: build the iOS app (build/dd) first.")

before_data = json.loads(CATALOG.read_text())
before = before_data["strings"]
order = {key: i for i, key in enumerate(before)}

with tempfile.TemporaryDirectory() as tmp:
    temp_catalog = pathlib.Path(tmp) / CATALOG.name
    shutil.copy2(CATALOG, temp_catalog)
    subprocess.run(["xcrun", "xcstringstool", "sync", str(temp_catalog), "--stringsdata", *stringsdata], check=True)
    catalog = json.loads(temp_catalog.read_text())

strings = catalog["strings"]
added = [k for k in strings if k not in order]
if args.include_mac:
    removed = [k for k, v in strings.items() if v.get("extractionState") == "stale"]
    for key in removed:
        del strings[key]
else:
    removed = []
    for k, v in list(strings.items()):
        if v.get("extractionState") == "stale" and k in before:
            strings[k] = before[k]

catalog["strings"] = {k: strings[k] for k in sorted(strings, key=lambda k: (order.get(k, len(order)), k))}
if catalog != before_data:
    CATALOG.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n")


def translated(unit):
    return unit is not None and ("stringUnit" not in unit or unit["stringUnit"].get("state") == "translated")


missing = {}
for key, entry in catalog["strings"].items():
    if entry.get("shouldTranslate") is False:
        continue
    gaps = [lang for lang in LANGUAGES if not translated(entry.get("localizations", {}).get(lang))]
    if gaps:
        missing[key] = gaps

for key in added:
    print(f"added: {key!r}")
for key in removed:
    print(f"removed (unused): {key!r}")
for key, gaps in missing.items():
    print(f"untranslated: {key!r} -> {' '.join(gaps)}")
if missing:
    sys.exit(f"{len(missing)} strings lack translations. Translate them into every language above.")
print("All strings are translated.")
