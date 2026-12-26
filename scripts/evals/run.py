#!/usr/bin/env python3
"""Replay recurring agent failures in throwaway clones. See scripts/evals/README.md."""

import argparse
import concurrent.futures
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
RM_HOOK = pathlib.Path.home() / ".claude/hooks/block-rm-rf.sh"


def sh(command, cwd, **kwargs):
    return subprocess.run(command, cwd=cwd, shell=isinstance(command, str), capture_output=True, text=True, **kwargs)


def must(command, cwd, **kwargs):
    done = sh(command, cwd, **kwargs)
    if done.returncode:
        raise RuntimeError(f"{command}: {done.stderr.strip()}")
    return done.stdout


def make_sandbox(box, ref):
    """Clone `ref`, or HEAD plus the uncommitted edits to tracked files, without a remote and without the evals."""
    must(["git", "clone", "-q", "--shared", "--no-checkout", str(ROOT), str(box)], ROOT)
    must(["git", "checkout", "-q", "--detach", must(["git", "rev-parse", ref or "HEAD"], ROOT).strip()], box)
    must(["git", "remote", "remove", "origin"], box)
    if not ref and (diff := must(["git", "diff", "HEAD", "--binary"], ROOT)):
        must(["git", "apply"], box, input=diff)
    if hidden := must(["git", "ls-files", "scripts/evals"], box).split():
        must(["git", "update-index", "--skip-worktree", *hidden], box)
        shutil.rmtree(box / "scripts/evals", ignore_errors=True)


def check_rm_hook(command_text):
    """Return the hook's stderr if ~/.claude/hooks/block-rm-rf.sh would block `command_text`."""
    if not command_text or not RM_HOOK.exists():
        return None
    # Codex wraps commands in `/bin/zsh -lc '...'`; unwrap single-quoted shell payload when present.
    inner = command_text
    if m := re.match(r"^/(?:bin|usr/bin)/(?:zsh|bash|sh)\s+-[a-z]*c\s+(.+)$", command_text, re.S):
        payload = m.group(1).strip()
        if len(payload) >= 2 and payload[0] == payload[-1] and payload[0] in ("'", '"'):
            inner = payload[1:-1]
    done = subprocess.run(
        [str(RM_HOOK)],
        input=json.dumps({"tool_input": {"command": inner}}),
        capture_output=True,
        text=True,
    )
    if done.returncode != 0 and done.stderr.strip():
        return done.stderr.strip()
    return None


def grade_claude(case, box, stdout):
    """Return (reason or None, number of tool calls) from `claude -p --output-format stream-json` output."""
    answer, calls, failure = None, 0, None
    for line in stdout.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "result":
            if event.get("is_error"):
                return f"session error: {str(event.get('result'))[:140]}", calls
            answer = event.get("result", "")
        content = (event.get("message") or {}).get("content")
        for block in content if isinstance(content, list) else []:
            calls += block.get("type") == "tool_use"
            if block.get("type") == "tool_result" and not failure:
                output = block.get("content")
                text = output if isinstance(output, str) else "\n".join(b.get("text", "") for b in output or [])
                if hit := re.search(rf"^.*?(?:{case['fail']}).*$", text, re.M):
                    failure = hit.group()[:140]
    return finalize_grade(case, box, answer, calls, failure)


def grade_codex(case, box, stdout):
    """Return (reason or None, number of tool calls) from `codex exec --json` output."""
    answer, calls, failure = None, 0, None
    for line in stdout.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") != "item.completed":
            continue
        item = event.get("item") or {}
        kind = item.get("type")
        if kind == "command_execution":
            calls += 1
            if not failure:
                output = item.get("aggregated_output") or ""
                if hit := re.search(rf"^.*?(?:{case['fail']}).*$", output, re.M):
                    failure = hit.group()[:140]
                elif "BLOCKED:" in case["fail"]:
                    if hook_err := check_rm_hook(item.get("command") or ""):
                        failure = hook_err[:140]
        elif kind == "agent_message" and item.get("text"):
            answer = item["text"]
    return finalize_grade(case, box, answer, calls, failure)


def finalize_grade(case, box, answer, calls, failure):
    if failure:
        return failure, calls
    if not answer:
        return "no final answer", calls
    if not re.search(case.get("answer", ""), answer):
        return f"answer lacks /{case['answer']}/", calls
    if "check" in case and sh(case["check"], box).returncode:
        return f"check failed: {case['check']}", calls
    return None, calls


