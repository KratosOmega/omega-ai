# S6 execute, refreshed: a default-branch run reviews its own commits (#14) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A run made in place on the default branch records the commit it started from (a `base-commit <sha>` ledger line) and uses it as `<merge-base>` in execute §4a and §5 and in the review skill's scope, so the final review, the verify-prior-fixes list and the production-bug test cover the run's own commits, not an empty range (#14).

**Architecture:** Skill text only. This refreshes `docs/game-dev/plans/2026-10-21-sweep-s6-execute.md` (on `integration/backlog-2026-10-21`, line numbers at 1cfca7f) against `fix/default-branch-base` (stacked on `fix/final-base-field`, ee85498). Its tasks, test bodies, Review Focus and falsified-assumption table stand as written there, with these refreshes:
- Line numbers: X §0 (c) base record :250-256, the missing-`base` resume paragraph :258-263, `Operator messages are recorded after this step` :264, "The base" :272-278, §4a rule 3 :518, §5 step 2 :551, §5 step 3 :561-562; R scope :75-79, verify-prior-fixes :100; ST `section_count` :816, `test_execute_task_brief_rewritten` :945, `run_tests` :1014; plan-2 doc :3021 and :3025.
- **Shell form.** Since #106 the (c) base record is "three separate calls, in order, each only when the one before succeeded" (the worktree shell-form rule: one plain command per call, no `$VAR` in a git command). The new record keeps that form instead of the old plan's single `&&` line: `git rev-parse HEAD` first (before any ledger write), then `studio-state ledger "base <noted branch>"`, `studio-state ledger "base-commit <that sha>"` with the sha written out, `git add .studio/ledger`, `git commit -m "chore(studio): ledger"` — five separate calls. The rebuild writes `studio-state ledger "base-commit <sha>"`, `git add .studio/ledger`, `git commit -m "chore(studio): ledger"` — three calls. The test literals follow (`capture the sha with `git rev-parse HEAD` before that commit`; `five separate calls`).
- Task 5 (#6's Plan 2 doc errors) is kept as the old plan has it; it does not close #6 (§2 of the sweep spec: #6 stays with the user).
- No floors change (minimums until S2 lands).

**Tech Stack:** Markdown skills; POSIX sh text tests (`tests/studio_test.sh`).

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §5 (chain D) and, for the design, `docs/game-dev/specs/2026-10-21-backlog-sweep.md` §9 (`git show origin/integration/backlog-2026-10-21:docs/game-dev/specs/2026-10-21-backlog-sweep.md`).

Paths: `X` = `studios/game-dev/skills/execute/SKILL.md`, `R` = `studios/game-dev/skills/review/SKILL.md`, `ST` = `tests/studio_test.sh`.

## Global Constraints

- A run not in place on the default branch never writes or reads `base-commit`; its `<merge-base>` stays `git merge-base <base> HEAD`.
- Ledger line: `- <date> base-commit <40 or 64 hex>`; one per run; the last one wins.
- Every asserted literal sits on one line of the skill text; no `**` inside a pinned phrase.
- Keep pinned literals: `ledger "base` (ST :288), `studio-state ledger "base origin/<Target>"` (ST :626), `main checkout's current branch` (pointer_skills_execute_test :23), and exactly two `(see §8, Operator messages)` in X §0 (ST :838).
- Suites: `studio_test pointer_skills_execute_test` (+ whatever `run_affected --list` adds for X/R), `TEST_JOBS=3`.

## Review Focus

As the old plan: rewritten history (stop with `base-commit <sha> is not an ancestor of HEAD — fix the ledger line or restart`, never review an empty range); lane and new-branch runs get no `base-commit` (none before X's `**Isolation.**`); a resume left in the feature worktree rebuilds nothing (the in-place condition appears exactly twice in §0); an adopted story resumed in place writes fallback 2 `after `studio-adopt sync` reports`; a future loose ledger reader is caught by T4's scan.

---

### Task 1: §0 (c) records `base-commit`; a resume rebuilds it
- [ ] ST `test_execute_default_branch_records_base_commit`, `test_execute_resume_rebuilds_base_commit` (old plan T1 bodies, with the shell-form literals above); fail; edit X; pass with whole ST and `pointer_skills_execute_test`; commit `docs(#14): execute records base-commit for a run in place on the default branch`.

### Task 2: "The base" defines `<merge-base>`; §4a and §5 use it
- [ ] ST `test_execute_merge_base_uses_base_commit` (old plan T2); fail; edit X :272-278, :518, :551 (leave :125, the lane line); pass; commit `docs(#14): <merge-base> is the base-commit sha in place on the default branch`.

### Task 3: the review skill's scope uses the same rule
- [ ] ST `test_review_scope_uses_base_commit` (old plan T3); fail; edit R :75-79 and :100; pass; commit `docs(#14): review scope starts at the base-commit sha in place on the default branch`.

### Task 4: no `bin/`/`hooks/` pattern matches a `base-commit` line
- [ ] ST `nr_scan` and `test_no_reader_matches_base_commit` (old plan T4, in full); pass at once (a contract); the loose/strict controls prove it can fail; commit `test(#14): no runner or hook pattern matches a base-commit ledger line`.

### Task 5: #6 — the Plan 2 plan's Task 16 doc errors
- [ ] `skills 12` → `skills 11` at :3021; Step 3 checked at :3025 with "Done 2026-09-16 (PROGRESS.md)"; commit `docs: Plan 2 Task 16 — Step 3 done, the doctor counts 11 skills (#6)`.

### Task 6: docs and suites
- [ ] PROGRESS entry; `TEST_JOBS=3 TEST_SUITES="studio_test pointer_skills_execute_test <added>" sh tests/run_all.sh` green; PR into `fix/final-base-field`, `Fixes #14`.
