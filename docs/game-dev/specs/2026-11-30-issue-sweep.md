# Issue sweep 2026-11-30: every open omega-ai issue — Design

Base: main `7aaa68a` (#111 merged). Branch `docs/issue-sweep-2026-11-30`, worktree `../omega-ai-sweep-1130`.
The user asked for every open issue to be handled, the recent ones first, and the fixes landed (merged
to main). **Nothing is installed**: no `install.sh`, no `integrations/multica/install.sh`, and nothing
is pulled into the base checkout `/Users/xin/game-dev/proj/omega-ai`. Overnight runs live there through
the `~/.claude-gamedev` symlinks. The user reinstalls by hand after the Multica runs finish.

## 1. Intent

Live phoenix runs on 2026-11-23 to 12-01 held or stopped stories for reasons that needed no human
decision:
- a deny glob refused harmless commands (#113);
- the runner did not count real work as progress (#114);
- the one-process GUT suite takes longer than the gate cap (#112);
- concurrent runs shared no load budget (#115);
- a design worktree blocked a lane (#110).

Each held or stopped story cost hours and an operator relay. The older #83 backlog (11 issues)
already has a spec and plans (`integration/backlog-2026-10-21`). They are correct but stale.

## 2. Goals, non-goals, anti-goals

**Goals:** every open issue is closed by a merged PR, or explicitly left to the user with a reason. Each PR uses
`Fixes #N`.

**Non-goals:**
- #6 (a manual end-to-end check with a person at the keyboard). It stays with the user.
- GUT sharding inside `studio-test` (#112 option 1). It needs a re-measure on phoenix; see §4.3.
- Queueing a new run behind a live one (#115 item 3's second half).

**Anti-goals:**
- a fix that makes a unit hold *more* often;
- a guard that refuses a command a human session legitimately runs;
- anything that touches the installed copy or a live run.

## 3. Constraints

- POSIX sh (sh and dash). The test harness is `tests/assert.sh`, and the merge gate is `sh tests/run_all.sh`.
- **Machine load.** Two phoenix overnight runs are live on this machine (see #115). Builders run
  only the suites their change affects (`tests/run_affected.sh`, or `TEST_SUITES=…`) with `TEST_JOBS=3`.
  The full `run_all` runs once per PR, at landing, by the controller, one PR at a time.
- One PR per row of §5. Merge commits (`gh pr merge --merge`), in the order of §5. A later PR rebases
  onto main and re-runs its affected suites before it lands.
- PROGRESS.md / README / docs append conflicts: when rebasing, keep both sides.

## 4. Designs for the recent issues

### 4.1 #113: deny *running* the merge script, never *mentioning* it (+#105, #109 in the same PR)

The deny glob `Bash(*{merge_basename}*)` (`bin/overnight-deny.txt:41`) is removed. In its place, the
first-word model of `bin/godot-cmd.awk`, which already parses `;`, `&&`, `|`, `$(…)` and env/wrapper
prefixes, gains a verdict `m`. It is the same model that S3 (§5, #60) uses for the gate script (`g`), and
S3 builds on this PR.
- **Which script.** `M` is the first word of `merge_command`, or the first non-option word after
  `sh|bash|zsh|dash|env|exec`. It is read from config the way `studio-setup gate` reads `gate_command`
  (first match; order `<git top>/.studio/config.json`, then `$STUDIO_START_DIR`, then the main worktree).
- **Verdict `m`** when a simple command's first word, or the script argument of
  `sh|bash|zsh|dash|.|source` without `-n`, has `basename == basename(M)`. Never `m` for:
  - `git add M` and `git commit -m "…M…"`;
  - `bash -n M`, `cat M`, `grep x M`, `sed -n … M`;
  - `studio-state ledger "…M…"`.
- **Scope.** The refusal applies only inside an overnight unit (the unit marker the runner exports;
  the builder confirms its name). A human session may run its merge script. The runner's own
  `land_once_direct` runs the merge outside any unit session, so it is unaffected.
- **Fail open** on any read error, the same as the existing guard.
- **Hold reason after denials (#113 item 3).** A unit that ends with no new Stop line and with permission
  denials in its log gets an ending that leads with them:
  `stop: permission denied — <first denied command, cut> (×N); unit result: <first line of the unit's
  final message>`.
  This applies even when `origin_check` also fails: the origin message is appended, not substituted.
  `UNIT_DENY_NOTE`/`deny_note` (studio-overnight ~1980) is the existing seam.
- **Tests.** `test_overnight_deny_merge_basename` asserts both sides of the issue's item 4 list, plus a
  ledger line that names the script.
- **#105.** `holdable` (studio-overnight ~1441) also matches `"gate repair made no progress ("*`. Add a
  test: under holds on, an orphaned gate repair holds the story.
- **#109.** `test_help_lists_new_keys` filters `^Deny rules:` out of the width check.

### 4.2 #114: real work is progress; a long task continues from its checkpoint

State today (from #106): a *capped* unit with pushed commits is `partial` (noprog reset), and a
retry's brief carries the checkpoint (`carry_queue`). An *uncapped* unit that commits, pushes and
writes a new checkpoint, but leaves the task pointer where it was, is `noprog`. Two of those hold the
story. #106's D2 ruled out "a checkpoint line alone". This design narrows that ruling under a new bound.

- **Progress.** An uncapped unit is `partial` (noprog = 0) when it pushed a non-ledger commit of its
  own (`unit_commits` + `unit_pushed`) **or** its task checkpoint differs from the one it started with.
  The difference is between the two `checkpoint_of` texts, whitespace-normalised. A checkpoint
  identical to the previous one is no progress.
- **Bound.** New config `max_units_per_task` (default 4, range 1–20; validated by `cfg` like its
  neighbours). It counts the `partial` units on one task label, capped or not. When the count is reached, the story holds with
  the existing `timed out on`-style ending, reworded as `no finish on <task> after <k> units —
  checkpoint: …`. That ending is added to `holdable`.
  - `task_timeouts` keeps its meaning for capped units.
  - Whichever bound is reached first wins.
  - *Amended after review (PR #118):* the bound counts **every** unit of the task, whatever its
    outcome (partial, noprog, capped, stalled, orphaned, retries included; repairs not), default 6;
    a stalled or orphaned unit is never `partial`; the checkpoint comparison uses the whole, uncut text.
- **Continue from the checkpoint.** A `partial` unit's successor gets the checkpoint as a task-scoped
  directive. Reuse `carry_queue`/`carry_note`, which already does this for retries, with the wording
  "done: …; left: …; do not redo". The operator no longer has to relay it with `say --task` + `resume`.
- **Review ceiling (execute skill).** After 2 review passes on one task, the unit makes one last fix,
  records the rest as Rulings or Blocks, and completes the task.
- **Plan sizing (plan skill).** The plan's sizing step (plan SKILL.md ~229, which already prices
  windowed runs) flags a task whose Verify adds up to more than `session_minutes`. Inputs: repeated
  windowed series, a whole-suite run, and a multi-round review. The plan splits such a task before
  approval.
- **Tests (lanes suite).** Cover:
  - an uncapped committing unit → `partial`, and no hold;
  - a same-checkpoint unit → `noprog`;
  - the `max_units_per_task` hold;
  - the successor's brief carries the checkpoint.

### 4.3 #112: a whole suite that outgrew the gate cap

- **Delegation.** New project config `gate_covers_tests` (bool, default false). When true, a bare
  `studio-test` (no `--file`) runs the project's `gate_command` through `studio-setup gate` instead of
  the one-process adapter run. It is still one gate hold, and `studio-test` exit codes keep their
  meaning: pass 0, fail 1, cap 124. phoenix sets it, because its sharded `run-tests.sh` covers GUT.
- **Early stop.** Without delegation, a bare `studio-test` inside a unit refuses before it starts
  when `gate-times.sh`'s learned whole-suite median × 1.2 exceeds the run's cap. It exits 124 and
  prints one actionable line: "set gate_covers_tests, or run the suite in shards". The execute
  skill treats that line like a cap stop that **does not retry** (a Stop with the reason).
  "A whole-suite timeout under the cap no longer loops through retry units" holds the same way:
  a 124 from a whole suite becomes a Stop, not a retry.
- **The start warning** (`gate run cap: …`) also says whether `gate_covers_tests` is set.
- **#22 findings doc.** Add a re-measure section with the numbers from the issue and from phoenix's
  `.studio/gate.times`, read only. Option 1 (sharding) is recorded as the next step, with its trigger.
- **The side note** ("an operator message cannot reach a subagent") is filed as its own issue, and is
  not fixed here.

### 4.4 #115: one machine-wide budget for heavy gate work

- **Machine slots.** `studio-gate` takes a machine slot for any main-lane run (classes shareable and
  exclusive; the short lane is exempt). It takes the slot *after* its project lane lock, so the order
  is always project, then machine, and there is no cycle.
  - Slots are `mkdir` locks under `${STUDIO_MACHINE_DIR:-$HOME/.claude-gamedev/state/machine}/heavy/<i>/`.
    Each holds `pid`, `who`, `project` and `since`. Dead or non-studio-gate holders are reclaimed, as
    for the lanes.
  - N comes from the project config `machine.heavy_slots` (default 2, 1–8). A caller uses slots
    `0..N-1`.
  - The run cap's timer starts only when both locks are held.
  - Nested gates exec without locking, as today.
- **Windowed class.** `studio-gate --windowed <who> -- <cmd>` takes **every** slot `0..N-1` (exclusive
  machine-wide). While it waits it registers `heavy.wantw/<pid>`, so no new heavy holder enters.
  - The execute and plan skills replace "wait for load < 2" with `studio-gate --windowed`.
  - `gate.times` records the lane `windowed`.
- **Start warning.** `studio-overnight start` (and `--dry-run`) lists other live runs on the machine
  from the runs registry, with their lanes and `session_minutes`, and the combined lane count.
  A new `--lanes N` caps this run's `max_lanes`.
- **Status.** `status` shows each live unit's gate wait: the sum of the `wait s` column of
  `gate.times` rows tagged with that unit, plus a slot wait if it is waiting now. A `noprog` that
  spent most of its time waiting reads as such.
- **Tests.** Use the `gate_lanes` fixture style:
  - two projects share N = 1, and the second waits;
  - a windowed run takes every slot, and a heavy run queues behind its want;
  - a dead holder is reclaimed;
  - the short lane is untouched.

### 4.5 #110: a design worktree holds the story branch

- **Seed (autopilot SKILL.md ~169).** Before `set branch -` for a story the skill would seed as not
  started, check `git worktree list --porcelain`. If the manifest row's Branch is checked out in a
  worktree other than the run worktree, seed the story as half-done with that Branch (the §174 path):
  `set branch <Branch>`. `studio-state worktree` then finds the live worktree (exit 0).
- **Preflight.** `studio-overnight start` (and `--dry-run`) refuses a story whose pointer branch is
  `-` while its manifest Branch is checked out in another worktree. The reason names the worktree and
  the fix: run `git worktree remove <path>` once it is clean and pushed, or re-seed.
- **Tests.** One contract test in `tests/omega_contracts/autopilot_contract.sh`; one preflight test.

## 5. The PRs, chains and landing order

The older issues follow the existing spec `docs/game-dev/specs/2026-10-21-backlog-sweep.md` and plans S1–S6
(on `integration/backlog-2026-10-21`). Before execution:
- refresh the line numbers against current main;
- drop #82 from S1 and #69 item 1 from S5 (both done).

**Change from that spec:** each S lands as its own PR to main. There is no integration branch. Every
PR in this sweep lands to main, so a merged PR closes its issues and no second merge into main is
needed.

| Chain (one builder each) | PRs in order | Issues |
|---|---|---|
| A guard | P1 `fix/deny-merge-invocation` → S3 | #113 #105 #109 → #60 #63(3) #67 |
| B progress | P2 `fix/task-progress-checkpoint` → S5 | #114 → #69 |
| C gate | P3 `fix/suite-cap-delegation` → P4 `feat/machine-heavy-slots` | #112 → #115 |
| D small | P5 `fix/autopilot-design-worktree` → S1 → S6 | #110 → #81 #73 → #14 |
| E tests | S2 | #78 #76 #32 #64 |
| F watchdog | S4 | #63 (1, 2, 4, 5) |

**Shared-file rules:**
- **S2's exact floors and shard rebalance** (#64 items) are S2's last commit, and S2 lands **last** of
  all. Exact floors would otherwise conflict with every other PR. S2's flake fixes may land earlier as
  their own PR if the chain finishes early.
- **studio-overnight / overnight-lanes.sh:** chains A, B, D and F all touch them in different regions. The
  later lander rebases.
- **run_all.sh table floors:** a PR raises a floor only for the suites it grew.

Chains A–D start first. E and F start when one of them finishes, to keep the machine's load down.

## 6. Left to the builder

- The exact unit marker variable for §4.1's scope.
- How the guard reads `merge_command`: share the reader with S3's `gate_command` reader.
- The wording of each new message, within the content given here.
- The test names.
