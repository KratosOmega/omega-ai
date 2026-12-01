# Real work is progress; a long task continues from its checkpoint (#114) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** an uncapped unit that pushed commits of its own, or moved its task's checkpoint, is `partial`
progress; a new `max_units_per_task` bound holds a task that never finishes; the successor's runner
note carries the checkpoint; the execute skill caps review passes across units; the plan skill sizes
review rounds.

**Architecture:** all runner changes are in `story_units` and its carry-over helpers in
`studios/game-dev/bin/studio-overnight` (shared by single-plan and lanes runs). The bound counts
`partial` rows of units.tsv per task label, like `capped_count` counts capped ones. Skill changes are
text, pinned by pointer tests.

**Tech Stack:** POSIX sh, awk; `tests/assert.sh`.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §4.2. Prior art:
`docs/game-dev/specs/2026-10-26-unit-deadline-and-carryover.md` (#106), whose D2 and C1 ("an uncapped
unit with pushed commits is `noprog`"; "a checkpoint line alone never resets noprog") §4.2 narrows.

## Global Constraints

- POSIX sh (sh and dash); no new files in `bin/`.
- `max_units_per_task`: default 4, range 1–20, validated by `cfg` like `task_timeouts`.
  (Review amendment: default 6; it counts every unit of the task, whatever its outcome.)
- Hold ending: `no finish on <task> after <k> units — checkpoint: …`; added to `holdable`.
- `task_timeouts` keeps its meaning for capped units; a capped unit's `partial` rule is unchanged
  (pushed commits only). Whichever bound is reached first wins; on the same unit the
  `timed out on` ending wins (C2 stays).
- A checkpoint identical to the one the unit started with (whitespace-normalised) is no progress.
- Successor note wording: "done: …; left: …; do not redo" — the runner note leads with the checkpoint.
- Tests: only affected suites, `TEST_JOBS=3`. Floors in `tests/run_all.sh` are not raised (S2 sets exact floors last).

## Review Focus

1. A unit whose checkout changed during the unit (first unit adds the worktree; a worktree removed and
   re-added): the before-checkpoint is read from the ledger at `_su_l0`, as `ckpt_wrote` does — pinned
   by the existing `test_lanes_checkpoint_judged_in_own_checkout` (its unit 2 now reads `partial`).
2. A checkpoint rewritten with only whitespace changes → `noprog` (Task 1 test 2 uses a doubled space).
3. A stalled or orphaned uncapped unit that pushed work → `partial` (spec: uncapped is uncapped);
   not separately tested, follows from the same branch.
4. After a `resume` from a `no finish on` hold, the next partial unit holds again at once (count stays
   ≥ bound) — same as `task_timeouts`; asserted in Task 1 test 3's count check.
5. Multica: the held comment for `no finish on T<n> …` suggests `/say --task T<n>` like `timed out on`.

---

### Task 1: runner — progress, bound, note (TDD)

**Files:**
- Modify: `studios/game-dev/bin/studio-overnight` — `story_units` (~2287), carry-over helpers
  (~2087-2165), `holdable` (~1441), `hold_hint` (~1516), `cfg` block (~813), `--help` (~494).
- Modify: `integrations/multica/bridge/notice.py` (`_TIMED_OUT` also matches `no finish on (T[0-9]+) `).
- Test: `tests/overnight_lanes_test.sh` (beside the #106 block ~3970-4125), `tests/overnight_test.sh`
  (`test_overnight_config_refusals`, `test_help_lists_new_keys`), `integrations/multica/tests/test_notice.py`.

**Interfaces (produces):**
- `ckpt_ledger0` — the ledger lines at `_su_l0` in the new feature checkout (factored out of `ckpt_wrote`).
- `ckpt_moved LABEL` — exit 0 when LABEL's checkpoint after the unit is non-empty and differs
  (whitespace-normalised) from `_su_cpt0` (captured before the unit) or, when the checkout changed,
  from `ckpt_ledger0 | ckpt_awk text LABEL`.
- `partial_count LABEL` — this run's `partial` rows (units.tsv col 7) of LABEL and LABEL-retry.
- `MAX_UNITS_PER_TASK` from `cfg max_units_per_task 4 1 20 int`.
- `carry_note` prints `checkpoint (done: …; left: … — continue from it, do not redo the done steps): <text>; `
  before `uncommitted: …` when `checkpoint_of LABEL` is non-empty (it gains a LABEL argument).

- [ ] **Step 1: failing tests** (lanes): replace `test_lanes_uncapped_early_end_is_noprog` with
  `test_lanes_uncapped_commit_is_partial` (retries 0; `wtcommit fix.gd; pushwt; noop` → row 2
  `partial|0|0`, A lands); add `test_lanes_same_checkpoint_is_noprog` (retries 0; unit 2 `ckpt done A%% left B%% next C; noop`,
  unit 3 the same text with a doubled space → rows `partial|noprog`, `stopped no progress on T2 — checkpoint: done A;  left B; next C`),
  `test_lanes_max_units_per_task_holds` (holds on, `max_units_per_task` 2; two checkpoint-moving noop units →
  `held no finish on T2 after 2 units — checkpoint: done D; left E; next F until`, hint `say A --task T2`, no unit 4),
  `test_lanes_partial_successor_gets_checkpoint` (unit 2 commits, pushes, checkpoints, noop; unit 3 `inbox` →
  `RUNNER NOTE (previous attempt of T2)` and `checkpoint (done: …; left: … — continue from it, do not redo the done steps): done A; left B; next C`).
  overnight_test: `max_units_per_task` 0 and 21 refuse; help lists `max_units_per_task  *4  *1-20`.
  Multica: `no finish on T5 after 4 units — checkpoint: …` → `/say --task T5`.
- [ ] **Step 2:** run them, see them fail.
- [ ] **Step 3:** implement the interfaces above; in `story_units`: capture `_su_cpt0` before the unit;
  outcome: capped → today's rule; uncapped → `partial` (noprog 0) when (commits > 0 and pushed) or
  `ckpt_moved`, else `unit_outcome` (noprog+1). After the row: capped bound first, then
  `[ "$_out" = partial ] && partial_count ≥ MAX_UNITS_PER_TASK` → `no finish on …` ending, then the
  retry branch. `holdable` and `hold_hint` accept `no finish on `.
- [ ] **Step 4:** re-run; fix what the narrowed rule changes in existing tests
  (`test_lanes_checkpoint_judged_in_own_checkout` unit 2 → `partial`), each change justified by §4.2.
- [ ] **Step 5:** commit.

### Task 2: skills — review ceiling and session sizing

**Files:** `studios/game-dev/skills/execute/SKILL.md` §4a rule 4 and §8 Wrap-up;
`studios/game-dev/skills/plan/SKILL.md` "Each task fits the session";
tests `tests/pointer_skills_execute_test.sh`, `tests/pointer_skills_plan_test.sh`.

- [ ] **Step 1: failing pointer tests:** execute — "passes count across units", "review pass <k>" in the
  checkpoint's done; plan — "each expected review pass", "split before the approval stop".
- [ ] **Step 2:** edit the skills: §4a rule 4 — passes count across units (an earlier unit's
  `T<n> Review:` lines and its checkpoint's `review pass <k>`); at 2, no further review: one last fresh
  fix, the rest parked as `Ruling: parked` or a Block, task complete. §8 Wrap-up — the checkpoint's
  done names `review pass <k>` when a review ran. Plan — the sizing sum adds each expected review pass
  (a reviewer dispatch, 20 min, plus a fix round and its re-run) and repeated windowed series; a task
  over the bound is split before the approval stop (`T1a: series A–C`, `T1b: series D–F and verdict`).
- [ ] **Step 3:** run both pointer suites; commit.

### Task 3: docs

README (carry-over bullet), `docs/game-dev/overnight-events.md` (the new hold ending),
`integrations/multica/README.md` (`/say --task` row), PROGRESS entry. Commit.
