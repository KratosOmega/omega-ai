# omega-ai

Version-controlled Claude Code **studios** — each a plugin (skills, agents,
hooks) plus a small manifest — installable into its own isolated config
directory. Installing a studio never touches `~/.claude`. Switching between
assistants is a matter of which command you type.

## Studios

| Studio | Config root | Launch | Purpose |
|---|---|---|---|
| `game-dev` | `~/.claude-gamedev` | `claude-gd` | A small game studio: stage skills, role agents, Godot 4.x 2D toolkit |
| `general` | `~/.claude-general` | `claude-gen` | Minimal clean-room studio |

## Install

```sh
./install.sh game-dev
```

This creates `~/.claude-gamedev` with a rendered `CLAUDE.md`, a copied
`settings.json`, and links to the studio's `memory/` and `bin/`; writes a shim
at `~/.local/bin/claude-gd`; records the mode and the shim path in
`~/.claude-gamedev/.omega-ai-manifest`; and runs `doctor.sh`. The shim
launches Claude Code with `CLAUDE_CONFIG_DIR` pointing at the config root, the
studio's `bin/` and the global plugin's `bin/` on `PATH`, and two
`--plugin-dir` flags — `studios/game-dev/` and `shared/omega/`, the `omega`
global plugin every studio loads — so the studio's skills, agents and hooks
and the `/omega:*` skills load straight from this checkout — edit a skill and
it is live in the next session. The rendered `CLAUDE.md` imports
`memory/MEMORY.md`, the studio's own memory (see Memory below).

Add `~/.local/bin` to your `PATH` if it is not there already. Then:

```sh
claude       # your existing setup, unchanged
claude-gd    # the game-dev studio
```

The first `claude-gd` launch fetches the plugins the studio depends on
(superpowers, godot-prompter) into the isolated config root.

Options: `--mode copy` for a frozen snapshot (the studio is copied to
`~/.claude-gamedev/studio/`, the global plugin to `~/.claude-gamedev/global/`,
and both are loaded from there), `--target DIR` for a
different config root, `--shim-dir DIR` for a different shim location,
`--no-mcp` (accepted now; MCP registration arrives with the engine toolkit
in Plan 2), and `--dry-run` to see every action — including the removal of
a previous install's entries — without performing it. Reinstalling checks
that the studio's files are all present, then removes everything the
previous install recorded before writing anew. A reinstall keeps every top-level key you or Claude Code added to `settings.json` that the studio's template does not define, such as `agentPushNotifEnabled`, and names them; the template's own keys take its values. A copy whose template-owned values changed is still backed up to `settings.json.bak-<timestamp>`. The merge needs python3 — without it, or when the file is not valid JSON, the template is installed as is, with a warning naming the backup. The install exits non-zero
when the doctor finds a problem.

### Upgrading from `profiles/`

An install made by the earlier `profiles/` installer linked `skills/`,
`agents/`, `commands/` and `hooks/` into the config root and wrote a shim
without `--plugin-dir`. `doctor.sh` now reports that as a stale layout.
Run `./install.sh <studio>` again: the old manifest's entries are removed and
the new shim is written.

## Use

Inside `claude-gd`, in a Godot project:

| Command | Does |
|---|---|
| `/game-dev:studio` | Reads `.studio/STATE.md`, reports the stage and milestone, names the next step, routes freeform text |
| `/game-dev:brainstorm` | Batched questions → spec with GDD-lite sections → artifact page → **your approval** |
| `/game-dev:plan` | Tasks tagged `Role:` and `Verify: unit \| playtest \| visual`, producer scope cut → **your approval** |
| `/game-dev:execute` | Fresh role agent per task, reviewer after each, a standalone final review on Opus, the gate, a play list and a ready PR (never a merge); `--inline` for checkpointed execution |
| `/game-dev:review [scope]` | On demand, at any stage: the branch (or a range) against the spec; findings fixed by fresh agents; never changes the stage |
| `/game-dev:playtest <what failed>` | On demand: what you saw fail goes in; a bug, a fixed commit with a regression test, a push and one PR comment come out |
| `/game-dev:retro` | On demand: durable lessons from the feature's ledger into the studio's isolated memory |

`scaffold` arrives in the next release; the session bootstrap says so when
it is missing. State lives in the project's `.studio/STATE.md`, written only
through `studio-state`.

### Roles

Ten agents do the long-session work, each dispatched by a stage with a fresh
context: `game-dev:game-designer`, `level-designer`, `architect`,
`gameplay-programmer`, `tech-artist`, `feel-tuner`, `ui-designer`,
`producer`, `playtester`, `reviewer`. Their personas and output contracts
are in `studios/game-dev/agents/`; the role → godot-prompter skill map is
in `studios/game-dev/engines/godot/GUIDE.md`.

### Toolkit

The shim puts `studios/game-dev/bin/` on `PATH`. From a Godot project root:

