---
name: execute
description: Use when an approved plan exists — dispatches a fresh role agent per task with a reviewer after each, a standalone final review, then the gate, a play list and a ready PR; pass --inline for checkpointed inline execution.
---

# Execute

**Announce at start:** "Using game-dev:execute in subagent-driven mode." (or
"… in inline mode" when `--inline` was given, "… one unit (--one)" when
`--one` was given).

**Never search for a tool or script.** Do not run `find /`, `find ~`, `locate`
or a recursive `ls` from `/`, `~` or `$HOME` to look for one: a search can hang
a headless unit for hours. `find .` or `git ls-files` inside the project, and
`command -v`, are fine. Run superpowers' scripts with `sdd-run` (below),
use a path this studio documents, or stop and report the tool as missing.
If `sdd-run` is command not found, run
`sh "$OMEGA_STUDIO_ROOT/bin/sdd-run"` in its place; if that is missing too, stop
and report "reinstall omega-ai". Never look for it.

## 0. Preconditions and isolation

Check these first, in the checkout you are in:

- **Stories.** In the main checkout at `stage idle`, run
  `studio-state stories`. Exactly one `active` line at stage `plan` or
  `execute` (a `run` line never counts) — **enter the feature checkout**
  (Feature-checkout procedures, below; the Exit 0 way) and run §0 there.
  Several — ask the user once which. None — the stop below. A non-zero
  `stories` exit stops and shows its message.
- **A resume from the worktree a stop before (c) left the session in.**
  Outside a lane, in a linked worktree whose own `spec` is `-` while the
  main pointer is at `stage execute` with `branch -` (`studio-state show`
  prints the take hint for that story):
  - when main's spec is a file here, run `studio-state take <spec>` (any
    non-zero exit stops and shows its message), then continue §0 as
    **a resume that found no `branch`**: (a) isolates, (b) creates nothing
    inside a linked worktree, the ancestor check runs, (c) runs (its
    `set branch` is now a no-op) and records the base. No hand-off runs,
    because this §0 did not run in the main checkout;
  - otherwise stop and say: "the gate commits are not in this worktree:
    bring them in (`git merge --ff-only <the main checkout's branch>` once
    it fast-forwards), then re-run `/game-dev:execute` here".
- `studio-state get plan` names a file that exists and `studio-state show`
  has a `plan approved` line for it; otherwise stop and point at
  `/game-dev:plan`.
- The spec and the plan are committed: `git log -1 --format=%h -- <spec path>`
  and the same for the plan path each print a hash — note both hashes. If
  either prints nothing, stop and say: "commit the spec and plan first —
  run `git add <spec> <plan> .studio/ledger .studio/config.json`, then `git commit -m 'docs: approve <topic>'`".
  (Two separate calls; the commit only when the add succeeded.)
  A worktree is a checkout; an uncommitted spec does not travel into it.
- Nothing is staged or pending on top of that commit:
  `git status --porcelain -- <spec> <plan> .studio/ledger .studio/config.json`
  prints nothing. Uncommitted changes to the gate inputs mean the worktree
  would carry a stale plan — commit or discard them first.
- Read the plan once. Read the spec its header names; the spec is the
  authority the plan argues from.
  Under `--one`, these two reads are `studio-brief task <n>` or `studio-brief final` only (§8): the plan and the spec are never read whole.
- **Which run this is.** Before the next step writes `stage execute`, read
  `stage`, `task` and `branch` (`studio-state get <key>`):
  - `plan` — a new run. First run the **finished-checkout guard**
    (Feature-checkout procedures, below) on the `branch` just read; it stops
    before any state write. Then, just before the next step's
    `studio-state set stage execute`, run `studio-state set branch -`: a
    new run clears `branch` before it isolates. A stop before isolation
    step (c) — the ancestor check's `git merge --ff-only` failing on a local
    default branch that has diverged from `origin` (the usual case after a
    PR merged on GitHub without a `git pull`), or the user declining a
    worktree — leaves `stage execute` with no `branch`. The re-run is then a
    resume that isolates as a new run does, never one that enters the
    previous feature's worktree.
  - `execute` — a resume. So are `review`, `playtest` and `ship`, the
    mid-way values an older studio pipeline wrote; they have no `branch`.
  - `idle`, `brainstorm` or `retro` — no approved plan is waiting to run (at
    `idle` the pointers still name the finished feature): stop and name
    `/game-dev:studio`.
- A new run first runs `studio-state set branch -`; then every run runs
  `studio-state set stage execute`. An interruption between the two leaves
  `stage plan`, so the re-run is a new run again, never a resume into the
  previous feature's worktree. Read `task` to find where to resume: `3/6`
  means tasks 1–3 are complete; start at 4. Each checkout has its own
  pointer. A story planned in the main checkout moves to its execute
  worktree at isolation (c) (`studio-state handoff`); a story born in a
  worktree stays there. So every call below reads the story's own pointer
  from the feature worktree.

Under `--one`, see §8. It changes what every stop here does.

**Under a lane** (`STUDIO_STORY` and `STUDIO_RUN` both set) this paragraph
replaces the clean-tree check above, the ancestor check, and a new run's
isolation (b) and (c); a resume still enters its checkout by (a). `<id>`
is `STUDIO_STORY`:

- Under a lane the ancestor check never runs, a resume's included: the story branch never holds the `run/<slug>` docs commits, so its `git merge --ff-only` would fail every unit after the first. The docs sync below replaces it.

- The clean-tree check is
  `git status --porcelain -- <spec> <plan> .studio/ledger/<id>.md .studio/config.json`:
  another lane's uncommitted `Stop:` line is never seen.
- Git lock rule: retry a git write whose stderr says `could not lock` or `cannot lock ref`
  three times, after 1, 2 and 4 seconds, before treating it as a failure.
  Run `git fetch origin` and `git fetch origin run/<slug>` with that retry.
