# Sweep G: the learned gate cap is per command; an operator env directive the runner applies (#130, #131)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:test-driven-development. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A gate command with no history of its own runs under the flat cap, not under the median of other commands of the same tool (#130 option 1). `studio-overnight say … --task T<n> --env KEY=VALUE` sets an env var the runner exports into every later unit of T<n>, retries included, until T<n> is done (#131 option 1, which is also #130 option 3). A unit for a task with a recorded, unfinished task directive gets that directive's full text at session start (#131 option 2).
**Incident:** phoenix `overnight-vfx-parity-20261130-095140`, KAN-1958 held twice at T9 (2026-12-01 17:16Z and 22:05Z): a 36-min `studio-gate godot -- Godot … r9_sort_lift.gd -- repel_r2` was capped at 15 min by the median (8 s) of every `godot` run. The operator's fix (directive 10, `STUDIO_GATE_SECONDS=3600 studio-gate godot -- …`) was followed for one command and dropped by the retry for the R9 board.
**Tech Stack:** POSIX sh (dash-clean), awk, `cksum`.
**Landing:** two PRs to main. PR 1 (#130) on `fix/gate-cap-per-command`; PR 2 (#131) on `fix/operator-env-directive`, stacked on PR 1. Merge commits only. Chain F (#123, #124) and #126 land first; merge main and resolve.

Paths: `S` = `studios/game-dev`. `GT` = `S/bin/gate-times.sh`, `G` = `S/bin/studio-gate`, `O` = `S/bin/studio-overnight`, `CH` = `S/bin/overnight-channel.sh`.

## Global Constraints

- POSIX sh only, clean under dash. awk portable to macOS awk and gawk.
- No change to studio-gate's admission, lanes or retry logic (#126 rewrites them). The #130 change is the cap lookup, the row's key and one `--key` verb.
- No change to `hooks/operator-inbox.sh` (#124 rewrites its claim and block). #131's delivery goes through the existing runner note (`queue_note`, scope `note`), which #124 keeps for the main session.
- The base checkout is never touched; nothing is installed.

## #130 — the key scheme

- `gate_cmd_key WT CMD…` (GT) prints `k<crc>`: `cksum` of the command's argv words after normalisation, one per line:
  1. every occurrence of the caller's worktree root `WT` becomes `.` (a lane's worktree and the main checkout give one key);
  2. every temp path — `/tmp/…`, `/private/tmp/…`, `/var/folders/…`, `/private/var/folders/…`, and `$TMPDIR/…` — up to the next space or quote becomes `<tmp>`;
  3. a word that is an absolute path (after 1-2) becomes its basename (a Godot binary at `/Applications/…/Godot` and `Godot` agree; a plugin's versioned `…/bin/studio-dispatch` survives a reinstall);
  4. the first word becomes its basename;
  5. each run of 4 or more digits becomes `#` (pids, epochs, timestamps; `--fixed-fps 60` keeps its 60).
- `studio-gate --key -- <cmd…>` prints the key a run from the cwd would get (the tests' seed helper, and an operator's `grep` into `gate.times`).
- **Row:** a new 9th field, the key: `<epoch> <who> <seconds> <rc> <wait s> <lane> <class> <unit|-> <key>`. A run whose key cannot be computed writes today's 8-field row.
- **Readers:** `gate_times_holds FILE WHO [KEY]`, `gate_median FILE WHO [KEY]`, `gate_learned_cap FILE WHO FACTOR MAXMIN [KEY]`. With KEY: only 9-field rows of WHO whose key is KEY. Without: WHO's 8- and 9-field rows, as today (studio-test's early stop, studio-deadline, `suite_every auto` keep their who-wide view).
- **studio-gate** learns only from the command's own key; an empty key learns nothing (flat cap). The stop line names it: `ran past its learned cap of N min (F × median of the last M runs of this command)`.
- **Old rows:** an old 8-field (or 4-field) row has no key, so it never feeds a key; it still feeds the who-wide readers and ages out under retention. Why not feed them: an old row says nothing about which command ran, and pooling them is the bug itself (phoenix's `godot` rows would put the 36-min board back under 4 × 8 s for up to 50 runs). Ignoring them costs only a flat cap (the operator's own ceiling, `STUDIO_GATE_MINUTES`) until a command has 5 passes of its own.
- **Retention:** newest 50 per (who, key) — keyless rows are one group per who — or younger than 14 days, at most 20000 lines. A rare long command is no longer pushed out by 50 quick probes of the same tool.
- **caps_readout** (O): per who, the learned caps of its keys: `godot 15 min (×4 median)` for one command, `godot 15–40 min (×4 median, 3 commands)` for several; the rest at the default cap as today. A who with only old rows is at the default ("fewer than 5 runs").

## #131 — the env directive

- **CLI:** `say <story> --task [T<n>] --env KEY=VALUE [--env …] [text | -- text | --file p | -]`. Text is optional with `--env`; without it the runner writes the text. `--env` without `--task` (or with `--unit`) exits 2 with one line.
- **Allowlist:** `STUDIO_GATE_SECONDS`, `STUDIO_GATE_MINUTES`; VALUE a whole number 1-999999, no leading zero. Anything else exits 2 with one stderr line: `say: --env takes STUDIO_GATE_SECONDS=<n> or STUDIO_GATE_MINUTES=<n> (n 1-999999), got <word>`.
- **Storage:** `inbox/<story>/env/<id>.env`, written under the inbox lock by temp file then mv, before the message; `<id>` is the directive's id (`chan_next_id` counts env files too). Content: `task: T<n>` then one `KEY=VALUE` line each.
- **The message:** a task directive with that id, as today, so `said` lists it, the unit records it (`Directive <id> T<n>:`) and `unsay` retires it. Its text is the operator's text (or none) followed by `[runner] Every unit of T<n>, retries included, runs with K=V in its environment until T<n> is done; no command prefix is needed.`
- **Lifecycle:** the runner exports a story's env sets whose task is the unit's label (`T<n>` or `T<n>-retry`), oldest id first (a later id wins a key), in `start_session` after the launch env. A unit for another label (another task, final-review, land, gate-repair) never gets it, so it ends with the task. `unsay <id>` removes the env file at once (pending or delivered). The runner says `<story> T<n> · env: K=V` when it applies one. The file is re-validated against the allowlist when read.
- **Option 2:** before each task unit (`story_units`), the runner reads the story's ledger for `Directive <id> T<n>:` lines of that task that are not `retired` and queues one runner note: `Operator directives in force for T<n> (recorded; shown again in full) …` with each directive's full text (its delivered `.msg` body, else the unescaped ledger text). A pending note of that kind already queued (a halted unit) is not queued twice.

## Tests

PR 1 (#130):
- gate_times: `test_gate_cmd_key_normalises` (WT, temp paths, pids, absolute paths, the first word, distinct scripts and args), `test_gate_times_keyed_holds` (KEY filters 9-field rows; old rows never feed a key; who-wide reads both), `test_learned_cap_per_command` (50 rows of one key at 8 s: the other key has no cap), `test_gate_times_retention_per_key`; `test_gate_times_row_shape` expects the 9th field.
- gate_lanes: `test_gate_learned_cap_per_command` (the acceptance: a `godot` command with no history of its own passes a run the old pooled cap stopped; its own seeded history still stops it); the existing learned-cap and retry tests seed keyed rows through `studio-gate --key`.
- overnight: `test_overnight_caps_readout` and `_clamped_and_short` seed keyed rows; old rows alone are the default.
- toolkit, studio_setup: the 8-field row regexes accept the 9th field; `test_gate_unit_registration_and_times` keeps 50 keyless rows plus the keyed one.

PR 2 (#131):
- overnight: `test_say_env_writes_set` (file, message, generated text, event), `test_say_env_refusals` (key, value, no `--task`, `--unit`), `test_say_env_unsay_removes`, `test_overnight_env_directive_reaches_retry` (the acceptance: units 2-3 of T1, the retry included, see `STUDIO_GATE_SECONDS=3600`; unit 1 and T2 do not), `test_overnight_task_directive_reshown` (the retry's session start shows the recorded directive's full text; a retired one and another task's are not shown; one note, not two).
- Suites: gate_times, gate_lanes, studio_setup, studio_test, toolkit, hook, studio_event, studio_brief, then overnight, then overnight_lanes.

## Review Focus

1. A key that changes every run (a temp path in a `sh -c` string, a pid in a file name) would make every run flat-capped: `test_gate_cmd_key_normalises`.
2. A key too coarse would pool again: distinct scripts and args stay distinct.
3. `--env` must never export anything outside the allowlist, including from a hand-edited env file.
4. The env set must reach a retry and must not reach the next task.