| Verb | Does | Exit codes |
|---|---|---|
| `studio-test [PATH] \| <test.gd>… \| --file A.gd[,B.gd…]` | GUT headless with the project's `.gutconfig.json` (root or `tests/`), so its hooks run; JUnit XML and log in `.studio/reports/`. `--file` (repeatable, or a comma list), or test files given as arguments, runs only those scripts. A bare run (no arguments) with `gate_covers_tests: true` in `.studio/config.json` runs the project's `gate_command` instead (`studio-setup gate`: one gate hold; the command's failure is 1, a signal's 128+n passes through, and a refusal by `studio-setup` itself is 2, a stop); without it, inside an overnight unit, a bare run whose learned median × 1.2 is past the gate cap stops before it starts (124, `set gate_covers_tests, or run the suite in shards`) | 0 pass · 1 failures, no tests run, crash, or a failed import · 2 no Godot · 3 GUT missing · 4 missing test file · 121 an operator's `say --unit` ended it · 123 gate idle watchdog · 124 gate run cap · 125 gate runaway guard |
| `studio-test --slowest [N]` | The N slowest files and tests of the last report (default 10); reads only, never waits for the gate | 0 · 1 no report, or a bad N |
| `studio-run [--scene S] [--seconds N] [--windowed]` | Boots the project for N seconds and scans the log for script errors | 0 clean · 1 errors or a failed import · 2 no Godot · 124 gate run cap · 125 gate runaway guard |
| `studio-vitest [--dir D] [-t P] [ARG…]` | vitest through the gate from the node dir (`--dir`, else `node_dir`, else `.` with a `package.json`). Existing files as arguments run with 2 workers (short lane); a directory or no argument runs the suite with `node_workers` (default: half the physical cores, at least 2) | 0 pass · 1 fail · 2 no node dir or bad `node_workers` · 124 gate run cap · 125 gate runaway guard |
| `studio-tsc [--dir D]` | `tsc --noEmit` through the gate from the node dir | 0 · 1 errors · 2 no node dir · 124 gate run cap · 125 gate runaway guard |
| `studio-lint [PATH]` | `gdlint` and `gdformat --check` when gdtoolkit is installed | 0 clean · 1 findings · 3 not installed |
| `studio-state …` | Reads and writes `.studio/STATE.md` | 0 · 1 |
| `sdd-run [--skill S] <name> [ARG…]` | Runs a superpowers skill script that `sdd-script` locates (`exec bash <path> ARG…`), as one command word where `bash "$(sdd-script …)"` is refused by worktree isolation | the script's own · 1 script not found · 2 usage |
| `studio-docs-sync [--new] [<path>…]` | Checks the story's spec and plan (and `Context:` paths, with `--new` the ledger) out of `$STUDIO_DOCS_REV` and commits them only when they differ | 0 · 1 a git failure · 2 usage, or `STUDIO_DOCS_REV` / `STUDIO_STORY` unset |
| `studio-overnight start [<manifest>] \| status [--run] \| watch [--run] \| stop [--run \| --all] \| next \| check-id \| say \| said \| unsay \| hold \| resume \| settle [<slug> \| --all] [--dry-run]` | Runs approved plans unattended, one fresh headless session per unit, and takes messages and holds while it runs; `settle` cleans up after runs whose work is merged; see below | start: 0 done · 1 other ending · 2 refused; the channel verbs: 0 · 1 refused · 2 usage; check-id: 0 free · 1 taken · 2 usage; settle: 0 cleaned · 1 not confirmed or something left · 2 usage or no such record |

The verbs never name Godot; `studios/game-dev/engines/godot/` does. Godot is
found through `GODOT_PATH`, then `/Applications/Godot*.app`, then `godot` on
`PATH`. GUT is installed per project with the `Install:` line in
`engines/godot/GUIDE.md` (`studio-test` prints it when GUT is missing).

Before the engine runs, `studio-test` and `studio-run` check the import cache:
every `*.import` product and its `.md5` sidecar (outside directories Godot
does not scan), and the script class cache. The check takes 2–3 s. A fresh
worktree, an import cut off part way, or a branch that adds assets with their
`.import` files is imported first (24–130 s for phoenix). An import that fails
stops the run; one that succeeds but leaves products missing prints a warning
naming them, and the run goes on. An asset added without its `.import` file
is not detected. `studio-test` exits 1 when no tests ran. A Godot crash is
reported with the script it was running, or as one at shutdown.

### Overnight runs

`studio-overnight start` runs one approved plan to a draft PR. With a run
manifest (`docs/runs/<slug>.md`, written by `/omega:autopilot`) it runs several
stories as parallel lanes of dependency chains:

- Another run can be planned and started while one is live (several runs per
  project; `status`, `watch` and `stop` take `--run <slug>`, `stop --all` ends
  every run; `overnight.max_sessions`, default 6, caps sessions project-wide).
- `studio-overnight start <manifest>` runs the stories; `--dry-run` prints the
  chains and launch lines; `--detach` preflights in the foreground, then starts
  the runner in its own session, free of the chat's `CLAUDE*`, `OMEGA_*` and
  `STUDIO_*` variables (watch it with `status`, end it with `stop`).
  Both refuse a story seeded as not started (branch `-`) whose Branch another
  worktree has checked out, such as a design worktree: its lane could not
  enter it. `/omega:autopilot` seeds such a story half-done on that worktree.
- In direct mode the `--detach` setup check is tied to `origin/<Target>`, the
  default branch. A push to it during the check (15–20 min) makes the child
  refuse with "origin/<Target> moved since start --detach checked it". Re-run
  `start --detach`, start in the foreground, or use integration mode, where
  only the run pushes its Target.
- `studio-overnight next` reads the manifest and the ledgers and prints the one
  next planning command for the stories not yet planned.
- `studio-overnight check-id <id>` says whether a story id is free. Ledgers are
  keyed by story id and outlive the run, so an id once used in the project is
  never handed out again: `/omega:autopilot` proposes the ticket (`KAN-1541`)
  or `<slug>-S<n>` and checks each id; brainstorm, plan, `next` and `start`
  refuse a taken one, naming why and a free id to use instead.
