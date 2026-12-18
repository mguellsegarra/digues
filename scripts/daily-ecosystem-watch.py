#!/usr/bin/env python3
"""Daily ecosystem watch for Digues.

Checks:
1. Digues own services (chat.digues.me HTTPS + IMAP 993 + SMTP 465, push, invite, apps catalogue,
   Sparkle appcast) and upstream webpush/relay/invite/catalogue health & TLS expiry.
2. chatmail/core stable releases & API commits vs chatmail-swift's pinned revision, plus automated
   matching of breaking release-note symbols against Digues & chatmail-swift source files.
3. chatmail/relay releases & commits.
4. trufae/parla recent commits.
5. support.delta.chat recent and newly bumped forum topics.

Outputs JSON to stdout. Exits 1 if any check failed to run (network/API/corrupt state); exits 0
when all checks completed (even if alerts are present). Persists cursors atomically to
build/ecosystem-watch-state.json only when --update-state is passed.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import socket
import ssl
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
CHATMAIL_SWIFT_ROOT = Path("/Volumes/development/projects/chatmail-swift")
CHATMAIL_SWIFT_BUILD_SCRIPT = CHATMAIL_SWIFT_ROOT / "scripts" / "build-core.sh"
PACKAGE_RESOLVED = REPO_ROOT / "Digues.xcodeproj" / "project.xcworkspace" / "xcshareddata" / "swiftpm" / "Package.resolved"
DEFAULT_STATE_PATH = REPO_ROOT / "build" / "ecosystem-watch-state.json"

USER_AGENT = "digues-ecosystem-watch/1.1"
TIMEOUT_SECONDS = 12
TLS_WARN_DAYS = 14

ENDPOINTS = [
    {"name": "chat.digues.me", "url": "https://chat.digues.me/", "group": "own", "json_list": False},
    {"name": "push.digues.me", "url": "https://push.digues.me/", "group": "own", "json_list": False},
    {"name": "i.digues.me", "url": "https://i.digues.me/", "group": "own", "json_list": False},
    {"name": "get.digues.me", "url": "https://get.digues.me/", "group": "own", "json_list": False},
    {"name": "apps.digues.me", "url": "https://apps.digues.me/xdcget-lock.json", "group": "own", "json_list": True},
    {
        "name": "sparkle-appcast",
        "url": "https://github.com/mguellsegarra/digues/releases/download/mac-appcast/appcast.xml",
        "group": "own",
        "json_list": False,
        "skip_tls_check": True,
    },
    {"name": "apps.testrun.org", "url": "https://apps.testrun.org/xdcget-lock.json", "group": "upstream", "json_list": True},
    {"name": "notifications.delta.chat", "url": "https://notifications.delta.chat/", "group": "upstream", "json_list": False},
    {"name": "nine.testrun.org", "url": "https://nine.testrun.org/", "group": "upstream", "json_list": False},
    {"name": "i.delta.chat", "url": "https://i.delta.chat/", "group": "upstream", "json_list": False},
]

TLS_PORTS = [
    {"name": "chat.digues.me:993 (IMAPS)", "host": "chat.digues.me", "port": 993},
    {"name": "chat.digues.me:465 (SMTPS)", "host": "chat.digues.me", "port": 465},
]

FORUM_KEYWORDS = (
    "push",
    "webpush",
    "vapid",
    "notif",
    "outage",
    "down",
    "offline",
    "relay",
    "chatmail",
    "breaking",
    "autocrypt",
    "backup",
    "export",
    "import",
    "unencrypt",
    "webxdc",
    "release",
    "ios",
    "apns",
    "security",
    "cve",
)

STABLE_TAG_RE = re.compile(r"^v\d+\.\d+\.\d+$")
CORE_SIGNAL_RE = re.compile(
    r"((?:api|feat|fix|refactor)(?:\([^)]+\))?!:|breaking|jsonrpc|ffi|deprecat|push|notif|webxdc|sticker|backup|autocrypt|relay)",
    re.IGNORECASE,
)


_GITHUB_TOKEN: str | None = None
_GITHUB_TOKEN_LOADED = False


def github_token() -> str | None:
    global _GITHUB_TOKEN, _GITHUB_TOKEN_LOADED
    if _GITHUB_TOKEN_LOADED:
        return _GITHUB_TOKEN
    _GITHUB_TOKEN_LOADED = True
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if not token:
        try:
            res = subprocess.run(["gh", "auth", "token"], capture_output=True, text=True, timeout=5)
            if res.returncode == 0 and res.stdout.strip():
                token = res.stdout.strip()
        except Exception:
            token = None
    _GITHUB_TOKEN = token
    return _GITHUB_TOKEN


def http_get(url: str, accept: str | None = None) -> tuple[int, bytes]:
    headers = {"User-Agent": USER_AGENT}
    if accept:
        headers["Accept"] = accept
    if urllib.parse.urlparse(url).hostname == "api.github.com":
        token = github_token()
        if token:
            headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_SECONDS) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def http_get_json(url: str, accept: str = "application/json") -> Any:
    status, body = http_get(url, accept=accept)
    if status >= 400:
        raise RuntimeError(f"HTTP {status} for {url}")
    return json.loads(body.decode("utf-8"))


def tls_check(hostname: str, port: int = 443) -> dict[str, Any]:
    ctx = ssl.create_default_context()
    try:
        with socket.create_connection((hostname, port), timeout=TIMEOUT_SECONDS) as sock:
            with ctx.wrap_socket(sock, server_hostname=hostname) as ssock:
                cert = ssock.getpeercert()
        not_after = cert.get("notAfter")
        if not not_after:
            return {"ok": True, "tls_days_remaining": None}
        expires = dt.datetime.strptime(not_after, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=dt.timezone.utc)
        days = (expires - dt.datetime.now(dt.timezone.utc)).days
        return {"ok": True, "tls_days_remaining": days, "tls_warning": days < TLS_WARN_DAYS}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def check_endpoints() -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    http_results = []
    for ep in ENDPOINTS:
        entry: dict[str, Any] = {
            "name": ep["name"],
            "url": ep["url"],
            "group": ep["group"],
            "ok": False,
        }
        try:
            status, body = http_get(ep["url"])
            entry["status"] = status
            ok = 200 <= status < 300
            if ok and ep["json_list"]:
                parsed = json.loads(body.decode("utf-8"))
                if isinstance(parsed, list) and len(parsed) > 0:
                    entry["item_count"] = len(parsed)
                else:
                    ok = False
                    entry["error"] = "expected non-empty JSON list"
            entry["ok"] = ok
        except Exception as exc:
            entry["error"] = str(exc)

        if not ep.get("skip_tls_check"):
            host = urllib.parse.urlparse(ep["url"]).hostname
            if host:
                tls = tls_check(host, 443)
                if tls.get("ok"):
                    entry["tls_days_remaining"] = tls.get("tls_days_remaining")
                    if tls.get("tls_warning"):
                        entry["tls_warning"] = True
                else:
                    entry["tls_error"] = tls.get("error")
        http_results.append(entry)

    port_results = []
    for target in TLS_PORTS:
        tls = tls_check(target["host"], target["port"])
        port_results.append({"name": target["name"], "host": target["host"], "port": target["port"], **tls})

    return http_results, port_results


def read_pinned_core() -> dict[str, Any]:
    info: dict[str, Any] = {"tag": None, "pin": None, "package_resolved_revision": None}
    if PACKAGE_RESOLVED.exists():
        try:
            resolved = json.loads(PACKAGE_RESOLVED.read_text(encoding="utf-8"))
            for pin in resolved.get("pins", []):
                if pin.get("identity") == "chatmail-swift":
                    info["package_resolved_revision"] = pin.get("state", {}).get("revision")
                    info["package_resolved_version"] = pin.get("state", {}).get("version")
                    break
        except Exception as exc:
            info["package_resolved_error"] = str(exc)

    if not CHATMAIL_SWIFT_BUILD_SCRIPT.exists():
        info["error"] = f"missing {CHATMAIL_SWIFT_BUILD_SCRIPT}"
        return info

    text = CHATMAIL_SWIFT_BUILD_SCRIPT.read_text(encoding="utf-8")
    tag_m = re.search(r"^tag=(\S+)", text, re.MULTILINE)
    pin_m = re.search(r"^pin=([0-9a-f]+)", text, re.MULTILINE)
    info["tag"] = tag_m.group(1) if tag_m else None
    info["pin"] = pin_m.group(1) if pin_m else None
    return info


def snake_to_camel(name: str) -> str:
    parts = name.split("_")
    return parts[0] + "".join(p.capitalize() for p in parts[1:])


def extract_breaking_symbols(releases: list[dict[str, Any]], pinned_tag: str | None) -> list[str]:
    symbols: set[str] = set()
    for r in releases:
        tag = r.get("tag_name") or ""
        if pinned_tag and tag == pinned_tag:
            break
        body = r.get("body") or ""
        breaking_indent: int | None = None
        for line in body.splitlines():
            stripped = line.strip()
            indent = len(line) - len(line.lstrip(" "))
            if stripped.startswith("#"):
                breaking_indent = None
                continue
            if stripped.startswith("- "):
                if "[**breaking**]" in stripped.lower() or "breaking" in stripped.lower():
                    breaking_indent = indent
                elif breaking_indent is not None and indent <= breaking_indent:
                    breaking_indent = None
            if breaking_indent is not None:
                for token in re.findall(r"`([A-Za-z0-9_.(),]+)`", stripped):
                    clean = token.rstrip(",()")
                    if "." in clean:
                        clean = clean.split(".")[-1]
                    if clean.startswith("DC_"):
                        continue
                    if clean.startswith("dc_"):
                        clean = clean[3:]
                    if len(clean) >= 4:
                        symbols.add(clean)
    return sorted(symbols)


def match_symbols_in_code(symbols: list[str]) -> dict[str, list[str]]:
    if not symbols:
        return {}
    search_roots = [
        REPO_ROOT / "Shared",
        REPO_ROOT / "Digues",
        REPO_ROOT / "DiguesMac",
        CHATMAIL_SWIFT_ROOT / "Sources",
    ]
    variants: dict[str, set[str]] = {}
    for sym in symbols:
        cand = {sym}
        if "_" in sym:
            cand.add(snake_to_camel(sym))
        variants[sym] = cand

    hits: dict[str, list[str]] = {}
    for root in search_roots:
        if not root.exists():
            continue
        for swift_file in root.rglob("*.swift"):
            try:
                content = swift_file.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            rel = str(swift_file)
            for sym, cands in variants.items():
                if any(c in content for c in cands):
                    hits.setdefault(sym, []).append(rel)
    return {k: sorted(v)[:8] for k, v in sorted(hits.items())}


def fetch_commits_since(repo: str, last_sha: str | None, limit: int = 30) -> dict[str, Any]:
    if last_sha:
        try:
            comp = http_get_json(
                f"https://api.github.com/repos/{repo}/compare/{last_sha}...HEAD",
                accept="application/vnd.github+json",
            )
            commits = list(reversed(comp.get("commits") or []))
            head_sha = commits[0]["sha"] if commits else last_sha
            return {
                "head_sha": head_sha,
                "commits": commits,
                "total": comp.get("total_commits", len(commits)),
                "truncated": comp.get("total_commits", 0) > len(commits),
            }
        except Exception:
            # Fall back to recent commits if force-pushed or invalid base SHA.
            pass

    commits = http_get_json(
        f"https://api.github.com/repos/{repo}/commits?per_page={limit}",
        accept="application/vnd.github+json",
    )
    head_sha = commits[0]["sha"] if commits else last_sha
    truncated = bool(last_sha) and all(c["sha"] != last_sha for c in commits)
    collected = []
    for c in commits:
        if last_sha and c["sha"] == last_sha:
            break
        collected.append(c)
    return {"head_sha": head_sha, "commits": collected, "total": len(collected), "truncated": truncated}


def check_chatmail_core(state: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    pinned = read_pinned_core()
    out: dict[str, Any] = {"pinned": pinned}
    new_state: dict[str, Any] = {}
    try:
        raw_releases = http_get_json(
            "https://api.github.com/repos/chatmail/core/releases?per_page=15",
            accept="application/vnd.github+json",
        )
        stable_releases = [
            r for r in raw_releases if not r.get("prerelease") and STABLE_TAG_RE.match(r.get("tag_name") or "")
        ]
        out["latest_releases"] = [
            {"tag": r.get("tag_name"), "published_at": r.get("published_at")} for r in stable_releases[:8]
        ]
        latest_tag = stable_releases[0]["tag_name"] if stable_releases else None
        pinned_tag = pinned.get("tag")

        intermediate_tags = []
        if pinned_tag and latest_tag and latest_tag != pinned_tag:
            for r in stable_releases:
                t = r.get("tag_name")
                if t == pinned_tag:
                    break
                intermediate_tags.append(t)
        out["behind_latest_release"] = bool(intermediate_tags)
        out["missing_releases"] = intermediate_tags
        out["new_release_since_last_run"] = bool(
            latest_tag and state.get("core_latest_tag") and latest_tag != state["core_latest_tag"]
        )
        if latest_tag:
            new_state["core_latest_tag"] = latest_tag

        if intermediate_tags:
            breaking_syms = extract_breaking_symbols(stable_releases, pinned_tag)
            out["breaking_symbols_matched"] = match_symbols_in_code(breaking_syms)

        last_sha = state.get("core_head_sha")
        cinfo = fetch_commits_since("chatmail/core", last_sha, limit=30)
        if cinfo["head_sha"]:
            new_state["core_head_sha"] = cinfo["head_sha"]
        parsed_commits = [
            {
                "sha": c["sha"][:7],
                "date": c["commit"]["author"]["date"][:10],
                "title": c["commit"]["message"].splitlines()[0],
                "signal": bool(CORE_SIGNAL_RE.search(c["commit"]["message"].splitlines()[0])),
            }
            for c in cinfo["commits"]
        ]
        out["new_commits_count"] = cinfo["total"]
        out["truncated"] = cinfo["truncated"]
        out["new_signal_commits"] = [c for c in parsed_commits if c["signal"]][:15]
        if not last_sha:
            out["first_run"] = True
    except Exception as exc:
        out["error"] = str(exc)
    return out, new_state


def check_github_repo(
    repo: str,
    state_prefix: str,
    state: dict[str, Any],
    include_releases: bool = True,
) -> tuple[dict[str, Any], dict[str, Any]]:
    out: dict[str, Any] = {"repo": repo}
    new_state: dict[str, Any] = {}
    try:
        if include_releases:
            releases = http_get_json(
                f"https://api.github.com/repos/{repo}/releases?per_page=5",
                accept="application/vnd.github+json",
            )
            stable = [r for r in releases if not r.get("prerelease")]
            out["latest_releases"] = [
                {"tag": r.get("tag_name"), "published_at": r.get("published_at")} for r in stable[:3]
            ]
            if stable:
                latest_tag = stable[0]["tag_name"]
                out["new_release_since_last_run"] = bool(
                    state.get(f"{state_prefix}_latest_tag")
                    and latest_tag != state[f"{state_prefix}_latest_tag"]
                )
                new_state[f"{state_prefix}_latest_tag"] = latest_tag

        last_sha = state.get(f"{state_prefix}_head_sha")
        cinfo = fetch_commits_since(repo, last_sha, limit=15)
        if cinfo["head_sha"]:
            new_state[f"{state_prefix}_head_sha"] = cinfo["head_sha"]
        parsed = [
            {
                "sha": c["sha"][:7],
                "date": c["commit"]["author"]["date"][:10],
                "title": c["commit"]["message"].splitlines()[0],
            }
            for c in cinfo["commits"]
        ]
        out["new_commits_count"] = cinfo["total"]
        out["truncated"] = cinfo["truncated"]
        out["new_commits"] = parsed[:10] if last_sha else parsed[:5]
        if not last_sha:
            out["first_run"] = True
    except Exception as exc:
        out["error"] = str(exc)
    return out, new_state


def check_forum(state: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    out: dict[str, Any] = {}
    new_state: dict[str, Any] = {}
    try:
        data = http_get_json("https://support.delta.chat/latest.json")
        topics = data.get("topic_list", {}).get("topics", [])
        now = dt.datetime.now(dt.timezone.utc)
        cutoff = now - dt.timedelta(hours=36)
        prev_topics: dict[str, dict[str, Any]] = state.get("forum_seen_topics", {})
        if not isinstance(prev_topics, dict):
            prev_topics = {}

        recent = []
        seen_topics: dict[str, dict[str, Any]] = {}
        for t in topics[:30]:
            tid = str(t["id"])
            bumped_raw = t.get("bumped_at") or t.get("created_at") or ""
            posts_count = t.get("posts_count")
            seen_topics[tid] = {"bumped_at": bumped_raw, "posts_count": posts_count}
            try:
                bumped = dt.datetime.fromisoformat(bumped_raw.replace("Z", "+00:00"))
            except ValueError:
                continue
            if bumped < cutoff:
                continue

            prev = prev_topics.get(tid)
            is_new = prev is None
            is_updated = bool(
                prev is not None
                and (prev.get("bumped_at") != bumped_raw or prev.get("posts_count") != posts_count)
            )
            title = t.get("title", "")
            low = title.lower()
            matched = [kw for kw in FORUM_KEYWORDS if kw in low]
            recent.append(
                {
                    "id": t["id"],
                    "title": title,
                    "url": f"https://support.delta.chat/t/{t.get('slug', 'topic')}/{t['id']}",
                    "bumped_at": bumped_raw,
                    "posts_count": posts_count,
                    "is_new_since_last_run": is_new,
                    "is_updated_since_last_run": is_updated,
                    "matched_keywords": matched,
                }
            )
        out["recent_topics_36h"] = recent
        out["signal_topics"] = [t for t in recent if t["matched_keywords"] or t["is_new_since_last_run"] or t["is_updated_since_last_run"]]
        new_state["forum_seen_topics"] = seen_topics
    except Exception as exc:
        out["error"] = str(exc)
    return out, new_state


def atomic_write_json(path: Path, payload: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(json.dumps(payload, indent=2) + "\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description="Daily Digues ecosystem watch")
    parser.add_argument("--state", type=Path, default=DEFAULT_STATE_PATH)
    parser.add_argument("--update-state", action="store_true", help="Persist updated cursors atomically")
    args = parser.parse_args()

    alerts: list[str] = []
    check_errors: list[str] = []

    state: dict[str, Any] = {}
    if args.state.exists():
        try:
            parsed_state = json.loads(args.state.read_text(encoding="utf-8"))
            if not isinstance(parsed_state, dict):
                raise ValueError("state root is not an object")
            state = parsed_state
        except Exception as exc:
            msg = f"state file corrupt ({args.state}): {exc}"
            alerts.append(msg)
            check_errors.append(msg)

    endpoints, tls_ports = check_endpoints()
    core, core_state = check_chatmail_core(state)
    relay, relay_state = check_github_repo("chatmail/relay", "relay", state, include_releases=True)
    parla, parla_state = check_github_repo("trufae/parla", "parla", state, include_releases=False)
    forum, forum_state = check_forum(state)

    for ep in endpoints:
        if not ep["ok"]:
            msg = f"endpoint down: {ep['name']} ({ep.get('status') or ep.get('error')})"
            alerts.append(msg)
            check_errors.append(msg)
        if ep.get("tls_warning"):
            alerts.append(f"TLS expiring soon: {ep['name']} ({ep['tls_days_remaining']}d)")
        if ep.get("tls_error"):
            msg = f"TLS check failed: {ep['name']} ({ep['tls_error']})"
            alerts.append(msg)
            check_errors.append(msg)

    for tp in tls_ports:
        if not tp.get("ok"):
            msg = f"TLS port down: {tp['name']} ({tp.get('error')})"
            alerts.append(msg)
            check_errors.append(msg)
        elif tp.get("tls_warning"):
            alerts.append(f"TLS expiring soon: {tp['name']} ({tp['tls_days_remaining']}d)")

    if core.get("pinned", {}).get("tag") is None:
        msg = f"pinned chatmail/core tag unknown ({core.get('pinned', {}).get('error') or 'missing'})"
        alerts.append(msg)
        check_errors.append(msg)
    if core.get("behind_latest_release"):
        missing = ", ".join(core.get("missing_releases") or [])
        alerts.append(f"chatmail/core behind: pinned {core['pinned']['tag']}, missing [{missing}]")
    if core.get("new_release_since_last_run"):
        alerts.append(f"new chatmail/core release: {core['latest_releases'][0]['tag']}")
    if relay.get("new_release_since_last_run"):
        alerts.append(f"new chatmail/relay release: {relay['latest_releases'][0]['tag']}")

    for section_name, section in [
        ("chatmail_core", core),
        ("chatmail_relay", relay),
        ("parla", parla),
        ("forum", forum),
    ]:
        if section.get("error"):
            msg = f"{section_name} check failed: {section['error']}"
            alerts.append(msg)
            check_errors.append(msg)

    report = {
        "checked_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "alerts": alerts,
        "check_errors": check_errors,
        "endpoints": endpoints,
        "tls_ports": tls_ports,
        "chatmail_core": core,
        "chatmail_relay": relay,
        "parla": parla,
        "forum": forum,
    }

    if args.update_state:
        merged = {**state, **core_state, **relay_state, **parla_state, **forum_state}
        merged.pop("forum_seen_ids", None)
        merged["last_checked_at"] = report["checked_at"]
        atomic_write_json(args.state, merged)

    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 1 if check_errors else 0


if __name__ == "__main__":
    sys.exit(main())
