# Overnight run events and the operator channel (contract)

How a tool talks to a live `studio-overnight` run and reads what it does.
Story #27 defines it; #28 (the Multica bridge) builds on it. Spec:
`docs/game-dev/specs/2026-10-03-overnight-operator-channel.md`.

## Finding a run

- Inside a project, a live run holds a lock. Several manifest runs may be live
  in one project at once, each with its own lock at
  `<root>/.studio/runs/<slug>/lock` (`pid=`, `run=`, `started=`, `start=`). A
  single-plan run holds `.studio/overnight.lock` (`pid=`, `run=`, `started=`,
  `start=`, then `spec=`: the run's spec, which `status` and the channel read
  to follow the story, #42 AC38; a run started before #42 has none).
  These locks are the source of truth for which runs are live.
- From anywhere, the user-level registry `~/.claude-gamedev/runs/` holds one
  file per run whose runner started, `<run name>-<pid>` (the run name starts
  `overnight-`). One root may hold several live entries. A run is live only
  while its `pid` is alive and is a studio-overnight; a runner killed with
  SIGKILL leaves its entry. A new run drops another entry of the same root only
  when that entry's runner is not live. The lines:

  ```
  root=<project root>
  start=<start checkout>
  run=<run dir>
  pid=<runner pid>
  started=<ISO-8601 UTC>
  ```

  An entry may also hold `origin=<value>` after `started=`, copied from
  `STUDIO_RUN_ORIGIN` at start (AC1a of #28: 1-200 characters of
  A-Z a-z 0-9 . _ : -, else left out with a warning); it stays when the entry
  moves to `runs/last`; the core never interprets it.

  A single-plan entry also holds `spec=<spec>` (the run's spec, #42 AC38),
  after `origin=`; manifest runs and runs started before #42 have none.

  Then `session_minutes=<N>` and, once the run knows its lane count,
  `lanes=<N>` (#115; `start` names other live runs with both). Entries
  written before #115 have neither.

  The run dir's basename is the run's name. Every verb's `--run <run>` takes
  it. Inside the run's project, `--run` also takes the run's slug
  (`<slug|run dir basename>`). Outside a project, the channel verbs and
  `stop --run` take only the run dir basename, and `status --run` and
  `watch --run` ignore the selector and show every live run of the registry.
  A channel verb or `stop --run` refuses a name that is not live:
  `run <name> is not live`. In the project, `status --run <slug>` with no
  such live run prints `no live run <slug>` and exits 1. `last` is the
  newest ended run (it also has `ended=`) and is never live.
- The channel verbs `say`, `unsay`, `hold`, `resume`, `said` and
  `stop <story>` resolve the run in this order: `--run <slug|run dir
  basename>` when given; otherwise the one live run of the project whose
  `rows.tsv` lists the story; otherwise, with exactly one live run, that run.
  No match refuses with `no live run lists <story>`. The in-project channel
  accepts any live run of the project.
- `stop` ends the run after its running unit. With two or more live runs it
  stops none and lists them. `stop --run <slug>` writes that run's own stop
  flag and ends only that run; `stop --all` writes every live run's flag.
- A run dir holds `channel` (`hold_minutes=<N>`, `directive_chars=<N>`; the
  effective values) when it speaks this contract. A run without it predates
  the channel: every verb refuses it.

## Schema v1

`<run dir>/events.jsonl`: one JSON object per line, appended by
`bin/studio-event` only. Each line is at most 4096 bytes and starts with the
envelope, in this order:

```
{"v":1,"ts":"2026-10-03T21:04:00Z","run":"overnight-demo-20261003-210400","event":"run_started", …fields}
```

- `v` is 1. Within v1, fields and enum values may be added, never renamed or removed.
  A reader ignores fields it does not know.
- `ts` is ISO-8601 UTC; `run` is the run dir's basename.
- String fields are JSON-escaped and cut to 500 characters (never mid
  character). A line that would pass 4096 bytes drops fields from its end
  and gains `"cut":true`. Message text is never written to the log.
- Fields marked (number) are JSON numbers, or `null` when the runner does not
  know the value (a unit's `usd` in logs written before cost estimates). Single-plan runs use
  `"story":"-"`; the final step's units do too.
- Optional fields: `why` appears only for `held`, `stopped` and `skipped`;
  `until` only for `held`; `usd_est` (`true`) only on a `unit_ended` whose
  `usd` is an estimate; `gate_wait_s` (number, #115) only on a `unit_ended` whose
  unit waited for the gate (the `wait s` of its `gate.times` rows: the project
  lane and the machine slot). `story_synced` carries either `refs` and `sha`,
  or `skipped`, or `failed`. No other field is optional, except that a line
  carrying `"cut":true` may be missing any trailing field, so a reader
  tolerates that.
- `why` is free display text taken from the story's record. Never match on
  it, and never treat the examples as an enum: `by operator` (an operator
  stop, in lanes and single-plan runs alike), `held by operator` (an operator
  hold), the halt's text such as `stopped by user`, or the stop rule's own
  text (for example `stop: need art`, or a timed-out gate's
  `stop: gate timed out — studio-test: studio-test timed out twice — 1140 s
  under load 25.1→24.6, then 1140 s exclusive under load 24.2→25.0 (busy at
  24) — stopped`), possibly followed by ` (was held: …)`.
  The `task_timeouts` bound's hold reads `timed out on T<n> (session_minutes N;
  <k> capped units) — checkpoint: <text>` (the label's checkpoint, else the head
  of the runner's fallback note); the `max_units_per_task` bound's hold reads
  `no finish on T<n> after <k> units — checkpoint: <text>` (#114); a failed
  debug repair (#69) holds with `debug repair made no progress — after
  <reason>`, `debug repair timed out (session_minutes N) — after <reason>` or
  `debug repair stalled (…) — after <reason>`; a `no
  progress on <label>` hold may end with `— checkpoint: <text>` too. To detect an operator stop, read the
  `control` event (action `stop`) and the story's next terminal `story_state`.
- A hold writes `story_state` held, then (unless resumed or ended first) one
  `hold_reminder` when 25% of the hold is left, then its resolution.
- A failed write never stops the run. Verbs and the hook note it in
  `<run dir>/hook.log`; the runner notes it on its stderr.

| event | fields | values and notes |
|---|---|---|
| `run_started` | `mode`, `max_lanes`, `hold_minutes` | `mode`: `single`, `integration`, `direct`; `max_lanes` and `hold_minutes` are numbers |
| `story_listed` | `story`, `chain`, `depends` | `chain` is a number; `depends` is an array of story ids; one per story, right after `run_started`; together they are the queue |
| `story_state` | `story`, `state`, `why`, `until` | `state`: `queued`, `waiting`, `running`, `repair`, `gate-repair`, `sync-repair`, `debug-repair`, `held`, `landing`, `landed`, `stopped`, `skipped`; `why` only for held, stopped, skipped; `until` only for held (ISO-8601 UTC) |
| `story_synced` | `story`, `refs`, `sha`, `skipped`, `failed` | merged: `refs` (array, in merge order) and `sha` (the new head); `skipped`: `no-worktree`, `dirty`, `ahead`; `failed`: `fetch`, `merge-tree`, `merge`, `push`; no event when every ref is already merged; a merged line comes before a later `failed` one |
| `unit_started` | `story`, `unit`, `label`, `model` | `unit` is the unit tag; `label` is for example `repair`, without the story id |
| `unit_ended` | `story`, `unit`, `label`, `outcome`, `usd`, `usd_est`, `gate_wait_s` | `outcome`: `progress`, `partial` (a capped unit with one or more of its own commits pushed; #114: an uncapped one, not stalled or orphaned, that pushed commits of its own or moved its task's checkpoint), `done`, `stop`, `noprog`, `timed out`, `stalled`, `orphaned`; `usd` is a number: the session's result cost, or, when it left no result event (killed at its cap), an estimate from its transcript, calibrated per model; `usd_est` is `true` on an estimate and absent otherwise (the Multica mirror shows it as `≈$x.xx`); logs written before estimates may hold `usd` `null` |
| `unit_stalled` | `story`, `unit`, `label`, `idle_min`, `command` | `idle_min` is a number (overnight.idle_minutes); `command` is the newest open tool call, rendered as the status activity is and cut to 120 chars, or `-`; written before that unit's `unit_ended`, whose outcome is `stalled` unless the unit moved the state or recorded a stop |
| `session_wait` | `lane`, `story`, `since` | `lane` is the lane number or `final`; `story` is `-` for a final-step unit; `since` is ISO-8601 UTC; once per wait, when the first slot request fails; the unit's own `unit_started` follows when it gets a slot |
| `message_queued` | `story`, `id`, `scope`, `task` (scope `task` only) | `id` is a number; `scope`: `story`, `unit`, `task`, `retire`, `note` (the runner's carry-over note); `task` is `T<n>`, the task a `say --task` message lasts until |
| `message_delivered` | `story`, `id`, `scope`, `unit`, `via`, `agent` | `via`: `session_start`, `tool_call`, `subagent` (a subagent's tool call claimed it; `agent` is its agent id, present only then); a compact re-show, and the main session's re-show of a message a subagent claimed, are not logged |
| `message_requeued` | `story`, `id`, `unit`, `requeues` | `id` and `requeues` are numbers |
| `hold_reminder` | `story`, `until`, `why` | once per hold, at 25% of the hold left (`until` is ISO-8601 UTC; `story` is `-` in a single-plan run); the runner raises the operator banner itself; it comes before the held story's resolution |
| `control` | `story`, `action` | `action`: `hold`, `resume`, `stop`; the request, written by the verb |
| `run_ended` | `ending`, `report` | `report` is the path of `report.md`; `ending` is `done` or free text |

## Lifecycle and ordering

- **Order is file order only.** `ts` has one-second resolution, so equal
  stamps are common. The runner, the lanes, the verbs and the hook append
  concurrently; each line is one append of at most 4096 bytes, so lines
  interleave but never mix. Only one story's events are causally ordered. A
  verb's `message_queued` or `control` can precede `run_started`.
- **`run_ended` may never come.** Single-plan: a runner killed with SIGKILL
  writes none. Manifest runs: the next `start` reaps the dead run, appending
  `story_state` lines and a final `run_ended` (ending `stop: runner gone`) to
  the dead run's log, possibly hours later, from another process. A consumer
  decides a run is over when the registry `pid` is dead, not by waiting for
  `run_ended`.
- **`ending`**: `done` is the only success value; anything else is free text
  (do not match on it).
- **Single-plan stories**: the one story `-` starts at `running` (never
  `queued`) and never gets `landed`; `run_ended` with ending `done` is its
  only success signal. Lanes: each story gets one `story_state` right after
  the listing (`queued`, or `landed` for a resumed run).
- **Message ids** are unique per story only while a message exists: the id of
  the newest pending message is reused after `unsay` removes it (#27 R11).
  Key on the event's position in the file, not on `id`.

## Verbs

`studio-overnight <verb> …`; `<story>` is `-` in a single-plan run. Every verb
takes `--run <run>` anywhere before `--`: it then acts only on that live run
and otherwise exits 1 with `run <name> is not live` — never another run
(`status --run` in a project says `no live run <slug>`; outside one it
ignores the selector — see the registry above).

| verb | does | stdout on 0 |
|---|---|---|
| `say <story> [--unit] '<text>'` or `say <story> [--unit] -- <text>` | queues a message (scope `story`, or `unit` with `--unit`); text after `--` is every word joined by spaces | the message id |
| `said <story>` | lists directives: `<id>  <state>  <text>`, state `active`, `pending`, `pending (unit)`, `delivered`, `retiring` | the list, or `(no directives)` |
| `unsay <story> <id>` | removes a pending message, or queues a `retire` for an active or delivered one (a `retiring` directive no longer counts toward `directive_chars`) | `removed message <id> …` or `retire queued: …` |
| `hold <story>` | `control/<story>.hold` (refused while landing (`landing` or `repair`), when already held, and when `hold_minutes` is 0) | `hold requested: …` |
| `resume <story>` | `control/<story>.resume` (refused while the start checkout's ledger is dirty, when the story is not held, and when `hold_minutes` is 0) | `resume requested: …` |
| `stop <story>` | `control/<story>.stop` (refused while landing (`landing` or `repair`)) | `stop requested: …` |
| `stop [--run <run>]` | ends the whole run after its running unit, as before | `stop requested: …` |

Exit codes (every verb):

| code | meaning | output |
|---|---|---|
| 0 | done | stdout |
| 1 | refused (no live run, two live runs and no `--run`, unknown story, an ended story, the directive cap, holds off, inbox busy, …) | one stderr line naming the reason (the cap lists the directives) |
| 2 | usage (bad options, empty text) | the usage text, or `say: empty text`, on stderr |

`studio-overnight deny-rules [--dir <path>]` prints the deny rules a unit
would get for the project at `<path>` (default: here), one per line, to
stdout; notes for a placeholder with no value go to stderr. It reads no run
state; it is not a run verb and takes no `--run`. Exit 0; 1 for a missing or
rule-less deny file; 2 for usage (an unknown argument, `--dir` without a
value, a `--dir` that is not a directory).

Exception: bare `stop` without `--run` keeps today's output (R27): stdout,
exit 0 or 1, so its `no run in …` refusal is on stdout. Use `stop --run <run>`
for the stderr form.

## Files

```
<run dir>/
  channel                           hold_minutes=<N> / directive_chars=<N>
  events.jsonl                      the log above
  hook.log                          hook and verb failures, one line each
  inbox/<story>/<id>.msg            a pending message
  inbox/<story>/delivered/<unit tag>/<id>.msg   claimed by that unit
  inbox/<story>/relay/<unit tag>/<id>.msg       claimed by a subagent of that unit, not yet shown to its main session (holds the agent id)
  inbox/<story>/.lock/              the mkdir lock for ids
  control/<story>.hold | .resume | .stop        written by the verbs
  control/-.held                    single-plan: the held record
```

A message file (`inbox/<story>/<id>.msg`), written by temp file and `mv`:

```
id: 3
scope: story
target: -
story: S2
queued: 2026-10-03T21:04:00Z
requeues: 0
--
Use the EventBus autoload, not direct signals, for HUD updates.
```

- `scope` is `story`, `unit` or `retire`; `target` is the retired id
  (`retire` only, else `-`); every line after `--` is the text.
- Ids are per story: one more than the highest among the feature ledger's
  `Directive` lines and the inbox, assigned under `.lock/`. A lock
  older than 10 seconds is stale and is broken by rename; a verb waits at
  most 15 seconds, then exits 1 `inbox busy`.
- A control file holds the UTC time it was written; the runner acts on it
  at the next unit boundary or poll and removes it, and removes any left
  when the story ends. `.stop` beats `.resume`; both beat a hold's deadline.
- A held story's record is `held <why> until <ISO-8601 UTC>` (lanes: the
  story record; single-plan: `control/-.held`).
- A recorded directive is a feature-ledger line
  `- <date> Directive <id>: <text>`; a retirement is
  `- <date> Directive <id> retired`.
