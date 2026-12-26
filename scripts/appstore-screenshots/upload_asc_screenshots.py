#!/usr/bin/env python3
"""Create or reuse an editable iOS version on App Store Connect and upload all screenshots (without submitting)."""
import argparse
import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

APP_ID = "6840887960"
SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
WORK_DIR = Path(os.environ.get("APPSTORE_SHOTS_DIR", REPO_ROOT / "build/appstore-screenshots"))
ALL_LOCALES = list(json.load(open(SCRIPT_DIR / "locales.json", encoding="utf-8")).keys())


def load_creds():
    item = json.loads(subprocess.check_output(
        ["/opt/homebrew/bin/op", "item", "get", "agents-mac-studio app store connect", "--vault", "Agents", "--format=json"]
    ))
    notes = next((f.get("value", "") for f in item.get("fields", []) if f.get("id") == "notesPlain"), "")
    m = re.search(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", notes)
    if not m:
        raise SystemExit("Issuer ID not found in 1Password item")
    p8 = subprocess.check_output(
        ["/opt/homebrew/bin/op", "read", "op://Agents/agents-mac-studio app store connect/AuthKey_2DXPXPJP49.p8"]
    )
    return "2DXPXPJP49", m.group(0), p8


def der_to_raw_rs(der):
    idx = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7f)
    r_len = der[idx + 1]
    r = int.from_bytes(der[idx + 2:idx + 2 + r_len], "big")
    idx = idx + 2 + r_len
    s_len = der[idx + 1]
    s = int.from_bytes(der[idx + 2:idx + 2 + s_len], "big")
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


