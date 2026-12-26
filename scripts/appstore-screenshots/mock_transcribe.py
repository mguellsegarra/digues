#!/usr/bin/env python3
"""Deterministic local /v1/audio/transcriptions mock server for App Store voice-note screenshots."""
import http.server
import json
import os
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
LOCALES = json.load(open(SCRIPT_DIR / "locales.json", encoding="utf-8"))
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8788
LOCALE_FILE = f"/tmp/digues_shot_locale_{PORT}.txt"


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length)
        locale = open(LOCALE_FILE).read().strip() if os.path.exists(LOCALE_FILE) else "en-US"
        table = LOCALES.get(locale, LOCALES["en-US"]).get("voice", {})
        text = next((val for key, val in table.items() if key.encode() in body), "")
        if not text and table:
            text = next(iter(table.values()))
        resp = json.dumps({"text": text}).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(resp)))
        self.end_headers()
        self.wfile.write(resp)

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    http.server.HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