- **Shell-form rule (the orchestrator's own calls).** Under a lane, apply this to every call you make, and it is the line §2 puts in every brief: "Worktree isolation refuses some shell forms. Run git as one plain command per Bash call. Never `cd <dir> &&` before a command: the shell starts in the worktree, so use `git -C`, `npm --prefix`, or a verb's `--dir`. No `$(…)` or `$VAR` in a git command: write the value. Write and edit files with the Write and Edit tools, not heredocs or inline scripts."
- Read Target, Branch and slug from `$STUDIO_RUN` (its header and this
  story's row).
- **Branch exists** (local, or `origin/<Branch>`): enter its worktree
  (`studio-state worktree`, else
  `git worktree add --no-track [-b <Branch>] <path> <Branch or origin/<Branch>>`).
  Then sync the docs with `studio-docs-sync`: it checks out the spec and plan
  (and the paths a `Context:` header lists, each present in the run's docs
  commit) from `$STUDIO_DOCS_REV`, and only when they differ commits
  `docs(<id>): plan at run docs <short sha>`. The ledger is never touched.
  Never write the `git checkout` by hand: it is one command, no variable in an
  option.
  A docs-sync commit on a branch that is behind `origin/<Branch>` diverges it:
  `studio-adopt sync` then holds the story, and nothing repairs that by itself.
- **New branch:**
  `git worktree add --no-track -b <Branch> <STATE_ROOT>/.claude/worktrees/<Branch with / → -> origin/<Target>`,
  then `EnterWorktree` with `path:` (in a story session the studio's
  `worktree-guard.sh` hook refuses a call without `path:`; a bare call
  creates a stray worktree), then
  `studio-docs-sync --new`: it checks out the spec, plan, ledger and any
  `Context:` paths from `$STUDIO_DOCS_REV` and commits `docs(<id>): approved plan`.
- Then `studio-state set branch <Branch>` and
  `studio-state ledger "base origin/<Target>"`. Every `git merge-base` in
  §4a, §5 and §7 uses `origin/<Target>` after a fetch; the bare `<Target>`
  is used only for `gh pr create --base`.
  A lane unit records operator messages after this line (see §8, Operator messages).
  On the new-branch path, when the copied `.studio/ledger/<id>.md` has an `adopted` line,
  record the adopted story's base after the `base` line: run `git rev-parse HEAD`,
  then `studio-state ledger "adopt-base <that sha>"`, writing the sha itself.
- Then run `studio-setup` from the worktree root (`worktree_setup`; a no-op when
  unset or already done). On exit 1:
  `studio-state ledger "Stop: worktree setup failed — exit <n> — log <path>"`
  (the path from its stderr line), committed as §8's stops are committed; end the turn.
  On exit 2 (usage or bad config) the same Stop with the tool's stderr line:
  `studio-state ledger "Stop: worktree setup — <its stderr line>"`.
- Then, for a story whose feature ledger has an `adopted` line, run
  `studio-adopt sync <id>` after the worktree is entered and set up, and
  before *Where to start* reads `task`. On exit 1 or exit 2 (usage):
  `studio-state ledger "Stop: adopt sync — <its stderr line>"`, committed the same way;
  under a lane the runner holds the story. Keep its report: a
  `T<k+1> in progress: <first>..<last>` line feeds the task brief (§8, Inputs) and
  the task's ledger range (§6: it starts at `<first>^1`).
- **The gate runs in the foreground.** Run `studio-test` and `studio-run`
  (and `studio-setup` and `studio-setup gate`, the same way) as foreground Bash calls with `timeout` set to `$BASH_MAX_TIMEOUT_MS` (the
  runner exports it, `session_minutes` × 60000). A call that waits for the
  gate lock behind another lane's test or a merge command just blocks until
  it gets the lock. Never run either in the background: no
  `run_in_background`, no `&` inside the command, no Monitor or notification
  wait. This is a headless one-shot `-p` session: a turn that ends to wait
  for a notification ends the session, the notification never arrives, the
  gate is orphaned and the unit makes no progress (phoenix
  `mob-composer-parity`, 2026-10-02). The raised cap is settled:
  `tests/probes/bash_timeout_probe.sh` (2026-10-02) showed a `-p` session's
  foreground call running 12 minutes and returning when
  `BASH_MAX_TIMEOUT_MS` is raised, and moved to the background at 600 s when
  it is not. A call that outlives its `timeout` is moved to the background
  (its result says so): that is a timed-out gate — run
  `studio-state ledger "Stop: gate timed out — <command> ran past <n> min"`
  and end the turn. Every command is bounded (the runner sets these from
  `session_minutes`):
  a Bash call with no `timeout` gets
  min(45, `session_minutes`/3) minutes (`BASH_DEFAULT_TIMEOUT_MS`), and
  `studio-gate` stops a gate-routed command that runs past
  min(60, `session_minutes`/2) minutes (`STUDIO_GATE_MINUTES`); it then
  exits 124. A gate-routed command that exits 124 is a timed-out gate as
  well: `Stop: gate timed out — <command>: <the last output line that starts
  with "gate: " and contains "— stopped", without "gate: ">` (no such line:
  `ran past the gate cap`; the line names the cap, the load readings and,
  when the gate already ran it again under load, both durations; the gate
  retries on its own, so never run it again yourself), then end the turn.
  A nested gate also exits 124 before it starts when it breaks a lane-nesting
  deadlock between two projects (#132; its line ends `— a lane-nesting deadlock —
  stopped before it started`): the same Stop, quoting that line; it is no
  timeout, and running it again rebuilds the same cycle.
  A bare `studio-test` (no arguments) inside a unit may exit 124 without
  starting: its line ends `— stopped before it started: set gate_covers_tests,
  or run the suite in shards`, because the suite's learned median × 1.2 is
  past the cap. It is the same Stop, quoting that line; a whole suite past the
  cap fails the same way every time, so no subagent and no later unit runs it
  again to try. When the project sets `gate_covers_tests`, a bare `studio-test`
  runs the project's `gate_command` (`studio-setup gate`, its sharded suite)
  instead: exit 0, 1 or 124 keep their meaning, and a red run names its log.
  A unit whose log stays silent for `idle_minutes`
  outside a gate is ended and recorded `stalled`. Either way the runner
  ends any gate the unit leaves behind. §2 carries this rule into every subagent brief.
- **Pass `timeout` only on gate-routed commands.**
  `timeout: $BASH_MAX_TIMEOUT_MS` goes on `studio-test`, `studio-run`,
  `studio-setup` and `studio-gate` calls only; every other command keeps the default cap.
  A non-gate command that its timeout moved to the background is hung: stop it with
  the tool that stops background tasks (TaskStop) and do not wait for it.
  Run a single test file with `studio-test --file <test file>` (repeatable;
  a comma list works too). Never build a Godot or GUT command by hand: the
  studio's `godot-guard.sh` hook refuses a raw headless Godot, a
  hand-built `gut_cmdln` run, and an unwrapped script or import run (`-s`,
  `--script`, `--import`); run a Godot script or import as
  `studio-gate godot -- <command>`, the retry its refusal names.
  A windowed timing or pixel series (numbers that need an idle machine)
  runs as `studio-gate --windowed godot -- <command>`: it waits for every
  machine slot, so no run's suite or vitest shares the machine while it
  runs. Never wait for a low load yourself (`uptime`, "wait for load < 2"):
  the gate does the waiting, and `status` shows how long it took. Pass
  Godot's flags as separate words (or an array, `"${a[@]}"`), never as one
  unquoted `$VAR`: zsh does not split it, Godot ignores the one long
  argument and boots the title screen, so the gate refuses a Godot flag
  that holds a space (exit 122). A windowed run that prints nothing for
  10 min is stopped (exit 123, `gate: … printed nothing for 600 s —
  stopped (idle)`): a probe that is quiet that long on purpose prints a
  heartbeat line (one `print` a minute is enough). The gate wakes a sleeping
  display before a windowed run (`gate: display was asleep, woke it`); exit 120
  (`gate: display is asleep and could not be woken — …`) means the run never
  started: `Stop: [env] display asleep — <that line>`, never run it again blind.
- **One gated process per Bash call** (#145). A probe or sweep that runs
  several gated processes (cases, drivers, chunks of rows) is never one
  script call that loops over them: a unit cut at wrap-up, or a call that
  queued behind other stories, loses every step in it. Run each step as its
  own foreground call, `studio-gate [--windowed] godot -- <one process>` with
  `timeout: $BASH_MAX_TIMEOUT_MS`, keep a done-list file in the worktree (the
  steps done, one per line, read before each step so a done one is skipped),
  and commit the done-list and the step's results after each step. In a unit
  the gate prints `gate: this Bash call has started <n> gated processes — …`
  from a call's second gated process: split that call.
- **Queue time is not run time** (#145). A gated call waits in the gate's
  queue first (`gate: waiting (3rd in queue) for …`), then holds the gate
  and runs. Only the holding time is bounded: the gate's run cap stops a
  command that holds the gate too long (exit 124). A call that waited long,
  then ran, is no timeout, whatever its wall time; never end one, and never
  write `gate timed out` for one, because of how long it has taken. `studio-gate
  --calls --unit "$STUDIO_UNIT_TAG"` shows each of this unit's gated calls,
  `queued <m>m` or `holding <m>m (<lane>), queued <q>m before`.
- **An operator message ends a gated call** (#145). A `say --unit` message
  sent while a gated call waits or runs ends it within a few seconds: exit
  121, `gate: <who> stopped for an operator message (say --unit, id <n>) — not
  a gate failure: read it`. The message arrives with the call's result. It
  is no Stop and no red gate: read it and do what it says; when it does not
  touch the step, run the step again.
- **Subagents run in the foreground too.** Dispatch every subagent (the
  implementer, the reviewer, a fixer) with `run_in_background: false` and
  take its report in the same turn; for parallel work, put several
  foreground dispatches in one message. Never end a turn "waiting for the
  report": the session ends with the turn, print mode kills the subagent
  600 s later along with any gate it was running, and the unit ends with no
  progress (phoenix `mob-composer-parity` units 4 and 6, 2026-10-03: the
  rule above was kept and the dispatch was not). Under `OMEGA_AUTOPILOT=1`
  the studio's `autopilot-guard.sh` hook denies a background Agent, a
  background Bash call and Monitor; a denied call is re-issued in the
  foreground, not worked around. The runner records a unit that died this
  way `orphaned`.

**The deadline** (every overnight unit kind, lane or not). The runner kills
the session at `STUDIO_UNIT_DEADLINE` and exports `STUDIO_UNIT_WRAP_AT`, the
time to wrap up, some minutes before it; `studio-deadline` prints both.
Before a full gate-routed run (`studio-test` without `--file`, `studio-run`,
`studio-setup gate`) and before each subagent dispatch, run
`studio-deadline fits <who>` (`studio-test`, `studio-run`, `gate` for
`studio-setup gate`, `agent` for a dispatch). On exit 1, do not start it.
That refusal, the hook's `WRAP-UP` notice, or `studio-deadline` showing the
wrap time passed: start no gate and no subagent, wrap up (§8, Wrap-up) and
end the turn. Outside an overnight unit it prints `no deadline`, and `fits`
exits 0.

**Isolation.** First note the current branch (`git branch --show-current`)
— the noted branch — along with the spec's and plan's noted hashes. Then:

- **(a) A resume:** **enter the feature checkout** (Feature-checkout
  procedures, below); never create a second worktree.
  - `studio-state worktree` exits 1 with no branch recorded
    (`studio-state: no feature branch recorded` — an older pipeline's run,
    or a new run that stopped before (c)): isolate as a new run does (b),
    unless `task` is past `0/N` and the current checkout's feature ledger
    has no `T<n> complete` line: then do not isolate; stop and say:
    "run `/game-dev:execute` from the feature's worktree" (a run an older
    pipeline started from the main checkout would get an empty worktree).
  - Any other exit 1 (the checkout must switch back, or a candidate list):
    stop and show its stderr; only `no feature branch recorded` isolates.
  - It exits 1 because the branch is gone
    (`studio-state: branch <b> no longer exists`): stop and say so; the
    user restarts with `studio-state set task 0/<N>` and
    `studio-state set branch -`, or abandons with `/game-dev:studio`.
- **(b) A new run:** invoke `superpowers:using-git-worktrees`. Never
  implement on `main` without the user's explicit consent.
- **The ancestor check** runs after every isolation, a resume's included
  (except under a lane, above). In
  the worktree, confirm each noted commit is in `HEAD`:
  `git merge-base --is-ancestor <hash> HEAD` for the spec's hash and for the
  plan's hash. If either is not an ancestor, the worktree was cut from a
  base that lacks the gate commits: run `git merge --ff-only <noted branch>`;
  if that fails, stop and say so.
- **(c) Only after that check:** for a new run, and for a resume that found
  no `branch`, first the hand-off. When this run's §0 ran in the main
  checkout outside a lane and the top level is not the main checkout (the
  first `worktree` line of `git worktree list --porcelain`; the top level
  is `git rev-parse --show-toplevel`), run inside the new worktree
  `git rev-parse --show-toplevel`, then `studio-state handoff "<that path>"`
  with the path written out;
  any non-zero exit stops and shows its message, a killed call included. In place (the
  (b) consent; the default-branch path in §7) the top level is the main
  checkout: no hand-off runs, and `set branch` writes the main pointer as
  today. A worktree-born story runs no hand-off. Then run inside the worktree
  `git branch --show-current`, then `studio-state set branch "<that name>"`
  with the name written out. A new run — or
  such a resume at `task 0/N`, which is a new run restarted — then records
  its base and commits it at once:
  three separate calls, in order, each only when the one before succeeded:
  `studio-state ledger "base <noted branch>"`, `git add .studio/ledger`,
  `git commit -m "chore(studio): ledger"`.
  In place on the default branch — the noted branch is the default branch (Feature-checkout procedures, below), and
  `git branch --show-current` is the default branch (the (b) consent path) — the record is five separate calls, in order instead:
  capture the sha with `git rev-parse HEAD` before that commit, then `studio-state ledger "base <noted branch>"`,
  `studio-state ledger "base-commit <that sha>"` with the sha written out, `git add .studio/ledger`, `git commit -m "chore(studio): ledger"`.
  The line reads `- <date> base-commit <40 or 64 hex>`, one per run; the last one wins.
  `<sha>..HEAD` then includes this chore commit, which is harmless: §5's list keeps only `fix(…)` commits.
  Never write the ledger before the fast-forward: an untracked ledger file
  makes it abort.
  Also: any resume whose feature ledger has no `base <branch>` line writes
  and commits one the same way, after the ancestor check. It is the noted
  branch, except when the noted branch is the story's own `branch` (the
  session was left in the feature worktree); then it is the
  main checkout's current branch, or the default branch on a detached main
  checkout.
  In the same step, a resume in place on the default branch (its base, the line just written or the last `base <branch>` line, is the default branch, and
  `git branch --show-current` is the default branch) whose feature ledger has no `base-commit` line (a run begun before the line existed)
  rebuilds it, first match wins:
  1. the first `T<n> complete <a>..<b>` line: `git rev-parse "<a>"` (`<a>` may be `<first>^1` or a short sha);
  2. else, for a story with an `adopted` line, the sync's `T<k+1> in progress: <first>..<last>` line: `git rev-parse "<first>^1"`;
     the sync runs after this step, so such a story writes the line after `studio-adopt sync` reports, before *Where to start*;
  3. else `git rev-parse HEAD`.
  It is written and committed as three separate calls, the sha written out:
  `studio-state ledger "base-commit <sha>"`, `git add .studio/ledger`, `git commit -m "chore(studio): ledger"`.
  Operator messages are recorded after this step (see §8, Operator messages).
  Then, on a new run and on every resume that has entered the feature checkout,
  run `studio-setup` from the worktree root (`worktree_setup`; a no-op when unset or
  already done); on exit 1 or exit 2 stop
  as above. A story whose feature ledger has an `adopted` line (`<id>` is the story
  that ledger names; with no such line, single-plan runs no sync) then runs
  `studio-adopt sync <id>` as above, before *Where to start* reads `task`.

**The base** — the PR's base, and the anchor for
`<merge-base>` (below) in §4a and §5 — is the noted branch on a
new run. On a resume it is the feature ledger's last `base <branch>` line,
because the noted branch can be the feature branch itself after a stop that
left the session in the worktree (§7 step 1); (c) records a missing one on
every resume. A ledger without one (a run an older pipeline began) uses the default branch (Feature-checkout
procedures, below).

`<merge-base>` — the start of this run's own commits — is
the sha of the last `base-commit` line of the feature ledger when it has one (a run in place on the default branch, (c));
otherwise `git merge-base <base> HEAD`.
Before using a `base-commit` sha, run `git merge-base --is-ancestor <sha> HEAD`. On a failure (a rewritten history), stop and say:
"base-commit <sha> is not an ancestor of HEAD — fix the ledger line or restart".
Never fall back to `git merge-base <base> HEAD` there, which is HEAD itself on the default branch: never review an empty range.

**Where to start**, once isolated:

- `task` is `N/N`: every task is complete. Do not start the
  subagent-driven-development (SDD) task loop; go to §5, or to §7 when the
  feature ledger already has a `final review done` line (a stop in the
  finish).
- `task` is `k/N` with k < N and SDD finds no progress ledger for this plan
  (its "start your own, fresh" case): seed it before the loop — its
  identity line, `# SDD ledger — plan: <plan path>`, then one
  `Task <n>: complete (commits <range>, review clean)` line for each
  `T<n> complete <range>` line of the feature ledger (§6 writes them). The
  progress ledger is git-ignored scratch in the worktree, so a worktree
  re-made by `git worktree add` (exit 3, below) or cleaned has none; without
  the seed, SDD would restart at Task 1 while `task` says otherwise.

### Feature-checkout procedures

- **Default branch:** `git symbolic-ref --short refs/remotes/origin/HEAD`
  without its `origin/`; without one, the first of `main` and `master` that
  exists. The main checkout is the first `worktree` line of
  `git worktree list --porcelain`.
- **Finished-checkout guard** (a new run, before any state write): when
  `studio-state get branch` names a branch (not `-`) that is not the default
  branch and equals `git branch --show-current`, stop with: "This checkout
  holds the previous, finished feature (`<branch>`). Leave it first:
  `ExitWorktree` with `action: "keep"`. When that reports no active worktree
  session, this session was launched here, and neither `ExitWorktree` nor
  `cd` outlasts the `/clear` the chain needs: quit and start `claude-gd` in
  `<main checkout>`. In the main checkout itself:
  `git switch <default branch>`.
  To start the next feature on this branch anyway, run
  `studio-state set branch -` first."
- **Enter the feature checkout** (a resume): run `studio-state worktree`.
  - Exit 0: when the printed path is not the current checkout
    (`git rev-parse --show-toplevel`), call `EnterWorktree` with
    `path: <it>` (`worktree-guard.sh` refuses a bare call in a story
    session); without that tool, `cd <it>`.
  - Exit 3: run the command on its stderr's second line (it unlocks and
    prunes a stale entry first when one holds the branch), then enter the
    new worktree, the path that command added, the same way.
  - Exit 1: isolation rule (a).
  - If `EnterWorktree` refuses, stop and show its message; when another
    session holds the worktree, close that session first. Never `cd` into a
    worktree another live session is using.

## 1. Mode

**Default — subagent-driven.** Invoke
`superpowers:subagent-driven-development` and follow its loop for the
per-task cycle: fresh implementer per task, task review after each, ledger.
Its fix loop, its final review and its last step are replaced by §4a, §5 and
§7 below. The studio rules in §2–§7 layer on top of it. When a superpowers
skill says `scripts/<name>`, run `sdd-run [--skill <skill>] <name> ...`
(`--skill executing-plans` for task-start and task-done); if that fails, stop
and report it (`sdd-run` not found: "reinstall omega-ai"). `sdd-run` runs the
script `sdd-script` locates, so no command substitution is needed.
Under `--one`, SDD's setup never reads the plan: the one task's text comes from `studio-brief task <n>`, and no other task is extracted.
Under `--one`, see §8.

**`--inline`.** Only when the user passed it. Invoke
`superpowers:executing-plans` instead and implement tasks in this session in
batches, checking in with the user between batches. You are the implementer:
before each task read the skills named in the role agent's `## Skills you
may call` section (`studios/game-dev/agents/<role>.md`). §3, §5, §6 and §7
apply in inline mode too, and so do §4a's re-review and no-third-pass rules
(3 and 4); §2's dispatch and §4 do not, and you make each fix yourself where
§4a and §5 dispatch a fresh agent.

Four more modes are units only the overnight runner launches (the headless
rules of §8 apply to all four):

- `--land`: the landing repair unit (§9), launched when a landing conflicts or the merge command refuses, or a sync repair (`STUDIO_REPAIR=sync:<ref>`, §9).
- `--gate-repair`: the gate repair unit (§11), launched under a lane when a story's finish gate is red.
- `--progress`: the run's PROGRESS entry unit (§10), launched once per run.
- `--debug-repair`: the debug-repair unit (§12), launched under a lane when a task unit's Stop names no human-owned category.

## 2. Who implements (subagent-driven mode)

Dispatch the agent named by the task's `Role:` line with the Agent tool
(`subagent_type: "game-dev:<role>"` — for example
`subagent_type: "game-dev:gameplay-programmer"`). The agent carries its own
persona, rules and output contract; the brief carries only the task.

Under a lane, when the session's start output has an `Other live runs` block
(the peer-runs hook), copy that block verbatim into every implementer and fixer brief.

One exception: when `.studio/config.json` sets `language: csharp` and the
role is `game-dev:gameplay-programmer`, dispatch
`godot-prompter:godot-csharp-engineer` instead and prepend the project
`CLAUDE.md` architecture rules and the gameplay-programmer's output contract
to its brief, because that agent does not know the studio's report shape.

The `Role:` values are the studio's agents: `game-dev:gameplay-programmer`,
`game-dev:level-designer`, `game-dev:tech-artist`, `game-dev:feel-tuner`,
`game-dev:ui-designer`, `game-dev:architect` implement; `game-dev:game-designer`,
`game-dev:producer`, `game-dev:playtester` and `game-dev:reviewer` never
appear in `Role:`.

Every brief also carries the task text, the spec sections the task cites,
and the project `CLAUDE.md` architecture rules. Make the task text in two
separate calls, so the brief shows only the gated Godot form (the plan file
is never edited):

1. ``sdd-run task-brief <plan> <n>`` — the skill's task-brief
   script writes the task text to a file and prints only
   `wrote <file>: <N> lines`.
2. ``studio-brief rewrite <file>``, with `<file>` the path from that line —
   it gates that file in place. The implementer reads that file.

Never pipe task-brief into the rewrite: its stdout is that one status line,
not the task text. The agent's own `## Skills you may call` section (in
`agents/<role>.md`) names the skills it reads before writing code. A stuck
implementer reads `superpowers:systematic-debugging`.

Under a lane, every brief that has a subagent run `studio-test` — §3's
implementer, §4a rule 2's fixer, §5 step 5's wave — also carries this line
verbatim (§0, The gate runs in the foreground): "run `studio-test` and
`studio-run` as foreground Bash calls with `timeout` set to
`$BASH_MAX_TIMEOUT_MS`; never in the background (no `run_in_background`, no
`&`), and never end a turn to wait for one".

Under a lane, every implementer, fixer and reviewer brief also carries this line verbatim: "Worktree isolation refuses some shell forms. Run git as one plain command per Bash call. Never `cd <dir> &&` before a command: the shell starts in the worktree, so use `git -C`, `npm --prefix`, or a verb's `--dir`. No `$(…)` or `$VAR` in a git command: write the value. Write and edit files with the Write and Edit tools, not heredocs or inline scripts."

Every implementer, fixer and reviewer brief also carries this line verbatim (§0, The deadline): "Return to the orchestrator by `$STUDIO_UNIT_WRAP_AT` (`studio-deadline` prints it) with what is done and what is left. Never start a command that cannot finish by then: `studio-deadline fits <gate>` answers that. Pass `timeout` only on gate-routed commands (`studio-test`, `studio-run`, `studio-setup`, `studio-gate`); never on `sh tools/…`, `python`, `git` or any other command — a raised timeout lets a hung command outlive its cap."

The hook's `WRAP-UP` notice reaches subagents too: `tests/probes/deadline_notice_probe.sh` (2026-10-26) showed a subagent's model receives a PostToolUse hook's `additionalContext` after its own tool calls (the hook saw 2 subagent Bash calls; PASS). The brief's line above stays, since a subagent that makes no tool call gets no notice.

Every implementer and fixer brief also carries: "commit each fix that passes its owning tests as it lands; never batch fixes to the end of the task; never push: the orchestrator pushes; run one test file with
`studio-test --file <test file>`; never build a Godot or GUT command by
hand; run a Godot script or import as `studio-gate godot -- <command>`, a windowed timing or pixel series as `studio-gate --windowed godot -- <command>`, never a wait for low load; a gate-routed command
that exits 124 is `Stop: gate timed out`, never run again; one that exits 121 was ended for an operator message: report it to the orchestrator and stop, never a Stop; one gated process per call, with a done-list and a commit per step, never a script that loops over several; a targeted vitest runs as
`studio-vitest <file>…`, tsc as `studio-tsc` — each changes into the node dir and runs under the gate;
never a `cd <node dir> &&` chain, never `sh -c` inside the gate; the whole suite runs only when `Verify:` includes `suite`".

Every implementer and fixer brief also carries "a check that disagrees with
a pinned reference: §6a's Block procedure, not a fix and not a stop", with
§6a's definition, steps 1, 2 and 5, and the blocks file's path pasted under
it. The agent reports each Block it met; you write its ledger line (§6a step 3).

## 3. Verify rules (both modes)

`Verify:` is one kind or several joined with `+` (`unit+playtest`). Every
kind listed binds the implementer:

- `unit` — the implementer follows `superpowers:test-driven-development`:
  the test named in `Files:` is written and seen to fail before the
  implementation, then passes. The test framework is the project's test
  framework (`tests` in `.studio/config.json`, default GUT). Before
  reporting, the implementer
  runs `studio-test --file` on every test file the task created or changed
  (calls of up to three files are short-lane eligible: they take the slot when the lane is on and admission passes) and pastes each
  summary line. The whole suite (`studio-test`) runs at the finish gate, or
  before reporting when the task's `Verify:` includes `suite`. Exit 2 (no
  engine binary) or 3 (GUT not installed) stops the task: report it to the
  user with the printed hint; do not work around it.
