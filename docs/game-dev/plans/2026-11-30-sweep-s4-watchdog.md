# S4 watchdog (refreshed 2026-11-30): tracked from birth, dies with its lane, anchored gate exemption Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A unit watchdog or merge watchdog never outlives its lane: it never signals once its parent is
gone, and it names itself in `lanes/K/wpid` the moment it starts (#63 item 1). The idle check's gate
exemption counts only a segment that *runs* `studio-test|run|setup|gate`, not any mention of one (#63
item 2). Item 4 gets its pinning test. Item 5 is closed by the coverage these tests add.

**Architecture:** One helper block in O (`wd_init`, `wd_parent_ok`, `wd_check`, `wd_hook`, `wd_end`)
serves both watchdogs: run_unit's in O and `merge_wait`'s in L (L is only ever loaded by O on that path).
`lanes_end_sessions` keeps an inline TERM half, since T sources L alone to test it. The anchored exemption
is inline awk in `open_calls`: a quote-aware segment split, then a wrapper-skipping word scan.

**Tech Stack:** POSIX sh (dash-clean), awk (macOS one-true-awk).

**Spec:** `docs/game-dev/specs/2026-10-21-backlog-sweep.md` §7 (on `integration/backlog-2026-10-21`), as
scheduled by `docs/game-dev/specs/2026-11-30-issue-sweep.md` §5 chain F. This plan refreshes
`docs/game-dev/plans/2026-10-21-sweep-s4-watchdog.md` (same branch) against main 7aaa68a; its
"Falsified assumptions" table still holds and is not repeated, except where a row changed (below).

**Branch / worktree:** `fix/watchdog-lifecycle` off `origin/docs/issue-sweep-2026-11-30` (80e240a),
worktree `/Users/xin/game-dev/proj/omega-ai-watchdog` (`$W`). PR base `main`, body says "Part of #63"
(item 3 is chain A's S3).

Paths: `O` = `studios/game-dev/bin/studio-overnight`, `L` = `studios/game-dev/bin/overnight-lanes.sh`,
`OT` = `tests/overnight_test.sh`, `T` = `tests/overnight_lanes_test.sh`. Line numbers are as of 80e240a.

## What changed since the 2026-10-21 plan

- #106 made run_unit's deadline absolute: the watchdog's end is `max(start + 1, UNIT_DEADLINE)`
  (O:1915), not `now + _secs`. The new body keeps that line unchanged.
- The preflight seam loop (O:833) now also covers NOTIFY and TOOLS seconds; WD_POLL joins it.
- open_calls is at O:1597-1655 (gate rule O:1651, `val()` O:1600-1606); live_gates O:1727; run_unit
  O:1875 (watchdog O:1902-1941, teardown O:1953-1954); end_session O:2225-2226. L: merge_wait
  L:599-633, lanes_end_sessions L:1249-1270, lane_exit L:1066-1072.
- Floors are still minimums (no `--update-floors`): raise the OT and T rows by hand to the new counts.
- There is now a heartbeat subshell (`hbpid`). It already exits when its session is gone
  (`kill -0 "$CPID" || exit 0` each tick), so it is out of scope.
- S3 (chain A, PR stacked on #119) edits open_calls' comment and adds a `denials` mode. It does not touch
  the gate rule line or `val()`. Disjoint hunks; the later lander rebases.

## Global Constraints

- POSIX sh only, clean under dash: no `local`, no `$BASHPID`. Function variables carry a prefix
  (`_wd_`, `_mw_`, `_es_`).
- The open_calls awk program sits in sh single quotes: a single quote in it is `"\047"`, and **no
  apostrophe in any comment** of that block. No `{n}` regex intervals.
- With no seam set, argv, report lines, status lines and endings are byte for byte as before.
- Seams are whole seconds ≥ 1, else a preflight refusal: `STUDIO_OVERNIGHT_IDLE_POLL_SECONDS` (default 30)
  caps the unit watchdog's nap, idle check on or off; `STUDIO_OVERNIGHT_WD_POLL_SECONDS` (default 30)
  caps `merge_wait`'s.
- Liveness: the parent is alive iff `kill -0 $WD_PP0` succeeds **and** `ps -o ppid= -p $WD_ME` is empty or
  equals `WD_PP0`. A failed ps read counts as alive (the cap must not fail open). Parent gone ⇒ exit 0,
  signal nothing, drop `LDIR/wpid` when it names this watchdog.
- Test runs: `cd $W && TEST_JOBS=2 TEST_SUITES="<suites>" sh tests/run_all.sh`; single tests with
  `TESTS_ONLY="<names>" sh tests/<suite>.sh` (then `dash`). Never Godot, never the full suite.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **A zombie parent** passes `kill -0`; only the ppid half catches it. T `test_lanes_merge_wait_watchdog_reparent`
   SIGSTOPs the runner so the killed lane stays an unreaped zombie.
2. **A stale `wpid` after a self-exit** could make the runner TERM a reused pid later. The same T test asserts
   `lanes/K/wpid` is gone after the self-exit.
3. **ps fails.** OT `test_overnight_watchdog_ps_failure_keeps_cap`: a `ps` shim fails `-o ppid=` reads; the
   unit still ends `timed out`.
4. **Quotes, escapes, substitutions in the exemption split:** `;` inside single quotes, `\"` inside double
   quotes, a JSON `\n` separator, `bash -c '…'`, `"$(…)"` and backticks (a gate call; inside single quotes
   not). Fixture rows N5, N6, N8, E6, E7, E10-E12.
5. **`val()` decoding newlines** must not change list/denied output: `test_overnight_open_calls` and
   `test_overnight_denied_scan` stay green unchanged, and the anchored test asserts a multi-line command
   lists as one line.

## Tasks

Order 1 → 2 (2 uses 1's helpers) → 3 → 4 → 5.

### Task 1: Watchdog helpers and run_unit's watchdog (O) — risky

**Files:** O help (after IDLE_POLL, O:619-620), a helper block above `start_session` (before the comment at
O:1835), the watchdog (O:1902-1941), teardown O:1953, end_session O:2226. OT: help list (OT:347), new tests
near the idle helpers (after OT:3720), rulings, run_tests. T: one new test after `test_lanes_lane_kill9`
(T:1324-1356), its ruling, run_tests.

**Interfaces (produced):** `wd_init` (sets `WD_ME`, `WD_PP0`; under a lane writes `LDIR/wpid` atomically via
`wpid.$WD_ME` + `mv -f`; runs `wd_hook start`), `wd_parent_ok` (0 alive / 1 gone), `wd_check` (returns if
alive, else drops its own `LDIR/wpid` and `exit 0`), `wd_hook AT` (evals `STUDIO_OVERNIGHT_WD_HOOK` with
`_wd_at` = `start|deadline`), `wd_end PID` (parent side: `kill -TERM`, `pkill -TERM -P`, `wait`; empty PID
no-op). Seams in help: `STUDIO_OVERNIGHT_WD_HOOK` and `STUDIO_OVERNIGHT_WPID_HOOK` (evaluated in run_unit
after the fork, before the parent's `LDIR/wpid` write).

Helper bodies: as in the 2026-10-21 plan's Task 1 "Helpers" block (own pid via
`$(exec sh -c 'echo $PPID')`; `WD_PP0` = its ppid read; `WD_PP0 = 1` means gone).

Watchdog body order: trap → `_end` (unchanged #106 line) → `wd_init` → loop { nap = min(left, _poll) idle on
or off; `wd_check`; idle logic unchanged } → `wd_hook deadline` → claim → `wd_check` → TERM → grace sleep →
`wd_check` → KILL. After the fork: `WPID=$!`, the WPID hook, then the parent's existing write. Teardown and
end_session use `wd_end`. Comment block: drop "With the idle check off … naps once, to the deadline".

- [ ] **Step 1: failing tests** (bodies as in the 2026-10-21 plan, with the current helpers):
  `test_overnight_watchdog_exits_when_reparented` and `test_overnight_watchdog_idle_off_still_polls`
  (shared `wd_reparent_case`; kill -9 the runner, the watchdog is gone within the 60 s guard, never
  reached `deadline`, the session was not signalled); `test_overnight_watchdog_rechecks_before_kill`
  (`wd_hook_on 1` kills the parent at `deadline`; no TERM reaches the session);
  `test_overnight_teardown_ends_nap` (poll 600 s, `bg_end 120`; a regression pin, green at baseline);
  `test_overnight_watchdog_ps_failure_keeps_cap`; help names `STUDIO_OVERNIGHT_WD_HOOK — test hook`,
  `STUDIO_OVERNIGHT_WPID_HOOK — test hook`; T `test_lanes_watchdog_writes_own_wpid` (the runner's write is
  held by the WPID hook; `lanes/K/wpid` already names a child of the lane; after release the story lands,
  wpid and `wpid.*` are gone). Check first that `RPID` from `start_bg` is the watchdog's birth parent
  (`own_group` execs perl, which execs sh; the subshell itself may stay as a parent). If not, the case
  reads the runner pid from the lock instead.
- [ ] **Step 2:** run them, expect FAIL for reparented, idle_off, rechecks, help, writes_own_wpid.
- [ ] **Step 3:** implement.
- [ ] **Step 4:** run them plus neighbours under sh and dash: OT `test_overnight_timeout
  test_overnight_kill_after_grace test_overnight_idle_stall test_overnight_idle_spares_gate_call
  test_overnight_idle_off_and_refusals test_overnight_idle_default_seams test_overnight_sighup
  test_overnight_deadline_small_session`; T `test_lanes_lane_kill9 test_lanes_end_sessions_spaced_path`.
- [ ] **Step 5:** commit `fix(overnight): unit watchdog tracks itself from birth and dies with its parent (#63)`.

### Task 2: merge_wait's watchdog and the lanes_end_sessions TERM half (L) — risky

**Files:** L merge_wait (L:599-633), lanes_end_sessions (L:1266-1270) and their comments; O help and the
preflight loop (O:833); OT help list and `test_overnight_idle_off_and_refusals` (OT:3762-3776); T new test
after `test_lanes_direct_merge_timeout_term_ignored`, ruling, run_tests.

**Interfaces:** consumes Task 1's helpers. Produces seam `STUDIO_OVERNIGHT_WD_POLL_SECONDS` (default 30),
refused as `STUDIO_OVERNIGHT_WD_POLL_SECONDS must be a whole number of seconds (1 or more), got <v>`.

Body: as in the 2026-10-21 plan's Task 2 (`wd_init`; naps ≤ `_mw_poll`; `wd_check` after each nap, before
TERM and before KILL). `kill "$_mw_w"; wait "$_mw_w"` → `wd_end "$_mw_w"`. In lanes_end_sessions,
`kill "$_es_w"` → `{ kill -TERM "$_es_w"; pkill -TERM -P "$_es_w"; } 2>/dev/null` (no wait: not its child).

- [ ] **Step 1: failing tests:** T `test_lanes_merge_wait_watchdog_reparent` (as in the old plan: SIGSTOP the
  runner, kill -9 the lane, the merge watchdog exits within 60 s and removes its wpid, CONT, the story reads
  `stopped: lane crashed (137)`); OT refusal case `zero merge poll seam`; help name.
- [ ] **Step 2:** expect FAIL. **Step 3:** implement. **Step 4:** PASS under sh and dash with T
  `test_lanes_direct_merge_timeout test_lanes_direct_merge_timeout_term_ignored test_lanes_lane_kill9
  test_lanes_end_sessions_spaced_path`.
- [ ] **Step 5:** commit `fix(overnight): merge watchdog polls its lane; lane teardown ends the watchdog's sleep (#63)`.

### Task 3: anchored gate exemption in open_calls — risky

**Files:** O `val()` (O:1604: decode `\n`/`\t` to real characters), five awk functions before `gone()`
(`unq`, `words`, `sub_end`, `gate_cmd`, `gate_seg` — code as in the 2026-10-21 plan's Task 3), gate rule
O:1651 → `if (gate_cmd(cfull[i], 0))`, comment O:1591-1592. Create `tests/fixtures/overnight-open-gate.jsonl`
(the 20 rows E1-E12, N1-N8 of the old plan). OT `test_overnight_idle_exemption_anchored` after
`test_overnight_open_calls`, ruling `out (static)`, run_tests.

- [ ] **Step 1:** the test (20 rows + row count + one-line listing = 22 assertions).
- [ ] **Step 2:** FAIL on N1-N8. **Step 3:** implement. **Step 4:** PASS under sh and dash with
  `test_overnight_open_calls test_overnight_denied_scan test_overnight_permission_route_ending
  test_overnight_idle_spares_gate_call test_overnight_idle_stall test_overnight_stall_holds_with_until_command`.
- [ ] **Step 5:** commit `fix(overnight): idle gate exemption counts only a command that runs a gate verb (#63)`.

### Task 4: item 4 pin (dead or reused gate registration) — mechanical

OT stub action `reusedgate` (a live `sleep 300` registered as a gate; pid in `$CALLS/reused.pid`). New test
`test_overnight_idle_dead_gate_registration`: the spare3 case moved verbatim out of
`test_overnight_idle_spares_gate_call`, plus a spare4 case with `reusedgate` asserting `stalled`. Ruling
`in (d)` like its neighbour (same idle 3 s / poll 1 s window) and TESTS_EXCLUSIVE. Expect PASS at once
(pins existing `live_gates`). Commit `test(overnight): pin dead and reused gate registrations (#63 item 4)`.

### Task 5: docs, affected suites, floors

- [ ] Docs in step: README / overnight docs that describe the idle exemption or the watchdog (grep
  `studio-(test|run|setup|gate)`, `idle`, `wpid` under `studios/game-dev` and `docs/game-dev/*.md`), and a
  PROGRESS.md entry the way #106/#107 did.
- [ ] `sh tests/run_affected.sh --base origin/main --list`; run that list (expected `overnight_test`,
  `overnight_lanes_test`, plus closure suites) plus `harness_test` with `TEST_JOBS=2` under sh, then
  `TEST_SH=dash`.
- [ ] Raise the `overnight_test` and `overnight_lanes_test` floors to the new counts; commit
  `test(floors): S4 overnight counts`.

## Self-review

- Spec §7.1 rules 1-6 → Task 1 (rules 1-5 run_unit, 6 teardown) and Task 2 (merge_wait, lanes_end_sessions).
  §7.2 → Task 3. §7.3 → Task 4. §7.4 → no code; the PR body says the new idle tests close the coverage gap.
- Falsified assumptions from the old plan still hold at 80e240a: #1 (own pid via `exec sh -c`), #2 (the wpid
  test lives in T), #3 (a new fixture file), #4 (spare3 exists, now OT:3755-3760), #5 (`val()` flattens
  newlines, O:1604), #6 (end_session also kills WPID, O:2226), #8 (lanes_end_sessions inline).
