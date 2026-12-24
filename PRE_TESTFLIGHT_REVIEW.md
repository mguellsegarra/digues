# Pre-TestFlight Review Playbook

Run this workflow before uploading an iOS TestFlight build to external testers, especially after a large batch of commits on `main`.

## 1. Establish scope

1. Fetch `origin` and find the last TestFlight bump commit:
   ```sh
   git fetch origin
   git log --grep="for TestFlight" -n 5 --oneline origin/main
   ```
2. List every commit in `<last-tf>..origin/main` and group them by feature.
3. Keep uncommitted changes in the main checkout strictly separate from committed `<last-tf>..origin/main` findings. Warn immediately if the index has half-staged moves or untracked files referenced by committed code.

## 2. Phase 1: Dual independent read-only review

1. Check `models` (`route`) and `orchestrator_capabilities` before delegating.
2. Spawn **two independent, strictly read-only reviewers** in parallel at `medium` effort using two different model families (for example Astra 6.3 medium + Fable medium, or the current `route` assignments). Neither sees the other's output, and neither edits files or commits.
3. Give both the full commit range `<last-tf>..origin/main`, `AGENTS.md`, and complementary primary lenses so critical areas are cross-checked:

### Reviewer A: Security, binary boundaries, concurrency and bugs

- **Untrusted media & native libraries**: inspect `.tgs` / Lottie / ThorVG parsing, gzip/ZIP/LZ4 decompression limits, disk caches, and thread confinement of mutable scratch buffers. Check compiled XCFramework symbols (`nm`) for unintended embedded engines (such as JS/expressions) or file I/O (`fopen`). Verify validated JSON is canonicalized and reserialized with `.sortedKeys` before hashing or handing to C/C++.
- **Bots, sticker packs & app catalog**: verify received metadata cannot trigger outgoing messages without explicit user confirmation and QR/contact identity checks; audit webxdc pack and catalog archive extraction, path validation, and update flows; check that tappable `/command` links only activate on bot messages and never auto-send in groups or overwrite drafts/edits.
- **App Review & iOS APIs**: flag any private UIKit APIs (`NSSelectorFromString` on private selectors, private window/view class inspection) that risk App Review rejection (Guideline 2.5.1).
- **Swift 6 concurrency & data safety**: `@MainActor` / `@concurrent` boundaries, cancellation checks after every `await`, generation counters or `Coalescer` on reloads, checked continuation once-guards, profile/account isolation (`accountId` in caches/routes), no force unwraps or `try!` on core/network data, and push/notification isolation.

### Reviewer B: Feature-by-feature correctness, `AGENTS.md`, architecture, dead and duplicate code

- **Feature-by-feature verdict**: review every feature and commit in `<last-tf>..origin/main` for logic bugs, edge cases, UI flicker/layout shift, retain cycles, and cell-reuse glitches.
- **Clean-checkout buildability**: verify committed code compiles from a clean clone (no references to untracked files or deleted symbols).
- **`AGENTS.md` compliance**: licensing headers and root `NOTICE` provenance (including vendored binaries), no other messenger names in app code/comments/strings, `Shared/Localizable.xcstrings` coverage in all 16 languages, `DiguesTypography` / Dynamic Type, `internal` access in app target, and `Shared/` cross-platform safety.
- **Code health & security cross-check**: dead code, unused state/helpers, duplicated parsers or logic across `Digues/` and `Shared/` (`DiguesMac/` is frozen), plus an independent security pass over the critical surfaces above.

### Required report format from each reviewer

- **Critical / High** (blockers before TestFlight)
- **Medium**
- **Low / Nit**
- **Uncommitted working tree findings** (clearly separated)
- **Feature-by-feature verdict** (short status per feature since `<last-tf>`)
- Exact `file:line`, commit SHA (or `[uncommitted]`), concrete failure or exploit path, and brief recommended fix.

## 3. Phase 2: Parent verification and decision handoff

1. Read both reports and **verify every Critical/High finding directly** in the code (and binaries where relevant). Resolve any disagreement between the two reviewers with direct evidence.
2. Present a concise `$resum` report (Hold vs Ready, grouped by severity) and use the host question tool to collect decisions on scope, trade-offs, and whether to work in a clean worktree.

## 4. Phase 3: Fixes, validation and second independent re-review

1. Create a clean worktree branched off `origin/main` (under `/Volumes/development/worktrees/`) so other active sessions are untouched.
2. Apply the approved fixes and add focused Swift Testing regression tests.
3. Run full iOS validation in the worktree (`Digues Mac` is frozen):
   - iOS `build-for-testing` (`Digues`, iOS Simulator)
   - `xcrun swift-format lint --recursive Digues DiguesTests Shared`
   - `python3 scripts/check-strings.py` (only after the iOS build; reads `build/dd` and preserves Mac keys)
   - targeted/full iOS tests
4. Launch **two fresh, independent read-only re-reviewers** (using the `neon` and `fable` routes from `models`) on the fix diff and validation results, without sharing earlier reviewers' conclusions. Verify and fix any remaining catches, then re-run validation.

## 5. Phase 4: Release notes, version bump and merge

1. Draft short, informal English release notes covering everything in `<last-tf>..HEAD` plus fixes, following the `unslop` skill (human tone, concrete wording, no marketing filler, no other messenger names, no trailing periods).
2. Request explicit confirmation in chat (one standalone git command per step) before running history or publish operations:
   - Commit the fixes (`fix: pre-TestFlight ...`).
   - Bump `MARKETING_VERSION` (minor for new features, patch for fixes) and `CURRENT_PROJECT_VERSION` (+1) in `Digues.xcodeproj/project.pbxproj` (`chore: prepare iOS <version> (<build>) for TestFlight`).
   - Push the branch and fast-forward `origin/main` from the clean worktree when the main checkout has uncommitted work from another session.