- Two modes, set in the manifest. **integration**: the runner merges each
  shipped story into `integration/<slug>`, runs one full gate, and opens one
  draft PR into `main`; nothing reaches `main` until you land that PR. An
  optional manifest header `Final base: <branch>` (integration only; the
  branch must exist on origin) sends that PR into that branch instead: the
  final step merges it, story syncs merge it, and `status` and the report name
  it.
  **direct**: the runner merges each story into `main` through the project's
  `merge_command`, each dependent after its dependency. It runs from the
  story's worktree, where the PR branch is checked out, so a merge script that
  checks `HEAD` sees the PR head; the script is that worktree's copy only when
  it matches the start checkout's, and a story that changed it stops at
  landing. A finish that ended done with no PR (`shipped <branch>`) is not a
  failed landing: the runner opens the draft PR itself (title the spec's
  heading, body the story's ledger) and lands it; a `gh pr view` that fails is
  tried 3 times, and only a `gh pr list --head <branch> --state all` that
  succeeds empty reads as no PR (#143). Sessions never merge in either mode: inside a unit the
  `godot-guard.sh` hook refuses a run of the merge script (naming it in
  `git add`, a commit message or a ledger line is fine).
- A story's finish runs its full gate once per session. A red gate is not the
  end: the runner launches a gate-repair session, which fixes the failure and
  re-runs only the failing tests, then a fresh finish, which runs the full gate
  again. It does this up to `overnight.gate_repairs` times (default 2; 0 stops
  the story at the first red gate). Hard stops (no Godot, GUT missing, a
  timed-out gate) are never repaired. A gate repair that runs out of time
  writes `Stop: gate repair out of time — done …; left …`; the story holds,
  and `resume` goes back to the gate repair, not to a fresh finish.
- Every `Stop:` a unit writes names a human-owned category:
  `Stop: [taste|scope|perm|env|human] <reason>` (the fixed-text stops such as
  `gate red — …` keep their text). "Flaky", "nondeterminism" and "can't find
  the cause" are not stop reasons, and relaxing a check is never the fix.
  Under a lane, a task unit's Stop that names no category gets a
  debug-repair session first (`/game-dev:execute --debug-repair`,
  `model_repair`, `superpowers:systematic-debugging`): it finds the root
  cause, commits `fix(stop): …`, verifies the failing tests and ledgers
  `Repair: stop — <cause>; <fix>`, and the task runs again. Up to
  `overnight.stop_repairs` per story (default 1, range 0-3; 0 holds at once).
  A repair that stops itself, makes no progress, times out or stalls holds the
  story (`debug repair made no progress — after <reason>`, …); a repair's own
  Stop is never repaired.
- One gate lock per project (`.studio/gate.lock`): `studio-test`, `studio-run`,
  the merge command and the final gate take it, so only one test or gate run
  happens at a time across all lanes. With no config keys that is the whole
  story. A project can opt in to a **short slot** beside that main lane
  (`.studio/gate.short`): one niced run, killed after 5 min
  (`STUDIO_GATE_SHORT_SECONDS`), may share the project with a whole-suite
  `studio-test`. Only a short check enters it, by an argv whitelist:
  `studio-test --file` with 1-3 files, vitest on explicit files with
  `--minWorkers=1` and one `--maxWorkers=1|2`, `tsc --noEmit`, and `eslint` on
  explicit files. Everything else is exclusive. Nothing ever runs beside an
  exclusive holder or an exclusive waiter (a waiting exclusive caller closes the
  slot until it has run), and the slot is refused when the machine's load is
  at or above twice the physical core count. A refused short check waits in
  the main lane. `studio-gate --classify -- <cmd>` prints the class the gate
  would give a command (no lock taken). Three `.studio/config.json` keys switch
  it on: `test_engine_args` (engine args `studio-test` passes, e.g.
  `--fixed-fps 60`), `gate_short_lane` (`"on"`) and `user_dir`
  (`"per-worktree"`). The autopilot merges all three into the run branch's
  config at run setup, so a run started after install gets them; live runs keep
  today's behaviour.
  The `godot-guard.sh` hook also denies a bare run of the script named by the
  project's `gate_command` (directly, as `sh|bash <it>` or `. <it>`, or inside
  `sh -c`, `"$(…)"` or backticks), since it would skip the lock; run it
  through `studio-test`, `studio-setup gate` or `studio-gate <who> -- …`.
- Per-worktree `user://` (`user_dir`): in an opted-in linked worktree
  `engines/godot/isolate.sh` writes an untracked, excluded `override.cfg`
  pointing Godot's `user://` at its own folder, so lanes in different worktrees
  do not share one. After every Godot run there (except a node check) the gate
  scrubs the lines a run leaked into `project.godot` and exits 1 naming them;
  the `lanes-guard.sh` PreToolUse hook denies a commit that would carry them.
- `required_tools` (`.studio/config.json`, #95): the tools a run needs, which
  `studio-overnight start` and `--dry-run` probe before launch. A miss refuses
  with the tool and its install hint. A `cmd` with a `/` is a path in the
  checkout, always run and required to exit 0; a bare `cmd` must be on PATH
  and is run only with `min_version`. A path `cmd` may not contain a `..`
  component. `version_args` (default `--version`) takes only letters, digits,
  blanks and `. _ = + / : , -`; quotes and shell metacharacters are refused.
  With `worktree_setup`, `start` probes
  path entries in the scratch worktree after the setup built them
  (`--dry-run` probes the start checkout and says so). Example:
  `"required_tools": [{"cmd": "ffmpeg", "hint": "brew install ffmpeg"},
  {"cmd": ".venv/bin/python", "min_version": "3.10", "hint": "python3.12 -m venv .venv"}]`
- Cleanup after a run (`cleanup` in `.studio/config.json`): once every story
  is confirmed merged into its target, checked against origin (a squash merge
  counts through the branch's merged PR; in direct mode with PROGRESS.md, the
  run's entry is on the target too, from the progress PR or a story's own
  landing), the runner's own shell code, never
  an agent session, closes the run. It marks the record `done`; removes the
  run's worktrees (run, story, `progress-<slug>`) and their local branches,
  keeping a worktree with uncommitted changes; deletes the run's remote
  branches (story branches, `progress/<slug>`, `integration/<slug>` in
  integration mode, and `run/<slug>` after pushing its tip as the tag
  `run-archive/<slug>-<tip12>`, since its planning commits never reach
  `main`); moves each story's Jira issue to Done through `acli`, with a
  comment naming the PR and the merge sha (a ticket an unfinished run shares,
  or with open child issues, stays open; a key Jira does not know is
  skipped); sets each story's Multica mirror to
  done; and archives `.studio/stories/<id>.md` into `.studio/stories/done/`.
  Remote deletion is on by default and guarded: run-owned names only, after a
  fresh fetch, only when the branch's tip is in the base (an ancestor of
  `origin/<base>`, or the head of a merged PR whose merge commit is), never
  while the branch has an open PR, and `run/<slug>` stays when the tag push
  fails. It runs at the end of a done run, in the settle sweep of
  `studio-overnight start` and `status` (an attempt that left something is
  retried after `retry_minutes`), and on demand with `studio-overnight settle
  [<slug>|--all] [--dry-run]` (bare means `--all`; `--dry-run` still fetches,
  prints `would:` lines and writes nothing). Each step is idempotent: a rerun
  posts no second Jira comment. Keys, all optional: `record`, `worktrees`,
  `remote_branches`, `jira`, `multica`, `stories` (`"on"`/`"off"`, default
  on); `jira_done_status` (default `"Done"`); `jira_cli` (default `acli`, then
  `~/.local/bin/acli`); `multica_cli` (default `multica`); `retry_minutes`
  (default 60); `timeout_seconds` (default 60, the cap on each external
  call). A bad value skips that step with a `left:` line. Agent sessions
  still never delete a remote branch.
- Blocks (#94): a check that disagrees with a pinned reference (a frozen
  fixture, golden, approved value or capture) does not stop the run. The unit
  marks only the failing assertions pending with `BLOCKED <story> <check> ...`,
  appends an entry to the run's blocks file, writes a ledger `Block:` line and
  carries on; the story never holds. It never edits the reference. A Block
  shows up in the single-plan `report.md`, the lanes report, and the final PR
  body's `## Blocks` (the PR is still ready); the runner lists them without
  parsing them into outcomes. A missing tool or a failing unpinned check stays
  a Stop or ordinary work.
- Each `.studio/gate.times` row is
  `<epoch> <who> <seconds> <rc> <wait s> <lane> <class> <unit|-> <key>`; `lane` is
  `main`, `short`, `main:<reason>` or `windowed[:nested]` (#115); `key` (#130) names the command, its argv
  normalised so a temp directory, a pid in a file name and the worktree path do not change it (a temp file's name and a number word still do)
  (`studio-gate --key -- <cmd…>` prints it). Rows are kept if among the newest
  50 per `who` and key or younger than 14 days, at most 20000 lines. Old 8- and
  4-field rows still read.
- The learned gate cap is per command (#130): a run is stopped at
  `gate_cap_factor` × the median of the last 50 main-lane passes of the same
  command (same `who` and key), at least 15 min and never past the run cap,
  once it has 5. A command with fewer runs of its own, including every command
  before its first keyed rows (old rows have no key), runs under the flat cap.
- Known limits of the short lane:
  - The gate classifies the command line, not the environment or the test
    content. A vitest file that starts a server in-process, a GUT file that
    `OS.execute`s a child Godot, or a node test that spawns real Godot through an
    env var such as `AI_RUNNER_SMOKE` can reach the slot and is not scrubbed
    (`lanes-guard.sh` still blocks a commit of the leaked lines). `nice`, the
    5-min cap and the load gate bound them.
  - A waiting shareable suite is not first-in-first-out: a waiting exclusive
    caller goes first and the slot admits nobody new meanwhile.
  - A shareable suite's own import runs beside the slot.
  - The common exclude hides a developer's untracked `override.cfg` in the main
    checkout from `git status`.
  - Godot 4.6 editor-mode launches (`--import`, `-e`) still create an empty
    `app_userdata/<name>/objectdb_snapshots/` despite `override.cfg`; GUT runs
    do not.
  - Linux physical-core detection without `core id` in `/proc/cpuinfo` is
    unverified; it fails closed.
  - A demoted re-run holds the main lane as class `short`, so a new short
    check may take the slot beside it.
  - A SIGKILLed gate leaves its child's process group running, and the lane is
    then reclaimed beside it. Clean up with `kill -TERM -<pgid>` of the orphaned
    child group.
- Sessions run `studio-test` and `studio-run` as foreground Bash calls. Every
  session gets three caps from `session_minutes` (S): a Bash call with no
  timeout is cut at `min(45, S/3)` min (`BASH_DEFAULT_TIMEOUT_MS`), a call may
  ask for up to S min (`BASH_MAX_TIMEOUT_MS`), and `studio-gate` stops a gate run
  past `min(60, S/2)` min (`STUDIO_GATE_MINUTES`, exit 124). A headless `-p` session that
  ends its turn to wait on a background job ends there, and the job is
  orphaned. When a unit ends, the runner ends any gate it left running
  (`.studio/gate.units/`). A unit the session-cap watchdog ends with no progress is
  recorded `timed out`, not `no progress`. A unit whose session log stays
  silent for `overnight.idle_minutes` (default 20; 0 turns it off) while it
  neither runs nor waits on a gate (`studio-test`, `studio-run`, `studio-setup`,
  `studio-gate`) is ended and recorded `stalled`, its ending naming the newest
  open command (`stalled on T3 (no output for 20 min: Bash: …)`;
  a command counts as a gate only when it runs one of those names — `cd d &&
  studio-test`, `"$S/studio-test"`, `x="$(studio-test …)"`, `bash -c '…'` —
  not when it only mentions one, as `grep studio-test x` does;
  `studio-overnight activity --open <unit.jsonl>` lists a log's open calls).
  An API outage or retry storm longer than `idle_minutes` is silence too: it
  ends running units as `stalled`, and they retry, then hold. Set a higher
  `idle_minutes`, or 0 to turn the check off, when that is a concern.
  Subagents run in the foreground
  too: under `OMEGA_AUTOPILOT=1` the studio's `autopilot-guard.sh` PreToolUse
  hook denies a background `Agent`, a background `Bash` call and `Monitor`.
  A unit whose session still ended its turn with background work running
  (print mode kills that work 600 s later) is recorded `orphaned`. Every gate run logs its seconds to
  `.studio/gate.times`; preflight warns when the slowest recent `studio-test`
  leaves too little room under `session_minutes`, and when a gate run would
  not fit the gate cap.
- **Runaway guard.** While a gated command runs, `studio-gate` samples its whole
  process tree (descendants and process group) every 2 s. Past 512 processes or
  24 GB of summed RSS (`STUDIO_GATE_MAX_PROCS`, `STUDIO_GATE_MAX_RSS_MB`; 0
  turns a cap off) it stops the tree (STOP, TERM, KILL after 5 s), prints
  `studio-gate: runaway — <n> processes / <x> GB in the gated command's tree
  (cap <N> / <X> GB); killed`, records rc 125 in `gate.times`, releases the
  lock and exits 125. A sharded suite or a worker pool stays far below both
  caps; a command that re-spawns itself does not. The memory cap is the real
  signal; the process cap is a backstop.
- **Argv guard** (#138). A Godot command (argv[0], after an `env NAME=value…`
  prefix, named `godot*` in any case) whose flag before the user-args
  separator (`--` or `++`) starts with `-` and holds a space, tab or newline
  is refused before any lane or slot: `gate: godot argument "…" contains a
  space; is an unquoted variable un-split? …`, exit 122. That is an unquoted
  `$VAR` zsh did not split; Godot ignores it and boots the main scene for
  ever. A value with a space (`--path "/a b"`) and user args pass.
- **Idle watchdog** (#139). A gated command whose stdout and stderr together
  have not grown for S seconds is stopped like a capped run: `gate: <who>
  printed nothing for <S> s — stopped (idle) (load …)`, rc and exit 123, never
  retried. S is `--idle <s>` (`studio-gate [--windowed] --idle <s> <who> --
  …`), else `STUDIO_GATE_IDLE_SECONDS`, else 600 for `--windowed` and off for
  every other run; 0 turns it off. While it is on the output passes through a
  relay (perl) byte for byte, stdout and stderr apart. A probe that is quiet on
  purpose prints a heartbeat line or passes `--idle 0`.
- **Queue time, operator messages, one process per call** (#145). Each
  top-level gated call keeps `.studio/gate.calls/<pid>`: `<queued|holding>
  <queued since> <holding since|-> <lane> <who> <unit>`; `studio-gate --calls
  [--unit <tag>]` lists them (`queued <m>m`, or `holding <m>m (<lane>), queued
  <q>m before`), and a unit's gate wait in `status` and its row counts a call
  queued now from its start. Only holding time is bounded (the run cap): a
  call that queued long and then ran is no timeout. In a unit of a live run, a
  gate watches the story's inbox every `STUDIO_GATE_MSG_POLL_SECONDS` (5): a
  new `say --unit` message ends the call, waiting or running (TERM, KILL after
  10 s), with `gate: <who> stopped for an operator message (say --unit, id
  <n>) — not a gate failure: read it`, rc and exit 121, never retried; the
  message reaches the unit with the call's result. Claude Code runs each Bash
  call in its own process group, so a unit's gate counts the gated processes
  its call's group started (`.studio/gate.calls/pg.<pgid>`) and from the
  second on warns `gate: this Bash call has started <n> gated processes — …`
  (`STUDIO_GATE_CALL_WARN`, default 1; 0 = off): one gated process per call,
  with a done-list and a commit per step.
- **MTLCompilerService** (#139). A windowed run counts the RSS of every
  `MTLCompilerService` (Metal's shader compiler, outside the gated tree) that
  started while its command ran toward the runaway guard's memory cap, and
  KILLs those when the command ends or is stopped (`gate: reaped
  MTLCompilerService (pid …, <x> GB) after the windowed run`). One that started
  before the run is never touched.
- **Display** (#147). macOS can sleep the display overnight even under the
  runner's `caffeinate -d`, and a windowed probe on a sleeping display can
  stick on its boot frame or measure a machine that is not drawing. So a
  `--windowed` run, once it holds every slot and before its command starts,
  reads the display (`system_profiler SPDisplaysDataType`: `Display Asleep:
  Yes`). Asleep: `caffeinate -u -t 2` wakes it and the gate prints `gate:
  display was asleep, woke it`; still asleep after 5 re-reads 1 s apart, it
  prints `gate: display is asleep and could not be woken — the windowed run did
  not start` and exits 120 (no row). An awake reading is cached machine-wide
  for 60 s (`<machine dir>/display.awake`), so back-to-back windowed runs add
  no delay. A main-lane, short-lane or nested windowed run never checks.
- **Fair queue** (#140). Each caller waiting for a project's gate takes a
  ticket (`.studio/gate.queue/<pid>`), and the lanes serve tickets oldest
  first, so a run that just released the lane and asks again goes behind
  everyone already waiting (a story looping windowed probes no longer starves
  another story's short-lane test). A ticket holds a newer caller back only
  from the lane it wants too: an exclusive caller waits for every older
  ticket, a suite only for older main-lane ones, a short check only for older
  slot ones, so the main lane and the short slot still run side by side. The
  finish and landing gates (who `merge`, `final-gate`, `gate`, `studio-test`)
  go ahead of other waiting tickets, never ahead of a running command, and
  only of recent ones: a ticket that has waited `STUDIO_GATE_PRIO_AGE_SECONDS`
  (600) counts as a priority one, so finish gates cannot starve a window. A
  short check refused the slot only because a suite in its own worktree holds
  the main lane keeps nobody else off the free slot. A caller admitted once
  keeps its place while it waits for a machine slot.
  The waiting line names the place: `gate: waiting (2nd in queue) for …`.
- **One budget for heavy gate work across the machine** (#115). Every
  main-lane gate run (a whole suite, vitest, a Godot run; not the short lane,
  not `worktree_setup`, not `studio-run`) takes a machine slot after its
  project's gate lock: `machine.heavy_slots` in `.studio/config.json`
  (default 2, 1-8) slots under `~/.claude-gamedev/state/machine/heavy/`, shared
  by every project and run on the machine. One project has one main lane, so
  the slots bound gate work across projects; two runs of one project are
  already serialised by its own gate lock. A waiting run prints `gate: waiting
  for a machine slot — <who> in <project> (pid <p>)`. A windowed timing or
  pixel series runs as `studio-gate --windowed <who> -- <cmd>`: it waits until
  no gate run of any kind is running anywhere on the machine, then holds the
  machine (`heavy.windowed`): every other gate run, short lane, `setup` and
  `studio-run` included, waits until it ends. While it waits, no gate run that
  arrives after it starts (first come, first served), for at most
  `STUDIO_GATE_WANTW_MAX_SECONDS` (default 900). A run waiting for the machine
  never holds its project's gate lock meanwhile; it keeps its ticket (fair
  queue, above), so a later run of its project does not overtake it, but
  shareable runs waiting for the machine are not first in, first out.
  `status` shows each gate waiting for a machine slot. A gate
  nested inside another project's gate run never waits on its parent. So the
  skills never wait for a low load.
  `start` and `--dry-run` warn when other runs are live on the machine, with
  each run's lanes and `session_minutes`; `start --lanes N <manifest>` caps
  this run's lanes. `status` adds ` · gate wait <d>` to a running unit (its
  `gate.times` waits plus a slot wait now), and an ended unit with no progress
  that spent half its time or more waiting reads `mostly waiting for the gate
  (<w> of <m> min)`.
- `studio-overnight status` works from any directory: inside a project it shows
  that project's run (each running unit's elapsed time and last tool call or
  subagent, and the gate holder); elsewhere it lists the live runs registered
  in `~/.claude-gamedev/runs/`, or the last one that ended, with its report and
  resume command. `watch [SECONDS]` (or `status --follow`) repeats it; a
  foreground `start` prints a heartbeat line about once a minute. The installer
  puts `studio-overnight` on `PATH` beside `claude-gd`.
- A unit knows its deadline. The runner exports `STUDIO_UNIT_DEADLINE` (epoch
  seconds when the watchdog ends the session) and `STUDIO_UNIT_WRAP_AT` (the
  time to wrap up: the deadline less `max(600, session_minutes*60/6)` s, at
  most half the session) to every unit kind. `studio-deadline` prints them and
  `studio-deadline fits <gate>` says whether a gate or a subagent (`agent`)
  fits before the wrap time; the execute skill starts nothing that does not.
  At the wrap time the operator-inbox hook tells the session and its
  subagents to wrap up.
- Carry-over across a cap: a task unit that is out of time commits its green
  fixes, writes a `T<n> checkpoint: done …; left …; next …` ledger line
  (`final-review checkpoint:` for the final review) and ends. The retry's
  `studio-brief task` shows the newest one; when the unit wrote none, the
  runner queues a fallback note from git and the killed transcript. A capped
  unit (killed at the cap, or ended past its wrap time with the task
  undone) that pushed commits of its own (one is enough; a later one may be
  unpushed) is `partial` progress; it resets
  `no progress` and counts toward `overnight.task_timeouts` (default 2, range
  1-5), never toward retries. A task capped that many times holds the story
  with its checkpoint in the hold message (`timed out on T<n> (session_minutes
  N; <k> capped units) — checkpoint: …`) instead of retrying blind; `resume`
  runs one more capped unit. An uncapped unit (one that ended before its wrap
  time) is `partial` too when it pushed commits of its own or wrote a
  checkpoint that differs from the one it started with (the same checkpoint
  again is no progress). The next unit's runner note leads with that
  checkpoint (`continue from it, do not redo the done steps`), so no
  operator relay is needed. A stalled or orphaned unit is never `partial`.
  `overnight.max_units_per_task` (default 6, range 1-20) bounds the units of
  one task that did not advance it (no pushed commit of their own and the
  same checkpoint as before): the story then holds with `no finish on T<n>
  after <k> units without progress — checkpoint: …`, and `resume` runs on
  until the next such unit. A long sweep that commits or moves its
  checkpoint every unit is not held by it; `overnight.task_unit_ceiling`
  (default 20, range 1-100, at least `max_units_per_task`) bounds every unit
  of the task as a runaway guard (`no finish on T<n> after <k> units —
  checkpoint: …`), and `resume` runs one more. A killed unit's cost is estimated from its
  transcript (`usd_est`, units.tsv `cost_src` `estimate`), never null. An
  estimate shows as `≈`: the report's unit row, its `Spent: ≈$X` total when
  any unit in it is one, and the Multica unit comment (`≈$x.xx`). The
  calibration cache, `.studio/cost.calib`, is machine-local and kept out of
  git (`info/exclude`).
- Talking to a live run: `studio-overnight say <story> '<text>'` queues a
  message (`--unit` for this unit only; `--task [T<n>]` until that task
  completes; `--file <path>` or `-` for a long or multi-line text, delivered
  verbatim; `said`, `unsay <story> <id>`), and
  `say <story> --task [T<n>] --env STUDIO_GATE_SECONDS=<n>` (text optional;
  `unsay` drops it) has the runner export it into every unit of that task it
  starts from then on, retries included, until the task is done, so those
  units need no prefix; a unit already running when it arrives prefixes its
  gated commands (#131). `STUDIO_GATE_SECONDS` replaces the cap, learned or
  not; `STUDIO_GATE_MINUTES`, the only other key, sets only the flat cap, so a
  command's learned cap still applies (say prints a note). A retry of a task
  is shown its recorded task directives again, in full, in a runner note. And
  `hold`, `resume` and `stop <story>` steer one story (`-` in a single-plan
  run; `--run <run>` names the run from anywhere). A message reaches the
  story's session at its start or its next tool call, or the next tool call
  of a subagent it is waiting on, which applies it; the session is shown it
  when the subagent returns, and records it. A session waiting on a long
  gate reads it when that returns. With
  `overnight.hold_minutes` above 0 (default 480), a story that hits a stop
  rule after isolation holds instead of ending: reply with `say` then
  `resume`, or `stop` it; with no reply it ends at the deadline. A hold fixes
  what a session can be told (a missing decision, a wrong approach); a run
  budget or a dead runner still end at once. A landing that fails (a merge
  command that timed out, a PR the runner could not open or read, a second
  conflict after its repair) holds too (#143): `held landing failed (…)`, its
  dependents waiting rather than skipped, and `resume` lands it again. Tools read
  `events.jsonl` in the run dir; the contract is
  `docs/game-dev/overnight-events.md`.
- `report.md` in the run's reports directory is written on every ending. Its
  `## Cleanup` section reports the runner's cleanup (see `cleanup` above): what
  was done (`done:` lines) and what is left (`left:` lines, such as a kept
  dirty worktree or a Jira ticket kept open, with the `studio-overnight settle
  <slug>` that retries them). When a story is not merged yet it says why
  nothing was cleaned, and that the next `start`/`status`, or `settle <slug>`,
  cleans up once every story is merged.

### MCP (optional)

When Node 18+ and a Godot binary are present, `./install.sh game-dev`
registers [`godot-mcp`](https://github.com/Coding-Solo/godot-mcp) at user
scope *inside* `~/.claude-gamedev` (never in `~/.claude.json`), so a
`claude-gd` session can launch the editor, run the project with output
capture, and create scenes. `--no-mcp` skips it; uninstall removes it;
`./doctor.sh game-dev` reports it. The studio works without it —
`studio-run` is the required path.

## Global skills

`shared/omega/` is a second plugin every studio shim loads — the shim passes
`--plugin-dir` twice, the studio and then `shared/omega` — so `claude-gd`
and `claude-gen` both carry these seven skills beside their own:

| Command | Does |
|---|---|
| `/omega:handoff` | Finds a safe stopping point, commits and pushes everything, writes `docs/handoffs/<date>-<branch>.md`, and prints the prompt that resumes the work in a new session |
| `/omega:parallel [N]` | Runs a plan's independent tasks concurrently — one worktree and one reviewer per task, cherry-picked back — capped at N when given; `off` clears it |
| `/omega:local-merge` | Skips GitHub checks: runs the project's local CI and merges through `gh pr merge --admin` on exit 0, with the strategy the project uses; `off` clears it |
| `/omega:integration start\|add\|status\|finish` | An `integration/<slug>` branch several stories merge into, tracked in `docs/integrations/<slug>.md`, landed on `main` as one |
| `/omega:autopilot` | Asks every open decision up front, checks readiness with `studio-overnight start --dry-run`, then prints the runner command: one fresh headless session per unit, rulings logged, a draft PR, never a merge. |
| `/omega:delegate` | The main session only dispatches, reads reports and runs status commands; every edit, search and document goes to a subagent, never fixed by hand; `off` clears it |
| `/omega:reply` | Explanations and decisions arrive as one concrete scenario from the project's world — what the player sees, or what the tool's user hits — in five lines at most, with no paths, symbols, config keys or raw values in the prose; code, commands, exact errors, test results and safety warnings stay verbatim; `off` clears it |

They are overlays. Each changes how work is scheduled, saved, merged,
stopped — or explained — never what a studio does or in which order — and
composes with
whatever skill is running. `parallel`, `local-merge`, `integration`,
`autopilot`, `delegate` and `reply` set a **mode**: a line in
`${CLAUDE_CONFIG_DIR:-~/.claude}/omega/modes/<session_id>`, written by
`shared/omega/bin/omega-mode`. While any mode is set, a hook prints
`Omega modes: parallel max=3 · local-merge` at the top of every turn, so a
mode survives compaction; the file is deleted when the session ends, and
`/omega:handoff` names the modes to re-run in its resume prompt. Under
`delegate` a PreToolUse hook also denies an `Edit`, `Write` or
`NotebookEdit` under the repository when it comes from the main session;
subagents are never blocked.

For plain `claude`, install the plugin yourself — the installer never writes
to `~/.claude`:

```sh
claude plugin marketplace add /path/to/omega-ai
claude plugin install omega@omega-ai        # then `claude plugin update omega` after a pull
```

Or load it live while editing the skills:

```sh
alias claude-omega='claude --plugin-dir /path/to/omega-ai/shared/omega'
```

## Check

```sh
./doctor.sh game-dev
```

Reports the config root, the plugin directory the shim loads and its skill /
agent counts, the global plugin (`global plugin: omega 0.1.0   skills 6  hooks
present`), every plugin `requires.txt` declares (enabled? fetched? which
version?), whether every delegated skill and agent resolves in the fetched
plugins, the engine binary, the MCP server, the shim the install recorded
(present? launches this root? loads both plugins?), whether that shim's
directory is on `PATH`, any stale layout from the earlier installer, and
whether anything leaks back into `~/.claude`. Exits non-zero on a missing
`CLAUDE.md` or `settings.json`, a name mismatch, a missing plugin, a missing
or misnamed global plugin, an unresolvable delegation, a stale or foreign
shim (including one written before the global plugin existed — reinstall to
fix it), a stale layout, or a leak; a missing engine binary or MCP server is
a warning. `--target DIR` checks a root installed elsewhere.

## Uninstall

```sh
./uninstall.sh game-dev            # remove installed content, keep sessions
./uninstall.sh game-dev --purge    # remove the config root entirely (asks; --yes skips)
```

Uninstall removes what the manifest recorded and the shim the manifest names
— unless that shim now launches a different config root, in which case it is
kept and said so. `--purge` refuses a directory that has no manifest.
`--target DIR` and `--shim-dir DIR` match the flags the install used;
`--shim-dir` is only needed for installs made before the manifest recorded
the shim.

## Memory

Two memories exist, and they do not mix.

**Studio memory** is `studios/<studio>/memory/MEMORY.md` — curated,
cross-project decisions the retro stage writes (design rulings, pipeline
conventions). It is linked into the config root and imported by the rendered
`CLAUDE.md`, so every `claude-gd` session loads it. It never reaches plain
`claude`. Pull in-session edits back into version control with:

```sh
./sync-memory.sh game-dev
```

**Claude's auto memory** is per project and per config root:
`~/.claude-gamedev/projects/<project>/memory/`. A game project and a business
project have different paths, and `claude-gd` and `claude` have different
config roots, so nothing crosses over. The installer does not touch it.

In copy mode the config root holds a copied `memory/`, and a reinstall or
uninstall removes that copy, in-session edits included — run
`./sync-memory.sh <studio>` first.

## What is and is not isolated

Isolated per studio: `CLAUDE.md`, `settings.json`, plugins, sessions,
history, and memory. The studio's own skills, agents and hooks come from the
plugin directory and are never copied into the config root in symlink mode.

Not isolated, by design: a project's own `CLAUDE.md` and `.claude/` directory
load in every studio, because they describe the project rather than the
assistant. System- or enterprise-managed settings also still apply.

## Adding a studio

Create `studios/<name>/` with `.claude-plugin/plugin.json` (`name` must equal
the directory), `studio.json`, `requires.txt`, `CLAUDE.md`, and
`settings.json`, plus any `skills/`, `agents/`, `hooks/`, `bin/`, or
`memory/`. Content in `shared/` is merged into every studio's `CLAUDE.md`.
Run `sh tests/run_all.sh` to check the studio contract.

## Layout

```
studios/<name>/
├── .claude-plugin/plugin.json   what Claude Code reads (name → namespace)
├── studio.json                  what install.sh / doctor.sh read
├── requires.txt                 plugins, skills, agents the studio depends on
├── skills/ agents/ hooks/       plugin content, loaded live via --plugin-dir
├── bin/                         toolkit, linked into the config root and put on PATH
│   ├── studio-overnight         overnight runner: one fresh session per unit to a draft PR
│   ├── godot-cmd.awk            the Godot, gate-script and merge-script command detector, shared by godot-guard and studio-brief
│   ├── checkpoint.awk           a task's newest checkpoint ledger line, shared by studio-overnight and studio-brief
│   ├── overnight-allow.txt      the runner's allow list: gate verbs, gated Godot (data)
│   ├── model-prices.tsv         per-model USD prices for a killed unit's cost estimate (data)
│   └── overnight-deny.txt       the runner's deny list (data)
└── CLAUDE.md settings.json memory/   installed into the config root

shared/omega/                    the omega global plugin, loaded by every shim
├── .claude-plugin/plugin.json   name "omega" → the /omega: namespace
├── skills/                      handoff, parallel, local-merge, integration, autopilot, delegate, reply
├── hooks/                       SessionStart, UserPromptSubmit, SessionEnd: the mode line; PreToolUse: the delegate guard
└── bin/omega-mode               the mode file's one writer; on PATH inside every studio

.claude-plugin/marketplace.json  publishes omega for plain claude (claude plugin marketplace add <repo>)
```

## Docs

`docs/game-dev/` holds the game studio's design spec, implementation plans,
approval artifacts and progress log; `docs/omega/` holds the global
plugin's design spec, implementation plans and progress log, plus
`pressure/` — the scenarios each skill was tested against.
`docs/superpowers/` holds the earlier profiles installer design.

## Tests

```sh
sh tests/run_all.sh
```

This is the merge gate. It runs in parallel: each suite (or shard of a big one) is a
job in its own process group, `TEST_JOBS` at a time (default: CPUs minus 2). Each job
gets its own `TMPDIR` and log, and whatever it leaves running is killed when it ends.
Then the tests a suite marks exclusive run alone. A run is red if a job fails or times
out, a listed test did not run exactly once, or a suite's floor count differs from its
floor (floors are exact), or, in a full run, a suite has no table row. The summary lists the slowest tests; `TEST_SLOWEST` sets how many.

- `TEST_JOBS=1` is the old serial gate: each suite whole, in name order, no perl.
- `TEST_SUITES="state_test hook_test"` and `TESTS_ONLY="test_a test_b"` narrow a run.
  `TESTS_ONLY` skips the completeness checks; `TEST_SUITES` runs them on the selected
  suites only. Neither is the merge gate.
- `TEST_SH=dash` runs every suite under dash (the portability check).
- Full runs on one machine take turns. A full run takes `<git common dir>/heavy-suite.lock`
  itself; while another full run holds it, the run waits and names the holder (label, pid,
  start, host). A holder on this host whose pid is gone, or was reused by a process that
  started after the lock, is taken over; a lock with no owner file, a hand-made one, another
  host's, or a live holder that cannot be dated is waited on. Never `mkdir` it by
  hand. A session that still holds a hand-made lock runs `TEST_NO_LOCK=1 sh tests/run_all.sh`.
  Partial runs (`TEST_SUITES`) and `run_affected.sh` never take it; `TEST_LOCK_LABEL` names
  the holder.

While you work, `sh tests/run_affected.sh [--base REF] [--list]` runs only the suites
your change can reach (default base `origin/main`, never fetched). It is a quick check,
never a gate; `--list` prints each suite and why it was picked.

Writing a suite (`tests/assert.sh` has the full contract):

- `TESTS_EXCLUSIVE` names tests that run alone because they bound elapsed time, signal
  a process they started, or beat a short window. `tests/exclusive_scan.awk` flags
  candidates; record each ruling above the list as `# exclusive-scan: <test> in|out (flags) why`.
- `TESTS_REAL_CLOCK` marks tests that need the real clock; `TESTS_FINAL` runs last;
  `before_each` runs before every test.
- Use `mk_msleep` (`$TMP/bin/msleep`) for sleepers you must find again, and `own_group CMD`
  to start a process in its own group. Scope `pgrep`/`pkill` to your `$TMP`; a line that
  is safe anyway carries `# scan-ok: <reason>`.
- Use `mktemp "${TMPDIR:-/tmp}/..."`, never a bare `/tmp`.
- Floors and shard counts live in the table in `tests/run_all.sh`. A floor is the suite's
  exact floor count: the sum of its listed tests' assertions (a final test once; assertions
  outside a test do not count). After a deliberate change, run the affected suites through
  run_all (`TEST_SUITES=…`, or a full run), then `sh tests/run_all.sh --update-floors`, and
  commit the table. It rewrites only the floors of the suites in the last run's counts file
  (`<git dir>/run-all-counts.tsv`), adds a row for a new suite, and refuses counts from
  another tree or from a red run. Never hand-edit a floor; on a merge conflict in the table,
  take the other side's file and run the suites and `--update-floors` again.
- Test-only knobs (`STUDIO_SETUP_TIMEOUT_SECONDS`, `STUDIO_SETUP_POLL_SECONDS`,
  `STUDIO_GATE_POLL_SECONDS`, `STUDIO_OVERNIGHT_REAP_POLL_SECONDS`,
  `STUDIO_OVERNIGHT_DETACH_POLL_SECONDS`, `STUDIO_GATE_SHORT_SECONDS`,
  `STUDIO_GATE_LOADAVG`, `STUDIO_GATE_PHYS_CORES`, `STUDIO_GODOT_USER_ROOT`)
  shrink waits or fake the machine in tests; production keeps its
  defaults.