- `playtest` — the implementer's report ends with the playtest item the task
  defined (action, expected perceptual result, what a failure looks like).
  Record it with `studio-state ledger "T<n> Playtest item: <text>"`.
- `visual` — the implementer reports what to look at and where. Record it as
  `studio-state ledger "T<n> Visual: <text>"`.
- `suite` — the implementer also runs the whole suite (`studio-test`) before
  reporting and pastes its summary line. When it is green, the task unit
  records it for the checkpoint count (§8):
  `studio-state ledger "suite green T<n> <full sha>"`, `<full sha>` being
  `git rev-parse HEAD`.

A task that introduces or changes a tunable value (a cooldown, a window, a
speed, a curve) always includes `unit`: the number is tested, the feel is
played.

## 4. Who reviews (subagent-driven mode)

Where subagent-driven-development dispatches its task reviewer, dispatch
`game-dev:reviewer` (`subagent_type: "game-dev:reviewer"`) with the task
text, the spec sections it cites, the global-constraints block, and the
commit range. The agent carries this checklist; it is repeated here so the
orchestrator can judge the report:

- Spec compliance: every acceptance criterion the task claims is met, and
  nothing beyond the task was built.
- `godot-prompter:godot-code-review` findings.
- Composition, not inheritance, where the spec specified a component.
- Cross-system notification goes through signals; `EventBus` only where no
  ownership path exists; parent→child calls and `@export` injection are
  correct.
