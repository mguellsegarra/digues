#!/usr/bin/env python3
"""Sync Localizable.xcstrings with the strings in the last build and fail on any gap.

Run after both build commands in AGENTS.md (it reads build/dd and build/dd-mac). Adds new keys, drops unused ones,
keeps the catalog's key order, then lists every key without a translated value in each app language.
"""

import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Shared/Localizable.xcstrings"
LANGUAGES = "ca es eu gl oc fr it ro pt de nl pl tr id vi hi zh-Hans zh-Hant ja uk ru ko ar fa".split()

stringsdata = [
    str(p)
    for build in ("build/dd", "build/dd-mac")
    for p in (ROOT / build).rglob("*.stringsdata")
    if ("/Digues.build/" in str(p) or "/Digues Mac.build/" in str(p)) and "/Debug" in str(p) and "Tests" not in str(p)
]
if not any("/Digues.build/" in p for p in stringsdata) or not any("/Digues Mac.build/" in p for p in stringsdata):
    sys.exit("Missing .stringsdata: build both apps (build/dd and build/dd-mac) first.")

before = list(json.loads(CATALOG.read_text())["strings"])
subprocess.run(["xcrun", "xcstringstool", "sync", str(CATALOG), "--stringsdata", *stringsdata], check=True)

catalog = json.loads(CATALOG.read_text())
strings = catalog["strings"]
order = {key: i for i, key in enumerate(before)}
added = [k for k in strings if k not in order]
removed = [k for k, v in strings.items() if v.get("extractionState") == "stale"]
for key in removed:
    del strings[key]
catalog["strings"] = {k: strings[k] for k in sorted(strings, key=lambda k: (order.get(k, len(order)), k))}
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
