# One machine-wide budget for heavy gate work (#115) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (inline). Steps use checkbox (`- [ ]`) syntax.

**Goal:** concurrent overnight runs on one machine share one budget for heavy gate work: a main-lane
gate run takes a machine slot, a windowed series takes every slot, `start` warns about the other live
runs and can cap this run's lanes, and `status` shows how long each live unit waited for the gate.

**Architecture:** `studio-gate` takes a machine slot (`mkdir` lock under
`${STUDIO_MACHINE_DIR:-$HOME/.claude-gamedev/state/machine}/heavy/<i>/`) after its project lane, under a
machine-level reclaim mutex with the lanes' stale rules (dead or non-studio-gate holder). `--windowed`
registers `heavy.wantw/<pid>` and takes every slot. The runner writes `lanes=` and `session_minutes=`
into its registry entry, reads the other live entries at start, and sums `gate.times` waits per unit.

**Tech Stack:** POSIX sh (sh and dash), `tests/assert.sh`, `tests/gate_lanes_fixture.sh`.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §4.4 (approved). Stacked on #112's branch.

## Global Constraints

- Order is always project lane, then machine slot; nothing waits for a project lane while holding a slot
  (the retry and the demote re-run release both first).
- N = project config `heavy_slots` (under `machine`; default 2, 1–8; a bad value reads as 2 in the gate,
  the preflight refuses it). A heavy caller uses slots `0..N-1`.
- Exempt: the short lane, a nested gate (re-entry execs first), who `setup` (studio-setup's own timer
  would count the slot wait), and a gate with no `.studio/` project.
- The run cap's timer starts once both locks are held; the row's `wait s` includes the slot wait.
- `--windowed`: exclusive in the project lane, waits until no slot dir exists, takes `0..N-1`; while it
  waits `heavy.wantw/<pid>` (`<since> <who> <project>`) admits no new heavy holder. Row lane `windowed`.
- Slot holder files: `pid`, `who`, `project`, `since`. Stale: pid dead or not a studio-gate (D10).
- Tests set `STUDIO_MACHINE_DIR` (assert.sh exports one per suite under its TMPDIR; the gate fixture its
  own), so no suite touches `~/.claude-gamedev`.

## Review Focus

1. A gate SIGKILLed while holding slots → the next caller reclaims them (dead pid). (Task 2)
2. A windowed caller that dies while waiting → its `wantw` entry no longer blocks heavy callers. (Task 2)
3. The cap retry and the demote re-run release the slot with the lane, so no slot leaks across a wait. (Task 2)
4. An unreadable or unwritable machine dir → the gate runs anyway (fail open, one stderr line). (Task 2)
5. Two windowed callers → one at a time, neither starves heavy work forever (wantw only while waiting). (Task 2)

---

### Task 1: the machine dir is overridable; suites never touch the real one
- assert.sh exports `STUDIO_MACHINE_DIR` (a per-suite dir under TMPDIR); `lanes_init` sets `$TMP/machine`.

### Task 2: studio-gate machine slots and `--windowed`
**Files:** `studios/game-dev/bin/studio-gate`, `tests/gate_lanes_test.sh`.
- Tests: `test_machine_two_projects_share_one_slot` (heavy_slots 1: project B's suite waits for A's,
  `gate: waiting for a machine slot (… in <A>)`, never overlaps; B's row `wait s` ≥ 1);
  `test_machine_windowed_takes_every_slot` (N 2: windowed waits for the two holders, registers wantw, a
  new heavy caller queues behind it, runs after; row lane `windowed`);
  `test_machine_dead_holder_reclaimed` (a slot dir naming a dead pid, and one naming a live non-gate pid);
  `test_machine_short_lane_untouched` (a short check runs beside a full machine);
  `test_machine_two_heavy_slots_run_together` (the default 2); `test_machine_dir_unwritable_fails_open`;
  the cap retry's load wait holds no slot (added to `test_gate_retry_under_load_passes`).

### Task 3: runner — registry fields, start warning, `--lanes N`, gate wait in status and unit rows
**Files:** `studios/game-dev/bin/studio-overnight`, `overnight-lanes.sh`, `tests/overnight_lanes_test.sh`.
- reg_write adds `session_minutes=`; lanes_run appends `lanes=<L>` (single: 1).
- `machine_runs_warn` in preflight: `warning: other runs live on this machine: <slug> (<root>, lanes <L>,
  session_minutes <S>); … — <sum> lanes live, plus this run's <max_lanes|one per chain>; cap this run
  with --lanes N`.
- `--lanes N` (1–8, manifest mode; passed to the detached child) caps `max_lanes`.
- `unit.tag` beside `unit.now`; `unit_now_line` appends ` · gate wait <m>m` (sum of `wait s` of rows tagged
  with the unit, plus the open `gate.slotwait/<pid>` of that unit); the ended-unit line says
  `mostly waiting for the gate (<w> of <m> min)` for a no-progress unit that waited half its time or more;
  `unit_ended` gets `gate_wait_s`.

### Task 4: skills, docs
- plan + execute skills: a windowed timing or pixel series runs as `studio-gate --windowed <who> -- <cmd>`
  and never polls the load. README, PROGRESS, `overnight-events.md` (`gate_wait_s`), allow rules for the
  windowed Godot forms, help text (`--lanes`, `heavy_slots`).
