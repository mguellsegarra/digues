#!/usr/bin/env python3
"""Prepare the Valls demo database, folders, and locale for Digues App Store screenshots."""
import datetime
import json
import os
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DEFAULT_SEED = REPO_ROOT / "build" / "appstore-screenshots-seed"
LOCALES_JSON = SCRIPT_DIR / "locales.json"


def load_locales():
    with open(LOCALES_JSON, "r", encoding="utf-8") as f:
        return json.load(f)


def ts_local(day_date, hour, minute, sec=0):
    dt = datetime.datetime(day_date.year, day_date.month, day_date.day, hour, minute, sec)
    return int(dt.timestamp())


def build_timestamps():
    today = datetime.date.today()
    prev1 = today - datetime.timedelta(days=1)
    prev2 = today - datetime.timedelta(days=2)
    return {
        112: ts_local(prev2, 18, 10), 113: ts_local(prev2, 18, 12), 115: ts_local(prev2, 18, 14),
        116: ts_local(prev2, 18, 15), 118: ts_local(prev2, 18, 17), 122: ts_local(prev2, 18, 20),
        124: ts_local(prev2, 18, 20, 10), 126: ts_local(prev2, 18, 22), 127: ts_local(prev2, 18, 23),
        128: ts_local(prev2, 18, 25), 130: ts_local(prev2, 18, 27),
        131: ts_local(today, 10, 14), 132: ts_local(today, 10, 15), 134: ts_local(today, 10, 16),
        214: ts_local(today, 10, 18), 215: ts_local(today, 10, 21), 217: ts_local(today, 10, 21, 5),
        219: ts_local(today, 10, 22), 220: ts_local(today, 10, 23), 222: ts_local(today, 10, 24),
        223: ts_local(today, 10, 55), 224: ts_local(today, 10, 57), 226: ts_local(today, 11, 0),
        227: ts_local(today, 11, 1), 229: ts_local(today, 11, 3), 230: ts_local(today, 12, 18),
        231: ts_local(today, 12, 19), 233: ts_local(today, 12, 21), 234: ts_local(today, 12, 23),
        236: ts_local(today, 12, 25),
        90: ts_local(today, 10, 55), 91: ts_local(today, 10, 56), 92: ts_local(today, 10, 58),
        96: ts_local(today, 11, 0), 97: ts_local(today, 11, 4), 99: ts_local(today, 11, 5),
        100: ts_local(today, 11, 6), 104: ts_local(today, 11, 7), 107: ts_local(today, 11, 8),
        110: ts_local(today, 11, 9), 111: ts_local(today, 11, 9, 1),
        84: ts_local(today, 10, 40),
        52: ts_local(prev1, 18, 20),
        51: ts_local(prev1, 16, 15),
        49: ts_local(prev1, 14, 10),
        69: ts_local(prev2, 20, 40), 70: ts_local(prev2, 20, 41), 71: ts_local(prev2, 20, 41, 10),
        72: ts_local(prev2, 20, 41, 30), 73: ts_local(prev2, 20, 42), 74: ts_local(prev2, 20, 42, 30),
        75: ts_local(prev2, 20, 43), 76: ts_local(prev2, 20, 43, 30), 77: ts_local(prev2, 20, 44),
        79: ts_local(prev2, 20, 45), 80: ts_local(prev2, 20, 45, 30), 82: ts_local(prev2, 20, 45, 45),
        83: ts_local(prev2, 20, 46),
        86: ts_local(prev2, 19, 30),
    }, prev2