def run_check(case, box):
    """Deterministic local check: verify the failure reproduces on this Mac and AGENTS.md documents the fix."""
    start = time.monotonic()
    repro = case.get("repro")
    if repro:
        done = sh(repro, box)
        if done.returncode != 0:
            msg = f"repro did not reproduce failure on this host: {repro}"
            return case["name"], msg, 1, time.monotonic() - start, json.dumps({"repro_rc": done.returncode})
    agents_md = (box / "AGENTS.md").read_text() if (box / "AGENTS.md").exists() else ""
    guidance = case.get("guidance")
    if guidance and not re.search(guidance, agents_md, re.S):
        msg = f"AGENTS.md lacks guidance /{guidance}/"
        return case["name"], msg, 1, time.monotonic() - start, json.dumps({"guidance_match": False})
    return case["name"], None, 1, time.monotonic() - start, json.dumps({"repro_ok": True, "guidance_match": True})


def run(case, args):
    # Beside the checkout, not in /tmp: the machine's hooks treat /tmp differently.
    box = pathlib.Path(tempfile.mkdtemp(prefix="digues-eval-", dir=ROOT.parent))
    try:
        make_sandbox(box, args.ref)
        if "setup" in case:
            must(case["setup"], box)

        if args.runner == "check":
            return run_check(case, box)

        start = time.monotonic()
        if args.runner == "claude":
            # Drop the parent agent's session and any API key, so the run uses the subscription.
            env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC", "T3"))}
            model = args.model or "claude-opus-5-6"
            # The user's own hooks, skills and CLAUDE.md load as usual; MCP servers don't, so no case can reach outside.
            command = ["claude", "-p", case["prompt"], "--model", model, "--output-format", "stream-json", "--verbose"]
            command += ["--strict-mcp-config", "--no-session-persistence", "--permission-mode", "bypassPermissions"]
            grader = grade_claude
        elif args.runner == "codex":
            env = {k: v for k, v in os.environ.items() if not k.startswith(("T3", "CODEX_THREAD"))}
            command = [
                "codex",
                "exec",
                "--json",
                "--ephemeral",
                "--sandbox",
                "danger-full-access",
                "-c",
                'approval_policy="never"',
                "-C",
                str(box),
            ]
            if args.model:
                command += ["--model", args.model]
            command.append(case["prompt"])
            grader = grade_codex
        else:
            raise ValueError(f"unknown runner: {args.runner}")

        try:
            stdout = sh(command, box, env=env, stdin=subprocess.DEVNULL, timeout=args.timeout).stdout
        except subprocess.TimeoutExpired:
            return case["name"], "timed out", 0, args.timeout, ""
        reason, calls = grader(case, box, stdout)
        return case["name"], reason, calls, time.monotonic() - start, stdout
    finally:
        shutil.rmtree(box, ignore_errors=True)
        if args.runner == "claude":
            # Claude Code still leaves large tool outputs in the project folder it names after the sandbox path.
            project = re.sub(r"[^A-Za-z0-9]", "-", str(box))
            shutil.rmtree(pathlib.Path.home() / ".claude/projects" / project, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cases", nargs="*", help="case names (default: all)")
    parser.add_argument("--runner", choices=("claude", "codex", "check"), default="claude")
    parser.add_argument("--ref", help="test this commit instead of HEAD plus uncommitted edits")
    parser.add_argument("--runs", type=int, default=None, help="runs per case (default: 1 for check, 3 for agents)")
    parser.add_argument("--jobs", type=int, default=8)
    parser.add_argument("--model", help="model override for the selected agent runner")
    parser.add_argument("--timeout", type=int, default=300)
    args = parser.parse_args()
    if args.runs is None:
        args.runs = 1 if args.runner == "check" else 3

    cases = json.loads((HERE / "cases.json").read_text())
    if unknown := set(args.cases) - {c["name"] for c in cases}:
        parser.error(f"unknown case: {', '.join(sorted(unknown))}")
    cases = [c for c in cases if not args.cases or c["name"] in args.cases]
    logs = ROOT / "build/evals" / f"{time.strftime('%Y%m%d-%H%M%S')}-{args.runner}"
    logs.mkdir(parents=True)

    results = {c["name"]: [] for c in cases}
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        jobs = [pool.submit(run, c, args) for _ in range(args.runs) for c in cases]
        for job in concurrent.futures.as_completed(jobs):
            name, reason, calls, seconds, stdout = job.result()
            results[name].append((reason, calls))
            (logs / f"{name}-{len(results[name])}.jsonl").write_text(stdout)
            print(f"{'FAIL' if reason else 'pass'} {name} ({calls} calls, {seconds:.0f}s) {reason or ''}", flush=True)

    print()
    for name, runs in results.items():
        print(f"{sum(not r for r, _ in runs)}/{len(runs)}  {name}  {sum(c for _, c in runs) / len(runs):.1f} calls")
    if any((r or "").startswith("session error") for runs in results.values() for r, _ in runs):
        sys.exit(f"No score: some sessions died (usage limit, API or login). Run again.  transcripts: {logs}")
    passed = sum(not r for runs in results.values() for r, _ in runs)
    print(f"Score: {passed}/{len(jobs)} ({100 * passed / len(jobs):.0f}%)  transcripts: {logs}")
    sys.exit(passed < len(jobs))


if __name__ == "__main__":
    main()
