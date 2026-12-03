# S2 Test Harness (refresh at 7aaa68a) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Load-flaky tests assert on work or events, not wall time (#78, #76, #32), and the #64 harness follow-ups land. A full run takes a built-in heavy-suite lock, and floors become exact counts kept by `--update-floors`.

**Architecture:** This refreshes `docs/game-dev/plans/2026-10-21-sweep-s2-tests.md` (on `integration/backlog-2026-10-21`, written at 1cfca7f) against main 7aaa68a. Its task bodies, code and test assertions still hold unless a delta below says otherwise. Anchors are re-found with `grep -n` before each edit. The work splits into **two PRs**:
- **S2a** `fix/test-flakes`: the flake fixes and every #64 item except exact floors and the shard rebalance. It says "Fixes #78, #76, #32" and "Part of #64".
- **S2b** `fix/exact-floors`, stacked on S2a: exact floors, `--update-floors`, and the shard rebalance. It says "Fixes #64", and it lands LAST of the 2026-11-30 sweep.

**Tech Stack:** POSIX sh (dash-clean), awk (macOS awk and gawk), perl only where run_all already uses it.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §5 (row "E tests", shared-file rules), which defers to `docs/game-dev/specs/2026-10-21-backlog-sweep.md` §5, §10 (#64 notes) and §11–§12 (on `integration/backlog-2026-10-21`).

## Global Constraints

- POSIX sh, clean under `TEST_SH=dash`. No `local`, no bashisms. Function variables carry a per-function prefix (`_lk_`, `_uf_`, `_ti_`).
- awk: no `{n}` intervals.
- `tests/run_all.sh` must never contain the word "probes" (`tests/hook_test.sh:912`).
- No reinstall, and no write to the base checkout or phoenix.
- Builders run only affected suites, `TEST_JOBS=2` (machine load, 2026-11-30), in a scratch cwd with an explicit `TMPDIR`.
- A2 (old spec): no loosened bound is sold as a flake fix. The one ruled exception is `status_per_story`'s hang guard (60 → 180).
- S2a: floors stay minimums, and a floor is raised only for a suite S2a grew (11-30 spec §5).

## What moved since 1cfca7f (refresh)

| Old anchor | Now (7aaa68a) |
|---|---|
| run_all.sh table heredoc :44-81 | :44-86 (40 suites; new: overnight_cleanup_test, studio_deadline_test, the pointer_skills_* four, …) |
| run_all.sh NOROW note :127 | :132 (`one job, floor 1`) |
| run_all.sh LOGDIR block :116-123 | :121-130; the lock block goes before :121 |
| run_all.sh `checks` :262-283 | :267-288; floor compare :285 |
| run_all.sh traps :324, end :326-334 | :329, :331-341 |
| run_affected.sh execs :174-180 | :170-180 (the `if` at :175) |
| exclusive_scan.awk | unchanged, 32 lines; column-0 `}` at :20 |
| harness_test `_need` run_all header `1,30p` | :492; `gen_scan_fixture2` :249; `run_tests` :505 |
| run_all_test HERMETIC :43, rulings :374-381 | :43, :374-381 (unchanged) |
| run_affected_test `run_tests` :168 | :168 |
| studio-adopt bare `mktemp -d` :19 | :21; `run_tests` of studio_adopt_test :1085 |
| T stub header :84-88 | :85-91 |
| T stub `waitfor`/`waitexist` :294-299 | :347-352 |
| T stub `bggate` pid wait :310 | :362 (a hard `600` ticks, not STUB_WAIT_TICKS) |
| T stub `waitafter` :366-368 | :438-440 |
| T `lanes_fixture` key :568-569 | :658-659; `lf_pre_sum` :669 |
| T `test_lanes_status_per_story` wait :2197 | :2605 |
| T `test_lanes_left_gate_reaped` :2637-2656 | :3151-3170 |
| T `test_stub_waitexist_and_run_token` :4696 | :5639 |
| T `test_fixture_template_failed_build_not_reused` hand key :4781 | :5735 |
| T `TESTS_EXCLUSIVE`/`TESTS_FINAL`/`TESTS_REAL_CLOCK`, `run_tests` | :5796, :5805, :5807, :5825 |
| P `test_progress_scale_with_past_rows` :167-188, ruling :236-237 | :174-195, ruling :241, `TESTS_EXCLUSIVE` :242 |
| install_test `test_install_selftest_sees_the_project_root` :340-354 | :373-387; `inst_env_wait` :424 |
| stub-launchctl `timeout=20` :95 | :95 |

Falsified-assumption deltas:
- **F8 holds.** `gate.times` is `epoch who hold rc wait lane class unit` (studio-gate:637, gate-times.sh). Wait is field 5 and the tag is field 8. The retry's tag is `<run>-<lane>-<k>-A-T1-retry` (studio-overnight:1877-1878).
- **No `probes` at :775.** The guard is hook_test:912.
- **New: "left processes running after it ended; killed them"** on lanes shards p6/p8 (seen by other builders while green). `reap` (run_all.sh:180-185) kills leftovers without naming them. `test_lanes_no_orphans` matches `pgrep -f "$TMP"`, which cannot see a runner started with a relative manifest path (`start docs/runs/demo.md`; RUNNER is a repo path). In scope as harness hygiene (#64 item 6's "0 processes left"): Task A9.

## Review Focus

1. **The lock never takes over an owner it can't check.** That covers no owner file, a legacy `owner:/since:/what:` file, another host, and another user's live pid (`ps`, not `kill -0`). Tests: A2 `…_ownerless_waits`, `…_legacy_owner_waits`, `…_other_host_waits`, `…_takeover_respects_mutex`.
2. **Vacuous lock tests.** A parent full run exports `TEST_NO_LOCK=1`. Every lock test sets `TEST_NO_LOCK=` and asserts a positive effect (the waiting line, the owner file). Fixture runs use their own git repos, never the real repo's lock. Test: A2 `test_run_all_jobs_inherit_no_lock`, `test_run_affected_sets_no_lock` (with TEST_NO_LOCK unset).
3. **A quoted `<<` swallows the rest of a suite in the scan.** Test: A3 `test_exclusive_scan_heredoc_brace` (fixtures l/m/n), and no real suite yields an `H` row.
4. **A stale counts file that looks fresh** (a second edit of an already-modified file). Test: B1 `test_run_all_update_floors_refuses_stale_tree`.
5. **Mode-dependent floor counts** (finals per partition, top-level asserts). Test: B1 `test_run_all_floor_count_mode_independent`.

---

## PR S2a — `fix/test-flakes` (base `main`; branch from `origin/docs/issue-sweep-2026-11-30`)

Each task below names the old plan's task whose steps it runs, with the deltas.

### Task A1: #78, two lanes tests (old Task 5)

**Files:** `tests/overnight_lanes_test.sh` :2605 and :3151-3170.
- [ ] Step 1. Rewrite `test_lanes_left_gate_reaped`: drop `_t0`/`_secs` and the `-lt 60` assertion. Add the old plan's two assertions on `awk '$8 ~ /-A-T1-retry$/ && $4 == 0 { print $5 }' "$P/.studio/gate.times"`: exactly one row, and wait `-lt 30`. Message: `the retry's own gate queued below the 30-second bound (wait $_rw)`, with no "under N s". Red first: point the awk at field 6, then fix it to field 5.
- [ ] Step 2. `test_lanes_status_per_story`: `wait_pid_or_fail "$RPID" 60` → `180`.
- [ ] Step 3. Run `TESTS_ONLY="test_lanes_left_gate_reaped test_lanes_status_per_story"` under sh and dash. `awk -f tests/exclusive_scan.awk tests/overnight_lanes_test.sh | grep left_gate_reaped` prints nothing.
- [ ] Step 4. Commit `test(lanes): …(#78)`.

### Task A2: #76, count spawns (old Task 6)

**Files:** `tests/overnight_progress_test.sh` :174-195, :241-242.
- [ ] Steps as the old Task 6. Delta: the ruling and `TESTS_EXCLUSIVE` lines are :241-242. List `status`'s external commands from one `sh -x` trace. Measure D at 7aaa68a and write both numbers into the test's comment. The red check adds `| cat` to a per-row read in `bin/overnight-progress.sh`, temporarily.
- [ ] Commit `test(progress): …(#76)`.

### Task A3: #32, Multica self-test (old Task 9)

**Files:** `integrations/multica/tests/install_test.sh:373-387`, `integrations/multica/tests/stub-launchctl:95`.
- [ ] As the old Task 9: `OMEGA_MULTICA_SELFTEST_WAIT=30` around both `inst` calls, restored to 10 after. The message includes `(stderr: $(cat "$TMP/err"))`. Stub `timeout=20` → `120`.
- [ ] Run the test, then `integrations/multica/tests/run.sh`, then a stress record: N rounds × 2 concurrent copies (reduced from 4 for machine load; stated in the PR). Commit `test(multica): …(#32)`.

### Task A4: exclusive scan skips heredoc bodies (#64 item 1; old Task 3)

**Files:** `tests/exclusive_scan.awk`; `tests/harness_test.sh` (fixture after `gen_scan_fixture2` :249, test, `run_tests` :505).
- [ ] As the old Task 3, verbatim (the quote-aware `hd_find`, the `H` row, fixtures h/i/j/k/l/m/n). Re-run the "no real suite has an unterminated heredoc" probe on today's suites. Rule any new flag the longer scan raises, in its own suite.
- [ ] Commit `test(harness): …(#64 item 1)`.

### Task A5: studio-adopt temp dir fails closed (#64 item 4; old Task 4)

**Files:** `studios/game-dev/bin/studio-adopt:21`, `tests/studio_adopt_test.sh` (new test, `run_tests` :1085).
- [ ] As the old Task 4. Pick the fixture the seed tests use today. Commit `fix(adopt): …(#64 item 4)`.

### Task A6: lanes stub waits on an epoch deadline (#64 item 7; old Task 7)

**Files:** T stub header :85-91, waits :347-352, :362, :438-440; `test_stub_waitexist_and_run_token` :5639ff.
- [ ] As the old Task 7. Delta: the bggate pid wait (:362) also uses `_sws`. Commit `test(lanes): …(#64 item 7)`.

### Task A7: `lf_key` and fixture edge cases (#64 items 8, 9; old Task 8)

**Files:** T :658-659 (key), new `lf_key` after `lf_pre_sum` :669, :5735 (hand key), new tests, `run_tests` :5825.
- [ ] As the old Task 8. Commit `test(lanes): …(#64 items 8, 9)`.

### Task A8: built-in heavy-suite lock (#64 item 5; old Task 2, without Task 1)

**Files:** `tests/run_all.sh` (header, lock block before LOGDIR :121), `tests/run_affected.sh` (:170-180), `tests/run_all_test.sh`, `tests/run_affected_test.sh`, `tests/harness_test.sh:492` (`_need` gains `TEST_NO_LOCK TEST_LOCK_LABEL RUN_ALL_LOCK_POLL RUN_ALL_LOCK_NOTE`; widen to `1,40p`), README (the two-gates sentence).
- [ ] Delta: Task 1 is not in S2a, so this task adds the helpers Task 2 needs from it:
  - `ufrepo NAME`: a git repo copy of `$SD`'s suites plus the real run_all.sh, with its heredoc body replaced by `$TMP/table`;
  - `ur_ra`, `ur_bg`, `holder`, `wait_out`.
  `fx` keeps today's behaviour. Each fixture table row comes from `trow`, with floor = the listed count.
- [ ] Tests, functions, the README text and the rulings are as in the old Task 2. Commit `test(run_all): …(#64 item 5)`.

### Task A9: name what a job left running; find the p6/p8 leftovers (new)

**Files:** `tests/run_all.sh` `reap` :180-185; `tests/run_all_test.sh` (`test_run_all_finished_job_leaves_nothing` :289); the culprit test(s) in `tests/overnight_lanes_test.sh`.
- [ ] Step 1. Failing test: extend `test_run_all_finished_job_leaves_nothing`. The job's log has `run_all: … left processes running after it ended; killed them`, followed by one `  left: <pid> <ppid> <etime> <args>` line per leftover, which names the fixture's leftover command.
- [ ] Step 2. In `reap`, before the KILL/sweep, list the group's and the job dir's processes with `ps -A -o pid=,ppid=,pgid=,etime=,args=`, filtered by pgid or by the job dir, and append them to the log.
- [ ] Step 3. Find the culprit: run shards 6/8 alone in their own session, and list the group and job-dir processes after the exit. Fix the test that leaves them: it ends what it started, or it waits for the runner to exit. Widen `test_lanes_no_orphans` to the leftover's real argv, so a recurrence is red.
- [ ] Commit `test(run_all): name what a job left running; …(#64)`.

### Task A10: run_affected hubs (#64 item 3; old Task 10)

- [ ] As the old Task 10, on a scratch clone, for `studio-gate`, `godot-cmd.awk` and `overnight-lanes.sh`. Expected result: no gap. Record the result in the PR body (the §10 note).

### Task A11: S2a floors and docs

- [ ] Run the affected suites through run_all (`TEST_JOBS=2 TEST_SUITES=…`), under sh and then dash. For each suite S2a grew, raise its floor to the new count by hand (floors are still minimums in S2a).
- [ ] Docs: README gate paragraph (the lock, `TEST_NO_LOCK`), and a PROGRESS entry the way #107 did one. Commit, push, and open the PR to `main`.

## PR S2b — `fix/exact-floors` (stacked on S2a; PR base `fix/test-flakes`)

### Task B1: exact floors, counts file, `--update-floors` (old Task 1)

**Files:** as the old Task 1, at the new anchors above. `checks` :267-288; the NOROW note :132 (partial runs only); counts setup before LOGDIR; `harness_test:492` `_need` gains `--update-floors`. In `run_all_test.sh`, `fx` writes its own row (replacing it if present), and the hand fixtures get rows. A2's `ufrepo` already exists: reuse it.
- [ ] Every test, function and message is as in the old Task 1. Commit `test(run_all): exact floors, counts file and --update-floors (#64)`.

### Task B2: seed the floors and rebalance shards (old Task 11 + #64 item 10)

- [ ] On the S2b head, run one full `run_all` under sh with `TEST_JOBS=2` and `TEST_LOG_DIR` kept, then `--update-floors`, and commit `test(run_all): exact floors (#64)`. A dash full run is the controller's, at landing. Under this machine's load the builder may seed from per-suite partial runs: `--update-floors` rewrites only the suites listed.
- [ ] Shard rebalance: from the kept `timing.tsv`, pick the lanes (and overnight) shard counts that balance the parallel phase's wall time. Change them only if the gain is more than a minute. The shard change does not move floor counts.
- [ ] PR body: "Land LAST — other open sweep PRs add tests; the controller re-runs `--update-floors` on the final main before merging."
