#!/usr/bin/env python3
"""Generate Android resources from the shared catalogs without Xcode or macOS."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
from xml.sax.saxutils import escape

ANDROID = Path(__file__).resolve().parents[1]
SHARED = ANDROID.parent / "Shared"
RES = ANDROID / "app/src/main/res"
LANGUAGES = "en ca es eu gl oc fr it ro pt de zh-Hans ja uk ru ko".split()
FORMAT = re.compile(r"%(?:(\d+)\$)?(@|lld|%)")
INFLECT = re.compile(r"\^\[(.*?)\]\(inflect: true\)")
PLURAL_RULES = {
    "en": {"contact": "contacts", "sticker": "stickers", "New Relay": "New Relays"},
    "es": {"contacto": "contactos", "repetidor nuevo encontrado": "repetidores nuevos encontrados"},
    "de": {"Kontakt": "Kontakte", "neues Relay": "neue Relays"},
    "fr": {"contact": "contacts", "autocollant": "autocollants", "nouveau relais trouvé": "nouveaux relais trouvés"},
    "it": {"contatto": "contatti", "adesivo": "adesivi", "nuovo relay trovato": "nuovi relay trovati"},
    "pt": {"contacto": "contactos", "autocolante": "autocolantes", "novo retransmissor encontrado": "novos retransmissores encontrados"},
}


def resource_names(strings):
    used = set()
    for key in sorted(strings, key=lambda k: (not k.istitle(), len(k), k)):
        raw = key.lower().replace("%lld", " count ").replace("%@", " arg ")
        base = re.sub("[^a-z0-9]+", "_", raw).strip("_")[:70].rstrip("_") or "symbol"
        name = "d_" + base
        if name in used or len(base) >= 70:
            name += "_" + hashlib.sha256(key.encode()).hexdigest()[:8]
        if name in used:
            raise ValueError(f"Duplicate identifier for {key}")
        used.add(name)
        yield key, name


def convert(value):
    args = Counter()
    implicit = 0

    def replace(match):
        nonlocal implicit
        index, fmt = match.groups()
        if fmt == "%":
            return "%%"
        implicit += 1
        position = int(index or implicit)
        conversion = "s" if fmt == "@" else "d"
        args[position, conversion] += 1
        return f"%{position}\x24{conversion}"

    result = FORMAT.sub(replace, value)
    if "%" in re.sub(r"%\d+\$[sd]|%%", "", result):
        raise ValueError(f"Unknown format in {value!r}")
    return result, args


def xml(text):
    # AAPT quotes preserve leading and repeated spaces and neutralise initial @ and ?.
    value = text.replace("\\", "\\\\").replace('"', '\\"').replace("'", "\\'")
    return '"' + escape(value.replace("\n", "\\n").replace("\t", "\\t")) + '"'


def variants(key, entry, language, plural):
    localized = entry["localizations"].get(language)
    if localized is None and language == "en":
        localized = {"stringUnit": {"value": key}}
    if not localized:
        raise ValueError(f"{language}: missing {key}")
    forms = localized.get("variations", {}).get("plural", {"other": localized})
    if "other" not in forms:
        raise ValueError(f"{language}: plural missing other for {key}")
    result = {}
    for quantity, form in forms.items():
        unit = form["stringUnit"]
        value = unit["value"]
        if (key and not value.strip() and key.strip()) or (language != "en" and unit["state"] != "translated"):
            raise ValueError(f"{language}: untranslated {key}")
        value = INFLECT.sub(r"\1", value)
        if "inflect: true" in key and quantity == "other" and len(forms) == 1:
            result["one"] = value
            for noun, many in PLURAL_RULES.get(language, {}).items():
                value = value.replace(noun, many)
        result[quantity] = value
    if plural:
        if language in {"zh-Hans", "ko", "ja"}:
            return {"other": result["other"]}
        needed = {"one", "other"}
        if language in {"ca", "es", "pt", "fr", "it"}:
            needed.add("many")
        if language in {"ru", "uk"}:
            needed |= {"few", "many"}
        if language == "ro":
            needed.add("few")
        for q in sorted(needed):
            result.setdefault(q, result["other"])
    return result


def stock_entry(key, entry, language, overlay):
    stock_id = key.removeprefix("stock.")
    localized = entry["localizations"][language]["stringUnit"]
    value = overlay.get("android_stock_" + stock_id, {}).get(language, localized["value"])
    if localized["state"] != "translated" or not value.strip():
        raise ValueError(f"{language}: untranslated {key}")
    english = entry["localizations"]["en"]["stringUnit"]["value"]
    tokens = re.compile(r"%\d+\$s")
    if Counter(tokens.findall(value)) != Counter(tokens.findall(english)):
        raise ValueError(f"{language}: wrong core arguments in {key}")
    return stock_id + "=" + value


def generate(expected_values=None):
    strings = json.loads((SHARED / "Localizable.xcstrings").read_text())["strings"]
    stock = json.loads((SHARED / "StockStrings.xcstrings").read_text())["strings"]
    overlay = json.loads((ANDROID / "scripts/overlay.json").read_text())
    names = dict(resource_names(strings))
    for name, translations in overlay.items():
        if not re.fullmatch("android_[a-z0-9_]+", name) or set(translations) != set(LANGUAGES):
            raise ValueError(f"Invalid overlay resource or languages: {name}")
        if name.startswith("android_stock_") and "stock." + name.removeprefix("android_stock_") not in stock:
            raise ValueError(f"Unknown stock message: {name}")
    for lang in LANGUAGES:
        catalog = {}
        lines = ['<?xml version="1.0" encoding="utf-8"?>',
                 '<!-- Generated by scripts/sync-strings.py. Edit the catalogs or overlay.json. -->',
                 '<resources>']
        for key, name in sorted(names.items(), key=lambda item: item[1]):
            entry = strings[key]
            plural = "inflect: true" in key or any("variations" in loc for loc in entry["localizations"].values())
            expected = convert(key)[1]
            forms = variants(key, entry, lang, plural)
            if plural:
                lines.append(f'    <plurals name="{name}">')
            for quantity, text in forms.items():
                value, args = convert(text)
                if expected != args:
                    raise ValueError(f"{lang}: wrong arguments in {key!r}: {text!r}")
                if plural:
                    catalog.setdefault(name, {})[quantity] = value
                    lines.append(f'        <item quantity="{quantity}">{xml(value)}</item>')
                else:
                    catalog[name] = value
                    lines.append(f'    <string name="{name}">{xml(value)}</string>')
            if plural:
                lines.append("    </plurals>")
        for name, translations in sorted(overlay.items()):
            if name.startswith("android_stock_"):
                continue
            value, args = convert(translations[lang])
            if not value.strip() or args != convert(translations["en"])[1]:
                raise ValueError(f"{lang}: invalid {name}")
            catalog[name] = value
            lines.append(f'    <string name="{name}">{xml(value)}</string>')
        # Core interpolates its own arguments. Preserve stock placeholders verbatim.
        lines.append('    <string-array name="core_messages">')
        messages = [stock_entry(key, entry, lang, overlay) for key, entry in sorted(stock.items())]
        for message in messages:
            lines.append('        <item>' + xml(message) + '</item>')
        if expected_values is not None:
            expected_values[lang] = {"values": catalog, "messages": messages}
        lines.extend(['    </string-array>', '</resources>', ''])
        suffix = {"en": "", "zh-Hans": "-zh-rCN"}.get(lang, "-" + lang)
        yield RES / ("values" + suffix) / "strings.xml", "\n".join(lines)
    print(f"{len(names)} shared keys, {len(overlay)} Android keys and {len(stock)} core messages in {len(LANGUAGES)} languages")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--names", action="store_true", help="print Android resource IDs and their catalog keys")
    parser.add_argument("--test-catalog", type=Path, help="write the text before AAPT escaping for device tests")
    args = parser.parse_args()
    if args.names:
        keys = json.loads((SHARED / "Localizable.xcstrings").read_text())["strings"]
        for key, name in resource_names(keys):
            print(name, key.replace("\n", "\\n"), sep="\t")
        return
    stale = []
    expected = {} if args.test_catalog else None
    for path, output in list(generate(expected)):
        if not path.exists() or path.read_text() != output:
            if args.check:
                stale.append(str(path.relative_to(ANDROID)))
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(output)
    if stale:
        raise SystemExit("Missing or stale resources: " + ", ".join(stale))
    if args.test_catalog:
        args.test_catalog.parent.mkdir(parents=True, exist_ok=True)
        args.test_catalog.write_text(json.dumps(expected, ensure_ascii=False))


if __name__ == "__main__":
    main()