def find_containers(sim_udid):
    base = Path.home() / "Library/Developer/CoreSimulator/Devices" / sim_udid / "data/Containers"
    app_data = app_group = None
    for d in (base / "Data/Application").iterdir():
        meta = d / ".com.apple.mobile_container_manager.metadata.plist"
        if meta.exists():
            with open(meta, "rb") as f:
                if plistlib.load(f).get("MCMMetadataIdentifier") == "dev.ondori.Digues":
                    app_data = d
                    break
    for d in (base / "Shared/AppGroup").iterdir():
        meta = d / ".com.apple.mobile_container_manager.metadata.plist"
        if meta.exists():
            with open(meta, "rb") as f:
                if plistlib.load(f).get("MCMMetadataIdentifier") == "group.dev.ondori.Digues":
                    app_group = d
                    break
    return app_data, app_group


def restore_and_patch(sim_udid, locale="en-US", onboarding=False, campanar=False, port=8788, seed_dir=DEFAULT_SEED):
    locales = load_locales()
    if locale not in locales:
        raise SystemExit(f"Unknown locale {locale!r}; expected one of {sorted(locales)}")
    loc_data = locales[locale]
    app_data, app_group = find_containers(sim_udid)
    if not app_data or not app_group:
        raise SystemExit(f"Digues containers not found on simulator {sim_udid}; install Digues.app first")

    acct_dst = app_group / "accounts"
    if acct_dst.exists():
        shutil.rmtree(acct_dst)
    if not onboarding:
        shutil.copytree(seed_dir / "appgroup/accounts", acct_dst)

    cf_dst = app_data / "Library/Application Support/ChatFolders"
    cf_dst.mkdir(parents=True, exist_ok=True)
    folders_src = seed_dir / "appdata/Library/Application Support/ChatFolders/folders-1.json"
    with open(folders_src, "r", encoding="utf-8") as f:
        fdata = json.load(f)
    if "folders" in loc_data:
        for folder in fdata.get("folders", []):
            if folder["title"] in loc_data["folders"]:
                folder["title"] = loc_data["folders"][folder["title"]]
    with open(cf_dst / "folders-1.json", "w", encoding="utf-8") as f:
        json.dump(fdata, f, ensure_ascii=False)

    plist_path = app_data / "Library/Preferences/dev.ondori.Digues.plist"
    plist_path.parent.mkdir(parents=True, exist_ok=True)
    with open(seed_dir / "appdata/Library/Preferences/dev.ondori.Digues.plist", "rb") as f:
        pl = plistlib.load(f)
    pl.pop("appearance", None)
    pl.pop("com.apple.UIKit.UISplitViewController.Root", None)
    pl["DiguesHasConfiguredProfile"] = not onboarding
    pl["transcriptionServerURL"] = f"http://127.0.0.1:{port}/v1"
    pl["transcriptionServerAPIKeyOrigin"] = f"http://127.0.0.1:{port}"
    apple_langs = loc_data["apple_langs"]
    apple_locale = loc_data["apple_locale"]
    pl["AppleLanguages"] = apple_langs
    pl["AppleLocale"] = apple_locale
    with open(plist_path, "wb") as f:
        plistlib.dump(pl, f, fmt=plistlib.FMT_BINARY)

    with open(f"/tmp/digues_shot_locale_{port}.txt", "w", encoding="utf-8") as f:
        f.write(locale)

    def sim_defaults(*args):
        subprocess.run(
            ["xcrun", "simctl", "spawn", sim_udid, "defaults", *args],
            check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

    sim_defaults("write", "dev.ondori.Digues", "DiguesHasConfiguredProfile", "-bool", "NO" if onboarding else "YES")
    sim_defaults("delete", "dev.ondori.Digues", "appearance")
    sim_defaults("write", "dev.ondori.Digues", "transcriptionServerURL", "-string", f"http://127.0.0.1:{port}/v1")
    sim_defaults("write", "dev.ondori.Digues", "transcriptionServerAPIKeyOrigin", "-string", f"http://127.0.0.1:{port}")
    sim_defaults("write", "dev.ondori.Digues", "AppleLanguages", "-array", *apple_langs)
    sim_defaults("write", "dev.ondori.Digues", "AppleLocale", "-string", apple_locale)

    if onboarding:
        if acct_dst.exists():
            shutil.rmtree(acct_dst)
        print(f"Prepared {sim_udid} for onboarding ({locale})")
        return

    db_path = acct_dst / "0f50482a-a5aa-4483-bf34-cbd3e42ffe8c/dc.db"
    for suffix in ("-wal", "-shm"):
        p = Path(str(db_path) + suffix)
        if p.exists():
            p.unlink()

    msg_timestamps, prev2 = build_timestamps()
    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    for mid, t in msg_timestamps.items():
        cur.execute("UPDATE msgs SET timestamp=?, timestamp_sent=?, timestamp_rcvd=? WHERE id=?", (t, t, t, mid))
    cur.execute(
        "UPDATE msgs SET timestamp=?, timestamp_sent=?, timestamp_rcvd=? WHERE id IN (185, 188, 189, 205, 206, 207)",
        (ts_local(prev2, 12, 0),) * 3,
    )
    cur.execute("UPDATE contacts SET last_seen=? WHERE id=23", (int(time.time()),))
    if campanar:
        cur.execute("DELETE FROM msgs WHERE chat_id=18 AND id > 222")

    if "chats" in loc_data:
        for cid_s, name in loc_data["chats"].items():
            cur.execute("UPDATE chats SET name=? WHERE id=?", (name, int(cid_s)))
    if "contacts" in loc_data:
        for cid_s, (name, auth, status) in loc_data["contacts"].items():
            if status is not None:
                cur.execute("UPDATE contacts SET name=?, authname=?, status=? WHERE id=?", (name, auth, status, int(cid_s)))
            else:
                cur.execute("UPDATE contacts SET name=?, authname=? WHERE id=?", (name, auth, int(cid_s)))
    if "msgs" in loc_data:
        for mid_s, txt in loc_data["msgs"].items():
            cur.execute("UPDATE msgs SET txt=? WHERE id=?", (txt, int(mid_s)))
    if "checklist" in loc_data:
        p77 = cur.execute("SELECT param FROM msgs WHERE id=77").fetchone()[0]
        p77 = p77.replace(
            "N=Sant Joan tower tickets ✓ · Museu Casteller · Capella del Roser · Call Jueu walk · Train return 18:10",
            f"N={loc_data['checklist']}",
        )
        cur.execute("UPDATE msgs SET param=? WHERE id=77", (p77,))
    if "poll_q" in loc_data:
        p100 = cur.execute("SELECT param FROM msgs WHERE id=100").fetchone()[0]
        p100 = p100.replace("R=Next stop in Valls?", f"R={loc_data['poll_q']}").replace(
            "N=4 votes", f"N={loc_data['poll_summary']}"
        )
        cur.execute("UPDATE msgs SET param=? WHERE id=100", (p100,))
        for uid, item_str in cur.execute("SELECT id, update_item FROM msgs_status_updates WHERE msg_id=100").fetchall():
            item_str = (
                item_str.replace("Coffee at Plaça del Pati", loc_data["poll_opt3"])
                .replace("4 votes", loc_data["poll_summary"])
                .replace("Next stop in Valls?", loc_data["poll_q"])
            )
            cur.execute("UPDATE msgs_status_updates SET update_item=? WHERE id=?", (item_str, uid))

    conn.commit()
    conn.close()
    print(f"Prepared {sim_udid} for {locale} (port={port}, campanar={campanar})")


if __name__ == "__main__":
    sim_udid = sys.argv[1]
    locale = sys.argv[2] if len(sys.argv) > 2 else "en-US"
    onboarding = "--onboarding" in sys.argv
    campanar = "--campanar" in sys.argv
    port = 8788
    for a in sys.argv[3:]:
        if a.startswith("--port="):
            port = int(a.split("=", 1)[1])
    restore_and_patch(sim_udid, locale=locale, onboarding=onboarding, campanar=campanar, port=port)
