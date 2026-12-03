# S5 stop repair (refreshed 2026-11-30): a task unit's non-human Stop gets one debug-repair unit before it holds — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** under a lane, a task unit's new feature-side `Stop:` that names no human-owned category
(`taste`, `scope`, `perm`, `env`, `human`) and is not a fixed-text stop gets up to `stop_repairs`
debug-repair units (`/game-dev:execute --debug-repair`, `model_repair`), each followed by the unit loop
again. The story holds only when the repair fails or the cap is used. The skills require a category on
every Stop; the plan sweep rewrites "stop if X" clauses. (#69 items 2-4; item 1 is done: d99a31e.)

**Architecture, spec, tech stack:** unchanged from the original plan,
`git show origin/integration/backlog-2026-10-21:docs/game-dev/plans/2026-10-21-sweep-s5-stop-repair.md`
("the 2026-10-21 plan" below), which implements
`git show origin/integration/backlog-2026-10-21:docs/game-dev/specs/2026-10-21-backlog-sweep.md` §8.
The code blocks there (`stop_repairable`, `stop_repair`, the two-arm `story_gate_loop`, the table test,
`sr_norm`, the categories contract) are used as written, with the deltas below.

**What changed since 1cfca7f (this refresh):**
- Base: branch `fix/stop-repair`, stacked on `fix/task-progress-checkpoint` (P2, #114), off
  `docs/issue-sweep-2026-11-30` (main 7aaa68a). It lands as its own PR to main: no integration branch
  (sweep spec 2026-11-30 §5), so Task 7's merge-from-integration and golden re-check against
  integration go; S1-S4/S6 are not in yet, so their merge notes become "the later lander rebases".
- #69 item 1 is dropped (done). The PR body says `Fixes #69` (items 2-4 close it).
- Floors in `tests/run_all.sh` are not raised (S2 sets exact floors last, sweep spec §5).
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` only.
- PROGRESS.md gets an entry (the sweep's builders keep docs in step; no controller-written entry).
- Fixed-text Stop prefixes grew with #106: add `gate repair out of time — `, `land repair out of
  time — `, `sync repair out of time — ` (repair units' `Stop: <kind> repair out of time — …`) and
  `push rejected — ` (§8's push rule). Use `gate timed out` (no dash) as the prefix, since §0 writes
  `Stop: gate timed out` alone in one place.
- The verify-prior-fixes regex now has `suite` (#106): it becomes
  `fix\((T[0-9]+|final|gate|stop|review|suite|B[0-9]+)\)` in execute §5 step 2 and review SKILL:102,
  and the two `tests/studio_test.sh` greps (:803, :810) follow.
- P2 interplay (keep intact): `partial` / `max_units_per_task` count only task labels (`T<n>`,
  `T<n>-retry`); a `debug-repair` row never counts toward them. `story_units`' Stop branch now also
  calls `carry_hold` (#106 ruling 7): keep it; the `STOP_LABEL` assignment goes beside it.

## Anchors at this base (P2 head)

`O` = `studios/game-dev/bin/studio-overnight`, `L` = `studios/game-dev/bin/overnight-lanes.sh`,
`T` = `tests/overnight_lanes_test.sh`, `OT` = `tests/overnight_test.sh`, `X` = execute SKILL.md,
`PL` = plan SKILL.md, `R` = review SKILL.md, `ST` = `tests/studio_test.sh`, `AT` = `tests/studio_adopt_test.sh`.

| What | 1cfca7f | now |
|---|---|---|
| `model_for` repair kinds | O:225 | O:235 |
| `gate_repairs` help / cfg | O:444-446 / O:665 | O:517-519 / O:822 |
| `holdable` isolated list | O:936-937 | O:1451 (`no finish on` from P2 is there) |
| `run_unit` `UNIT_DENY_NOTE=""` | O:1347 | O:1887 |
| `story_units` Stop branch | O:1612 | O:2355-2358 |
| `gate_repair` | L:721-747 | L:785-812 |
| `story_gate_loop` / `run_story` / `_rs_rep=0` | L:1095 / 1108 / 1130 | L:1169 / 1190 / 1204 |
| `story_units_table` regex | L:1359 | L:1436 |
| studio-adopt live states | :697 | :699 |
| mirror.py `STATUS` | :14-16 | :14-16 |
| Multica README in_progress row | :225 | :237 |
| overnight-events.md story_state | :99 | :109 |
| X mode list / Every stop / Operator messages §9 §11 line | :328 / :804 / :850 | :348-352 / :1035 / :1093 |
| X engine hard stops `Stop: <the printed message>` | :716, :902, :981 | :888, :1149, :1237 |
| X §10 `Stop: <reason>` | :924 | :1171 |
| X §5 step 2 regex / R regex | :507 / R:102 | :560 / R:102 |
| ST literals | :257, :452, :570 | :285, :480, :654 |
| T stub kind case / gaterepair arm / gate_calls / story_rows | :158 / :337 / — | :193 / :391 / :1786 / :1790 |
| T `test_lanes_adopt_round_trip` | :3389 | :4286 |
| T TESTS_EXCLUSIVE / TESTS_REAL_CLOCK | :4842 / :4853 | :5836 / :5847 |

## Global Constraints, Review Focus

As in the 2026-10-21 plan (POSIX sh, dash-clean; `cfg stop_repairs 1 0 3 int` after `cfg gate_repairs`;
`STOP_HUMAN_CATS="taste scope perm env human"` in L; `Stop: [<category>] <reason>`; label
`debug-repair`; `STUDIO_REPAIR=stop:<label>`; `Repair: stop — <root cause>; <fix>`; endings
`debug repair made no progress|timed out (session_minutes N)|stalled… — after <reason>`; never a repair
of a repair; `STOP_LABEL` reset on every launch; stage `execute` only; single-plan runs unchanged),
plus the fixed-text additions above. Review Focus 1-5 unchanged; add:
6. A `partial` T2 unit followed by a T2 Stop that gets repaired: the T2 retry after the repair still
   counts toward `max_units_per_task` from units.tsv (the debug-repair row does not). Pinned by
   `test_lanes_stop_repair_then_lands`' rows.

## Tasks

Task 1-7 as in the 2026-10-21 plan, at the anchors above, with these deltas:
- **Task 1:** the golden is written on this base (P2 head) before any runner change.
- **Task 3:** `stop_repairable`'s condition 7 list adds the four prefixes above; the table test adds
  `gate repair out of time — x`, `push rejected — x` and `gate timed out` as `no` rows.
- **Task 4:** the Stop branch becomes
  `row …stop; [ "$_stage" != execute ] || STOP_LABEL="$_base"; ENDING=…; [ "$SIG" != "$_before" ] || carry_hold "$_base"; return 0`.
  Audit: any other existing test whose scenario writes an uncategorised task-unit Stop with a
  worktree under a lane gets `[human]`, recorded in the PR body.
- **Task 6:** the regex literal includes `suite`; the ST greps at :803 and :810 change with it.
- **Task 7:** no integration merge. Run the affected suites
  (`overnight_lanes_test overnight_test studio_test studio_adopt_test overnight_progress_test harness_test
  pointer_skills_execute_test pointer_skills_route_test`) with `TEST_JOBS=3`, plus the Multica suite.
  No floors change. PROGRESS entry, then commit.