- No tuning literal outside a Resource.
- No per-frame `instantiate()`, `new()`, Array/Dictionary/String building, or
  `get_node()` by string in `_process` / `_physics_process`; anything else
  is a profiler question, not a review finding.
- For `unit`: the test exists, fails without the change, passes with it.
- For a Block (§6a): a Block's pending marker covers only the failing assertions.
- For a Block (§6a): the pinned reference is unchanged in the commit range.
- For a Block (§6a): its blocks-file entry's **Why it is pinned** cites a plan,
  spec, `## Decisions` or `## Global Constraints` line that freezes that
  reference. Without one it is a fake Block, a Critical finding: the check
  is ordinary work.

Findings are one line each, severity-tagged.

A task whose heading block has `Review: final` gets no per-task review: its
findings fold into §5. A task with `Review: task`, or with no `Review:` line,
is reviewed as above; a per-task reviewer is dispatched with `model: "opus"`
(the agent file keeps `model: inherit`).

## 4a. Fix rounds (the per-task loop and the final fix wave)

This overrides `superpowers:subagent-driven-development`'s fix loop (rounds 1–3 resume the original implementer, a scoped re-review every round, five rounds): never resume or message an implementer that has handed back.

1. **Minor findings** never start a round. Record them as SDD records them
   (`Task <N>: minor (deferred): <one-liner>` in its progress ledger); they
   all go to the one final fix wave after the final review (§5). Also
   ledger each one to the story's ledger,
   `studio-state ledger "T<n> minor (deferred): <one-liner>"`.
   `studio-brief final` reads only the story ledger (the feature ledger
   outside a lane), never SDD's progress ledger, so under a lane (and any `--one` run) the final-review unit
   sees a deferred minor only through this line.
2. **A round** — for the Critical and Important findings of one review pass
   — is one dispatch of a **fresh** agent of the task's `Role:` (§2's
   dispatch rule, the C# exception included). Its brief carries:
   - the findings, verbatim;
   - the diff as a file, never pasted inline: SDD's review package for the
     task's commit range. ``sdd-run review-package <plan> <BASE> HEAD``,
     run from the worktree root (`sdd-run` finds the script with `sdd-script`; if it
     fails, stop and report its message, never search for the script), with
     `<BASE>` the commit the task started from, prints the file's path (the
     script runs git in its working directory); the file holds
     `git log --oneline`, `git diff --stat` and `git diff -U10` for the
     range;
   - the file:line slices each finding cites (the cited line ± 20 lines);
   - the task text and the spec sections it cites;
   - "fix these findings only; one commit, subject `fix(T<n>): <summary>`;
     run the task's tests — `studio-test --file` on the test files the
     task and the fix touched, then `studio-test` only when the task's
     `Verify:` includes `suite` — and paste the summary line before handing back";
   - under a lane, §2's foreground `studio-test` line;
3. **Re-review** — one scoped dispatch of `game-dev:reviewer` over the fix
   commit's range (its review package), with the findings list — happens
   only when the round's findings included a Critical, or
   three or more Importants, or the fix is a production-bug fix: it changes
   lines that already existed at `<merge-base>` (§0, The base), to correct a
   defect there. Otherwise accept the round on the fixer's test output.
4. **Never a third pass.** The first review of a scope is pass 1; a
   re-review is pass 2. A Critical or Important still open after pass 2 gets
   one last fresh fix dispatch (same brief) and no further review. Whatever
   that fixer reports it could not close is parked:
   `studio-state ledger "T<n> Ruling: parked — <finding> — <why> — <cost if wrong>"`
   (or `Ruling: parked — …` for the final scope). The final review's
   verify-prior-fixes list re-checks every fix commit (§5).
   Passes count across units: a unit continuing a task (a retry, or the
   next unit after a `partial` one) counts the passes an earlier unit ran —
   its `T<n> Review:` lines and its checkpoint's `review pass <k>`. After
   pass 2 the unit starts no third review, whatever the earlier unit left:
   it makes the one last fresh fix, parks what is still open (a `Ruling:
   parked` line, or a Block (§6a) for a check it cannot run), and completes
   the task (rule 6).
5. Every finding that changed the code is still ledgered:
   `T<n> Review: <one line>` (§6).
6. A task is complete — `set task n/N`, `T<n> complete` — when its review is
   clean, its last round was accepted under rule 3, or what remains is
   parked under rule 4. A `Review: final` task is complete once its implementer's tests pass
   (the summary line it pasted); it gets no review here, and its findings fold into the final review (§5).
   A Block (§6a) never holds a task: its check is pending, not red, so the
   task completes by this rule once everything else is green. It is not parked.