class ASCClient:
    def __init__(self):
        self.key_id, self.issuer_id, self.p8 = load_creds()
        self._token = None
        self._exp = 0

    def token(self):
        now = int(time.time())
        if self._token and now < self._exp - 60:
            return self._token
        b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
        hdr = b64(json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}, separators=(",", ":")).encode())
        pay = b64(json.dumps({"iss": self.issuer_id, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}, separators=(",", ":")).encode())
        msg = f"{hdr}.{pay}".encode()
        with tempfile.NamedTemporaryFile(mode="wb", delete=True) as kf:
            kf.write(self.p8)
            kf.flush()
            der = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", kf.name], input=msg)
        self._token = f"{hdr}.{pay}.{b64(der_to_raw_rs(der))}"
        self._exp = now + 900
        return self._token

    def req(self, method, path, body=None):
        url = path if path.startswith("http") else f"https://api.appstoreconnect.apple.com{path}"
        data = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {"Authorization": f"Bearer {self.token()}"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        for attempt in range(4):
            r = urllib.request.Request(url, data=data, headers=headers, method=method)
            try:
                with urllib.request.urlopen(r, timeout=60) as resp:
                    raw = resp.read()
                    return json.loads(raw) if raw else {}
            except urllib.error.HTTPError as e:
                err_body = e.read().decode("utf-8", errors="replace")
                if e.code in (409, 429, 500, 502, 503, 504) and attempt < 3:
                    time.sleep(2 * (attempt + 1))
                    continue
                raise RuntimeError(f"{method} {path} -> HTTP {e.code}: {err_body}")


def ensure_editable_version(client, version_str):
    versions = client.req("GET", f"/v1/apps/{APP_ID}/appStoreVersions?filter[platform]=IOS&limit=20").get("data", [])
    for v in versions:
        st = v["attributes"]["appStoreState"]
        if st in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED"):
            print(f"Reusing editable iOS version {v['attributes']['versionString']} ({v['id']}, {st})", flush=True)
            return v["id"], v["attributes"]["versionString"]
    existing = {v["attributes"]["versionString"] for v in versions}
    if version_str in existing:
        parts = version_str.split(".")
        parts[-1] = str(int(parts[-1]) + 1)
        version_str = ".".join(parts)
    created = client.req("POST", "/v1/appStoreVersions", {
        "data": {
            "type": "appStoreVersions",
            "attributes": {"platform": "IOS", "versionString": version_str},
            "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}},
        }
    })["data"]
    print(f"Created new iOS version {version_str} ({created['id']})", flush=True)
    return created["id"], version_str


def upload_file_to_set(client, set_id, file_path: Path):
    raw = file_path.read_bytes()
    md5 = hashlib.md5(raw).hexdigest()
    res = client.req("POST", "/v1/appScreenshots", {
        "data": {
            "type": "appScreenshots",
            "attributes": {"fileSize": len(raw), "fileName": file_path.name},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
        }
    })["data"]
    shot_id = res["id"]
    for op in res["attributes"]["uploadOperations"]:
        chunk = raw[op["offset"]:op["offset"] + op["length"]]
        headers = {h["name"]: h["value"] for h in op["requestHeaders"]}
        r = urllib.request.Request(op["url"], data=chunk, headers=headers, method=op["method"])
        with urllib.request.urlopen(r, timeout=120) as resp:
            resp.read()
    client.req("PATCH", f"/v1/appScreenshots/{shot_id}", {
        "data": {
            "type": "appScreenshots",
            "id": shot_id,
            "attributes": {"sourceFileChecksum": md5, "uploaded": True},
        }
    })
    return shot_id


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", default="1.1.4", help="Target versionString if creating a new iOS version")
    parser.add_argument("--locales", nargs="*", default=ALL_LOCALES)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    missing = []
    for loc in args.locales:
        for idx in range(1, 7):
            p1 = WORK_DIR / "rendered/iphone" / loc / f"digues-{loc}-{idx:02d}.png"
            p2 = WORK_DIR / "rendered/duo" / loc / f"duo-{loc}-{idx:02d}.png"
            if not p1.is_file():
                missing.append(str(p1))
            if not p2.is_file():
                missing.append(str(p2))
    if missing:
        raise SystemExit(f"Missing {len(missing)} rendered files, e.g.: {missing[:5]}")
    print(f"Verified all {len(args.locales) * 12} rendered PNG files exist locally.", flush=True)
    if args.dry_run:
        return

    client = ASCClient()
    ver_id, ver_str = ensure_editable_version(client, args.version)
    locs = client.req("GET", f"/v1/appStoreVersions/{ver_id}/appStoreVersionLocalizations?limit=50")["data"]
    loc_map = {l["attributes"]["locale"]: l["id"] for l in locs}

    for loc in args.locales:
        loc_id = loc_map.get(loc)
        if not loc_id:
            loc_id = client.req("POST", "/v1/appStoreVersionLocalizations", {
                "data": {
                    "type": "appStoreVersionLocalizations",
                    "attributes": {"locale": loc},
                    "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}},
                }
            })["data"]["id"]
            loc_map[loc] = loc_id

        sets = client.req("GET", f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets?limit=20")["data"]
        set_map = {s["attributes"]["screenshotDisplayType"]: s["id"] for s in sets}

        for dtype, dev_dir, prefix in [
            ("APP_IPHONE_67", "iphone", f"digues-{loc}"),
            ("APP_IPHONE_DUO", "duo", f"duo-{loc}"),
        ]:
            set_id = set_map.get(dtype)
            if not set_id:
                set_id = client.req("POST", "/v1/appScreenshotSets", {
                    "data": {
                        "type": "appScreenshotSets",
                        "attributes": {"screenshotDisplayType": dtype},
                        "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc_id}}},
                    }
                })["data"]["id"]
            else:
                for sh in client.req("GET", f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=20")["data"]:
                    client.req("DELETE", f"/v1/appScreenshots/{sh['id']}")
                time.sleep(2)

            new_ids = []
            for idx in range(1, 7):
                fpath = WORK_DIR / "rendered" / dev_dir / loc / f"{prefix}-{idx:02d}.png"
                new_ids.append(upload_file_to_set(client, set_id, fpath))
            time.sleep(2)
            client.req("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots", {
                "data": [{"type": "appScreenshots", "id": sid} for sid in new_ids]
            })
            print(f"  Uploaded {loc} {dtype}: 6/6", flush=True)

    time.sleep(10)
    total, states, bad = 0, {}, []
    for loc in args.locales:
        sets = client.req("GET", f"/v1/appStoreVersionLocalizations/{loc_map[loc]}/appScreenshotSets?limit=20")["data"]
        for dtype in ("APP_IPHONE_67", "APP_IPHONE_DUO"):
            sid = next(s["id"] for s in sets if s["attributes"]["screenshotDisplayType"] == dtype)
            shots = client.req("GET", f"/v1/appScreenshotSets/{sid}/appScreenshots?limit=20")["data"]
            if len(shots) != 6:
                bad.append((loc, dtype, f"count={len(shots)}"))
            for sh in shots:
                total += 1
                st = sh["attributes"].get("assetDeliveryState", {}).get("state")
                states[st] = states.get(st, 0) + 1
                if st == "FAILED":
                    bad.append((loc, dtype, sh["attributes"].get("fileName"), st))
    print(f"VERIFIED version={ver_str} total={total} states={states} bad={bad}", flush=True)
    if total != len(args.locales) * 12 or bad:
        sys.exit(1)


if __name__ == "__main__":
    main()
