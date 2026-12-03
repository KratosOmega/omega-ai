# game-dev Studio — Progress

An evolution log for the game-dev studio in omega-ai. Newest entry first.
Specs live in `specs/`, implementation plans in `plans/`, and the HTML of every
approval page in `artifacts/`.

## Milestones

| Plan | Scope | Status |
|------|-------|--------|
| 1 — Foundation | `profiles/` → `studios/`, plugin packaging, shim with `--plugin-dir`, installer/doctor/tests, session hook, `docs/game-dev/`, `.studio/STATE.md`, skills `studio` `brainstorm` `plan` `execute` | delivered — exit criterion (Task 12 manual run) pending |
| 2 — Quality loop | Ten role agents, skills `review` `playtest` `ship` `retro`, `bin/` verbs with the Godot adapter, optional `godot-mcp`, doctor delegation check | delivered — exit criterion (Task 16 manual run) pending |
| 3 — Content | `scaffold` and template project, domain skills (migrate four, add `vertical-slice` `tuning-data` `milestone-gates`), `PROGRESS.md` conventions, `general` studio parity, skill pressure tests | planned |

## Log

### 2026-12-02 — An operator env directive the runner applies; a retry is shown its task directives again (#131)

- Incident (phoenix KAN-1958, 2026-12-01, the same as #130's): directive 10 told T9 to run every R9 board and `m5_lift.sh` as `STUDIO_GATE_SECONDS=3600 studio-gate godot -- …`. The T9 unit recorded it and applied it to one command; `T9-retry` saw it only as one ledger line among many, ran the R9 board bare, and the story held again at 22:05Z.
- Change (channel): `say <story> --task [T<n>] --env KEY=VALUE` (repeatable) writes `inbox/<story>/env/<id>.env` (`task: T<n>`, then the KEY=VALUE lines) beside its task directive, whose text gains `[runner] From the next unit of T<n> on, retries included, until T<n> is done, the runner starts every unit with … in its environment. A unit already running when this arrives prefixes its gated commands with ….` (the whole text when none is given; review: the export happens only when a unit starts, so the unit that reads the message mid-run must prefix). `STUDIO_GATE_SECONDS` replaces the cap, learned or not; `STUDIO_GATE_MINUTES` alone sets only the flat cap, so `say` notes on stderr, and in the line, that a learned cap still applies (exit 0). KEY is `STUDIO_GATE_SECONDS` or `STUDIO_GATE_MINUTES`, VALUE a whole number 1-999999; anything else, or `--env` without `--task`, is one stderr line and exit 2. `unsay <id>` removes the set at once; an env set holds its id.
- Change (runner): `run_unit` reads the story's env sets whose task is the unit's (`T<n>` or `T<n>-retry`), checks each line against the allowlist again, and `start_session` exports them after the launch env; it says `<label> · env: K=V (directive <id>)`. Another task, final review, land and repair units never get one, so the set ends with its task.
- Change (#131 option 2): before a task unit when an earlier unit of the run was for the same task, the runner queues one runner note, `Operator directives in force for T<n> …`, with the full text of each recorded, unretired task directive (its delivered message's body, else its own ledger line's text); one whose retire message is pending or delivered but not yet recorded is not shown. The hook shows it at session start under `RUNNER NOTE`.
- Unchanged: `operator-inbox.sh` (#124 rewrites its claim and block); a directive is still recorded and requeued as before. #130's option 2 (a plan-time `Cap:` field) and #131's option 3 (flagging a stop whose command a directive named) are not done.
- Tests: `test_say_env_writes_set`, `test_say_env_refusals`, `test_say_env_unsay_removes`, `test_overnight_env_directive_reaches_retry` (the acceptance), `test_overnight_task_directive_reshown` (overnight).

### 2026-12-02 — The learned gate cap is per command, not per tool (#130)

- Incident (phoenix `overnight-vfx-parity-20261130-095140`, 2026-12-01): KAN-1958 held twice at T9. A 36-min `studio-gate godot -- Godot … r9_sort_lift.gd -- repel_r2` was stopped at `its learned cap of 15 min (4 × median of the last 50 runs)`: every `godot` run shared one history (median 8 s of quick `--script` probes), so no long Godot command could pass on any load.
- Change (`gate-times.sh`): `gate_cmd_key WT CMD…` names a command: `k<cksum>` of its argv, each word normalised (the worktree root → `.`, ending at a slash, blank, quote or ; ) , : & |; a temp path under `/tmp`, `/private/tmp`, `/var/folders`, `/private/var/folders` or `$TMPDIR` → `<tmp>/<its file name>`; an absolute path word and the first word → their basename; 4+ digit runs → `#` only in a word that holds / . - or _, so a number word is kept). Review (#133): a collision (two commands, one key) is #130's bug, a split only a flat cap, so the scheme splits when in doubt. A row gains it as field 9. `gate_times_holds`, `gate_median` and `gate_learned_cap` take an optional KEY: with it, only that command's 9-field rows count. Retention is the newest 50 per who and key (old keyless rows are one group per who), or 14 days, at most 20000 lines.
- Change (`studio-gate`): the learned cap is the command's own (WHO and its key); a command with fewer than 5 passes of its own runs under the flat cap. The stop line reads `… (4 × median of the last N runs of this command)`. `studio-gate --key -- <cmd…>` prints a command's key.
- Old rows: an 8-field row has no key, so it teaches no command (pooling them is the bug); it still feeds the who-wide readers (studio-test's early stop, `studio-deadline`, `suite_every auto`, the start warning) and ages out. The cost is a flat cap until a command has 5 passes of its own.
- Change (runner): the `gate caps:` start line is per command: `godot 15–20 min (×4 median, 2 commands)`; a who with only old rows is at the default.
- Tests: `test_gate_cmd_key_normalises`, `test_gate_key_verb`, `test_gate_times_keyed_holds`, `test_learned_cap_per_command`, `test_gate_times_retention_per_key` (gate_times); `test_gate_learned_cap_per_command` (gate_lanes, the acceptance); `test_overnight_caps_readout_per_command` (overnight); the learned-cap and retry tests seed their command's key; the row-shape tests expect 9 fields.

### 2026-11-30 — One machine-wide budget for heavy gate work: machine slots, windowed runs, the other live runs at start (#115)

- Incident (phoenix, 2026-11-30): two overnight runs of one project shared the machine (12 cores) with nothing limiting their combined load: `overnight-vfx-parity-20261130-095140` (KAN-1958, KAN-1959-1) and `overnight-gate-reliability-20261130-142424` (KAN-1961, KAN-1951), four lanes, a 15-min load of 10.05. KAN-1958 T1's windowed pixel-parity series waited for load < 2 for half an hour at a time (load 4.8-21 from the other run's vitest and Godot suite) and ended `noprog` three times. `studio-gate` serialised gate runs per project only. Spec `specs/2026-11-30-issue-sweep.md` §4.4, plan `plans/2026-11-30-machine-heavy-slots.md`.
- Machine slots (`studio-gate`): a main-lane run (shareable or exclusive) takes a slot after its project lane, always in that order. A slot is a `mkdir` lock `heavy/<i>/` (`pid`, `who`, `project`, `since`) under `${STUDIO_MACHINE_DIR:-~/.claude-gamedev/state/machine}`, i in `0..N-1`, where N is `machine.heavy_slots` (default 2, 1-8). It changes under the machine's own reclaim mutex, and a dead, pidless or non-studio-gate holder is reclaimed (D10). Exempt: the short lane, a nested gate, who `setup` (worktree_setup's own timer would count the wait), and a gate with no project. The run cap's timer starts once both locks are held; the row's `wait s` counts both. The cap retry and the demoted re-run give the slot back with the lane. A machine dir that cannot be created prints one line, and the run goes on without a slot.
- Windowed: `studio-gate --windowed <who> -- <cmd>` is exclusive in the project and waits until no slot is held, then takes them all. While it waits, `heavy.wantw/<pid>` admits no new heavy holder. Its `gate.times` lane is `windowed`, so the learned caps never read it. The execute and plan skills run a windowed timing or pixel series this way and never wait for a low load. `overnight-allow.txt` allows the four windowed Godot forms (who `godot`).
- Runner: the registry entry gains `session_minutes=` and `lanes=`. `start` and `--dry-run` warn with each other live run on the machine (its lanes and `session_minutes`, `?` for an older entry), the lanes live together and what this run adds. `start --lanes N <manifest>` (1-8, `--detach` too) caps `max_lanes`. The preflight refuses a bad `machine.heavy_slots`.
- Status: a running unit's line ends ` · gate wait <d>`: the `wait s` of the `gate.times` rows tagged with the unit, plus its slot wait so far (`.studio/gate.slotwait/<pid>`). The unit's tag is in `unit.tag` beside `unit.now`. An ended unit that waited a minute or more says ` · gate wait <m> min`; one with no progress (noprog, timed out, stalled, orphaned) that waited half its time or more says ` · mostly waiting for the gate (<w> of <m> min)`. Its `unit_ended` carries `gate_wait_s`.
- Tests: `test_machine_two_projects_share_one_slot`, `test_machine_two_heavy_slots_run_together`, `test_machine_windowed_takes_every_slot`, `test_machine_dead_holder_reclaimed`, `test_machine_short_lane_untouched`, `test_machine_dir_unwritable_fails_open`, and the retry's slot release in `test_gate_retry_under_load_passes` (gate_lanes); `test_lanes_machine_runs_warning`, `test_lanes_lanes_cap`, `test_lanes_heavy_slots_checked`, `test_lanes_status_gate_wait` (overnight_lanes); `test_skill_windowed_gate` (studio_test). Every suite now gets a scratch `STUDIO_MACHINE_DIR` from `tests/assert.sh`, so no suite touches `~/.claude-gamedev`.
- Review fixes:
  - A windowed run holds a machine-wide marker, `heavy.windowed/`. Every gate run on the machine waits while it is held: the main lane of a project with a larger N, the short lane, who `setup` and who `studio-run`. The exception is a gate nested under the holder.
  - A run without a slot registers `heavy.light/<pid>`, and a windowed run waits for those to end.
  - A gate whose parent gate in another project holds a machine entry takes none of its own and never waits; before this fix it waited for its own parent's slot until the cap.
  - Who `studio-run` takes no slot, because a game window may stay open for hours.
  - A windowed want holds new runs back for at most `STUDIO_GATE_WANTW_MAX_SECONDS` (default 900). After that it prints one line and keeps waiting.
  - A dead waiter's `.studio/gate.slotwait/<pid>` is dropped by the gate and ignored by status.
  - Tests: `test_machine_windowed_excludes_every_run`, `test_machine_nested_other_project_no_deadlock`, `test_machine_studio_run_takes_no_slot`, `test_machine_want_blocks_for_a_bounded_time`, the dead slotwait in `test_machine_dead_holder_reclaimed` (gate_lanes), and the dead entry in `test_lanes_status_gate_wait` (overnight_lanes).
  - One project has one main lane, so with N = 2 the slots bound gate work across projects only. For #115's case, two runs of one project, phoenix's own gate lock already serialises them; the gain there is that a windowed series excludes every lane.
- Review round 2:
  - No hold-and-wait. A gate whose machine entry is blocked gives its project lane back and queues again; its slotwait entry, `since` and want keep its place. Before, a nested gate could wait on a lane whose holder waited on the nested gate's own parent's slot.
  - The nesting exemption reaches every level: `STUDIO_GATE_MACH_HELD` names the machine holder, and each gate passes it on to its command.
  - studio-setup's budget starts when the gate starts the command (`.studio/gate.run.<pid>`), never during a wait for the machine.
  - A machine dir that exists but cannot be written (the mutex link, a slot, the marker, a light entry) gets one line and fails open, never a silent hang. A machine mutex busy for 60 s prints a line.
  - Wants are first come, first served: a want holds back only runs that began to wait after it, and an earlier windowed want holds back a later one. The 900 s bound stays as a safety net.
  - `gate_wait_of` counts a slotwait entry only when its pid is a live studio-gate.
  - The shared slotwait dir is never removed.
  - A nested `--windowed` gate says it has no window of its own, and its row's lane is `windowed:nested`.
  - Tests: `test_machine_no_hold_and_wait`, `test_machine_nested_grandchild`, `test_machine_setup_budget_skips_the_wait`, `test_machine_dir_read_only_fails_open`, `test_machine_want_first_come_first_served`, `test_machine_windowed_waits_for_a_light_run`, `test_machine_nested_windowed_says_so` (gate_lanes), and a reused pid in `test_lanes_status_gate_wait` (overnight_lanes).
- Review round 3:
  - No false fail-open under contention. "Cannot be written" is decided only by a real write probe (`.probe.<pid>`); a mutex link or slot dir that vanished after a failed create (another gate's release) is busy, and the gate retries.
  - An exclusive caller waiting for the machine keeps its `gate.wantx` reservation (D5); shareable machine waiters are not FIFO.
  - A gate that fails open drops its want.
  - The machine mutex's stale rule is `live_gate`, so a reused pid no longer counts as its owner. A busy mutex holds the project lane for at most ~5 s, then the lane goes back; a read-only dir with a leftover link fails open.
  - `.studio/gate.run.<pid>` markers of dead or non-gate pids are dropped at gate start, and `timed_gate` drops its own pid's leftover.
  - `status` shows each gate waiting for a machine slot.
  - Tests: `test_machine_contention_never_fails_open`, `test_machine_exclusive_keeps_reservation`, `test_machine_stuck_mutex_frees_the_lane`, additions to `test_machine_dead_holder_reclaimed`, `test_machine_dir_read_only_fails_open` and `test_machine_two_projects_share_one_slot` (gate_lanes), and the waiter's gate line in `test_lanes_status_gate_wait` (overnight_lanes).
  - Known gap, pre-existing: a `studio-setup` run under a short-lane parent gate gets no run marker (the nested gate execs without one), so its timer, as before #115, does not start until the command ends.
- Review round 4:
  - A windowed run lets earlier heavy and light waiters go first, through a machine-wide `heavy.waiters/<pid>` registry: first come, first served in both directions.
  - It skips waiters of its own project, which its own reservation may shut out of the lane (a deadlock otherwise); the lane and D5 order those. `WANTW_MAX` bounds it too.
  - One `since` per wait: the want and the waiter entries use the value slot_try compared.
  - A waiter whose first try hit a busy mutex is registered too.
  - A windowed run takes every slot or none.
  - studio-setup's timer keys off a nonce the gate writes into its run marker, instead of removing a marker after the fork.
  - At start a gate drops its own pid's leftover machine entries.
  - Tests:
    - `test_machine_windowed_and_older_waiter_same_project`
    - `test_machine_killed_waiter_never_holds_a_window`
    - the since check in `test_machine_windowed_takes_every_slot`
    - the registration check in `test_machine_stuck_mutex_frees_the_lane`
    - the bounded-want, stuck-mutex, setup-budget and contention tests now outlast a loaded machine: a 120 s holder, a 20 s bound, a 10 s budget, and tags that differ in more than case.
- Review round 5: the ordering rule is now written down, as an invariant with a no-cycle argument in studio-gate's header, in place of round 4's own-project skip and `WANTW_MAX` bound.
  - The invariant: a windowed run waits only on an older waiter that can make progress now. A shareable or short waiter that another caller's `gate.wantx` in its own project shuts out is skipped; an exclusive waiter is never skipped. There is no time bound.
  - Waiter entries carry the class: `<since> <who> <class> <project>`.
  - Fixed: a two-project four-party cycle that only the 900 s timer broke; an exclusive same-project waiter that a windowed run could overtake; and the overtaking of waiters older than 900 s.
  - A slot a window cannot take is a named wait, never a busy-mutex wait. `slot_mk` reports a failed entry write.
  - The run nonce is never passed on to the command, and a gate drops its own pid's slotwait entry at start.
  - Tests:
    - `test_machine_cross_project_cycle_breaks`
    - `test_machine_exclusive_same_project_waiter_not_overtaken`
    - `test_machine_long_waiter_not_overtaken`
    - `test_machine_one_since_per_wait` (a `date` shim that moves a second on every call)
    - `test_machine_own_leftovers_and_untakeable_slot`
- Review round 6, two gaps in the round-5 argument:
  - An exclusive caller's `gate.wantx` was removed at admission. It now stands until the caller holds its machine entry, so a windowed run's scan sees its own reservation and skips the waiter it shuts out (the same-project and four-party deadlocks).
  - A nested gate now ignores reservations: its parent holds what the reservation's owner waits for. The header gains the holder-to-nested-gate edge.
  - Between windowed callers the want wait has no time bound.
  - A plain file at `heavy/<i>` is reclaimed. A slot that truly cannot be taken fails open with one line naming it. The window marker's write is checked.
  - `who` is one token in one-line entries.
  - studio-setup's timer also starts when its gate re-enters by exec under a short-lane parent.
  - The header's first-come claim is narrowed to registered waiters.
  - Tests: `test_machine_nested_gate_ignores_reservation`; the first-come tests are deterministic (a slower older poller, both registered before release); the leftover check runs before any wait; a plain-file slot is reclaimed.
- Review round 7:
  - A starved window (past `WANTW_MAX`) drops its `gate.wantx` too, so its project's shareable and short callers get in.
  - A gate that fails open on a slot it cannot take (heavy mode now does too, never "? in ?" for ever) leaves `heavy.open/<pid>`, so the gates its command starts are nested.
  - A gate is nested only under a holder that is its ancestor (a ppid walk). The runner and the gate fixture unset `STUDIO_GATE_MACH_HELD`.
  - The start cleanup drops its own pid's `gate.wantx`.
  - The marker sweep removes only dead pids' markers.
  - The header names the omitted edges, and the lane-nesting deadlock that predates #115 (not fixed here).
  - Tests:
    - `test_machine_starved_window_drops_its_reservation`
    - `test_machine_untakeable_slot_fails_open_and_nests`
    - `test_machine_mach_held_needs_an_ancestor`
    - additions to the leftover, dead-holder and nested-reservation tests
    - `STUDIO_GATE_MACH_HELD` in `test_lanes_models_and_env`
- Review round 8 (last):
  - The ancestor check retries an empty ppid read of a live pid, then trusts the variable, so fork pressure never un-nests a real child.
  - An unremovable stale `heavy.windowed` fails a window open like an untakeable slot.
  - Reclaim errors stay quiet.
  - The header says a starved window can wait without bound (only a unit's deadline ends it).
  - Tests: `test_machine_ancestor_check_survives_empty_ps` (a `ps` shim) and `test_machine_unremovable_window_marker_fails_open`; the starved-window test uses a 30 s bound.
- Unchanged: the project lanes (main lane, short slot, `gate.wantx`); queueing a new run behind a live one (#115 item 3's second half, a non-goal); the installed copy (nothing is installed; the live runs keep the old gate until the operator reinstalls).
### 2026-11-30 — An operator message reaches a unit while it waits on a subagent (#116)

- Incident (phoenix KAN-1934, #112): `operator-inbox.sh` delivered `studio-overnight say` messages only at the main session's PostToolUse. A main session waiting on a long implementer or reviewer subagent makes no tool calls, so a directive ("run the whole suite through `studio-setup gate`") could not stop a subagent already running a bare `studio-test`; the operator patched a wrapper by hand.
- Change (hook): a subagent's PostToolUse (a top-level `agent_id`) now claims pending messages by the same `mv` into `inbox/<story>/delivered/<unit tag>/`, so each is still claimed once. Its block (`… delivered to you as a subagent`) says to apply the message now and record nothing. It never claims a runner note: a note stays pending for the orchestrator. Each message a subagent claims leaves a relay marker `inbox/<story>/relay/<unit tag>/<id>.msg` (the agent id). The main session's next claim takes each marker once (`rm`, so two racing hooks show it once) and shows the message under `already delivered to a subagent (<agent id>)`, with the usual record instructions, before anything it claims itself, in one block. `message_delivered` is logged once, at the claim, with `via` `subagent` and `agent`. Plan `plans/2026-11-30-inbox-subagent.md`.
- `requeue_check`: a story, task or retire message no one recorded goes back to pending after the unit as before, but one a subagent claimed that the main session was never shown (its relay marker is left) keeps its `requeues` count, and the unit's relay markers are removed. With several subagents at once, the first to make a tool call claims a message, even a read-only reviewer; the execute skill says so. A compact re-show takes the relay markers of the messages it lists. The main session's block puts the runner notes first and the conflict rule once.
- Unchanged: the compact re-show (it lists every message the unit claimed, subagents' included); a storyless unit still gets no messages.
- Docs: README (when a message arrives), the execute skill's §8 Operator messages (**Delivered to a subagent**), `overnight-events.md` (`via: subagent`, `agent`).
- Tests (hook_test): `test_inbox_subagent_claims_and_relays`, `test_inbox_subagent_leaves_notes`, `test_inbox_relay_and_claim_one_block`, `test_inbox_relay_once_and_own_tag`, `test_inbox_compact_takes_relay_marker`, `test_inbox_subagent_retire`, and `test_overnight_subagent_claim_not_a_requeue` (overnight_test); `test_inbox_hook_skips_subagent` became `test_inbox_hook_skips_clear` (its subagent half pinned the old behaviour), and `test_inbox_agent_id_top_level_only` and `test_inbox_wrap_notice_subagent` now expect the subagent's delivery.
### 2026-11-30 — A watchdog dies with its lane; the idle check spares only a command that runs a gate (#63 items 1, 2, 4, 5)

- Item 1 (a watchdog nobody tracks): run_unit's watchdog was named in `lanes/K/wpid` by its parent after the fork, never checked its parent, and with `idle_minutes 0` napped once to its deadline; at the deadline it signalled `-<session pid>`, by then possibly a reused group. `merge_wait`'s watchdog had the same shape and slept the whole session in one nap. Now both (shared helpers `wd_init`, `wd_parent_ok`, `wd_check`, `wd_end` in `studio-overnight`) name themselves in `lanes/K/wpid` as they start, nap at most one poll (`STUDIO_OVERNIGHT_IDLE_POLL_SECONDS`, and the new `STUDIO_OVERNIGHT_WD_POLL_SECONDS` for the merge watchdog; default 30 s), and check their birth parent after every nap and before each signal. The parent is the lane (`LANE_PID`) or the runner (`$$`); it is gone once it is dead or no longer the watchdog's ppid (a zombie it was reparented away from). An orphaned watchdog keeps its cap and idle check while the session's (or merge command's) process group lives, so a SIGKILLed lane or runner never leaves an uncapped session; once the group is gone it exits and signals nothing. An orphan that leaves, through the KILL path too, removes the `wpid` and `cpid` that name it and its group. A failed `ps` read counts as alive, so the cap never fails open. `lanes_end_sessions` signals a `wpid` (and its sleep child) only while it still runs studio-overnight, and a `cpid` only while it names a live process group, so a stale file never signals a reused pid. The teardown (`wd_end`, and `lanes_end_sessions`' TERM) ends the watchdog's sleep child too. Plan `plans/2026-11-30-sweep-s4-watchdog.md` (a refresh of `plans/2026-10-21-sweep-s4-watchdog.md`, spec `specs/2026-10-21-backlog-sweep.md` §7).
- Item 2 (the gate exemption matched any mention): `open_calls`' gate mode now splits the command outside quotes at `;`, `&`, `|`, parentheses and newlines, follows `$(…)`, backticks and `sh|bash -c '…'` one level down, skips `NAME=value`, the reserved words `if then elif else do while until ! {`, and `env`, `exec`, `command`, `time`, `nohup`, `nice`, `timeout`, `xargs`, `stdbuf` and `caffeinate`, and exempts a segment only when the command it runs is `studio-test|run|setup|gate`. `grep studio-test x` no longer spares a silent unit. `val()` keeps a command's newlines (the list and denial output still flatten them).
- Item 4 (stale registrations): already handled by `live_gates` (6238562); now pinned by `test_overnight_idle_dead_gate_registration` (a dead gate pid, and a live pid that is not a studio-gate).
- Item 5 (idle-watchdog coverage, #59 review minor 8): the tests above cover the idle check off, reparenting, the recheck before a kill, `ps` failing, the teardown of a pending nap and the anchored exemption (`tests/fixtures/overnight-open-gate.jsonl`, 27 rows).
- Tests: `test_overnight_watchdog_exits_when_reparented`, `test_overnight_watchdog_idle_off_still_polls`, `test_overnight_watchdog_orphan_keeps_cap`, `test_overnight_watchdog_rechecks_before_kill`, `test_overnight_teardown_ends_nap`, `test_overnight_watchdog_ps_failure_keeps_cap`, `test_overnight_idle_exemption_anchored`, `test_overnight_idle_dead_gate_registration` (overnight_test); `test_lanes_watchdog_writes_own_wpid`, `test_lanes_merge_wait_watchdog_reparent`, `test_lanes_end_sessions_reused_wpid`, `test_lanes_end_sessions_stale_pids`, `test_lanes_orphan_watchdog_kill_drops_pid_files` (overnight_lanes_test). New test seams: `STUDIO_OVERNIGHT_WD_HOOK`, `STUDIO_OVERNIGHT_WPID_HOOK`, `STUDIO_OVERNIGHT_WD_POLL_SECONDS`.
- Unchanged: endings, report and status lines; the heartbeat (it already exits with its session). #63 item 3 (godot-guard bypasses) is S3's.
### 2026-11-30 — A task unit's non-human Stop gets one debug repair before it holds (#69 items 2-4)

- Incident (phoenix `overnight-reactive-long-fight-20261015-001717`, KAN-1598, Multica OMEG-84): T8 stopped on "twin reactive cook not byte-identical … needs a human ruling … or relaxing the assertion"; the cause was an ordinary leaked-state bug (a scan accumulator `_reset_world` never reset) that one triage step finds. A task unit's Stop held the lane at once; only the land, gate and sync failures had a repair unit. Item 1 (studio-test's `--fixed-fps`) was done in d99a31e. Spec `specs/2026-10-21-backlog-sweep.md` §8 (on `integration/backlog-2026-10-21`), plan `plans/2026-11-30-sweep-s5-stop-repair.md` (refreshed from the 2026-10-21 plan).
- Stop categories (execute §8, Every stop): every Stop names one human-owned category, `Stop: [<category>] <reason>`, with `taste`, `scope`, `perm`, `env`, `human` (the runner's `STOP_HUMAN_CATS` in `overnight-lanes.sh`; a contract test checks both lists). The fixed-text stops keep their text. "can't find the cause", "nondeterminism" and "flaky" are not stop reasons; relaxing, skipping or loosening a check is never the offered fix. The engine hard stops are `Stop: [env] <the printed message>`; §6's allowed stops name theirs.
- Debug repair (runner): `story_gate_loop` gains a second arm. A task unit's new feature-side Stop (label `T<n>`, stage execute, no permission-route note) that names no category and is no fixed-text stop gets a `debug-repair` unit (`/game-dev:execute --debug-repair`, `model_repair`, `STUDIO_REPAIR=stop:T<n>`), then the unit loop again. New `overnight.stop_repairs` (default 1, 0-3; 0 = today). A repair's own Stop is never repaired; a failed repair holds with `debug repair made no progress|timed out|stalled … — after <reason>`. The gate arm is unchanged, and the two counters are independent. The `debug-repair` kind is in `model_for`, the units table, studio-adopt's live states, the Multica status map, the hook text and the events doc.
- Execute §12 (`--debug-repair`): enter the feature checkout, check the preconditions, diagnose with `superpowers:systematic-debugging` (with the determinism triage recipe: twins across and within one process), one fresh fixer commits `fix(stop): …`, verify the failing tests only, ledger `Repair: stop — <root cause>; <fix>`; no root cause → `Stop: [<category>] debug repair — …`. `fix(stop)` joins the verify-prior-fixes regex (execute §5, review).
- Plan §7 sweep: a `## Decisions` clause "stop if X" where X is a defect is rewritten "diagnose X; stop only if Y".
- Tests: `test_lanes_stop_repairs_zero_today` (a golden of the stop_repairs-0 run, written before the change), `test_lanes_stop_repairable_table`, `test_lanes_stop_repair_then_lands`, `…_direct_mode`, `…_human_category_holds`, `…_fixed_text_holds`, `…_never_chains`, `…_non_task_unit`, `…_skips_denied_unit`, `…_plan_stage_holds`, `…_then_gate_red`, `…_gate_repair_stop_holds`, `…_no_progress_holds`, `…_timed_out_holds`, `…_stalled_holds`, `…_cap_across_resume`, `…_budget`; `test_overnight_stop_repairs_config`; `test_adopt_refuses_story_in_debug_repair`; `test_stop_categories_contract`, `test_execute_debug_repair`; Multica `test_mirror_runs` (`debug-repair` → in_progress). `test_lanes_adopt_round_trip` now writes `Stop: [human] broke`.
- Review fixes: an operator message that conflicts with the plan is recorded as `Stop: [scope] …` (hook and execute §8), so it is never debug-repaired; a category matches in any case followed by a space, `:` or a dash (`[ENV]: …`, `[env]— …`); a debug repair out of time writes `Stop: debug repair out of time — done …; left …` (§8 wrap-up, §12), never repaired; after a successful repair the task's rerun gets the stopped unit's runner note again. Tests: `test_lanes_stop_repairable_table` (new rows), `test_lanes_stop_repair_rerun_gets_note`, `test_inbox_session_start_plain`, `test_execute_debug_repair`, `test_execute_operator_messages`.
- Review fixes, round 2: a failed debug repair that holds re-queues the stopped unit's runner note (the repair session may have taken it), so the resumed task still gets it; a category is any bracket group, after leading white space or `*`, that holds a category word and ends the word (`[human]`, `[env], x`, `[env][perm] x`, `[taste/scope] x`, `[human-decision] x`, `**[env]** x`); a Stop written after the unit moved its task is never repaired; any human-category Stop the same unit wrote decides. Tests: `test_lanes_stop_repairable_table` (new rows), `test_lanes_stop_repair_failed_keeps_note`, `test_lanes_stop_repair_after_task_done_holds`, `test_lanes_stop_repair_two_stops_human_decides`. Round 3: the re-queued note is skipped when one for the task is still pending (a repair that died before claiming it), so the unit gets exactly one; a category may also follow leading backticks, quotes or `_`, read byte-safe. Tests: `test_lanes_stop_repair_failed_one_note`, new table rows.
- Unchanged: single-plan runs (no repair loop); the gate repair arm; P2's `partial` / `max_units_per_task` accounting (a `debug-repair` row never counts toward a task).

### 2026-11-30 — Real work is progress; a long task continues from its checkpoint (#114)

- Incident (phoenix `overnight-vfx-parity-20261130-095140`, `session_minutes` 180): KAN-1958 T1 (a long series of windowed pixel-parity checks) and KAN-1959-1 T5 (a port, a golden comparer, then review → fix → re-review) each ran two uncapped units that committed, pushed and wrote a precise checkpoint, and each held as `no progress on T<n>`. Progress was only a task-pointer move. The operator resumed each by pasting the runner's own checkpoint back into `say`. Same pattern: KAN-1723-5 T2 and T12 (2026-10-25). Spec `specs/2026-11-30-issue-sweep.md` §4.2, plan `plans/2026-11-30-task-progress-checkpoint.md`.
- Progress (runner, narrowing #106's D2/C1): an uncapped unit is `partial` (resets no-progress) when it pushed a non-ledger commit of its own or its task checkpoint differs (white space normalised) from the one it started with. The same checkpoint again is `noprog`. A capped unit's rule is unchanged (pushed commits), and `task_timeouts` keeps its meaning.
- Bound: new `overnight.max_units_per_task` (default 6, range 1-20) counts every unit of one task, whatever its outcome (partial, no progress, capped, stalled, orphaned; retries included; repairs not). Reaching it holds the story with `no finish on T<n> after <k> units — checkpoint: …` (holdable; the hold hint and the Multica hold comment suggest `say --task T<n>` / `/say --task T<n>`); `resume` runs one more. When a capped unit reaches both bounds at once, `timed out on` wins (C2); when retries are spent on the same unit, the `no progress` or `stalled` ending keeps its cause.
- Continue from the checkpoint: the runner note queued for the next unit of a task now leads with its checkpoint, `checkpoint (done: …; left: … — continue from it, do not redo the done steps): <text>`, so no operator relay is needed.
- Skills: execute §4a rule 4 counts review passes across units (`T<n> Review:` lines, a checkpoint's `review pass <k>`); after pass 2 a continuing unit starts no third review, makes one last fix, parks the rest and completes the task. §8's checkpoint names `review pass <k>`. The plan skill's fits-the-session estimate adds each expected review pass and repeated windowed series, and splits an oversized task before the approval stop, renumbered into consecutive tasks (`T1: series A–C`, `T2: series D–F and verdict`); `studio-brief validate` warns on a lettered `### Task 1a:` heading, which it would never brief.
- Tests: `test_lanes_uncapped_commit_is_partial` (replaces `test_lanes_uncapped_early_end_is_noprog`), `test_lanes_same_checkpoint_is_noprog`, `test_lanes_max_units_per_task_holds`, `test_lanes_partial_successor_gets_checkpoint`, `test_lanes_checkpoint_judged_in_own_checkout` (its unit 2 is now `partial`), `test_overnight_config_refusals` and `test_help_lists_new_keys` (`max_units_per_task`), `test_skill_execute_review_ceiling_across_units`, `test_skill_plan_sizes_review_rounds`, Multica `test_hold_body_no_finish_task`. Review fixes: `test_overnight_orphan_with_push_not_partial` (a stalled or orphaned unit is never partial), `test_overnight_long_checkpoint_tail_moves` (the whole checkpoint is compared, not the 600-byte display cut), `test_brief_validate_lettered_task_warns`; `test_lanes_max_units_per_task_holds` now counts a no-progress retry between partials.
- Review fixes, round 2: a check or finish unit is never `partial` (the uncapped rule holds only for a task or the final review), so its retries still bound it; a capped unit that stalled or was orphaned is never `partial` either; units that ran at stage plan (labelled T1) never count toward T1's `max_units_per_task`. Tests: `test_lanes_finish_push_each_time_stops`, `test_overnight_capped_orphan_not_partial`, `test_overnight_plan_units_not_counted`. Round 3: a unit that began at stage plan is never `partial` (capped or not), so the retry limit or its own capped count bounds it; capped units at stage plan are counted apart from T1's. Tests: `test_overnight_plan_unit_push_not_partial`, `test_lanes_final_review_partial_bound`.
- Unchanged: `task_timeouts`, `retries` for units with no new work, units.tsv columns, the `partial` outcome word.

### 2026-11-30 — The guard sees the gate script and nested commands; #67's small items (#60, #63 item 3, #67)

- Incident (phoenix kan-1540, 2026-10-08): a unit ran `.github/scripts/run-tests.sh > /tmp/gate.log 2>&1` directly. It ran with no gate lock, no run cap and no `gate.times` row, and `status` said `gate: free`. The Godot guard looked only at Godot first words, and never inside `sh -c`, `"$(…)"` or backticks. Spec `specs/2026-10-21-backlog-sweep.md` §6 (on `integration/backlog-2026-10-21`), plan `plans/2026-11-30-sweep-s3-guard.md` (refreshed against P1).
- Change (#60, verdict `g`): in every session the hook reads `gate_command` through P1's shared reader (the tree, `$STUDIO_START_DIR`, the main worktree) and guards its script when it holds `/` or ends in `.sh`. A simple command that runs it (first word, or the script of `sh|bash|zsh|dash` without `-n`, or `.`/`source`) is refused with the alternatives: `studio-test`, `studio-test --file`, or `studio-gate <who> -- <segment>`. `npm test`-style values guard nothing; any read error fails open.
- Change (#63 item 3): json mode follows `sh|bash|zsh|dash -c` strings (any cluster with `c`), `"$(…)"` bodies and backtick bodies, to depth 3; a nested segment is the inner command. `studio-gate x -- sh -c '…'` stays the gate's. The brief's md mode does not nest.
- Change (#67): the hook reads all of stdin before any exit; `\b`, `\f` and ASCII `\u00XX` decode; the c retry says "(keep any cd/env before it)". md mode: a heredoc in a fence joins its body (not read as commands), a leading `$ ` prompt is dropped, a CRLF `\` continuation joins, a blockquote `>` in a wrapped span is dropped. `studio-brief` follows its own symlink and a symlinked brief (rewritten at its target), and leaves a read-only brief untouched with one warning; its rewrite test no longer depends on test order. The runner prints an empty denied command as `-`, warns when the allow file is missing, and the note-carrying endings of the sync and gate repairs are tested.
- Review fixes (#125): the recursion uses P1's heredoc-aware `subst_end`, so a `"$(cat <<'EOF' … EOF)"` commit or PR body is never followed into (its apostrophes, quotes and backticks are text) and an unclosed `"$(` makes the rest opaque; `g` and `m` share P1's path-tail `hit` and the interpreter-aware `run_word` (`python3 tools/gate.py` runs a guarded `.py`; `python -c`/`-m` never does); `gate_command` guards only a script path (a `/`, or `.sh`/`.py`, not a common command), so `script/test`, `.venv/bin/python -m pytest` or `make check` guard nothing and `web-tools/run-tests.sh` is not phoenix's gate script. Tests: `test_guard_gate_heredoc_bodies`, `test_guard_gate_paths_and_interpreters`. Review 5 (#125): `g` takes P1's review-5 fixes (prefilter on the unstripped text, the pipe rule over its own pipeline, `<`/`>`/`&>` end a word, `~/`, `sudo`); test `test_guard_gate_review5`. Review 4 (#125): `run_word` takes P1's stdin-shell rule (redirections anywhere, `-s`, `|` into `(`, comments aside) and keeps `-c`, here-string and heredoc queueing; with this queue, `eval "./merge.sh …"`, `bash -c ./merge.sh` and `"$(./merge.sh)"` are followed (#119 alone does not); test `test_guard_gate_review4`. Review 3 (#125): `g` takes P1's review-3 fixes (`[`/`[[` never crash the detector, a detector error is never an allow, the capped cwd set, `!`, `builtin`, `$'…'`, a pipe into a shell, `sh -`, `0<`, option arguments), and an `eval` whose text holds `cd`, `pushd` or `popd` makes the cwd unknown; test `test_guard_gate_review3`. Review 2 (#125): `g` takes P1's review-2 matching (a `cd` that may not have run widens the cwd set; normalized, case-insensitive names; wrappers by path; globs fail closed), and the queue follows `eval`'s words, a here-string or heredoc fed to a shell with no script word (`bash <<< …`, `sh <<EOF`), and `sh < FILE` names FILE by basename; ksh, mksh, pdksh, csh and tcsh are shells; test `test_guard_gate_review2`. Review fix 2: `g` resolves a relative path against the call's cwd and the command's `cd` segments like P1's `m` (a queued `sh -c` / `"$(…)"` text starts in the cwd where it was queued), so running the gate script from its own dir or after `cd .github/scripts` is refused again; test `test_guard_gate_cwd_and_cd`.
- Unchanged: the merge-script verdict `m` (P1); N1 (stray backtick pairing follows CommonMark) is documented, not changed; the auto-mode rule fast-path probe stays a live check.
- Tests: `test_guard_reads_stdin_without_detector`, `test_guard_unesc_bf_u`, `test_guard_gate_script_denied`, `test_guard_gate_script_allowed`, `test_guard_gate_command_sources`, `test_guard_gate_fail_open`, `test_guard_gate_unsafe_value`, `test_guard_sh_c_recursion`, `test_guard_quoted_subst_and_backticks`, `test_guard_shell_options`, `test_guard_md_mode_unchanged` (hook); `test_godot_cmd_md_fence_heredoc`, `test_godot_cmd_md_prompt`, `test_godot_cmd_md_crlf_continuation`, `test_godot_cmd_md_blockquote_span`, `test_brief_symlinked_self`, `test_brief_rewrite_read_only`, `test_brief_rewrite_symlinked_brief` (studio_brief); `test_overnight_denied_note_empty_command` and the allow-file warning in `test_overnight_launch_allow_rules`; the note on every sync-repair ending and on a gate repair's Stop (lanes).

### 2026-11-30 — A unit may name the merge script; only running it is refused (#113, #105, #109)

- Incident (phoenix, 2026-11-29 and 11-30): the deny rule `Bash(*{merge_basename}*)` was a glob on the whole command line, so it refused every command that named `merge.sh`. KAN-1935's land repair fixed the failure but could not write its `Repair:` ledger line, so the story stopped and was landed by hand. KAN-1961, a story that edits `.github/scripts/merge.sh`, could not `git add`, `git commit -m "… merge.sh …"`, `bash -n` the script or write its `Stop:` line; the finished change sat uncommitted twice and the hold reason read `push not on origin`, which looked like a git fault. Spec `specs/2026-11-30-issue-sweep.md` §4.1, plan `plans/2026-11-30-deny-merge-invocation.md`.
- Change (guard): the rule and its `{merge_basename}` template are gone; no deny rule starts with `*`. The `godot-guard.sh` hook's first-word model (`godot-cmd.awk`) gains verdict `m`: inside an overnight unit (`STUDIO_UNIT_TAG` set) a simple command whose first word, or the script argument of `sh|bash|zsh|dash|.|source` without `-n` or `-c`, is `merge_command`'s script is refused, and the message says the runner lands the story and naming the script is allowed. The hook reads `merge_command` the way `studio-setup gate` reads `gate_command` (the tree, `$STUDIO_START_DIR`, the main worktree; one `git rev-parse`) through `cfg_script`, which S3's gate-script guard reuses. It fails open on any read error. A human session, and the runner's own landing, may run the script.
- Change (runner): a unit that ends without a new Stop line, after deny-rule denials (`permission_denied` events other than the classifier's), leads its ending with them: `stop: permission denied — <first command> (×N); unit result: <first line of its final message>; ending: <the ending>`. The origin check's stop is kept after the lead, not replaced. `holdable` strips the lead first, so it never decides a hold (as with #66's permission-route note). It applies to the task units' endings and to the gate, sync and land repairs'.
- Fix (#105): `holdable` also matches `gate repair made no progress (` — an orphaned gate repair holds instead of ending.
- Fix (#109): `test_help_lists_new_keys` leaves the `Deny rules: <path>` line out of its width check.
- Tests: `test_guard_merge_denied`, `test_guard_merge_allowed`, `test_guard_merge_shell_forms`, `test_guard_merge_scope_and_fail_open`, `test_guard_merge_unsafe_value` (hook); `test_overnight_deny_merge_basename` (both sides of #113's item 4, through the hook), `test_overnight_deny_rules_no_merge_command`, `test_overnight_denials_scan`, `test_overnight_denials_lead_ending`; `test_lanes_gate_repair_orphan_holds`.
- Review fixes (#119): a `"$(…)"` inside double quotes is one opaque piece of its word in json mode, heredoc bodies (`<<X`, `<<-X`, `<<'X'`, `<<"X"`) skipped whole and an unclosed one running to the end, so an odd quote in a `git commit -m "$(cat <<'EOF' …)"` body no longer turns its lines into commands; the scan has a 200000-byte budget (fail open). `merge_command`'s script is found past interpreter words (python*, node, npx, ruby, perl, make, uv, poetry, npm, yarn, pnpm, bun, deno, the shells, env, exec) and guarded only when it is a path (a `/`, or `.sh`/`.py`) whose basename is no common command; a command matches it by path tail (the configured path, or one ending in `/<it>`), never by bare basename unless the script sits at the root, so `web-tools/merge.sh` or the script's own dir fail open. `command -v X` is not a run. The deny lead also counts the guard hook's refusals (an `is_error` tool_result with `game-dev: refused`, no event), and `hold_hint` reads the ending under the lead. Tests: `test_guard_merge_heredoc_body`, `test_guard_merge_paths_and_interpreters`, `test_overnight_hold_hint_strips_lead`, and the hook-refusal case in `test_overnight_denials_scan`.
- Review fix 2 (#119): a relative script path resolves against the call's cwd (the PreToolUse payload's `cwd`, else the hook's `$PWD`), moved by the command's own `cd`/`pushd` segments (a `( … )` subshell's `cd` ends with it), and must be the configured path under the repo top. So `./merge.sh` run from its own dir, `cd .github/scripts && ./merge.sh` and `(cd .github/scripts; sh merge.sh)` are refused, while `cd other && ./merge.sh` (an unrelated script) is allowed. A `cd` whose target cannot be known (`$…`, `` `…` ``, `~`, `-`, `popd`) fails closed for a path with the script's basename and open for everything else; a `$VAR/…` path does the same. Test: `test_guard_merge_cwd_and_cd`.
- Review 2 (#119): a `cd` that may not have run no longer moves the cwd — it sets the cwd only when it starts its and-or list with `&&` after it; otherwise (after `||`/`&&`, before `;`/`&`/`|`, in a function or an `if`) its target joins a set of possible cwds and the path is refused if any of them gives the script (`true || cd docs; ./merge.sh`, `cd nope; ./merge.sh`, `cd docs | ./merge.sh`, `f(){ cd docs; }; ./merge.sh`). The prefilter reads a lowercased copy without quotes, backslashes and backslash-newlines (`./mer''ge.sh`, `./merge\.sh`); paths compare in any case (APFS: `./MERGE.sh`); wrappers match by basename (`/usr/bin/env`) and `eval` and `exec -a` are skipped; ksh, mksh, pdksh, csh and tcsh are shells, and a shell reading `< merge.sh` or a `<<<` here-string runs it; a glob run word that can match the script, and a `cd`/`pushd` target starting with `-` or `+`, fail closed. The hook's config sed runs under `LC_ALL=C` (an invalid byte no longer switches the guard off), and its header lists what a static denylist cannot see. Tests: `test_guard_merge_review2_cd`, `test_guard_merge_review2_spelling`, `test_guard_merge_review2_locale`.
- Review 3 (#119): a `[` or `[[` run word no longer crashes the detector (an unbalanced `[` is a plain character in the glob check), and a detector error is never an allow: the hook refuses a text naming Godot or a guarded script when awk fails. The cwd set is capped at 16 (then unknown, failing closed by basename) and deduped cheaply, so 40 cds take milliseconds. A `cd` after `!` only widens the set; `builtin` is a wrapper; `$'…'` and `$"…"` are quotes; a pipe into a shell with no script word, `sh -`, `0<FILE`, and `-O`/`--rcfile` arguments are followed; a newline after `&&`, `||` or `|` continues the list. Tests: `test_guard_merge_review3`, `test_guard_merge_review3_awk_error`, `test_guard_merge_review3_many_cds` (exclusive: a 1 s ceiling).
- Review 4 (#119): the glob check turns every bracket expression into `.` (wider, so it fails closed, and never an invalid regex: `[!]`, `./[^x]erge.sh`); `parse_fail` reads the decoded command (never the payload's cwd or transcript path) and joins backslash-newlines first; a shell skips redirection words anywhere, `-s` reads stdin, and a pipe carries into a `(` right after it (`cat merge.sh | bash > log 2>&1`, `bash 2>&1 < merge.sh`, `cat merge.sh | (bash)`); `$'…'` has its own quote state where `\` escapes; `#` comments leave the pipe rule's text. This detector does not follow `eval`'s quoted text, `-c` strings or `$( … )`: #125's queue completes it, and #119 lands only with #125. The header lists what a static guard cannot see (brace expansion, nesting deeper than 3, pathological input). Tests: `test_guard_merge_review4`, `test_guard_merge_review4_parse_fail`; the timed test runs under `alarm 5`.
- Review 5 (#119): the prefilter reads the unstripped text again (a quote in a heredoc body no longer turns a later `-m "Closes #42"` into a comment that hides the run); comments are dropped only for the pipe rule, which now reads only the current pipeline (`cat merge.sh; curl … | sh` is allowed); a `<`, `>` or `&>` ends the word before it unless that word is a file-descriptor number (`./merge.sh>out.log 2>&1`, `./merge.sh</dev/null`); `~/…` fails closed by basename like `$VAR/…`; `sudo` (with `-u`/`-g`/`-E`/`--`) is a wrapper. The header adds `> log ./merge.sh` and `bash -c "$(cat merge.sh)"` to what the guard cannot see. Test: `test_guard_merge_review5`.
- Unchanged: the other deny rules (`gh pr merge`, the merge endpoint, force pushes, deletions); the classifier's permission-route note; `studio-brief`'s md mode.

### 2026-11-30 — A whole suite that outgrew the gate cap runs as the project's sharded gate, or stops before it starts (#112)

- Incident (phoenix, 2026-11-27 to 12-01): the one-process GUT suite grew past the 60-min gate cap. KAN-1934's T79 and its retry, then the finishes of KAN-1940, KAN-1951 and KAN-1961, each ran a bare `studio-test` for 60 min and stopped at 98% (`… busy at 24: not retried`), at low load. Each was unstuck by hand with a story directive to use `studio-setup gate` (phoenix's sharded `run-tests.sh`), plus a wrapper over the installed `studio-test`, because a `say` does not reach a subagent (#116). Spec `specs/2026-11-30-issue-sweep.md` §4.3, plan `plans/2026-11-30-suite-cap-delegation.md`.
- Delegation: new project config `gate_covers_tests` (true|false, default false; read like `gate_command`, tree → the run's start checkout → state root). When true, a bare `studio-test` (no arguments) runs `studio-setup gate` instead of the one-process adapter run: one gate hold (who `gate`), exit 0, 1 or 124: any other failure of the command reads as 1, every status of 128 or more (a signal, a KILL's 137) passes through, and `studio-setup`'s own refusal (exit 2: not a git worktree, a backslash) stays 2, which execute reads as a Stop, not a fix round. A capped run also prints the gate's own `gate: … — stopped (load …)` line (`studio-setup gate` copies it from the log on 124). With the key set, the check unit and the finish run the sharded suite once: `studio-test` already ran `gate_command`, so they skip `studio-setup gate`. Inside it `STUDIO_TEST_DELEGATED=1`, so a `gate_command` that itself runs a bare `studio-test` runs the adapter. True with no `gate_command` warns and runs the suite here; the preflight refuses that config, and a value other than true or false.
- Early stop: without delegation, a bare `studio-test` inside a unit (`STUDIO_UNIT_TAG`) under a run cap (`STUDIO_GATE_MINUTES`) whose learned median (new `gate_median` in `gate-times.sh`: the newest 50 main-lane passes, 5 at least; `gate_learned_cap` now reads it) × 1.2 is past the cap starts nothing and exits 124: `gate: studio-test would run past <n> min (median <m> min of the last <k> passes × 1.2) — stopped before it started: set gate_covers_tests, or run the suite in shards`. The execute skill makes it the usual `Stop: gate timed out — …`, and says a whole suite past the cap is never re-run by a subagent or a later unit.
- Start warning: `gate run cap: …` ends with whether `gate_covers_tests` is set.
- Findings: `specs/2026-10-02-studio-test-speed-findings.md` gains a re-measure section (phoenix `gate.times`: one-process median 31 min over the newest 50 passes, but 47–50 min on KAN-1934's branch and five 60-min cap stops; the sharded gate's median 38 min). The project-wide median hides a single branch's growth, so for phoenix the fix is `gate_covers_tests`; sharding inside `studio-test` (#22 option 1) is the next step, with its trigger.
- Tests: `test_gate_median` (gate_times), `test_test_delegates_to_gate_command`, `test_test_delegate_no_gate_command`, `test_test_delegate_no_recursion`, `test_test_early_stop_over_cap` (toolkit), `test_lanes_gate_cap_warning`, `test_lanes_gate_covers_tests_checked` (overnight_lanes), `test_help_lists_new_keys` (overnight), `test_execute_suite_cap_stop` (studio_test).
- Unchanged: the gate caps and the retry under load; `--file` and directory runs; phoenix's config (the operator sets `gate_covers_tests` after the live runs end); #116 (an operator message cannot reach a subagent) stays its own issue.

### 2026-11-30 — A default-branch run reviews its own commits (#14)

- Problem: on the consent path (a run in place on `main`), the base is the noted branch, `main`, so `git merge-base main HEAD` is HEAD. §4a's production-bug test, §5's verify-prior-fixes list and the final review package were all empty, and the review skill's scope had the same gap. Design: `specs/2026-10-21-backlog-sweep.md` §9 (on `integration/backlog-2026-10-21`); plan `plans/2026-11-30-sweep-s6-execute.md`.
- Change (execute skill, §0 (c)): in place on the default branch, the run captures `git rev-parse HEAD` before its ledger commit and writes `base-commit <sha>` next to `base <noted branch>` (one per run; the last wins). A resume without the line rebuilds it from the first `T<n> complete` range, else the adopt sync's in-progress range, else HEAD. "The base" defines `<merge-base>` as that sha (else `git merge-base <base> HEAD`), checks it is an ancestor of HEAD, and stops rather than review an empty range; §4a and §5 use it. Lanes and runs on a feature branch never write or read the line.
- Change (review skill): the scope and the verify-prior-fixes list start at the same `<merge-base>`.
- Tests: `test_execute_default_branch_records_base_commit`, `test_execute_resume_rebuilds_base_commit`, `test_execute_merge_base_uses_base_commit`, `test_review_scope_uses_base_commit`, and `test_no_reader_matches_base_commit` (no `bin/` or `hooks/` pattern can read a `base-commit` line by accident).
- Also (#6): Plan 2's Task 16 says the doctor counts 11 skills, and its Step 3 is checked; #6 stays open for the interactive smoke test.
- Open acceptance (operator, with #6): one pressure scenario on the slim fixture checked out on `main`; its final-review brief lists a non-empty range.

### 2026-11-30 — A run can land its final PR in a feature branch (`Final base:`, #81); the direct `--detach` refusal is documented (#73)

- Incident (phoenix, bashful-bat-bite, 2026-10-21): the run had to land in `KAN-1650-bashful-bat-tuners`, but an integration run's final PR always went into the default branch. The PR was retargeted by hand, and the operator merged it, because the classifier denies a raw commit-tree push merge. Design: `specs/2026-10-21-backlog-sweep.md` §4.2-4.3 (on `integration/backlog-2026-10-21`); plan `plans/2026-11-30-sweep-s1-runner.md`, which refreshes the S1 plan and drops #82 (fixed by #98/#104).
- Change (runner): an optional manifest header `Final base: <branch>` (integration only). Preflight refuses it under direct, when it is not a plain branch name, when it names a run, integration or progress branch, when `origin/<branch>` does not exist, and a story whose Branch is that base. The final step merges `origin/<Final base>`, looks up and opens the draft PR into it, and a conflict repair gets `STUDIO_FINAL_BASE`; story syncs merge it in place of the default branch; the report line reads `Final PR: <url> (<color>) into <b>` and `status` prints `final base: <b>`. `RECORD/final` gains the base as a fourth field (a 3-field record is the default branch), and a resume whose base changed refuses while the old PR is open. A value equal to the default branch is no field: nothing changes byte for byte.
- Change (cleanup, #107): an integration run's final PR is confirmed against its `Final base:`, so a run landed in a feature branch closes itself; the Jira comment names that branch, and the base is never deleted.
- Docs: the autopilot manifest template and its integration push, the execute lane note, the integration skill's `repair` (merges `origin/$STUDIO_FINAL_BASE` when set), `studio-overnight --help` and the README. #73: the help's `start --detach` and the README say that in direct mode a push to the Target during the setup check makes the child refuse, and how to proceed (re-run, start in the foreground, or use integration mode). The refusal stays (operator decision, 2026-10-21).
- Tests: `test_lanes_final_base_*` (10, lanes suite), `test_integration_final_base_confirmed` (cleanup), `test_help_final_base_and_direct_detach`, and contract lines in the autopilot, integration and execute contracts.

### 2026-11-30 — A design worktree that holds the story branch no longer blocks its lane (#110)

- Incident (phoenix, OMEG-210 / KAN-1934): the story branch was made during design, in a design worktree, so that worktree had it checked out. Autopilot seeded the story as not started (`set branch -`). At run time the lane could not enter it: `studio-state worktree` exits 1 on branch `-`, and execute's fallback `git worktree add <path> <Branch>` is refused while another worktree has the branch. The kickoff had to remove the design worktree by hand. A non-goal of #108's spec. Spec `specs/2026-11-30-issue-sweep.md` §4.5, plan `plans/2026-11-30-autopilot-design-worktree.md`.
- Change (autopilot skill, step 3): before `set branch -`, the seed checks `git worktree list --porcelain`; a row whose Branch is checked out in a worktree other than the run worktree is seeded by the half-done path with that Branch, whose step 1 uses that worktree as it is. The half-done path's stop now names the main checkout only.
- Change (runner): the manifest preflight (`start` and `--dry-run`) refuses a story whose pointer branch is `-` while a live worktree has its Branch checked out, naming the worktree and the fix (`git worktree remove <path>` once it is clean and pushed, or re-seed it half-done). A prunable entry whose directory is gone holds nothing.
- Tests: `test_lanes_ready_design_worktree` (lanes suite) and the autopilot contract's #110 lines.

### 2026-11-30 — Load-flaky tests assert on work, full gates take turns (#78, #76, #32, part of #64)

- Why: under the live phoenix runs' load the merge gate went red with no fault. Two lanes tests bounded wall time (#78), the progress scale test compared seconds (#76), and the Multica self-test ran out its clock (#32). Two full gates on one machine skewed each other, and only a hand-made lock kept them apart (#64 item 5). Plan `plans/2026-11-30-sweep-s2-tests.md`, which refreshes the 2026-10-21 S2 plan. It splits S2 in two: this PR, and a stacked one (exact floors and the shard rebalance) that lands last.
- Flakes: `test_lanes_left_gate_reaped` asserts on the retry's own `gate.times` wait (field 5, under 30 s) instead of the whole run's time. `test_lanes_status_per_story`'s hang guard is 180 s. `test_progress_scale_with_past_rows` counts the commands `status` spawns through a PATH shim (312 → 335 for 3000 past rows; bound 33; a per-row spawn gives 2335), so it leaves the exclusive phase. The Multica self-test test waits 30 s and names the failing step, and the stub's self-test bound is 120 s.
- Lock: a full `sh tests/run_all.sh` takes `<git common dir>/heavy-suite.lock` itself. It waits, never refuses, and names the holder. A dead holder on this host is taken over under a mutex. A lock with no owner file, a hand-made one, or another host's is waited on. Jobs and `run_affected.sh` carry `TEST_NO_LOCK=1`; partial runs never lock. Hand locking is retired: a session that still holds one runs `TEST_NO_LOCK=1`.
- #64, the other items: the exclusive scan skips heredoc bodies (quote-aware; an unterminated one is a loud `H` row) (1). `studio-adopt` makes its temp dir under `TMPDIR` and exits 2 when it cannot (4). The lanes stub's waits have a wall-clock deadline, `STUB_WAIT_SECONDS` (7). There are tests for a same-name fixture and a fresh bare origin (8), and a shared `lf_key` (9). The run_affected hubs (`studio-gate`, `godot-cmd.awk`, `overnight-lanes.sh`) already select every suite that names them, so there is no mapping change (3). The serial and dash full gates stay an operator task (6). run_all's "left processes running after it ended" note now lists each leftover it kills (pid, ppid, elapsed, command). That named the lanes p3/p4 leftovers: orphaned `sleep 30`/`sleep 60` children of the live-lock stand-ins (now ended with `end_dummy`) and of the stub's `sleep` action under a session cap (now ended by the stub's TERM trap). Review fixes: the stub's wait ceiling defaults to 180 s, end-by-test stand-ins sleep 600 s and every stand-in is ended by `end_dummy` (now in `assert.sh`, also in the EXIT traps of the progress, cleanup, runs, sessions and peers suites), the left-gate test's gate sleeps 600 s, the lock's holder is stale only when its pid is gone or reused after the lock (`epoch=`), and a zero lock poll is refused.
- S2b (stacked, lands last): floors are exact. A suite's floor count is its listed tests' assertions (a final once, top-level ones never), so it is the same serial or parallel; a count off in either direction is red, and so is a full run's suite with no row. Every checked run writes `<git dir>/run-all-counts.tsv` (keyed to HEAD and the work tree's content), and `sh tests/run_all.sh --update-floors` rewrites only the floor column from it. Shard rebalance (#64 item 10): a full lanes run's per-test times give 8 shards a max/mean of 1.15 (323-425 s per shard); 10 would save about 72 s at the tail for more template builds, so the count stays 8.

### 2026-11-22 — Handing a run to Multica frees the planning session (#108)

- Incident (phoenix, 2026-11-22): a run could not start until the planning session was quit, and a quit Remote Control session cannot be reopened away from the computer. Nothing in `studio-overnight`, the bridge, the wrappers or `claude-gd` looks at sessions. The wait came from two places: autopilot's phase 1 entered the run worktree and never left it, and step 5 had no Multica choice, so the session wrote each kickoff by hand. Since OMEG-200 (2026-11-16) those kickoffs carried a rule that the planning session be quit first, and the agent obeyed it: OMEG-203 waited about 12.5 h, OMEG-210 until the session was quit. The real worry is about worktrees, not sessions: a session that entered a worktree is still in it after `/clear`, so a reused session would put its next job's edits on `run/<slug>`. After `ExitWorktree` the next `/clear` starts in the main checkout, which harms nothing. Spec `specs/2026-11-22-multica-handoff-frees-the-session.md`, plan `plans/2026-11-22-multica-handoff-frees-the-session.md`.
- Change (autopilot skill): phase 1's step 5 gains a third choice, **hand to Multica**. It files the kickoff `Overnight run: <slug>` in the game's Multica project from a fixed standard section plus the project's notes, and assigns it to the agent that serves the project. Whatever the start choice, the session then leaves the run worktree and says it can be `/clear`ed and reused. If filing fails it shows the CLI's message and prints the kickoff to paste, and never forces a duplicate. A session launched inside the run worktree says to quit instead of printing the reuse line.
- Change (Multica): one bullet in `agent-context.md` and `agent-instructions.md`, and the README's nightly workflow steps 1 and 2. A kickoff waits only while a live Claude session is working inside the run worktree or a story worktree of the run (ListAgents, or `sessions/<pid>.json` under `$CLAUDE_CONFIG_DIR` and `~/.claude`; a dead pid does not count), re-checking every 10 minutes for up to 2 hours, then comments and stops. An open session anywhere else is never a reason to wait. The bullet says it is the only session rule, so an older kickoff that asks for a session to be closed or quit first means this check.
- Why `agent-context.md`: `omega-multica-agent` appends it to every agent run's system prompt, read live from the linked omega-ai checkout, so existing agents get the rule after a pull with no reinstall. `agent-instructions.md` is written into an agent only at creation, so alone it would not reach them.
- Tests: `test_autopilot_multica_handoff` (autopilot contract), `test_agent_session_wait_rule` (both agent files carry the exact rule and neither carries the old one) and `test_readme_handoff_from_autopilot`.
- Unchanged: the runner (`studio-overnight`), the bridge, the wrappers and `install.sh`; no retro-fix of open kickoffs on the board.
- Open acceptance: the phoenix end to end (hand a run to Multica from autopilot, `/clear`, check `pwd` is the main checkout, and the agent starts the run).

### 2026-10-27 — Automatic run cleanup: a run whose work is confirmed merged closes itself

- Incident (phoenix, 2026-10-27): three runs stayed open as "Resume <slug>" options although all their work had merged into main. m59-copy-rect (PR #1983) and bat-swoop-refine (PR #2009) were landed by hand, so `landed.tsv` stayed empty; mob-group-attacks landed both stories through the runner, but its progress PR failed its gate and #1989 was landed by hand. Only `lanes_finish done` and `runs_settle` (a merged final PR, integration mode only) wrote `done`, so a direct-mode run finished by hand never closed. Even clean runs left their remote branches (story, `run/`, `progress/`, `integration/`), their worktrees, their story pointers, and their Jira issues at To Do (KAN-1739 after a clean wasp-tuner-sync). The report's `## Cleanup` only printed a `git push origin --delete …` line to paste, and the autopilot skill reached Jira only through the Atlassian MCP, while phoenix reaches it through `~/.local/bin/acli`. Plan `plans/2026-10-27-run-cleanup.md`.
- Confirmation (D1): a row is merged when its `landed.tsv` sha is an ancestor of `origin/<Target>`, or when the branch has a MERGED PR into `<Target>` whose merge commit is (squash-aware; the `landed.tsv` line is backfilled from that PR). Integration mode also needs the final PR merged; direct mode (with PROGRESS.md) needs the `docs(progress): <slug>` commit on the target, a row whose landing changed PROGRESS.md (a story's finish writes its own entry: m59-copy-rect, bat-swoop-refine), or the progress PR merged. Always checked against a fresh fetch.
- Cleanup (new `studios/game-dev/bin/overnight-cleanup.sh`, runner shell code, never an agent session): marks the record `done`; removes the run's clean worktrees (run, story, `progress-<slug>`) and their local branches, keeping a dirty one (D9); deletes the run's remote branches, `run/<slug>` after pushing the tag `run-archive/<slug>-<tip12>` (D3); moves each story's Jira issue to Done through `acli` with a comment naming the PR and merge sha, keeping a ticket that an unfinished run shares or that has open children (D7); sets each Multica mirror to done; archives `.studio/stories/<id>.md` into `.studio/stories/done/` (D5). An archived record touches only its story rows (D6). Every step is best effort and idempotent (markers in `.studio/runs/<slug>/`: `cleaned`, `cleanup.state`, `cleanup.log`, `cleanup.tried`; D8), and each external call is capped at `timeout_seconds` (D11).
- Remote deletion is on by default (D4): run-owned names only, after a fresh fetch, only when the tip is in the base (D2), never with an open PR. Agent units still may not delete a remote branch (`overnight-deny.txt` unchanged).
- Triggers: the end of a done run (`lanes_finish done`), the settle sweep of `studio-overnight start` and `status` (retried after `retry_minutes`), and the new `studio-overnight settle [<slug>|--all] [--dry-run]` (`--dry-run` fetches, prints `would:` lines and writes nothing; D12). Config: the `cleanup` object of `.studio/config.json` (D10). The report's `## Cleanup` now says what was done and what is left.
- Skill and docs: the autopilot skill's start message says the runner itself cleans up once every story is confirmed merged, that `studio-overnight settle <slug>` does it after a hand landing, and that a dirty worktree is kept; sessions still never delete a remote branch. Phase 1's Jira story comment goes through `acli` first (`acli jira workitem comment create`), the Atlassian MCP second. README documents the `cleanup` keys and the report section. Tests: `tests/overnight_cleanup_test.sh` (`test_direct_runner_landed`, `test_direct_hand_landed_backfill`, `test_unmerged_story_untouched`, `test_integration_final_merged_or_open`, `test_direct_progress_required`, `test_direct_progress_in_story_landing`, `test_live_run_skipped`, `test_steps_*`, `test_settle_cli`), `tests/overnight_lanes_test.sh` (`test_lanes_direct_progress_landing`, `test_lanes_final_step_once`, `test_lanes_report_every_ending`), and the autopilot contract's `test_autopilot_start_from_run_worktree` and `test_autopilot_jira_acli`.
- Acceptance (phoenix, `settle --all --dry-run`): it names the leftover branches of m59-copy-rect, bat-swoop-refine and mob-group-attacks (each `run/<slug>` tagged first), and the Jira moves of KAN-1730 and KAN-1734…1739. KAN-1723 is kept open by the three done runs that share it while the archived `bat-sonic-followups` record is not done; that record, its four rows merged by hand, is now confirmed and closes KAN-1723 itself. OMEG-144 (a Multica key) is skipped as no Jira issue.
- Final review fixes: a hand-landed row's PR must have the branch's current tip as its head and must have merged after the run's Docs revision (a reused branch's old PR confirmed nothing); a branch another live or not-done record lists, a live run's start dir and the run being started are left alone; a branch's tip is checked before its worktree goes; the progress subject is searched after Docs only; a Jira status in the done category counts as done; `--dry-run` takes no mutex; a sweep fetches once.
- Unchanged: `overnight-deny.txt`; the run never closes a PR; the main checkout is never removed; "No tracker" handling in phase 1; archiving a done record under a UTC timestamp when its slug is reused.

### 2026-10-26 — A unit knows its deadline, a capped task hands off its checkpoint, and a task capped twice reaches a person (defects 1-11)

- Incident (phoenix bat-bite-vfx, story KAN-1723-5, Multica OMEG-131/OMEG-132; mob-group-attacks, OMEG-134): 5 of the story's 16 units were killed at the 90-minute cap, on T2 (twice), T3 (once) and T12 (twice). T2's work was done but uncommitted, and its retry started cold and re-measured. T12's was not done; unit 15 committed a real fix and was still recorded `timed out`. All five logged `usd` null (7.5 h of sessions unpriced), and the operator unstuck both tasks by hand with `say` + `resume`, then had to `unsay` the T2 handoff, which contradicted T12 and used up `directive_chars`. In mob-group-attacks (direct mode) the finish ran no full gate, so merge.sh's first full run went red at landing and spent the story's one landing repair; the machine's omega-ai checkout was also 8 commits behind a fix the run needed. Spec `specs/2026-10-26-unit-deadline-and-carryover.md`, plan `plans/2026-10-26-unit-deadline-and-carryover.md`.
- Fix 1 (carry-over): a task unit near its cap commits its green fixes, writes `T<n> checkpoint: done …; left …; next …` (`final-review checkpoint:` for the final review) and ends. `studio-brief task` shows the newest one, via the shared `bin/checkpoint.awk`; the hold message carries it. A unit that wrote none gets a runner fallback note built from git and the killed transcript. A capped unit that pushed commits of its own is the new outcome `partial` (progress, resets `noprog`); a stall is never a cap; a ledger-only sync commit is not progress. Tests: `test_lanes_checkpoint_reaches_retry`, `test_lanes_commit_then_killed_is_partial`, `test_overnight_partial_resets_noprog`, `test_overnight_unpushed_commit_stays_timed_out`, `test_overnight_stall_past_wrap_not_capped`, `test_overnight_docs_sync_commit_not_partial`, `test_lanes_fallback_note_without_checkpoint`, `test_lanes_checkpoint_judged_in_own_checkout`, `test_brief_task_checkpoint_part`, `test_brief_checkpoint_unesc_and_cut`, `test_brief_missing_checkpoint_awk`, `test_skill_execute_checkpoint`.
- Fix 2 (deadline): every unit kind gets `STUDIO_UNIT_DEADLINE` and `STUDIO_UNIT_WRAP_AT` (deadline less `max(600, secs/6)` s, at most half the session). New `bin/studio-deadline` (`fits <gate>|agent`); the operator-inbox hook tells the session and its subagents to wrap up at the wrap time; execute §0 starts no gate or subagent that does not fit, §4a commits each green fix as it lands. The Step 1 probe `tests/probes/deadline_notice_probe.sh` ran once: PASS, a subagent receives a PostToolUse hook's `additionalContext`. Tests: `test_overnight_deadline_exported`, `test_overnight_deadline_small_session`, `test_lanes_deadline_every_unit_kind`, `test_overnight_wrap_capped_unit`, `test_deadline_left_and_wrap`, `test_deadline_fits_from_history`, `test_deadline_fits_few_rows`, `test_deadline_fits_agent`, `test_deadline_outside_a_unit`, `test_inbox_wrap_notice_once`, `test_inbox_wrap_notice_subagent`, `test_inbox_wrap_notice_compact_reshows`, `test_skill_execute_deadline`.
- Fix 3 (cost): a killed unit's `usd` is estimated from its transcript with per-model prices (`bin/model-prices.tsv`, calibrated per model, default factor 1.3; minutes x $/min when the transcript is empty), flagged `usd_est` in events and `cost_src` in units.tsv (col 8; col 9 `capped`), and counted in the run's spend. Tests: `test_overnight_cost_estimate_killed_unit`, `test_overnight_cost_estimate_helpers`, `test_overnight_cost_estimate_calibrated`, `test_overnight_cost_estimate_empty_transcript`, `test_lanes_report_cost_estimate`.
- Fix 4 (bound): `overnight.task_timeouts` (default 2, range 1-5). A task capped that many times holds with `timed out on T<n> (session_minutes N; <k> capped units) — checkpoint: …` and launches no further retry; `resume` runs one more capped unit; the Multica hold comment names the checkpoint and `/say --task`. Tests: `test_lanes_bound_holds_with_checkpoint`, `test_lanes_bound_resume_one_more`, `test_lanes_partial_counts_toward_bound`, `test_lanes_stop_capped_holds_with_note`, `test_overnight_bound_single_plan`, Multica `test_hold_body_timed_out_task`.
- Fix 5 (plan time): the plan skill's self-review splits a task whose verify does not fit half a session or that loops unbounded (T12 is the worked example). Test: `test_skill_plan_fits_the_session`.
- Fix 6 (`--help`): the usage heredoc no longer expands `$CMD`; `--help` exits 0 with empty stderr and documents the deadline variables, `task_timeouts`, `say --task/--file/-` and `studio-deadline`. Tests: `test_help_exits_clean`, `test_overnight_help`.
- Fix 7 (subagent timeout): the brief carries "pass `timeout` only on gate-routed commands" with the why (a raised timeout lets a hung non-gate command outlive its cap). Test: `test_skill_execute_deadline`.
- Fix 8 (directives): `say --task [T<n>]` lasts until the story's task pointer passes that task (the runner's own handoffs use it); `say --file <path>` and `say -` deliver multi-line text verbatim. Tests: `test_channel_say_task_scope_retires`, `test_channel_say_task_bare_resolves_current`, `test_channel_say_task_refusals`, `test_channel_say_file_verbatim`, `test_channel_say_stdin`, `test_requeue_task_directive_recorded`, `test_requeue_stale_task_not_delivered`, `test_brief_task_directive_scoped`, Multica `test_commands.py` (`/say --task`).
- Fix 9 (direct mode): the finish gate of execute §7 runs in direct mode too (a red is `Stop: gate red`, repaired by `gate_repairs`), and the preflight warns when `merge_command` is set and `gate_command` is not. Tests: `test_lanes_direct_gate_red_repairs`, `test_lanes_preflight_direct_gate_warn`.
- Fix 10 (stale runner): `start` and `--dry-run` warn when the runner's own git checkout is behind its upstream on `studios/game-dev`; they never pull. Test: `test_preflight_runner_behind_warns`.
- Fix 11 (story worktree setup): verified by a test that a fresh story worktree runs the project's `worktree_setup` (#104); no fix needed. Test: `test_setup_fresh_story_worktree_runs_setup`.
- Done-when checks: unit killed after a checkpoint, retry brief holds it = `test_lanes_checkpoint_reaches_retry`; commit then killed = progress = `test_lanes_commit_then_killed_is_partial`; capped N times holds with the checkpoint, no retry = `test_lanes_bound_holds_with_checkpoint`; spend non-null and counted = `test_overnight_cost_estimate_killed_unit`, `test_lanes_report_cost_estimate`; deadline in every unit kind, help and SKILL = `test_lanes_deadline_every_unit_kind`, `test_overnight_help`, `test_skill_execute_deadline`; task-scoped directive retires, `--file` verbatim = `test_channel_say_task_scope_retires`, `test_channel_say_file_verbatim`; defects 9, 10, 11 = the tests above; `--help` clean = `test_help_exits_clean`.
- Final-review fixes: the suites never fetch the real runner checkout's origin (test hook `STUDIO_OVERNIGHT_RUNNER_CHECK=0`, set by `tests/assert.sh`, passed to `--detach`'s child); `.studio/cost.calib` is excluded from git (`cost_calib_save` and `run_excludes`); a capped unit is `partial` when at least one of its own commits is on `origin/<branch>`, a later one unpushed (D2); a gate repair's `Stop: gate repair out of time — …` counts as gate red for the hold's resume, which repairs again (and reads the gate red Stop's log); the Multica unit comment and report.md's `Spent:` total mark an estimate `≈`. Tests: `test_preflight_runner_behind_warns`, `test_lanes_detach_strips_env`, `test_overnight_cost_estimate_helpers`, `test_overnight_cost_estimate_calibrated`, `test_lanes_excludes_before_lock`, `test_overnight_partly_pushed_capped_is_partial`, `test_lanes_partly_pushed_is_partial`, `test_lanes_resume_after_gate_repair_out_of_time`, `test_execute_gate_repair`, `test_overnight_cost_counts_toward_budget`, `test_lanes_report_cost_estimate`, Multica `test_usd_estimate_marked`.
- Unchanged: the 90-minute default cap and the gate caps; a stall (idle watchdog) keeps its `stalled` ending and never counts as a cap; units.tsv columns 1-7; `noprog` and `retries` for uncapped units; hold/resume; `studio-adopt sync`'s `in progress` line (the checkpoint keyword is new and avoids it); phoenix's config (the operator sets `gate_command` after the live runs end).

### 2026-10-24 — Go/no-go spikes run at plan time, and the preflight checks them

- Incident (phoenix m59-copy-rect, Multica OMEG-128/OMEG-129): the first Risk in story KAN-1723-4's spec said the double offset might cover the camera transform too. The spec named the cheapest check, a scratch windowed camera check (AC 5), and said to run it first. AC 5 made a failure a BLOCK that sends the story back to brainstorm, with no fallback. The plan was approved and queued without running it. T1 ran the check and it failed on both drivers (18432 of 24576 px black), so the story was held until a human ruled. The check takes ~3 min and runs unattended (a windowed Godot run through `studio-gate`). The runner and the unit behaved correctly: the gap was that a cheap, automatable go/no-go check ran after approval, not before.
- Plan §6: a **go/no-go spike** is a check whose acceptance criterion makes a failure a BLOCK or a return to brainstorm, and that is cheap and runs unattended from scratch files with no committed code. A windowed run through `studio-gate godot -- …` counts as unattended. Each spike's task carries `Spike: AC<n> — <command>` (§2). The plan runs it before the approval stop and ledgers `spike T<n> pass|fail <plan path>`. On a fail the plan revises the spec with the user instead of asking for approval. A change at the stop runs a renumbered or new spike again, and a split re-records each spike line whose plan or task number changed (track 1 included). A failed spike sets the spec back to draft, and plan §0 then waits for brainstorm to re-approve it.
- Brainstorm: the spec's **Risks** name the go/no-go check for such a criterion, and say whether it runs unattended; if it does, the plan runs it.
- Preflight: `start`, `--dry-run` and the manifest preflight read each `Spike:` task above `## Backlog` of a story at stage `plan`. When its last `spike T<n> … <plan>` ledger line is missing or a fail they print a warning, or refuse with `overnight.spike_check: "refuse"`. A story already at `execute` is not checked. Autopilot re-ledgers spike lines into each story's ledger with the approval lines, and its readiness checklist fails on a spike warning and says how to close the gap.
- Unchanged: the runner's hold/resume, and execute's check of a spike task (it still runs at execute time).

### 2026-10-23 — A pinned-reference mismatch blocks and carries on; the preflight checks tools; done follows a hand merge (#94, #95, #82)

- Incident (phoenix bat-sonic-rings, Mac.lan): plan Task 46 said a difference "BLOCKS". The execute skill knew only `Stop:`, so the unit wrote `Stop: T46 BLOCK ...` and the lane held ~1 h until an operator sent `say` + `resume`. T34 held for a missing ffmpeg and a `.venv` built on python 3.9; `start` and `--dry-run` caught neither. #82: `final_gate` ran without `STUDIO_START_DIR`, and a final PR merged by hand left the record without `done`.
- Fix 1 (#94): execute 6a defines a Block (a check against a pinned reference): mark only the failing assertions pending with `BLOCKED ...`, append to the blocks file, write a ledger `Block:` line, complete the task as progress. Never edit the reference. `studio-brief task` gains a `blocks:` line; `studio-brief final` prints `Block:` lines. The PR body gets `## Blocks`; the runner lists Blocks in `report.md` and the final PR body.
- Fix 2 (#95): `required_tools` in `.studio/config.json`. `start`, `--dry-run` and `--detach` refuse a missing, too old or non-running tool with its hint. Path entries are checked after `worktree_setup`. A path `cmd` may not hold `..`; `version_args` takes only letters, digits, blanks and `. _ = + / : , -`. No key, no change.
- Fix 3 (#82): the runner exports `STUDIO_START_DIR` to every gate it launches, and `runs_settle` marks a record `done` when its final PR was merged by hand.
- Limits: no existing stop became a block; no per-plan tool list yet; `required_tools` is matched at any depth of config.json, not only top level (parked: a nested key of that name is improbable); a fake Block that the final fix wave un-pends keeps its ledger line, so the final PR body still lists it; the wave's Ruling line explains it (parked).
- Install is pending: install after #93 lands and pid 10051 has exited.

### 2026-10-23 — Overnight throughput: parallel tracks, machine-sized caps, checkpoint suites, plain git forms

- Why: the studio moved from a 4-core i7-7700HQ MacBook to an M6 Mac mini (12 cores, 32 GB). The full phoenix GUT suite fell from a 20 min median to about 4.5 min, but the overnight run did not speed up in proportion. In the measured run (16.2 h wall) 7.4 h were a hold, about 20 of 22 runs were one story or a short chain, vitest was held to `--maxWorkers=2` (directory runs took 150-210 s), the gate cap was 60 min (13 times the suite), the ledgers held 13 `Stop: gate red` lines and 12 gate-repair units, and in 29 units worktree isolation refused 170 commands (about 17 min of retries). Every gate, reviewer and test that ran before still runs.
- Tracks (Tasks 1-3): the plan gets `After:` lines, `studio-brief tracks <plan>` reports the independent tracks (a `Files:` path written two ways joins one track; fenced headings are ignored), and the plan skill splits a manifest story into sibling stories `<id>-<k>` that run in their own lanes (`approve one` keeps today's single story). A run with one chain says so before it starts and offers a backfill story.
- Caps (Tasks 4-5): `studio-vitest` and `studio-tsc` replace `cd <node dir> && studio-gate vitest …`. `node_workers` is sized to the machine (a 4-core machine gets today's value, and a bad value is refused in the preflight); `node_dir` only picks the node project dir. The gate run cap is learned from `gate.times` (`gate_cap_factor`, well-formed 8-field rows only; any other line is skipped and the fallback is today's cap).
- Checkpoints (Task 6): while the suite is cheap, a lane run (a manifest run, never a single-plan run) runs the full suite every K completed tasks (`suite_every`) and repairs a red checkpoint before the next task builds on it. The finish gate still runs the whole gate once. The preflight prints three new readout lines, `one lane:`, `gate caps:` and `suite checkpoint:`.
- Plain forms (Tasks 7-8): `sdd-run` and `studio-docs-sync` replace `bash "$(sdd-script …)"` and `git checkout $STUDIO_DOCS_REV -- …` (`sdd-run` refuses a skill or script name that is empty, holds a `/`, or is `.` or `..`). Every remaining chained or `$(…)` git form in the skills (`git add … && git commit …`, `adopt-base $(git rev-parse HEAD)`, the integration and parallel cleanup chains) is now numbered separate calls, a failed `git add` still stopping before the commit. Execute §2 puts the shell-form rule in every implementer, fixer and reviewer brief under a lane, and §0 applies it to the orchestrator. The contract `tests/omega_contracts/isolation_forms_contract.sh` scans every `*.md` under `studios/` and `shared/omega/` and names file:line for any such form.
- Install is pending: merge and reinstall (`install.sh`) after the active overnight runs end.

### 2026-10-23 — A run that cannot push stops at once; holds remind (#90, #91, #92)

- Incident (phoenix bat-sonic-rings, Mac.lan): the gh token on the new machine had scopes `gist, read:org, repo`, no `workflow`. Unit T19 edited `.github/workflows/web-tools-tests.yml`, and GitHub refuses a push that touches a workflow file without that scope.
- `start --dry-run` and `--detach` both passed. T19-T30 (12 units, ~8 h) each wrote `Ruling: push rejected …` and went on, as the execute skill said to; 50 commits stayed local, and the runner counted every unit as `progress`.
- T31 wrote `Stop: push rejected …`; the hold reached Multica only, and nobody saw it for 4 idle hours.
- Fix 1 (#90): the preflight reads the gh token's scopes. A token without `workflow`, on a repo with `.github/workflows`, when gh is git's credential helper for an https push host, is refused (otherwise a warning line is printed): `gh auth refresh -h <host> -s workflow`.
- Fix 2 (#91): under `--one`, a rejected push is a `Stop: push rejected — <git's last error line>`, never a `Ruling:`. The runner backs it up: a unit whose work is not on origin ends held, not progress, with `stop: push not on origin — <branch> <local sha> vs origin <sha or "none">` (or `— <branch> fetch failed` when origin cannot be reached).
- Fix 3 (#92): the runner itself raises a macOS banner when a hold starts, and once more when 25% of the hold is left (2 h before an 8 h hold ends), with a new `hold_reminder` event (see `overnight-events.md`). The bridge turns `hold_reminder` into a reminder notice on the Run issue and the kickoff issue, so the kickoff agent wakes a second time.
- Limits:
  - No @-mention: every bridge comment uses the operator's own token, so it would be a self-mention that Multica is not expected to notify (and needs an AC18 carve-out). The agent-assigned kickoff (#85) stays the wake path.
  - On a Mac where the #85 bridge also runs, the hold banner can show twice (runner and bridge).
  - An old bridge skips `hold_reminder` with one warning log line until it is reinstalled.
- Note: kickoff texts should resolve the project path on the target machine (OMEG-118 carried `/Users/xinli/...` from the other laptop). Follow-up.
- Install is pending: merge and reinstall once every active overnight run has ended.

### 2026-10-23 — Direct merge is recommended; runs are planned for parallel lanes

- Autopilot's mode question lists **direct** first, marked Recommended: each story merges into `main` on its own once done. Without `merge_command`, integration stays first and recommended.
- A new **dependencies** question: **maximize parallelism** (recommended) proposes the smallest Depends on set, so independent stories get their own lanes; **chain** is the old one-after-another layout. Under maximize, `0` lanes (one per chain) is recommended.
- Before seeding, an overlap check compares the `Files:` of every pair of stories that would run in parallel. Each pair sharing a file asks to add a dependency or keep parallel.
- Brainstorm's `## Stories` Depends on copies the manifest's.
- Unchanged: the gate lock still runs one test or gate at a time (plus the short slot). Measured on phoenix 2026-10-22, one lane held the gate ~52% of the time, so lanes beyond ~2 queue on it; gate slots are a separate follow-up.

### 2026-10-22 — Holds reach the operator; plans measure before approval (#85, #86)

- #85: a hold used to be silent on the phone. In a manifest run the Run issue now goes Blocked while any story is held and back to In Progress when none is.
- The bridge posts a `studio: [notify only]` notice on the request issue through `Cli.add_notice` (it bypasses `_guard` and is content-checked for the marker instead); the Run issue gets a plain `studio: story B held: …` comment through the normal comment path (single-plan runs: only today's `held:` line). Status and assignee stay forbidden (AC17 exception).
- Limit: an unassigned (queued) kickoff wakes no agent, so the notice there has no one-line reply; the macOS banner is then the only alert.
- The README, the agent text and the deny rules were updated to match.
- #86: the plan skill (`studios/game-dev/skills/plan/SKILL.md` section 6, b640c6c) now requires plan-time probes: measure before the plan is approved.
- Install is pending: a phoenix run is live, so nothing is reinstalled yet.

### 2026-10-20 — Short checks no longer wait behind a whole-suite run (#71)

- Incident, measured over 14 days of phoenix overnight runs: 191 of 3187 short gate calls waited
  behind a long hold, 4317 min in all, 66% of gate queue time. The gate ran one command at a time.
- Three opt-in keys (none set means argv and behaviour match main):
  - `test_engine_args: "--fixed-fps 60"`: GUT tests stop depending on CPU load (~2x faster).
  - `gate_short_lane: "on"`: one whitelisted short check may run beside a shareable whole-suite run.
  - `user_dir: "per-worktree"`: `isolate.sh` writes an untracked `override.cfg`, so worktrees stop sharing user://.
- One short slot, admitted under the mutex by the fail-closed `bin/gate-class.sh` plus a load check.
  It never runs beside an exclusive holder, a waiting exclusive blocks new entries, and the slot
  has a 5-min cap, after which the check is re-run once in the main lane.
- The gate scrubs a leaked user_dir setting from `project.godot` and fails the run (sticky across
  a re-run); `hooks/lanes-guard.sh` refuses a commit carrying it.
- Synthetic bench (`tests/probes/gate_lane_bench.sh`, 180 s hold): short wait p50 170 s to 0 s.
- Fixed the dash `kill --` test helper (four #70 detach tests failed under dash). Follow-up #78:
  two load-flaky lanes tests.
- Spec `specs/2026-10-19-gate-short-lane.md`; plan `plans/2026-10-19-gate-short-lane.md`.
- Installed 2026-10-20 at d99a31e together with #70/#57/#72 (PR #77). The Multica bridge was re-installed (ensure_end_wake live), and the `omega phoenix` agent instructions were refreshed with `agent update`. 
- Manual acceptance §13.3 passed 2026-10-20 in a throwaway Godot 4.6 project:
  - concurrent `--file` runs kept separate user:// values;
  - 120 physics frames took 17 ms with fixed FPS vs 1884 ms without;
  - the leak was scrubbed and failed the run, and lanes-guard denied the commit;
  - the slot took a short check beside a shareable suite with 0 s wait, and waited behind an exclusive holder.
  Editor-mode launches still create an empty `app_userdata/<name>/objectdb_snapshots/` (README known limits).
  Open: §13.4-13.5 (the no-new-flaky-reds check and the isolated full gate in phoenix) and §13.6-13.7 (the live wait measure after the first runs).

### 2026-10-19 — `start --detach` survives a large manifest; fast id checks (#70, #57)

- Incident: every `start --detach` of phoenix combat-vfx-library (7 stories, 132 units) was
  killed. The detached child spent ~21 s in its checks before taking the run lock, and the
  parent allowed it 10 s. Each attempt also cost a ~15 min worktree_setup check first.
- Profile: no check was quadratic in stories or units. `ids_check` cost stories × (run records
  + integration refs), and both of those grow with every run.
  - `ids_index`: one index per mf_check, one awk per id; records reach awk on stdin.
  - ids_check went from 8.9 s to 1.0 s, and mf_load + mf_check from 14.2 s to 6.0 s CPU (fetch
    stubbed, load ~4).
  - The output is byte-identical on 117 phoenix and 896 edge cases.
  - mf_check reads the stage from the `show` output it already captured.
- `--detach` now waits on a wall-clock deadline, 300 s by default
  (`STUDIO_OVERNIGHT_DETACH_WAIT_SECONDS`, test hook). Success requires, in this order:
  - the child holds the lock;
  - `$run/manifest.path` exists (written after lock_recheck);
  - status answers.
  A child that exits, or is a zombie, ends the wait at once.
- The preflight token was dropped. A sound token skips only checks worth ~1 s; the ids, conflict,
  remote and studio-state checks must re-run in the child. Tracked in #74. Follow-ups: #73
  (direct mode + SETUP_CHECKED) and #76 (a load-sensitive progress test, red on main too).
- Spec `specs/2026-10-19-detach-lock-window.md`; plan `plans/2026-10-19-detach-lock-window.md`.

### 2026-10-19 — A queued kickoff wakes when its run ends (#72)

- Incident: OMEG-92 (phoenix combat-vfx-library) was queued (unassigned, started by a wakeup
  rule), so nobody woke it when its Run issue OMEG-101 closed: no summary, PR or merge, and the
  queue stalled. It was fixed by hand with an `--until-issue-state ended` rule.
- The bridge now arms that rule itself (`ensure_end_wake`, right after `refresh`) when the
  request issue is not agent-assigned or the Run issue is not its sub-issue. It runs once per run
  (`end_wake` in the run state, saved as soon as the create returns) and skips an existing
  matching rule. A failure leaves one Run-issue note with the hand command.
- `create_wakeup` is the AC17 carve-out: the one unguarded write on a request issue. Comments and
  statuses stay forbidden.
- README: "Queue a run behind another" (the queue recipe); agent instructions cover the Run-issue wake.
- Spec `specs/2026-10-19-queued-kickoff-wake-design.md`; plan `plans/2026-10-19-queued-kickoff-wake.md`.

### 2026-10-09 — Bare Godot runs go through the gate (#66)

- Incident: phoenix run kan-1496, unit 2-KAN-1496-T1, ran a bare
  `/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://tools/web_tools_importer.gd 2>&1 | tail -5`.
  The auto-mode classifier denied it and then every later Bash call; the run held.
- R1: godot-guard verdict c refuses unwrapped `-s`/`--script`/`--import` runs and
  names `studio-gate godot -- <segment>`. The shared detector `bin/godot-cmd.awk`
  (json and md modes) serves godot-guard and studio-brief; md mode handles fences
  per CommonMark, `\`-continued fenced lines and hard-wrapped spans.
- R3: runner sessions get `--allowedTools` from `bin/overnight-allow.txt`:
  `studio-test`, `studio-run`, and `studio-gate godot --` with the Godot.app,
  Godot_mono.app, `Godot` and `godot` binaries. Probe (Claude Code 2.1.296):
  `$GODOT*` rules never matched, so they are dropped; hook denials do not count
  toward auto mode's consecutive-denial limit; piped wrapped calls still reach
  the classifier.
- R4: `studio-brief rewrite` (stdin, or `<file>` in place) rewrites task, check and
  final output, and `validate` refuses bare forms. The execute skill rewrites
  task-brief's file; the plan skill writes the gated form.
- R5: a non-done unit ending gets ` [permission-route — denied: <command> (+n more)]`
  in status and report.md.
- Rollout check PASS: a bare call was refused, the gated retry ran, no classifier
  denials. Follow-ups: #67.
- Spec `specs/2026-10-09-godot-classifier-route.md`; plan
  `plans/2026-10-09-godot-classifier-route.md`.

### 2026-10-07 — Unique story ids (#56)

- Why: phoenix's new run reused the id `S1`, and its `S1` inherited KAN-1499's
  shipped ledger (`.studio/ledger/S1.md` on main: plan approved, T1-T2 complete,
  shipped), so the story would have resumed at task 2 of 2 on another story's plan.
- `studio-overnight check-id <id> [--plan] [--ticket] [--slug] [--branch]` says whether an
  id is free (0), taken (1, one line per reason and a suggested id) or misused
  (2). An id is taken by a ledger on the default branch that is not this story's
  own, a ledger on another run's integration branch, another run's record
  (live, stopped, done or archived) that lists it on another branch (a half-done
  story carried into a new run on its own branch keeps its id), or a plan on the default
  branch with `Story: <id>`. Ids compare case-insensitively; it never fetches.
- autopilot proposes `KAN-<n>` (the ticket) or `<slug>-S<n>` and checks each with
  `check-id`; brainstorm and plan check before writing; `next` and `start`
  (`--dry-run` and `--detach` included) refuse a reused id before anything
  inherits a dead story's ledger.
- `next` matches ledger lines whole (`Decisions swept S10` no longer satisfies `S1`).
- A run's record (`.studio/runs/<slug>/`) now keeps the run's `rows.tsv`, so a
  done run still names its ids.
- Spec `specs/2026-10-07-unique-story-ids.md`; plan `plans/2026-10-07-unique-story-ids.md`.

### 2026-10-06 — Reinstall keeps your settings.json keys (#53)

- A reinstall used to back up a differing `settings.json` and replace it with
  the studio template, so top-level keys Claude Code or the user added (such as
  `agentPushNotifEnabled`) were lost; three reinstalls dropped it.
- `install.sh` now merges with python3's stdlib `json`: the template's keys win
  with the template's values, every other top-level key is kept, in its order,
  and named in one line.
- A backup is made only when a template-owned value changes, so a file that
  differs only by kept keys or formatting no longer piles up `.bak` files.
- python3 is optional: with none, or a file that is not a JSON object, the
  template is installed as is and a warning names the backup. A symlinked
  `settings.json` is never merged from.

### 2026-10-06 — Preflight worktree_setup before start (#49)

- `studio-overnight start` runs the project's `worktree_setup` once in a scratch
  linked worktree off `origin/<target>` before launching, through `studio-setup`
  (same gate lock and timeout). A command that breaks only where `.git` is a file
  is refused with exit 2, the setup's exit code and a log that outlives the
  scratch worktree. The scratch worktree never survives `start` (interrupts and a
  killed start included). `--dry-run` only says that start will check; it does not
  run the setup. `start --detach` checks once in the foreground and hands the
  checked commit to the child (`STUDIO_OVERNIGHT_SETUP_CHECKED`), which skips it.
- Why: phoenix's 2026-10-05 incident — a `worktree_setup` that worked in the main
  checkout failed in a story's linked worktree, and the overnight run found out
  only when its first story ran.

### 2026-10-06 — Adopted story starts from its own run worktree (#50)

- Root cause. The 10-05 `no adopted line` (with Target `integration/other`) came
  from the pre-#45 `studio-adopt` installed at the time. The same symptom had two
  latent paths still on main:
  - a run worktree without `.studio/run` (git-excluded, so it is lost when the
    worktree is re-created) made `start_checkout` fall back silently to the main
    checkout, i.e. another live run's ledger, Target and manifest;
  - an `adopted` line ledgered from the main checkout instead of the run worktree.
- `start_checkout` is now one lookup, in tiers:
  1. a `run/*` worktree (the main checkout included) whose `.studio/run` manifest
     lists the story;
  2. else a `run/*` worktree with no `.studio/run` whose committed
     `docs/runs/<slug>.md` lists it, with a one-line `note:`;
  3. else refuse with `no run worktree found for <id>: looked for …; checked: …`
     when the main checkout is on another run, or when a `run/*` worktree's ledger
     holds the story's `adopted` line (a pointer naming a missing manifest shows
     as `.studio/run → missing <file>`);
  4. else, with no run involved (a manual adopt), the main checkout as before.

  Two hits in one tier still refuse. The Target and manifest come from the
  checkout that was resolved, and `inspect` reads plans from it too.
- Seed's and sync's `no adopted line` / `no ledger` refusals name the ledger read,
  the start checkout and any other ledger holding the `adopted` line.
- Restart guard: `STUDIO_STORY=<id> studio-state check --rebuild` refuses an
  adopted, started story whose ledger here has no `adopt-base` line, so it can
  never be reset to task 1. Run `studio-adopt seed <id>` there first.
- Start readiness: `studio-overnight start`, `--dry-run` and `--detach` refuse
  (exit 2) when the start checkout has no `.studio/run`, or one that does not
  name this run's manifest (a missing file or another `# Run:` slug), and when an
  adopted story whose branch exists has no `adopt-base` (the hint names its
  worktree, or `the <Branch> worktree` when that is gone). A story whose branch is
  gone after landing, or not started yet, is skipped.
- Autopilot: discovery lists a `run/*` worktree that lost its pointer (committed
  manifest present) and re-creates the pointer on resume; `adopted` is ledgered
  from the run worktree, never the main checkout; seeding waits for the run
  worktree's `.studio/run`; a failed seed stops; the readiness checklist names
  the new dry-run checks.
- Recovery for a run worktree that lost its pointer, in that worktree:
  `printf '%s\n' docs/runs/<slug>.md > .studio/run`.
- Behaviour change: a manual adopt (no run) while another run holds the main
  checkout now refuses at tier 3 instead of using that run's ledger and Target.
  Set `STUDIO_START_DIR` to the checkout holding the story's `adopted` line.
- Reinstall only after the PR merges, and only when `studio-overnight status`
  shows no live run; never pull into the main checkout during a live run.
- Plan: `plans/2026-10-06-adopt-run-worktree.md`; no separate spec (issue #50).

### 2026-10-05 — A stage pointer per checkout (#42)

- Each checkout holds its own stage pointer at `<work root>/.studio/STATE.md`; a
  pointer-less linked worktree has no story and reads idle. A story planned in the
  main checkout moves to its execute worktree with `studio-state handoff` (or
  `studio-state take <spec>` from a worktree made by hand); `studio-state stories`
  lists every checkout's story, so review, playtest and retro from main find it.
  The overnight runner follows a story that moved. Exit 4 refuses a story switch
  in a checkout; `--force` is the user's call.
- Recovery for a worktree whose state was clobbered before the upgrade (it reads
  idle), or a finished story whose main pointer was overwritten (no `handed` line,
  so `stories` cannot see it and review from main asks): re-seed it with
  `studio-state set spec`, `set plan`, `set stage`, `set task 0/<N>`, then
  `studio-state check --rebuild`.
- Not preventable: a pre-#42 `studio-state` run by path from a stale dev worktree
  (the 2026-10-05 trigger was the #39 worktree's bin) still writes the main
  pointer. Such worktrees pick up the new resolution when rebased.
- The per-machine phoenix note
  `~/.claude-gamedev/projects/-Users-xinli-GameDev-proj-phoenix/memory/studio-state-is-shared-across-stories.md`
  (and its `_practice` copies) can be deleted once this lands and is reinstalled.
- Reinstall only when `studio-overnight status` shows no live run.

### 2026-10-05 — Concurrent runs (#39)

- Several manifest runs can be live in one project. Each holds its own lock at
  `.studio/runs/<slug>/lock`; a same-root registry entry is dropped only when its
  runner is not live. `status --run`, `watch --run` and `stop --run <slug>` act on
  one run, `stop --all` on every run, and the channel verbs resolve the run by
  `--run`, then by the story in `rows.tsv`, then by the only live run.
- `overnight.max_sessions` (default 6, range 1-8) caps headless sessions across
  the project; a unit that finds no slot waits in a FIFO queue and logs a
  `session_wait` event. Before each task a story syncs with moved targets
  (`story_synced`; a failed merge runs a `sync-repair` unit).
- The events contract gains `story_synced` and `session_wait` and a rewritten
  "Finding a run". The Multica bridge mirrors `story_synced` as a comment, maps
  `sync-repair` to in progress, ignores `session_wait`, and mirrors two live runs
  of one root.
- Plan: `plans/2026-10-04-concurrent-runs.md`; spec:
  `specs/2026-10-04-concurrent-runs.md`.

### 2026-10-04 — Multica integration (#28)

- A bridge service mirrors live overnight runs onto a Multica board, so a run can
  be watched and steered from a phone browser. It reads the core's public files
  (`events.jsonl` and the run registry) and calls its public verbs; the core never
  names Multica. A "Run" issue (under the request issue that asked for the run) and
  one sub-issue per manifest story carry statuses and `studio: ` comments. The bridge
  stays hands-off on an issue while an agent is assigned and posts one catch-up
  comment afterward.
- The operator posts commands as comments: `/say`, `/unit`, `/hold`, `/resume`,
  `/stop`, `/unsay`, `/said` (and `/stop run`). Only the operator's own comments
  count. The bridge replies in a threaded comment starting with a check mark, a
  cross or a warning sign.
- `integrations/multica/` holds the installer (`install.sh`, `uninstall.sh`), the
  launchd service, the README, and two wrappers: `claude-multica` (mode 2: normal
  `claude` plus the deny list) and `omega-multica-agent` (mode 3: `claude-gd` in the
  project with Multica's context). Install keeps the API token in the Keychain only,
  links `claude-multica`, `omega-multica-agent` and `multica-bridge` into
  `~/.local/bin`, and fails visibly when macOS blocks the bridge from the project's
  files.
- Core changes, all small: `studio-overnight deny-rules` prints the rules for a
  project, and a run's registry entry may carry an `origin=` line (from
  `STUDIO_RUN_ORIGIN`) that ties it to its request issue.
- The final review's fixes landed: one run's failure (a file-access block, a
  malformed row) no longer stops mirroring the others, and a run that keeps failing
  gets one note; a skipped event still sets its status; CLAUDE.md that is a symlink
  or hard link is not copied into the agent context.
- Probe results are in the spec ("References (continued)", items 17-23) and
  D1a-D1g in the plan: P1, P2, P3, P4 and P7 ran and passed. P5 and P6 were not
  run because the projects live outside `~/Documents`, so the plan's defaults are
  in use. Finding from P1: a per-machine `runtime profile set-path` override beats
  the profile's command, and command changes need a daemon restart (`multica
  daemon restart --profile <name>`; the app has no restart button); README and
  install now say so.
- The live install check (spec milestone gate step 4) passed on 2026-10-04
  (spec References item 24). Say, resume, the end-of-run Done status and the
  single "sub-issues closed" wakeup all worked. The deviations: the test project
  was outside `~/Documents`, hold and resume were exercised on stories the
  studio held itself, and no final PR opened because the origin was local.

### 2026-10-04 — Overnight operator channel (#27)

- An operator can talk to a live overnight run. `studio-overnight say <story>
  -- <text>` queues a message, `said` lists messages and their states, and
  `unsay` retires one. `hold`, `resume` and `stop <story>` control a story.
  Every verb takes `--run <run>`; outside a project, `--run` is required.
- `hooks/operator-inbox.sh` (SessionStart and PostToolUse) delivers a queued
  message into the running unit's session at its next tool call. A message
  scoped to a story becomes a `Directive <n>:` line in the feature ledger, and
  `studio-brief` prints the story's active directives.
- A no-progress ending, a rule stop after isolation, or the directive cap now
  holds the story for up to `hold_minutes` (default 480) instead of ending it.
  The held line reads `held <why> until <UTC>`; `resume` runs the next unit,
  and a resume after a red finish gate runs a gate repair first. Lanes hold
  per story, and dependents wait while a dependency is held. Landing never
  holds, and a `stop` written during the last unit stops the story before it
  lands.
- Every run writes `events.jsonl` (schema v1, ten events).
  `docs/game-dev/overnight-events.md` is the contract #28's Multica bridge
  reads: fields and enum values may be added within v1, never renamed or
  removed.
- `tests/probes/hook_delivery_probe.sh` re-checks the three hook-delivery
  behaviours the channel relies on, using two haiku sessions. `doctor.sh`
  prints the last pass: 2026-10-04 on Claude Code 2.1.289.
- Still for the operator: a live Godot run with two stories, one held and
  resumed with a directive (plan M3–M5).

### 2026-10-03 — overnight: no background subagents in a -p unit

- Two phoenix `mob-composer-parity` units (4-S3-T3, 6-S3-T4) ended `noprog`
  at 10.7 min. Each main session dispatched its implementer as a background
  `Agent` (the build's default) and ended its turn to wait for the report. A
  `-p` session ends with its turn, and print mode killed the subagent 600 s
  later along with the `studio-test` it was running. The foreground-gate
  rule from 2026-10-02 was kept, but it covered only Bash and Monitor, not
  the dispatch. Each death spent the task's only retry.
- `hooks/autopilot-guard.sh` (PreToolUse, `Agent|Task|Bash|Monitor`) denies,
  under `OMEGA_AUTOPILOT=1` only, an `Agent`/`Task` call whose
  `run_in_background` is not `false`, a `Bash` call with
  `run_in_background: true`, and every `Monitor` call. The deny reason says
  how to re-issue the call. The execute skill's §0 has a matching rule.
- The runner records such a unit `orphaned` (from print mode's "Background
  tasks still running after 600s" line in the unit's `.err`), and a
  no-progress ending gains `(orphaned: …)`. It still counts as no progress.

### 2026-10-03 — studio-test speed (#22)

- The 75-minute phoenix suite was our bug. `test.sh` never passed `-gconfig`,
  so phoenix's `tests/.gutconfig.json` hooks never ran under `studio-test`.
  Those hooks keep the 7.9 MB humanoid rig loaded (KAN-919), pin the locale
  and isolate Inventory leaks. Each actor-building test reparsed the rig, at
  3–4 s a time. `studio-test` now passes the project's config: the full suite
  went from 4,485 s to 847 s, with the hooks' isolation back.
- The overnight `studio-test 472 1` was a segfault. A lane's first import was
  cut off, and the old check (import only when `.godot/` is absent) ran the
  suite on the half-built cache. `studio-test` and `studio-run` now check every
  import product and its `.md5` sidecar, which Godot writes only after a file's
  import finishes. They re-import, and stop only when the import itself fails;
  products still missing after an import that succeeded are a warning. A crash
  is reported with the script it was running, or as one at shutdown.
- `studio-test --slowest [N]` reports where the suite's time goes.
- Sharding is deferred: 4 shards were 2.9× faster with no swap, but phoenix has
  an order-dependent test and a flaky one that only fail sharded. Tiers are
  dropped: the fast tier was 51% of the full run. Numbers and verdicts:
  `specs/2026-10-02-studio-test-speed-findings.md`.

### 2026-10-02 — Overnight lanes repair a red gate

- In a lane, a story's finish runs the full gate once. A red gate used to
  stop the story and skip every story that depended on it. In one incident,
  a 121-character doc line halted a phoenix run at 85 minutes. Now
  `Stop: gate red — …` is the one repairable stop. The runner launches a
  `gate-repair` unit (`/game-dev:execute --gate-repair`, model_repair,
  `STUDIO_REPAIR=gate:<studio-test log>`), which fixes the failure and
  re-runs only the failing test files. Its `Repair: gate — …` line makes the
  runner launch a fresh finish, which runs the full gate again.
  `overnight.gate_repairs` (default 2, 0-3) bounds it. Past the cap the
  story ends `stopped gate red after <n> repairs — <line>`.
- A stop written twice with the same text on the same day is now detected:
  `snapshot` numbers each Stop line's occurrences within its ledger instead
  of de-duplicating them.
- The execute skill's final review makes every gate-enforced finding (line
  length, docs budgets, any `tests/` check) must-fix, and refuses an "it is
  not under that test" claim until the test has been run. That ruling was
  the root cause of the incident.
- Plan: `plans/2026-10-02-overnight-gate-repair.md`.

### 2026-10-02 — Overnight foreground gate and status anywhere

- The finish unit never ran its tests: under a lane, the execute skill told
  the session to run `studio-test` in the background and wait for the
  notice, and a headless `-p` session ends when its turn ends, so the notice
  never came and the job was orphaned holding the gate lock. Sessions now
  run `studio-test` and `studio-run` in the foreground with
  `timeout = $BASH_MAX_TIMEOUT_MS`; `tests/probes/bash_timeout_probe.sh`
  showed a `-p` foreground call honours a raised cap past 10 minutes.
- `studio-gate` registers each gate under its unit's tag
  (`.studio/gate.units/`), and the runner ends any gate a unit leaves
  behind. A watchdog-ended unit with no progress is recorded `timed out`.
  `.studio/gate.times` logs gate durations; preflight warns when the
  slowest recent `studio-test` would not fit `session_minutes`.
- `studio-overnight status` works from any directory through a user-level
  run registry (`~/.claude-gamedev/runs/`), shows each running unit's last
  tool call or subagent and the gate holder, and reads an ended run as one
  line with its report and resume command. `watch` repeats it; a foreground
  `start` prints a heartbeat. The installer puts `studio-overnight` on
  `PATH` (studio.json `commands`).

### 2026-10-02 — Overnight lanes (issue #19)

- `studio-overnight start` runs a manifest of stories as parallel
  dependency-chain lanes; a dependent never starts before its dependency
  has landed.
- The runner lands stories itself, serialized: integration mode ends in one
  draft PR integration → main (nothing merged into main, one full gate);
  direct mode merges each story through the project's merge command.
- `studio-gate` takes a machine-wide gate lock so lanes never run two
  engine gates at once; `studio-brief` and `studio-state` (`STUDIO_STORY`)
  give each lane's sessions their own story state.
- `studio-overnight next` is the planning loop for stories with no plan;
  `start --detach` outlives the chat, and `status` and `report.md` are
  per story.
- Skill contracts rewritten: execute, plan, brainstorm, autopilot and
  integration. Autopilot in a studio never runs stories in its own session
  and never starts a keep-awake.
- Live probes: D1a detach PASS (log unbroken after the window closed; env
  scrub widened to every `CLAUDE_*` and `AI_AGENT`, `CLAUDE_CONFIG_DIR`
  kept). D1b inconclusive (harness blocks a bare `sleep`), so background
  `studio-test` is the default. D1c a `set -m` subshell gets its own group.
  D1d phoenix `merge.sh` never reads a TTY and fails fast.
- Review rulings: the merge command runs under `session_minutes`, and a
  timeout stops the story unless its PR already merged (the first ruling
  had no timeout); D3 kept over spec 788-790 (an existing story branch's
  spec and plan are synced from the run's Docs revision, not a stop); one
  final repair unit at most; a red lane gate never ships and a lane story
  is not retried by fix rounds.
- Gate: `sh tests/run_all.sh` green (2,615 assertions, 0 failed).
- 56 deferred minor review findings are listed in the PR for a follow-up
  issue.
- Play before merging: 4 items pending (P1 integration live run; P2 direct
  live run; P3 the morning report; P4 detach survives the chat).
- Branch `worktree-issue-19-autopilot-integration`. Spec
  `specs/2026-10-01-overnight-lanes.md`, plan
  `plans/2026-10-01-overnight-lanes.md`.

### 2026-10-01 — Overnight runner (issue #17)

- `studio-overnight start` runs an approved plan from a plain terminal:
  one fresh `claude -p` session per unit (each task, final review, finish),
  ends in a draft PR, and writes `units.tsv` and a morning `report.md`
  (how the run ended, cost, rulings to check, play list, PR, resume).
- Autopilot prints the runner command instead of driving the session;
  `omega-caffeine` and the `CronCreate` heartbeat are retired.
- Live probe on 2.1.287 (D1-D6): slash commands expand under `-p`;
  `EnterWorktree` works; deny rules hold, including mid-command wildcards
  (`git push * --force*`); `total_cost_usd` is present; a unit starts at
  about 39k context; Ctrl-C aborted a backgrounded session, so the launch
  uses `set -m`.
- D7: the spec's wait loop was wrong (a second `wait` on a reaped child
  returns 127), so the status is read inside the loop.
- Review fixes: a watchdog teardown race marked every unit `timed_out`; a
  `mkdir` claim on `.ended` fixes it. Beyond the spec, SIGHUP ends the live
  session group before unlocking. A stop before isolation writes its
  `Stop:` line in the launch checkout and is never committed.
- Gate: `sh tests/run_all.sh` green (1,803+ assertions, 0 failed).
- Play before merging: 2 items pending (P1 live two-task run to a draft
  PR; P2 the morning report answers everything without opening a log).
- Branch `worktree-issue-17-overnight-runner`. Spec
  `specs/2026-10-01-overnight-runner.md`, plan
  `plans/2026-10-01-overnight-runner.md`.

### 2026-10-01 — Slim pipeline (issue #9)

- The stage chain is `idle → brainstorm → plan → execute → idle`, with a
  `/clear` between stages. `review`, `playtest` and `retro` are on-demand
  commands that never change `stage`. The last stage of the old pipeline is
  deleted, and execute's finish opens the PR.
- `studio-state`: a `branch` key, four stages, and `worktree` (exit 0 prints
  the feature's checkout; exit 3 prints the command that recreates it).
- Execute: B2 fix rounds (a fresh fixer per round, a re-review only after a
  Critical, 3+ Importants or a production-bug fix, never a third pass), a
  standalone final review on Opus, and a finish that gates, writes the play
  list, records PROGRESS and opens a ready PR without merging.
- `stage-guard.sh` (`UserPromptSubmit`) warns when a session that already ran
  one stage is used to start another.
- Rollout checks: M2 passed on Claude Code 2.1.287 (the second stage typed
  in one session drew one warning line and was not blocked; recorded in
  `docs/game-dev/pressure/slim-pipeline.md`); M3 passed (phoenix's router
  prints `Stage: idle (was retro, old pipeline)` and `Next:
  /game-dev:brainstorm`); M4 done (issue #6 describes the new chain). The
  pressure scenarios in `docs/game-dev/pressure/slim-pipeline.md` are not
  yet run; `claude-gd` logs in again, so they are unblocked.
- Spec `specs/2026-10-01-slim-pipeline-design.md`, plan
  `plans/2026-10-01-slim-pipeline.md`.

### 2026-09-15 — Plan 2 (Quality loop) delivered

- Ten role agents under `studios/game-dev/agents/`; `2d-art-pipeline` and
  `game-feel-tuner` migrated to `tech-artist` and `feel-tuner`.
- Stage skills `review`, `playtest`, `ship`, `retro`; `execute`,
  `brainstorm` and `plan` now dispatch the studio's own agents.
- `studio-test`, `studio-run`, `studio-lint` through `studio-dispatch` and
  the Godot adapter in `engines/godot/`.
- Optional `godot-mcp` registration inside the config root; doctor reports
  the engine, the MCP server, and resolves every delegated skill and agent.
- Plan: `plans/2026-09-13-plan-2-quality-loop.md`. The Plan 2 exit
  criterion (Task 16 manual run) is a manual verification pass; it has not
  been run yet.
- Task 16 Steps 1-2 (reinstall, doctor) verified 2026-09-15: reinstall
  registered `godot-mcp` inside the config root and nowhere else
  (`grep -c godot ~/.claude-gamedev/.claude.json` = 12; `grep -c godot-mcp
  ~/.claude.json` = 0; manifest's last line `mcp godot`); doctor exits 0
  with `superpowers: 8 of 8 resolved`, `godot-prompter: 35 of 35
  resolved`, the engine at
  `/Applications/Godot_mono.app/Contents/MacOS/Godot`, `mcp: godot
  registered`, `shim on PATH: yes`, `leakage: none`.
- Task 16 Step 3 verified 2026-09-16, in a throwaway worktree of the
  phoenix Godot project (Godot 4.6.3 mono, GUT 9.6.0), branch
  `KAN-1257-dash-freeze-timescale`: `studio-test` →
  `studio-test: 15737 passed, 0 failed`, exit 0, confirmed independently
  against the JUnit XML the adapter wrote (`<testsuites name="GutTests"
  failures="0" tests="15737">`); `studio-run --seconds 5` → the engine
  banner (`Godot Engine v4.6.3.stable.mono.official.7d41c59c4`) then
  `studio-run: clean (5s, .studio/reports/run-20260916-002530.log)`, exit
  0; `studio-lint` → `studio-lint: gdtoolkit is not installed. Install it
  with: pip install "gdtoolkit==4.*"`, exit 3 — the documented path, since
  `gdlint`/`gdformat` are absent on this machine; `studio-test` with
  `addons/gut` temporarily moved aside → printed the `Install:` line
  verbatim from `engines/godot/GUIDE.md`, exit 3, as documented,
  `addons/gut` then restored.
- Finding: on a project this size the run is slow — `studio-test` took
  roughly 46 minutes of wall clock (started 23:39, reports written 00:25)
  because the Godot adapter runs `-gdir=res://tests -ginclude_subdirs`,
  which sweeps phoenix's `e2e` suite as well as its unit tests, on a cold
  `.godot/` import cache. Step 3's wording assumes a quick summary line;
  that holds for a small project, not for a large one — an observation
  about the verb's cost on a large project, not a defect.
- Task 16's own text carried four stale or impossible expectations, now
  corrected in commit `81e6c217b40a15a6464025c799319fb271ee93b8`: the
  doctor's skill count (8 → 12), the spec heading count (eight → the
  brainstorm template's own headings, really 18), an unmentioned
  `studio-state init` gate in a fresh project, and — the one that would
  actually have blocked a verifier — a closing check that read the eight
  ledger phrases out of `.studio/STATE.md`, when `studio-state` writes
  them to `.studio/ledger/<feature>.md` whenever a spec is set and
  `retro` clears the spec before the check runs.
- Step 4 (the artifact §5 session through `claude-gd`) and Step 5 remain
  outstanding, so the Plan 2 exit criterion is not yet met.

### 2026-09-13 — Plan 1 review fixes

- Installer: input validation before reinstall, symlink-safe writes, purge
  requires a manifest, canonical target, manifest header (`mode`, `shim`),
  doctor shim identity / copy-mode inspection / stale-layout / canonical
  leak check.
- State: pointer local and resolved to the main checkout, per-feature
  ledgers committed with the branch, `studio-state check` / `reset`,
  PreToolUse guard.
- Skills: agents renamed and wired, godot-prompter agents interim, verify
  lists, smoke boot, no merge path from execute.
- Plan: `plans/2026-09-13-plan-1-review-fixes.md`. The Plan 1 exit
  criterion (spec §Success criteria 4) is a manual run from the main
  checkout after merge; it has not been run yet.

### 2026-09-13 — Plan 1 (Foundation) delivered

- `profiles/` became `studios/`; each studio is a Claude Code plugin loaded
  live through the shim's `--plugin-dir`.
- Installer, uninstaller, doctor and tests updated; reinstall cleans stale
  entries; doctor checks `requires.txt` against `settings.json` and the
  plugin cache.
- Session hook, `studio-state`, and the stage skills `studio`, `brainstorm`,
  `plan`, `execute`.
- Plan: `plans/2026-09-13-plan-1-foundation.md`.

### 2026-09-13 — Design approved

- Design reviewed and approved as an artifact:
  https://claude.ai/code/artifact/ca2bdd14-6d92-4ad8-99b6-fe455190fb0d
  (local copy: `artifacts/2026-09-13-game-studio-design.html`).
- Spec written: `specs/2026-09-13-game-studio-design.md`.
- Implementation plans written and committed:
  `plans/2026-09-13-plan-1-foundation.md` (12 tasks),
  `plans/2026-09-13-plan-2-quality-loop.md` (16 tasks),
  `plans/2026-09-13-plan-3-content.md` (12 tasks).
  Plans 2 and 3 were written in parallel from the spec and reconciled
  (GUT pin `v9.6.1`, first-run `--import` in the Godot adapter).
- Next: execute Plan 1, subagent-driven.