7. **Commit as it lands.** In a round, and in any loop a task runs (fix,
   re-run, until clean): commit each fix that passes its owning tests as it lands (and push under a lane); never batch fixes to the end of the task:
   only pushed commits survive a kill and count as progress. Under a lane the
   orchestrator pushes (`git push -u origin <Branch>`, §8's push rule) after
   each report that names new commits; §9 pushes only after its gate is green.

## 5. Final review

After the last task completes, and as its own dispatch — never folded into
the last task's review. Under `--one`, see §8: a task unit never starts it.

1. Run `studio-test` and `studio-lint` fresh; keep both outputs.
   Under a lane, §5 step 1 is skipped (no fresh `studio-test` or
   `studio-lint`): the implementers ran each task's touched tests, and the finish
   gate covers the fix wave.
2. Build the verify-prior-fixes list from the scopes reserved for fix
   commits. With `<merge-base>` as §0's The base defines it, run
   `git log --format='%h %s' <merge-base>..HEAD` and keep the lines that
   match `^[0-9a-f]+ fix\((T[0-9]+|final|gate|stop|review|suite|B[0-9]+)\)` (`grep -E`).
   A plan task's own `fix(…)` commit — a bug-fix feature — is not on the
   list.
3. Dispatch `game-dev:reviewer` with `subagent_type: "game-dev:reviewer"`
   and `model: "opus"` (the agent file keeps `model: inherit`; the dispatch
   parameter overrides it). This replaces SDD's final reviewer
   (`requesting-code-review`'s `code-reviewer.md`). The brief:
   - `Scope: branch <name> vs <base>`;
   - the review package for `<merge-base>..HEAD`
     (``sdd-run review-package <plan> <merge-base> HEAD``, run
     from the worktree root; a failing `sdd-run` means stop and report),
     as SDD's final
     review gets one;
   - the spec path and the project `CLAUDE.md` path — report every
     acceptance criterion as met or unmet, in the agent's own
     `Spec compliance: met: …; unmet: …` line;
   - the plan path — check every `Verify: unit` task's test;
   - "Verify prior fixes": the list from step 2 — for each commit, confirm
     the finding it fixed is closed; a fix that did not close its finding is
     a finding of the original severity;
   - SDD's deferred-minor and parked lines — triage which must be fixed
     before merge;
   - the story's `Block:` lines (§6a), with the instruction
     "report each open Block in the verdict; never a fix-wave item; a change to a pinned reference is Critical";
   - "check each Block's **Why it is pinned**: it cites a plan, spec,
     `## Decisions` or `## Global Constraints` line that freezes that
     reference; a Block without one is a fake Block, a Critical finding";
   - "Gate-enforced findings are must-fix": a finding about anything the
     gate checks — line length, docs budgets, any check under `tests/` —
     whatever its severity, is never ruled `leave`, deferred or parked;
   - the `studio-test` and `studio-lint` output from step 1. Under a lane, in place of that output, the brief says
     "step 1 skipped under a lane: no fresh test run; each task's touched
     tests ran in its implementer, and the finish gate runs the full gate after
     the fix wave" — nothing is run to produce it;
   - "review only — do not fix".
4. Ledger:
   `studio-state ledger "Review: final — <Findings line>; unmet: <list or none>"`.
5. **The final fix wave**: every Critical, Important and must-fix Minor from
   the final review, plus the deferred Minors, in one fresh dispatch per
   owning role (the `Role:` of the plan task whose `Files:` names the file;
   `game-dev:gameplay-programmer` when none does) — usually one dispatch,
   with §4a rule 2's brief. Commit subject `fix(final): <summary>`.
   Every gate-enforced finding (step 3) is in the wave, whatever its
   severity: it would turn the finish gate red, and under a lane that costs
   a gate-repair unit and a second full gate. Never accept a claim that a
   file is outside such a check (it "is not under" that test) without
   running that test file: `studio-test --file <path>`.
   Re-review per §4a rule 3 (a Minor-only wave is never re-reviewed); never
   a third pass (§4a rule 4).
   The wave never takes a Block: an open Block stays pending for the author.
   A fake Block (step 3: its **Why it is pinned** cites no line that freezes
   the reference) is a fix-wave item: un-pend the test and fix the code. A
   genuine Block never is.
   A check the wave itself finds against a pinned reference is a new Block
   (§6a, prefix `final`).
6. `studio-state ledger "final review done"`, then commit the ledger:
   `git add .studio/ledger`, then (only when it succeeded) `git commit -m "chore(studio): ledger"`,
   as two calls. The
   finish then starts from a clean ledger, so a re-run after a stop in §7
   passes §0's clean-tree check and resumes at §7 (§0, Where to start).
   Under `--one`, see §8.

## 6. State (both modes)

- When a task is complete (§4a rule 6): `studio-state set task n/N` and
  `studio-state ledger "T<n> complete <full sha>..<full sha>"` (`git rev-parse` of HEAD
  before the task, captured before the implementer is dispatched, and of its last commit). Older short-sha lines still parse.
  For the part-done task (§0's sync reported `T<k+1> in progress: <first>..<last>`) that
  HEAD is already past the task's commits, so the range starts at `git rev-parse <first>^1`
  instead: with no new commit the line is `<first>^1..<last>`, never an empty `X..X`
  (the next sync stops on `empty range`), and the part-done commits fall inside the task's range.
- Every judgment call: `studio-state ledger "T<n> Ruling: <decision> — <why> — <cost if wrong>"`.
  The SDD ledger under `.superpowers/sdd/` remains the recovery map for the
  loop; the feature ledger (`.studio/ledger/<feature>.md`) carries the rulings
  the user reads.
- Every review finding that changed the code: `studio-state ledger "T<n> Review: <one line>"`.
- Commit `.studio/ledger/` with each task's commits; it is part of the
  feature and merges with it.

Once isolated (§0), stop only for: an irreversible, destructive or
security-sensitive operation (`perm`); a plan too broken to follow
(`scope`); no Godot binary (`studio-test` or `studio-run` exit 2, `env`);
the test framework not installed (`studio-test` exit 3, `env`). Each Stop
names its category (§8, Every stop). Pushing this branch and opening its PR are not
ask-first side effects; no session merges anything in any run mode:
nothing is merged into `main` (the default branch) by a session, and under
a lane the runner lands the story. Everything else is a ruling.
A check that disagrees with a pinned reference is neither a stop nor a
plan too broken to follow: it is a Block (§6a).

## 6a. Blocks

A **Block** is a check whose result disagrees with a **pinned reference** the
unit must not change: a frozen fixture, a golden, an approved value or a
capture. A reference is pinned when the plan, its `## Decisions`, its
`## Global Constraints` or the spec says it is frozen, approved, golden or a
capture, or when the plan's task says a difference "blocks" (or "BLOCKS").

A plan that says a difference blocks is a plan that works: it asks for this
procedure. The check goes pending, the finding is written down for the
author, and the story carries on. A Block never holds a story and is never
a `Stop:`.

Everything else stays as it is:

- A failing check against a reference that is not pinned is ordinary work:
  fix the code, TDD as usual.
- A check that cannot run at all is a Stop, never a Block, even when it
  compares against a pinned reference. These join §6's stop list (under
  `--one`, §8's stop rule):
  - A missing tool: a tool not on PATH (`ffmpeg: command not found`), an
    interpreter that cannot import (the environment, not the code under
    test), the engine missing;
  - setup failed, a push rejected, a gate timed out.
- When it is unclear whether a reference is pinned, it is not a Block:
  record a `Ruling:` and fix the code, or Stop when the fix would change the
  reference.

**Procedure.** For each Block, in order:

1. **Pending marker.** Mark pending only the failing assertions — one test
   or case, never a whole file or suite — with the framework's own pending
   or skip, and the reason
   `BLOCKED <story> <check>: <key> — expected <a>, got <b> — <where>`:
   - GUT: `pending("BLOCKED …")`, then `return`;
   - vitest/jest: `it.skip("BLOCKED … <title>")`;
   - pytest: `pytest.skip("BLOCKED …")`.

   Every other assertion stays live. `<story>` is `$STUDIO_STORY`, else the
   feature slug; `<check>` is the test's name.
2. **Blocks file entry.** Append one entry to the blocks file: the path on
   the `blocks: <path>` line that `studio-brief task <n>` prints (every task
   prints the same path; a check, final or gate unit runs
   `studio-brief task 1` for it, §8 Inputs). A missing file is created with the header
   `# <slug> — blocked checks` and the line
   `A run names a failed check against a pinned reference and carries on. It never resolves a block itself: the author rules.`
   The entry:

   ```
   ## <story> B<k> — <check> — OPEN
   - **Where:** <test file:line, and the reference's path>
   - **Check:** <what it asserts>
   - **Expected / actual:** <key>: <reference value> vs <produced value>
   - **Why it is pinned:** <the plan/spec line that freezes it>
   - **Task:** T<n>, <YYYY-MM-DD>
   - **Options for the author:** <one line each, when the unit can see them>
   ```

   `<k>` is the next number among this story's `## <story> B<k>` entries:
   each story numbers its own, so parallel lanes never renumber each other.
3. **Ledger.**
   `studio-state ledger "T<n> Block: <check> — <key>: <a> vs <b> — blocks <path>"`.
   The prefix is `check` in a check unit, `final` in the final fix wave and
   `gate` in a gate repair (§11) or a `fix(gate)` round (§7 step 1).
4. **Commit and complete.** Commit the marker, the blocks file and the
   ledger with the task's commits, then complete the task as §4a rule 6 and
   §6 say: `studio-state set task n/N` and the `T<n> complete` line. The
   pending check is not a red test (the framework reports it as pending or
   skipped, not failed), and it meets §3's "then passes" and §4's
   `unit` item: the reviewer checks the marker instead.
   No `Stop:` line is written. Under `--one` the unit pushes and ends as
   progress; the next unit takes the next task (§8: still never more than
   one).
   A check unit, the final fix wave or a gate repair commits the same way
   and ends as it would on green (`check done …`, `final review done`,
   `Repair: gate — …`).
5. **Never.**
   Never regenerate, re-capture, loosen, re-approve or edit the pinned reference to get green,
   and never widen the pending marker beyond the failing assertions. Either
   is a Critical review finding.
   Marking pending a check whose reference is not pinned is a Critical finding (a fake Block).

**Where it applies:**

- a task's implementer or fixer (§2, §4a);
- the check unit (§8);
- the final fix wave (§5 step 5);
- a gate repair (§11): a red finish gate whose failure is a pinned-reference
  mismatch.

The runner never reads a `Block:` line as an outcome: like a ruling, it is
a record for the reader, and it reaches the PR body (§7 step 4).

## 7. Finish

This replaces SDD's last step: never invoke its branch-finishing skill. Run
it once §5 is done, with no question to the user:

A finish records operator messages at §0's recording point and commits them with its next ledger commit (see §8, Operator messages).

1. **Gate.** Invoke `superpowers:verification-before-completion` and run,
   fresh, from the worktree root, each with its summary line shown in the
   report:
   - `studio-test` — exit 0;
   - `studio-lint` — exit 0, or exit 3 (gdtoolkit not installed: noted in
     the gate line, not red);
   - `studio-run --seconds 10` — exit 0 (it exits 1 on `SCRIPT ERROR` or
     `ERROR:` in the run log);
   - `studio-setup gate` — exit 0 (it runs the project's `gate_command` under the
     gate lock; silent when unset). A non-zero exit is a red gate.
     When `studio-test` printed `gate_covers_tests is set`, it already ran
     `gate_command`: skip this line, and its green line counts for both.

   Exit 2 from `studio-test` or `studio-run`: stop and show the printed
   message — usually `GODOT_PATH` is unset; `studio-dispatch` also exits 2
   when it finds no studio root, engine or adapter — and do not set
   `stage idle`. Exit 3 from `studio-test`: stop with the printed hint. A
   stop here leaves the session in the worktree; a re-run resumes in place,
   at the gate (§0, Where to start).

   Any other non-zero exit is a red gate: one fresh fixer (the owning role
   per §5 step 5, with the failing output) commits `fix(gate): <summary>`,
   then the whole gate re-runs. The gate runs at most three times: after
   the third red run, dispatch no fixer and continue the finish with the PR
   opened as a **draft**, the gate line showing the failure, and
   `studio-state ledger "Ruling: gate red after three fix rounds — <failing command and line> — <cost if wrong>"`.
2. **Play list.** Build it in this session, with no agent: every
   `T<n> Playtest item:` and `T<n> Visual:` line in `studio-state show`, and
   every row of the spec's `## Feel targets` whose check column says
   `playtest`, merged where two describe the same check. Each item is one
   line, `P<k> <do> → <expect> → fail looks like: <fail>`. Up to five items:
   all of them. More than five: the five that cover acceptance criteria and
   feel targets lead as `P1`–`P5`, and the rest follow under `Also:`,
   numbered on from `P6`. No source lines: the list is the single line
   `nothing to play`. Record each item:
   `studio-state ledger "P<k> Play: <item text>"`.
3. **PROGRESS.** When the project has `docs/game-dev/PROGRESS.md`, dispatch
   `game-dev:producer` (`subagent_type: "game-dev:producer"`) with the plan
   path, the spec path, the feature ledger's absolute path
   (`<worktree>/.studio/ledger/<slug>.md`, the file `studio-state show`
   prints under `## Feature ledger: <slug>` — the producer has no Bash, so it
   reads the file instead of running `studio-state`), the play list, the
   branch name and the PROGRESS path. It adds the entry on the branch and
   reports the milestone gate: `gate met: <current> → <next>` or
   `gate not met: …`. Commit it:
   `git add docs/game-dev/PROGRESS.md`, then (only when it succeeded)
   `git commit -m "docs(progress): <topic>"`, as two calls.
   On `gate met`: `studio-state set milestone <next>` (writes the project's milestone: the main checkout's pointer, from any checkout). On `gate not met`:
   `milestone` stays, and its missing list goes in the report. Without the
   file: skip this step and say so in the report.
4. **Push and PR.** `<branch>` is `git branch --show-current`; `<base>` is
   §0's base.
   - When `<branch>` is the default branch (§0, Feature-checkout
     procedures; the user consented to work in place), push nothing and
     open no PR: the report says the work is committed locally on
     `<branch>`, and step 5's line is `shipped <branch> (local, default branch)`.
   - Otherwise, first write the PR body file,
     `<git dir>/game-dev-pr-body.md` (run `git rev-parse --git-dir` and write its output
     in the path) — inside the
     repository's metadata, never committed. It holds, in order: the spec's
     `## Purpose`; `## Acceptance criteria` as a `- [ ]` checklist;
     `## Play before merging` (the play list); `## Rulings` (every `Ruling:`
     line of the feature ledger, in order, each with its cost if wrong);
     `## Blocks` (every `Block:` line of the feature ledger, in order; then,
     for each distinct `— blocks <path>` in those lines, the path and that
     file's `## <story> B<k>` entries for this story; `(none)` when there is
     no `Block:` line); the
     final review verdict line; the gate line
     (`Gate: studio-test <summary> · studio-lint <exit and summary> · studio-run <exit>`).
     A PR with Blocks is still ready unless another rule makes it a draft.
   - Then `git push -u origin <branch>`, then `gh pr view --json url` on the
     branch: when a PR exists, it is the PR (no second one). Otherwise
     `gh pr create --base <base> --title "<spec title>" --body-file <body file>`,
     adding `--draft` when `omega-mode show` lists `autopilot`, when
     `omega-mode show` fails (it exits 1 without `CLAUDE_CODE_SESSION_ID`;
     an unknown mode counts as autopilot), or when step 1 ended red.
   - `gh auth status` failing or a failed `gh pr create`, in every mode
     (`--one` included): keep the body file, say which failed, print the
     body path, and continue.
   - No `origin` remote or a rejected push (never force-push), outside `--one`
     (an interactive finish): keep the body file, say which failed, print
     the body path, and continue; under `--one`, a missing `origin`
     counts as a failed push and §8's push rule applies.
     Never merge: no session merges into `main` (the default branch) in any run mode; the runner lands.
5. **State.** First check step 4 ran (#143): on a branch that is not the
   default branch, with `gh auth status` passing, `gh pr view <branch> --json url`
   must print the PR's url. When it does not, step 4 was skipped: run it now
   (the body file, the push, `gh pr create`). `shipped <branch>` with no PR on
   such a branch is a finish error, never a finish; only a step 4 failure that
   was said (`gh auth status` failing, a failed `gh pr create`) ships the branch
   name. Then
   `studio-state ledger "shipped <PR url, or the branch name when there is no PR>"`;
   commit the ledger
   (`git add .studio/ledger`, then, only when it succeeded,
   `git commit -m "chore(studio): <topic> finished"`, as two calls)
   and push it when step 4 pushed. Then:
   `studio-state set stage idle`; `studio-state set task -`.
   Leave `spec`, `plan` and `branch` as they are: `branch` keeps the feature
   branch until the next new run clears it.
6. **Leave the feature checkout.** The worktree and its branch stay on disk
   for `/game-dev:playtest` and `/game-dev:review`. Call `ExitWorktree` with
   `action: "keep"` unconditionally. It is a no-op that says so when no
   `EnterWorktree` session is active, and it is the only step that moves the
   directory `/clear` returns to: an `EnterWorktree` made before a `/clear`
   in this process is still active, though this conversation does not
   remember it. When it reports no active session and
   `git rev-parse --git-dir` differs from `git rev-parse --git-common-dir`
   (you are still in a linked worktree):
   - `cd` to the main checkout (the first `worktree` line of
     `git worktree list --porcelain`);
   - unless this run entered the worktree with `cd` itself (the git fallback
     of the Enter procedure or of `superpowers:using-git-worktrees`), the
     session was launched in this worktree: put this line right before the
     report's `Next:` line: "This session started in the feature worktree,
     and /clear returns here: quit, then start claude-gd in
     `<main checkout>` before the next feature."

   Never skip this step. Without it, `/clear` returns the session to the
   worktree (`EnterWorktree` moves the session's original directory, and
   `/clear` resets to it), and `superpowers:using-git-worktrees` skips
   creation inside a linked worktree, so the next feature would be specced,
   planned and built on this branch and pushed into this PR.
   Under `--one`, see §8.
7. **Report**, in this order: the PR link (or the saved body path and the
   reason; on the default branch, that the work is committed locally); the
   play list, under `Play before merging`; the rulings, each with its cost
   if wrong, and the Blocks; the producer's gate result (milestone `<a> → <b>`, the missing
   list, or PROGRESS skipped); the final review verdict line; the gate
   line; and the last line, verbatim:

   ```
   Next: play the list; merge when it passes; report failures with /game-dev:playtest <what failed>; /clear before the next feature.
   ```

   Under `--one`, see §8.

**Under a lane**, the steps above change as follows; the run mode is the
runner's (`STUDIO_RUN`'s header), and the base is `origin/<Target>`.
A manifest's `Final base:` is the runner's: it sets the final PR's base and what the final step merges, never a unit's base or PR:

- **Integration:** step 1 runs once, the story's one test run;
  `studio-test` and `studio-run` each run as a foreground Bash call with `timeout` set to `$BASH_MAX_TIMEOUT_MS`, never in the background (§0, The gate runs in the foreground: a call waits on the gate lock by blocking).
  `studio-setup` and `studio-setup gate` run the same way.
  A gate call that outlives its `timeout` and is moved to the background is a timed-out gate: the finish runs
  `studio-state ledger "Stop: gate timed out — <command> ran past <n> min"`, a hard stop like those below.
  Step 1's red-gate loop does not run under a lane:
  the gate runs once, no `fix(gate)` round follows, and a red gate never ships.
  Exit codes keep step 1's meaning: `studio-lint` exit 3 (gdtoolkit not installed) is noted in the gate line, not red, and the story goes on.
  `studio-test` or `studio-run` exit 2 and `studio-test` exit 3 are step 1's hard stops: the finish runs
  `studio-state ledger "Stop: [env] <the printed message>"` (not `gate red`), and ends as below.
  Any other non-zero exit is a red gate: the finish runs
  `studio-state ledger "Stop: gate red — <failing command and line>"`.
  A non-zero `studio-setup gate` is the same red gate:
  `studio-state ledger "Stop: gate red — gate_command exit <n> — log <path>"`
  (the path from its stderr line). Outside a lane it takes step 1's three `fix(gate)`
  rounds, then the draft PR.
  Each stop is committed as §8's stops are committed, writes no `shipped` line, pushes
  nothing further, and ends the turn; steps 2–6 do not run. A `gate red` stop
  is the one the runner repairs: it launches the gate-repair unit (§11), then
  a fresh finish that runs this gate again, up to `overnight.gate_repairs`
  times. Every other stop here is hard: the runner records the story stopped.
  Otherwise step 3 (PROGRESS) is skipped; step 4 pushes `<Branch>` and
  opens no PR; `studio-state ledger "shipped <Branch>"`.
- **Direct:** step 1 runs as under **Integration** (`gate_command` included;
  a `gate red` stop goes to the gate repair, §11, not to the landing);
  step 3 is skipped; step 4 pushes, then does this: open a **draft** PR into the default branch
  (`--base <Target>`); `studio-state ledger "shipped <url>"`, never `shipped <Branch>`
  (step 5's check). Should a finish still end with no PR, the runner opens the
  draft PR itself from the ledger and lands it; a landing that fails holds the
  story (`held landing failed (…)`) rather than stopping it, so its dependents
  wait for a `resume`.
- Under a lane, step 5 still commits the ledger (`shipped …`) and pushes it
  when step 4 pushed: the runner confirms a landing from the `shipped` line on origin/<Branch>. Then `studio-state set stage idle` and
  `studio-state set task -` as written.
- On a git write that fails with `could not lock` or `cannot lock ref`, use
  §0's retry rule.
- No session merges anything: the runner lands the story.

## 8. One unit (--one)

`--one` is how `studio-overnight` drives this skill: one fresh headless
session per unit, with `OMEGA_AUTOPILOT=1` set, so `omega-mode show` lists
`autopilot source=env` and its phase 2 rules hold. Under `--one` this skill
runs exactly one unit, writes its state, commits, pushes, and ends the turn.

- **Inputs:**
  - the orchestrator reads only `studio-brief task <n>` (a task unit) or
    `studio-brief final` (the final review), plus the files its implementer
    or reviewer reports name; a check unit reads only `studio-brief check <k>` (k from `task`);
  - a task unit whose §0 sync reported `T<k+1> in progress: <first>..<last>` adds to the
    implementer's brief: `commits already on the branch for this task: <first>..<last> — check and finish them; do not start over`;
  - a `T<n> checkpoint:` part in `studio-brief task <n>`, or a `RUNNER NOTE` block, goes in the implementer's brief: `previous attempt: <text> — continue from "next"; do not redo "done" steps unless a file their evidence names has changed since`;
    in a final-review unit, a `final-review checkpoint:` part in `studio-brief final`, or a `RUNNER NOTE` block, goes in its reviewer's or fix wave's brief the same way;
  - `studio-brief task <n>` ends with a `blocks: <path>` line: that path is
    the blocks file (§6a step 2), and it goes in the implementer's brief (§2);
    a check unit, a final-review unit and a gate repair (§11) also read the
    `blocks:` line of `studio-brief task 1`, only when a Block occurs (§6a);
  - it never reads the plan or the spec whole, and
    never runs SDD's pre-flight conflict scan
    (the plan session ran it, and its rulings are in `## Decisions`);
  - the task brief and the per-task reviewer brief (§2, §4) are built from
    that output;
  - for a single-plan plan with no `## Global Constraints` or a task with no
    `Spec:`, `studio-brief` prints a one-line note and exits 0: use it all
    the same.
- **Which unit:** exactly the one §0's *Where to start* picks (the check unit
  first when `check requested` stands, else the task, review or finish case).
  - `check requested` without `check done`, both read in the feature ledger's truth
    region (after the last `adopt reset` line): the check unit
    (below), before any task, final review or finish.
  - `task k/N` with k < N: one SDD task, `T<k+1>`.
  - `N/N` without a `final review done` line: §5 as a whole, the fix wave
    included, through step 6; §7 is not started — it is the next unit.
  - `N/N` with that line: §7 steps 1–6.
  - Never more than one.
- **Check unit:** the work an adopted story arrived with (tasks 1..k) is checked as a whole
  before anything builds on it. It runs, in order:
  1. `studio-test`, then `studio-setup gate` (once: when `studio-test` printed
     `gate_covers_tests is set`, it already ran `gate_command`, so skip `studio-setup gate`);
  2. a review with the final-review rubric (§5's reviewer brief) of the range in
     `studio-brief check <k>` against tasks 1..k;
  3. fixes in this unit, each committed `fix(check): <summary>` with
     `studio-state ledger "check Ruling: <decision> — <why> — <cost if wrong>"`;
  4. then `studio-state ledger "check done <full sha>..<full sha>"` (`git rev-parse` of
     HEAD before the first fix, captured before any fix is made, and of the last fix
     commit), or `check done none` when it made no fix commit; commit, push.

  `check 0` means no finished range: run the gates only, then `check done none`.
  A `studio-brief check <k>` exit 1 is a Stop (`Stop: check — <its stderr line>`), held.

  A finding it cannot fix, or a red gate it cannot make green:
  `studio-state ledger "Stop: check — <reason>"`, committed as stops are. `k` never changes.
  A check that disagrees with a pinned reference is not such a finding: it is
  a Block (§6a), ledgered `check Block: <check> — <key>: <a> vs <b> — blocks <path>`,
  and the unit goes on to `check done …`.
- **Cutting SDD's loop:** invoke SDD as §1 says. Once the task is complete
  (§4a rule 6) and §6's writes are done (`set task n/N`, the `T<n> complete`
  line, the ledger committed), no next implementer is dispatched, and when
  n = N §5 is not started.
  This overrides SDD's instruction to continue to the next task.
- **Checkpoint suite** (a task unit under a lane only): `STUDIO_SUITE_EVERY`
  is the runner's interval K (`0` or unset = off; a single-plan run never
  has it). After the task is complete and §6's writes are committed, when
  K > 0, this task's `Verify:` has no `suite` (that run already records
  `suite green`, §3), and the story ledger holds at least K
  `T<n> complete` lines since its last `suite green` line (or since its
  `base` line, when it has none), run `studio-test` in the foreground, as §0
  says the gate runs. A resumed story whose old `T<n> complete` lines have
  no `suite green` line counts from its `base` line, so its first
  checkpoint comes at once.
  - Green: `studio-state ledger "suite green T<n> <full sha>"` (`<full sha>`
    is `git rev-parse HEAD`), then commit the ledger, push, and end the unit.
  - Red: one fresh fixer of this task's `Role:` (§2's dispatch rule), with
    §4a rule 2's brief, the failing tests' output and the range since the last
    `suite green` line (or `base`). It commits `fix(suite): <summary>` and
    verifies with `studio-test --file` on the failing files, up to two
    rounds. Then `studio-test` once more. Green: record `suite green` as
    above, commit, push, end the unit.
  - Exit codes keep §7's lane meaning.
  - Still red: `studio-state ledger "Stop: gate red — checkpoint after T<n> — <failing line>"`,
    committed as stops are (§8's stop rule). The runner's gate-repair loop
    takes it (§11), counted against the same `overnight.gate_repairs`, and
    the story then resumes at the next task: `task` already counts this one.
  - The task stays complete throughout: its own tests passed and it was
    reviewed. A checkpoint never re-opens it.
- **What each unit writes:**
  - a task: the task's commits, `task n/N`, the `T<n>` ledger lines, a
    checkpoint's `suite green` line or `fix(suite)` commits when one ran, then
    `git push -u origin <branch>`;
  - the final review: the `fix(final)` commits, the `Review: final` and
    `final review done` lines committed, then the push;
  - the finish: §7 as written, its lane changes included (`P<k> Play:`
    lines; outside a lane or under direct, the draft PR and `shipped <url>`;
    under integration, no PR and `shipped <Branch>`; a red lane gate, `Stop:` and no `shipped` line;
    `stage idle`, `task -`).

  Under `--one`, a push that fails for any reason is a stop the first time
  it happens: run `studio-state ledger "Stop: push rejected — <git's last error line>"`,
  commit it as stops are committed, do not retry the push, and end the turn.
  This unit and every later unit never writes a `Ruling:` about a push. An
  earlier `Ruling: push rejected` line is a record only; it is not a stop and
  not a reason to skip a push.
- **Wrap-up** (§0, The deadline; also any end that leaves the task
  incomplete). Start nothing new. In order, each step only when the one
  before succeeded: commit the green fixes not yet committed (§4a rule 7;
  never a half edit or debug code);
  `studio-state ledger "T<n> checkpoint: done <steps/evidence paths>; left <steps>; next <first action>"`,
  one line of at most ~600 characters that names its evidence (logs, probe
  outputs) by path or sha, so the retry need not re-measure, and never the
  words `in progress`; when a review ran on the task, it names `review pass <k>` in its done
  (§4a rule 4 counts it); `git add .studio/ledger`;
  `git commit -m "chore(studio): checkpoint T<n>"`; push (`git push -u origin <branch>`, §8's push rule);
  end the turn. A final-review unit writes `final-review checkpoint: …` and
  commits `chore(studio): checkpoint final-review`. Repair units (§9, §11, §12)
  have no retry: they write
  `Stop: <kind> repair out of time — done …; left …` instead (`<kind>`:
  `land`, `sync`, `gate` or `debug`), committed as their red stop is. A check or
  finish unit commits and pushes its green fixes and ends the turn.
- **Every stop** (§0's preconditions and isolation stops, §6's hard-stop
  list, §7 step 1's exit 2 and exit 3, a red gate under a lane, a failed push
  (§8's push rule)): run
  `studio-state ledger "Stop: [<category>] <reason>"`, one line, the category
  in brackets, then the reason. The categories, in this order: `taste`, `scope`, `perm`, `env`, `human`.

  | Category | Meaning |
  |---|---|
  | `taste` | a design or feel call only a person can make |
  | `scope` | the spec or plan conflicts with itself or the code, or the work exceeds the story |
  | `perm` | it needs a permission, a credential, or an action no run may take (merge, force-push, secrets) |
  | `env` | the machine or the toolchain is broken (Godot or GUT missing, disk, gh auth, `studio-test` exit 2/3) |
  | `human` | any other decision that needs a person, named in the reason |

  - The fixed-text stops this skill prescribes keep their exact text, with
    no category: `gate red — `, `gate timed out`, `gate repair red — `,
    `land repair red — `, `sync repair red — `, `<kind> repair out of time — `,
    `push rejected — `, `worktree setup`, `adopt sync — `, `check — `.
  - "can't find the cause", "nondeterminism" and "flaky" are not stop reasons:
    diagnose with `superpowers:systematic-debugging`; fixing the root cause is
    always in scope. Relaxing, skipping or loosening a check is never the offered fix.
  - Under a lane, a task unit's Stop with no category (or another word) gets
    a debug-repair unit (§12, `overnight.stop_repairs`) before the story holds.

  Where:
  - Once §0 step (c) has recorded `branch` — or a resume has entered the
    feature checkout its recorded `branch` names — in the feature checkout,
    then commit it there:
    `git add .studio/ledger`, then (only when it succeeded) `git commit -m "chore(studio): stop"`,
    as two calls.
  - Any stop before that — §0's preconditions, §0 (a)'s stops, and a stop
    before step (c) has recorded `branch`, the ancestor check's failed
    fast-forward inside the worktree a new run just created included —
    writes its `Stop:` line in the checkout this session was launched in
    (its starting working directory: the runner's start directory, which
    the runner always reads). If the session has already entered a new
    worktree, return there first (`ExitWorktree` `action: "keep"`, or `cd`
    to that directory), then run `studio-state ledger` there.
    That line is never committed, whatever branch is checked out: a hard
    stop needs a human, and the runner's preflight refuses a dirty ledger
    on the re-run.

  Then end the turn.
- **A Block is not a stop (§6a).** A check that disagrees with a pinned
  reference writes a `Block:` line (§6a step 3), never `Stop:`, even when
  the plan says the run "BLOCKS" on it. The unit marks only that check
  pending, appends its blocks-file entry, finishes its work (a task:
  `set task n/N` and `T<n> complete`), commits, pushes and ends as progress.
  A check that cannot run (a missing tool, an interpreter that cannot
  import) is still a stop.
- **§7 step 6, headless:** `ExitWorktree` `action: "keep"` runs as written.
  The "started in the feature worktree" note and the `Next:` line are
  skipped, because no human reads this session.
- **No handoff:** `--one` never runs `omega:handoff`. The runner's
  `report.md` is the morning report.
- `--one` with `--inline` is refused with a `Stop:` line (subagent-driven
  only).

### Operator messages (overnight units)

In an overnight unit the runner's hook may add an `OPERATOR MESSAGES`
block to the session, at its start or after any tool call. Each message is an instruction from the user. Follow it by its scope:

- `story` — follow it for the rest of the story, and record it in
  the **feature checkout's** ledger, single-quoted, exactly as the block prints it:
  `studio-state ledger 'Directive <id>: <text>'`.
- `task` — follow it until task `T<n>` is complete, and record it the same
  way: `studio-state ledger 'Directive <id> T<n>: <text>'`. It retires by
  itself when `T<n>` completes: no line.
- `unit` — follow it in this unit only. Do not record it.
- `retire` — stop following directive `<target>`, and record
  `studio-state ledger 'Directive <target> retired'` the same way.
- `note` — a `RUNNER NOTE` block: the runner's account of the previous
  attempt of `<label>` (`T<n>` or `final-review`), not an instruction. It goes in the brief (§8, Inputs).
  Never record it.

**Delivered to a subagent.** While you wait on a subagent, a message can reach
it instead (its block says `delivered to you as a subagent`; a subagent never
gets a `RUNNER NOTE`). The subagent applies it and records nothing. Your next
tool call (normally the subagent's return) shows the message under `already
delivered to a subagent (<agent id>)`: follow and record it by its scope as
above, and do not redo what the subagent's report says it applied. If the unit
ends before you make another tool call, the message goes back to pending for
the next unit.
With several subagents running at once, whichever makes the next tool call
claims the message, even a read-only reviewer or an Explore helper that cannot
act on it. It is still shown to you at your next tool call, so apply it
yourself, or in your next brief, when the subagent that took it could not.

**Recording point.** Record only at your unit kind's point. An earlier line
is overwritten, or makes a merge abort:
- §0 units, single-plan: after §0 step (c) (after its `base <noted branch>`
  line when it writes one); never before the fast-forward.
- §0 units, lane: after the `docs(<id>): …` docs-sync commit (when there is one) and the `base origin/<Target>` line.
  The docs sync replaces the story ledger.
- §9 (`--land`), §11 (`--gate-repair`) and §12 (`--debug-repair`) units: after their **Enter the feature checkout** step.

A message that arrives earlier is remembered and recorded at that point.

**Commit and push.** The line is committed with the unit's next ledger commit
and pushed only when that commit is pushed: a red stop pushes nothing. A
line recorded after the unit's last ledger commit
is committed in a `chore(studio): ledger` commit before the unit ends
(`git add .studio/ledger`, then, only when it succeeded,
`git commit -m "chore(studio): ledger"`, as two calls), and is
pushed under the same rule (a rejected push: §8's push rule).

**Conflicts.** If a message conflicts with the approved plan or spec,
follow it for how you work; for what you build, record a `Stop: [scope] …` with the conflict instead (§8's stop rule).

After the unit, the runner checks that each `story`, `task` and `retire` message it
delivered has its line in the feature ledger. An unrecorded one is delivered
again, and repeated misses hold the story.

## 9. Landing repair (--land)

The runner launches this unit when a landing conflicts or the merge command
refuses: prompt `/game-dev:execute --land`, from the start checkout, with
`STUDIO_STORY`, `STUDIO_RUN`, `OMEGA_AUTOPILOT=1` and `STUDIO_REPAIR` set.
It bypasses §0's stage gate: these preconditions replace it, and any miss is
a `Stop:` line (§8's stop rule).

- **Enter the feature checkout** through `studio-state worktree`, first:
  the ledger the checks below read is the feature checkout's.
- **Operator messages** are recorded here, after entering (see §8, Operator messages).
- **Preconditions:** `stage idle`, a `shipped` line in the ledger, and
  `STUDIO_REPAIR` set. For `STUDIO_REPAIR=sync:<ref>` they are `stage execute`
  in place of `stage idle` and a `shipped` line, and `STUDIO_REPAIR=sync:<ref>` set.
- **The `sync:<ref>` form** merges a peer run's ref into the feature branch:
  enter the feature checkout as above, `git fetch origin`, then
  `git merge <ref>`. Resolve the conflict with one fresh fixer (§4a's brief).
  Gate with `studio-test --file <path>[,<path>…]`: one run of the test files
  the resolution touched, as §11 scopes it, up to three rounds. Green: commit `fix(sync): <summary>`, push,
  `studio-state ledger "Synced: <summary>"`, committed and pushed (a rejected push: §8's push rule). Red after
  three rounds: `studio-state ledger "Stop: sync repair red — <failing line>"`,
  committed, not pushed. The next task's `Verify:` and the finish gate cover
  the rest. The `origin/<Target>` form below is unchanged.
- **Merge the target:** `git fetch origin`, then
  `git merge --no-edit origin/<Target>`. Merge, never rebase: the branch is
  already pushed and force-push is denied.
- **Resolve:** `STUDIO_REPAIR=conflict` means that merge conflicts.
  `STUDIO_REPAIR=red:<log path>` means the merge command refused: read the
  landing log at that path. Dispatch one fresh fixer (§5 step 5's owning
  role) with the conflict, or with the failing output from the log.
- **Blocks files** (§6a): in either form, a conflict in a blocks file
  (`*-blocks.md`) is resolved by keeping both sides' entries, the target's
  (or `<ref>`'s) first; entries are never renumbered.
- **Gate:** the story's gate, §7 step 1, through `studio-test` (which holds the gate lock).
  This unit overrides §7's lane rule that the gate runs once: it runs up to three times.
  The same fixer (or a fresh one given the failing output) fixes between runs.
  Exit codes keep §7's lane meaning: `studio-lint` exit 3 is not red;
  `studio-test` or `studio-run` exit 2 and `studio-test` exit 3 are hard stops that end the unit at once with `studio-state ledger "Stop: [env] <the printed message>"`, committed and not pushed.
- **Commit and record:** commit `fix(land): <summary>`, push the story
  branch, then `studio-state ledger "Repair: <summary>"`, committed and
  pushed (a rejected push: §8's push rule). The runner reads that `Repair:` line to retry the landing once.
- **Red after three runs:** `studio-state ledger "Stop: land repair red — <failing line>"`.
  Commit the Stop line; do not push it: a red merge head never reaches origin/<Branch>, which keeps its `shipped` line. The runner reads the ledger from the feature checkout. End the turn.
- A git write whose stderr says `could not lock` or `cannot lock ref` is retried, as §0 and §7 do.
- **Never lands:** no session merges into `main` (the default branch) in any
  run mode; the runner lands. This unit never merges into the target, never
  pushes the target or `main`, and never runs the merge command.
- One unit: end the turn.

## 10. Run progress (--progress)

The runner launches this unit once per run, after the stories: prompt
`/game-dev:execute --progress`, `OMEGA_AUTOPILOT=1`, cwd the run's progress
worktree (integration: the integration worktree; direct: `progress/<slug>`),
`STUDIO_RUN` set and no `STUDIO_STORY`. It bypasses §0's stage gate and
isolation: the state is idle after the stories' `reset --keep-ledger`, and
there is no plan to read.

- **Preconditions:** cwd is a git worktree, `STUDIO_RUN names a readable manifest`,
  and `docs/game-dev/PROGRESS.md` exists. Otherwise `Stop: [<category>] <reason>` and end the turn.
- **One `game-dev:producer` dispatch**, briefed with the manifest at
  `$STUDIO_RUN` and, for each landed story (`landed.tsv` in
  `<STATE_ROOT>/.studio/runs/<slug>/`), its spec's `## Purpose` and its story
  ledger, read with `git show <landed sha>:.studio/ledger/<id>.md`.
- **One PROGRESS entry for the run**, committed as `docs(progress): <slug>`.
  A unit that makes no commit is red.
- **It does not push** and no session merges into `main` (the default
  branch) in any run mode: the runner pushes and lands the entry.
- One unit: end the turn.

## 11. Gate repair (--gate-repair)

The runner launches this unit under a lane after a red finish gate or a red checkpoint (§8)
(`Stop: gate red — …`, §7's lane rules) when the story has gate
repairs left (`overnight.gate_repairs`): prompt
`/game-dev:execute --gate-repair`, from the start checkout, with the
story's env (`STUDIO_STORY`, `STUDIO_RUN`, `STUDIO_DOCS_REV`,
`OMEGA_AUTOPILOT=1`, `BASH_DEFAULT_TIMEOUT_MS`, `BASH_MAX_TIMEOUT_MS`,
`STUDIO_GATE_MINUTES`) and
`STUDIO_REPAIR=gate:<log>` set. `<log>` is the newest `studio-test` log of
the feature checkout (`.studio/reports/test-<stamp>.log`), or `-` when there
is none; a `gate_command` Stop names its own log in the Stop line, and that is `<log>`. It bypasses §0's stage gate: these preconditions replace it, and
any miss is a `Stop:` line (§8's stop rule).

A full gate can take most of a session, so this unit never runs it: it
fixes, proves the fix on what failed, and records the repair. The runner
then resumes the story: the next task, or a fresh finish, which runs the full gate once (§7).

- **Enter the feature checkout** through `studio-state worktree`, first:
  the `Stop: gate red` line is in the feature checkout's ledger only, so
  the checks below read it there. A miss before entering is §8's stop in
  the start checkout.
- **Operator messages** are recorded here, after entering (see §8, Operator messages).
- **Preconditions:** `stage execute`, no `shipped` line in the feature
  ledger, its latest `Stop:` line is a `gate red` one (or a `gate repair
  out of time` one: an earlier repair cut short at wrap-up, §8, and resumed),
  and `STUDIO_REPAIR` starts with `gate:`. They also hold in the middle of a story: a red
  checkpoint suite (§8) ends with `Stop: gate red — checkpoint after T<n> — …`
  while `task` is below `N`. Repair it the same way; the runner then resumes
  at the next task, and the finish gate is still run once at the end.
- **Read the failure:** the newest `Stop: gate red — <failing command and line>`
  line names the red command (after an out-of-time repair, also read its
  `done …; left …`). For `studio-test`, read the failing tests'
  names and output from the log at `<log>` (for `gate_command`, the log the Stop
  line names); when `<log>` is `-` or shows no
  failure, the Stop line's failing line is the failure.
- **Fix:** dispatch one fresh fixer (§5 step 5's owning role) with the
  failing output. It commits `fix(gate): <summary>`.
- **A pinned-reference mismatch** (a red test that disagrees with a pinned
  reference) is a Block, not a fix: §6a's procedure with prefix `gate`,
  `gate Block: <check> — <key>: <a> vs <b> — blocks <path>`. The verify run
  below then sees it pending, and the unit records its `Repair:` line.
- **Verify what failed, not the whole gate:** when the Stop names `gate_command`,
  verify with the command that failed: `studio-setup gate`; otherwise
  `studio-test --file <path>[,<path>…]` with every
  failing test file; `studio-run --seconds 10` or `studio-lint` when that was
  the red command. The gate-routed ones (`studio-test`, `studio-run`,
  `studio-setup gate`) run as a foreground Bash call with `timeout` set to
  `$BASH_MAX_TIMEOUT_MS` (§7's lane rule); `studio-lint` keeps the default
  cap (§0). Up to three rounds, a round
  being one run of every failing file (or of the red command); the same
  fixer (or a fresh one given the new failing output) fixes between
  rounds. Exit codes keep §7's lane meaning: `studio-lint` exit 3 is not red;
  `studio-test` or `studio-run` exit 2 and `studio-test` exit 3 are hard
  stops that end the unit at once with
  `studio-state ledger "Stop: [env] <the printed message>"`, committed.
- **Record:** `studio-state ledger "Repair: gate — <summary>"`, commit the
  ledger (`git add .studio/ledger`, then, only when it succeeded,
  `git commit -m "chore(studio): gate repair"`, as two calls),
  then push the story branch (a rejected push: §8's push rule). The runner reads that `Repair:` line and
  resumes the story: the next task, or a fresh finish.
- **Red after three rounds:** `studio-state ledger "Stop: gate repair red — <failing line>"`,
  committed. It is a hard stop: the runner launches no further repair.
- A git write whose stderr says `could not lock` or `cannot lock ref` is retried, as §0 and §7 do.
- **Never ships, never lands:** no `shipped` line, no PR, no change to
  `stage` or `task`. No session merges into `main` (the default branch) in
  any run mode; this unit never merges, never pushes the target or `main`,
  and never runs the merge command.
- One unit: end the turn.

## 12. Debug repair (--debug-repair)

The runner launches this unit under a lane when a task unit's new `Stop:`
names no human-owned category and is not a fixed-text stop (§8, Every stop),
and the story has stop repairs left (`overnight.stop_repairs`): prompt
`/game-dev:execute --debug-repair`, from the start checkout, with the
story's env as in §11 and `STUDIO_REPAIR=stop:<label>` set (`<label>` is the
stopped task unit's `T<n>`). It bypasses §0's stage gate: these preconditions
replace it, and any miss is `Stop: [human] debug repair — <precondition>`.

- **Enter the feature checkout** through `studio-state worktree`, first:
  the Stop line is in the feature checkout's ledger only.
- **Operator messages** are recorded here, after entering (see §8, Operator messages).
  A `RUNNER NOTE` for the stopped task is context for the diagnosis, not a task to finish.
- **Preconditions:** `stage execute`, no `shipped` line in the feature
  ledger, its latest `Stop:` line names no human-owned category and is not a
  fixed-text stop, and `STUDIO_REPAIR` starts with `stop:`.
- **Diagnose:** invoke `superpowers:systematic-debugging` with the Stop line,
  the task's text (`studio-brief task <n>`) and the failing output. For a
  determinism failure, use the triage recipe: run the twins across processes
  and within one process. If they match across processes but differ within one,
  it is a reset the job runner misses (leaked state). If they differ across
  processes, look at wall clock, RNG or instance ids.
- **Fix:** dispatch one fresh fixer (§5 step 5's owning role) with the root
  cause. It commits `fix(stop): <summary>`. Relaxing, skipping or loosening a
  check is never the fix.
- **Verify what failed, not the whole gate:** `studio-test --file <path>[,<path>…]`
  with the failing test files, as a foreground Bash call with `timeout` set to
  `$BASH_MAX_TIMEOUT_MS`, up to three rounds as §11 counts them. `studio-test`
  or `studio-run` exit 2 and `studio-test` exit 3 end the unit at once with
  `studio-state ledger "Stop: [env] <the printed message>"`, committed.
- **Record:** `studio-state ledger "Repair: stop — <root cause>; <fix>"`, commit
  the ledger (`git add .studio/ledger`, then, only when it succeeded,
  `git commit -m "chore(studio): debug repair"`, as two calls), then push the
  story branch (a rejected push: §8's push rule). The runner reads that line
  and runs the task unit again.
- **No root cause, or the cause needs a person:**
  `studio-state ledger "Stop: [<category>] debug repair — <what was ruled out>; <the decision needed>"`,
  committed, with a human-owned category (`human` when no other fits). The
  runner never repairs a debug repair's own Stop.
- **Wrap-up** (§0, The deadline): a fix that passed its failing tests is
  committed and pushed with its `Repair: stop — …` line as above; otherwise
  `studio-state ledger "Stop: debug repair out of time — done …; left …"`,
  committed. The runner never repairs that Stop: the story holds with it,
  and a resume runs the task unit again.
- A git write whose stderr says `could not lock` or `cannot lock ref` is retried, as §0 and §7 do.
- **Never ships, never lands:** no `shipped` line, no PR, no change to
  `stage` or `task`. This unit never merges, never pushes the target or
  `main`, and never runs the merge command.
- One unit: end the turn.
