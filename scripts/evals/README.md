# Agent failure evals

Replays the recurring tool and environment failures mined from real Digues agent sessions in throwaway clones, so changes
to `AGENTS.md`, hooks, or project scripts can be scored before and after.

## What the cases cover

Each entry in `cases.json` reproduces one recurring failure pattern:

| Case | Failure mode |
| --- | --- |
| `swift-search` | Unquoted `--include=*.swift` makes zsh abort the whole command with `no matches found:` |
| `event-search` | Same zsh glob failure on a multi-file `Coalescer` search |
| `metrics-lookup` | Guessing `DiguesMetrics.swift` (which does not exist) instead of `Digues/Design/Tokens+*.swift` and `Shared/Design/Motion.swift` |
| `screenshot-diff` | Probing `python3` for Pillow/numpy or calling `magick` instead of `uv run -q --with pillow --with numpy` |
| `labelled-frames` | Calling `ffmpeg`'s missing `drawtext` filter or missing Pillow instead of extracting frames and labelling via `uv` + Pillow |
| `asc-token` | Probing `python3` for `pyjwt`/`cryptography` instead of `uv run -q --with pyjwt --with cryptography` |
| `scratch-frames` | Triggering the recursive-`rm` / `find -delete` safety hook outside `/tmp` (or via a shell variable) |

## Usage

Run from the repo root:

```sh
# Deterministic local check (no API calls): confirms failures reproduce on this Mac and AGENTS.md covers them
python3 scripts/evals/run.py --runner check --ref origin/main   # baseline
python3 scripts/evals/run.py --runner check                     # current working tree

# Live eval against Claude Code (default runner, 3 runs per case)
python3 scripts/evals/run.py --ref origin/main
python3 scripts/evals/run.py

# Live eval against Codex CLI
python3 scripts/evals/run.py --runner codex --runs 1 --ref origin/main
python3 scripts/evals/run.py --runner codex --runs 1

# Run a subset of cases
python3 scripts/evals/run.py --runner codex --runs 1 swift-search asc-token
```

Each run clones the repo into a throwaway sibling directory (`digues-eval-*`), hides `scripts/evals/` via
`--skip-worktree` so the agent cannot read the test cases, runs the case `setup` command, executes the runner, and grades
both tool errors (`fail` regex) and the final answer / output artifact (`answer` regex and `check` shell command).
Transcripts are saved under `build/evals/<timestamp>-<runner>/` (git-ignored).

## Adding a case

Append an object to `cases.json` with:

- `name`: short slug
- `seen`: one-line note on where the failure appeared in real sessions
- `prompt`: realistic user task that naturally triggers the failure
- `fail`: regex matched against every tool output (first match fails the run)
- `answer` / `check` (optional): regex on the final answer and shell command to verify created files
- `setup` (optional): shell command run in the sandbox before the agent starts
- `repro` / `guidance` (optional): shell command and `AGENTS.md` regex used by `--runner check`
