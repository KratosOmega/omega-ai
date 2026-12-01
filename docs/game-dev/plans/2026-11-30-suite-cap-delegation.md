# A whole suite that outgrew the gate cap (#112) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (inline). Steps use checkbox (`- [ ]`) syntax.

**Goal:** a bare `studio-test` no longer burns a 60-min gate run it cannot finish: it delegates to the
project's sharded `gate_command` when the project says that covers the tests, and otherwise stops before it
starts, with an actionable line, when its learned median does not fit the run's cap.

**Architecture:** `gate-times.sh` gains `gate_median`; `studio-test` reads `gate_covers_tests` and
`gate_command` with the shared resolver (`studio_cfg_by`, tree → `$STUDIO_START_DIR` → state root) and
either runs `studio-setup gate` (exit codes mapped back to studio-test's) or applies the early stop. The
runner's preflight validates the new key and names it in the `gate run cap` warning. Skill and docs follow.

**Tech Stack:** POSIX sh (sh and dash), `tests/assert.sh`.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §4.3 (approved).

## Global Constraints

- `gate_covers_tests`: project config, bool, default false; `true`/`false` bare or quoted.
- Delegation only for a bare `studio-test` (no arguments). Exit codes: pass 0, fail 1, cap 124; 129/130/143
  pass through (a signal); any other non-zero is 1 (2/3/4 keep their adapter meaning only for the adapter).
- Early stop: only inside a unit (`STUDIO_UNIT_TAG` set), only with a cap (`STUDIO_GATE_MINUTES` > 0;
  the flat cap: the learned cap is at least 4 × the median, so it never binds first), only without delegation; fires when
  median × 1.2 > cap. Exit 124, one line, nothing launched, no gate.times row.
- The early-stop line starts `gate: ` and contains `— stopped` (execute §0's existing 124 rule quotes it)
  and ends `set gate_covers_tests, or run the suite in shards`.
- Never more holds: the median (not the max) decides, fewer than 5 rows decides nothing.
- Run only affected suites, `TEST_JOBS=3`.

## Review Focus

1. `gate_covers_tests: true` but no `gate_command` → never a silent green: studio-test runs the suite itself
   with a warning line; the preflight refuses it. (Task 2, Task 3)
2. A `gate_command` that itself runs a bare `studio-test` → no recursion (`STUDIO_TEST_DELEGATED=1` makes
   the inner one run the adapter). (Task 2)
3. A `gate_command` that exits 2 or 3 → studio-test exits 1, never 2/3 (execute reads 2 as "no Godot"). (Task 2)
4. A human session (no unit tag) with a slow history → runs as before, no early stop. (Task 2)
5. A history with 4 rows, or rc≠0 / short-lane rows → no early stop (gate_times_holds' filter). (Task 1, Task 2)

---

### Task 1: `gate_median`

**Files:** Modify `studios/game-dev/bin/gate-times.sh`; Test `tests/gate_times_test.sh`.

**Interfaces — Produces:** `gate_median FILE WHO` → prints the nearest-rank median (the ceil(N/2)-th
smallest) of the newest 50 `gate_times_holds` rows in seconds, and the row count after a space
(`<median> <n>`); prints nothing with fewer than 5 rows. `gate_learned_cap` uses it.

- [ ] Test `test_gate_median`: 4 rows → empty; rows 100 300 200 500 400 → `300 5`; 60 rows (1..60 × 10)
  → median of the newest 50 (rows 11..60 → 350) `350 50`; an rc-1 row and a `short` lane row are skipped.
- [ ] Run, see it fail; implement; refactor `gate_learned_cap` onto it; `test_learned_cap_*` stay green.
- [ ] Commit.

### Task 2: studio-test delegation and the early stop

**Files:** Modify `studios/game-dev/bin/studio-test`; Test `tests/toolkit_test.sh`.

**Interfaces — Consumes:** `gate_median`; `studio_cfg_by cfg_token|cfg_field KEY ROOT` (gate-class.sh);
`studio-setup gate`. **Produces:** env `STUDIO_TEST_DELEGATED=1` inside the delegated gate_command.

- [ ] Tests (toolkit, stub Godot, a git project with `.studio/`):
  - `test_test_delegates_to_gate_command`: config `{"gate_covers_tests": true, "gate_command": "echo ran > gc.out; exit 0"}`
    → exit 0, `gc.out` exists, no `test-*.log` (the adapter never ran), a `gate` row and no `studio-test` row
    in gate.times, stderr names `gate_covers_tests`.
  - same with `exit 3` → studio-test exits 1; `exit 124` → 124.
  - `--file a.gd` with the same config → the adapter runs (file run).
  - `gate_covers_tests: false` or unset → the adapter runs.
  - `test_test_delegate_no_gate_command`: `gate_covers_tests: true`, no `gate_command` → the adapter runs,
    stderr `studio-test: gate_covers_tests is set but gate_command is empty — running the suite here`.
  - `test_test_delegate_no_recursion`: gate_command `sh <BIN>/studio-test` → finishes, the adapter ran once.
  - `test_test_early_stop_over_cap`: 5 studio-test rows of 600 s, `STUDIO_UNIT_TAG=u STUDIO_GATE_MINUTES=10`
    → exit 124, stderr `gate: studio-test would run past 10 min (median 10 min of the last 5 passes × 1.2) — stopped before it started: set gate_covers_tests, or run the suite in shards`,
    no test log, row count unchanged. With rows of 400 s (480 ≤ 600) → runs. No unit tag → runs. 4 rows → runs.
    `gate_covers_tests: true` → delegates instead (no early stop).
- [ ] Run, see them fail; implement in studio-test before the bare `exec`: resolve STATE_ROOT
  (`studio-state root`, else the git top), source gate-class.sh and gate-times.sh, delegate or stop.
- [ ] Run the toolkit suite; commit.

### Task 3: preflight — validation and the warning

**Files:** Modify `studios/game-dev/bin/studio-overnight` (help table next to `gate_command`, the
config checks next to `cfg_nobs gate_command`, `gate_room_check`'s warning); Test `tests/overnight_lanes_test.sh`.

- [ ] Tests: extend `test_lanes_gate_cap_warning`: no key → warning ends with
  `; gate_covers_tests is not set: a bare studio-test runs the whole suite in one process`; with
  `{"gate_covers_tests": true, "gate_command": "true"}` → `; gate_covers_tests is set: a bare studio-test runs gate_command`.
  New `test_lanes_gate_covers_tests_checked`: `"maybe"` → refusal `config overnight.gate_covers_tests must be true or false, got maybe`;
  `true` without `gate_command` → refusal `config gate_covers_tests needs gate_command (the command that runs the tests)`.
- [ ] Implement `cfg_bool gate_covers_tests` (sets `GATE_COVERS_TESTS=true|false`); the help row.
- [ ] Run `overnight_lanes` (TEST_JOBS=3); commit.

### Task 4: skill, docs, findings

**Files:** `studios/game-dev/skills/execute/SKILL.md` (§0 gate rule; §7 finish), `tests/studio_test.sh`
(contract), `README.md`, `docs/game-dev/PROGRESS.md`, `docs/game-dev/specs/2026-10-02-studio-test-speed-findings.md`.

- [ ] Contract test `test_execute_suite_cap_stop`: SKILL.md says a `studio-test` 124 whose line says
  `stopped before it started` is a Stop and names `gate_covers_tests`; a whole-suite 124 is never re-run by
  a later unit or a subagent.
- [ ] Skill text; README (studio-test row, gate_covers_tests key); PROGRESS entry; findings re-measure section
  (issue numbers + phoenix `.studio/gate.times` read-only: studio-test pass median, gate rows, the 124 rows;
  option 1 recorded as next step with its trigger). `studio_test` floor rises only if it grew.
- [ ] Run `studio_test gate_times toolkit overnight_lanes`; commit; push; PR to main with `Fixes #112`.
