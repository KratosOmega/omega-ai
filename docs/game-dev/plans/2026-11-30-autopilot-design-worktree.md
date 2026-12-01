# A design worktree holds the story branch (#110) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A story whose branch a design worktree has checked out is seeded as half-done on that branch, and the runner's preflight refuses a story seeded with branch `-` while its Branch is checked out in some worktree.

**Architecture:** Two seams. (1) Text: autopilot SKILL.md step 3's "Not started" bullet checks `git worktree list --porcelain` before `set branch -` and routes such a story to the half-done path, whose step 1 already uses an existing worktree of the branch as it is. (2) Code: `mf_check` in `studios/game-dev/bin/overnight-lanes.sh` (the manifest preflight `start` and `start --dry-run` run) reads the story's pointer `branch:` from the `show` text it already has, and when it is `-` and a live worktree holds `refs/heads/<Branch>`, refuses with the worktree and the fix.

**Tech Stack:** POSIX sh, awk; `tests/assert.sh`; text contracts in `tests/omega_contracts/autopilot_contract.sh` (sourced by `tests/omega_test.sh`).

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §4.5 (approved). Background: #108's spec `docs/game-dev/specs/2026-11-22-multica-handoff-frees-the-session.md` (its non-goal is this issue).

## Global Constraints

- POSIX sh (sh and dash). No new config keys.
- Run only `omega_test` and `overnight_lanes_test` (`TEST_JOBS=3 TEST_SUITES=…`). No full suite, no Godot.
- Never touch the base checkout or `~/.claude-gamedev`.
- The refusal text names the story, the Branch, the worktree path and the fix: `git worktree remove <path>` once it is clean and pushed, or re-seed the story as half-done.

## Review Focus

- A prunable (directory gone) worktree entry still listed by git holds the branch: not a design worktree, so no refusal (git prune fixes it; execute's `studio-state worktree` prints that prefix). Covered: the test removes the directory without `git worktree remove` and expects no refusal.
- A story already seeded half-done (pointer branch = Branch) whose worktree holds it: never refused. Covered.
- A story with pointer `-` and no worktree holding its branch (the normal not-started case): never refused. Covered by every existing lanes test.
- The branch named in the main checkout: still refused by this check (a lane cannot enter it either); the fix text applies.
- A `/` in Branch: matched as the whole ref `refs/heads/<Branch>`, never a prefix.

---

### Task 1: Preflight refuses a not-started story whose Branch a worktree holds

**Files:**
- Modify: `studios/game-dev/bin/overnight-lanes.sh` (`mf_check`, the per-story loop after `_stg` is read, ~line 290)
- Test: `tests/overnight_lanes_test.sh` (new `test_lanes_ready_design_worktree`, next to `test_lanes_ready_adopted_unseeded`)

**Interfaces:**
- Produces: `mf_wt_holder BRANCH` — prints the path of the first live (non-prunable, directory present) worktree of `$START_DIR`'s repository with `refs/heads/BRANCH` checked out; nothing when none.

- [ ] **Step 1: failing test** `test_lanes_ready_design_worktree`:
  - `lanes_fixture rdw integration A:-`; `git -C "$P" worktree add -q --no-track -b A-b "$TMP/design-rdw" origin/main`.
  - `run_lanes start --dry-run "$MFP"` → `assert_eq 2 "$LS_STATUS"`; `assert_contains "$LS_ERR" "A: branch A-b is checked out in $TMP/design-rdw"`; `assert_contains "$LS_ERR" "git worktree remove $TMP/design-rdw"`.
  - Seeded half-done: `STUDIO_STORY=A studio-state set branch A-b` in `$P` → dry run exits 0, no "is checked out in".
  - Back to `-`, then `rm -rf` the worktree directory (prunable entry) → dry run exits 0.
- [ ] **Step 2:** run `TEST_JOBS=3 TEST_SUITES=overnight_lanes_test sh tests/run_all.sh` (or the single function) — fails on the status.
- [ ] **Step 3:** implement `mf_wt_holder` and, in `mf_check`, after the stage case:
  `_mck_pb="$(printf '%s\n' "$_show" | sed -n 's/^branch: //p' | head -n 1)"`; when `_mck_pb` is `-` or empty and `_mck_br` is not `-`, and `mf_wt_holder "$_mck_br"` prints a path → `refuse "$_id: branch $_mck_br is checked out in <path>, but the story is seeded as not started (branch -): its lane cannot enter it — once that worktree is clean and pushed, git worktree remove <path>; or re-seed the story as half-done (/omega:autopilot step 3)"`.
- [ ] **Step 4:** the test passes; the rest of `overnight_lanes_test` stays green.
- [ ] **Step 5:** commit `fix(overnight): preflight refuses a not-started story whose branch another worktree holds (#110)`.

### Task 2: Autopilot seeds such a story half-done on its branch

**Files:**
- Modify: `shared/omega/skills/autopilot/SKILL.md` (step 3 "Not started" bullet ~169; half-done step 1 ~171; readiness checklist ~185 names the new preflight check)
- Test: `tests/omega_contracts/autopilot_contract.sh`
- Docs: `studios/game-dev/README.md` / `docs/game-dev/PROGRESS.md` in step with how #106/#107 did it.

- [ ] **Step 1: failing contract asserts:**
  - `git worktree list --porcelain` appears in the Not started bullet;
  - the text "checked out in a worktree other than the run worktree" and "seed it by the half-done path below";
  - the readiness checklist names "no not-started story whose Branch another worktree has checked out".
- [ ] **Step 2:** `TEST_SUITES=omega_test` fails on them.
- [ ] **Step 3:** edit the skill:
  - Not started: "Before `set branch -`, check `git worktree list --porcelain`: when the row's Branch is checked out in a worktree other than the run worktree (a design worktree made it during design), the story is not *not started*: seed it by the half-done path below with that Branch — step 1 uses that worktree as it is, and step 3's `set branch <Branch>` lets the lane's `studio-state worktree` find it (exit 0). Only otherwise: `set stage plan`, `set branch -`."
  - Half-done step 1: "another checkout" becomes "the main checkout".
  - Readiness list: add the new check.
- [ ] **Step 4:** both suites green.
- [ ] **Step 5:** commit `fix(autopilot): a design worktree's story is seeded half-done on its branch (#110)`.
