# Multica integration for omega-ai

This folder lets you run and watch omega-ai overnight runs from a Multica board,
including from your phone's browser. The studio core does not know Multica
exists. A small bridge service reads the core's public files and calls its public
commands, and mirrors runs onto the board as issues and comments.

## Modes

| Mode | How it starts | What loads |
|---|---|---|
| 1. `claude-gd` alone | terminal, as today | The omega-ai studio. No Multica. Unchanged. |
| 2. Multica, normal setup | a Multica agent on the "claude (multica)" runtime | `claude-multica`: your normal `claude` and `~/.claude` (superpowers, caveman, global rules), plus the deny list |
| 3. Multica launching the studio (main path) | a Multica agent on the "omega game-dev" runtime | `omega-multica-agent`: `claude-gd` in the project with Multica's context appended, plus the deny list. Overnight runs it starts are mirrored by the bridge. |

Modes 1 and 2 are fallbacks. Mode 3 is the one the tests and the live checks
centre on.

Only manifest runs detach. An agent must start an overnight run with
`studio-overnight start --detach <manifest>`. A single-plan run started by an
agent runs inside the agent's task and ends with it, so the game-dev agent's
instructions tell it to use `--detach` and a manifest every time. The start checks the
project's `worktree_setup` first, which can outlast a command timeout, so the agent (Claude Code)
runs it with the Bash tool's `run_in_background: true` and acts on the completion notification:
exit 0 means live; any other exit means it did not start (2: refused), and it relays the printed
message and log path.

## Install

You need:

- Multica.app installed (the installer finds its bundled CLI, or pass `--cli`).
- `claude-gd` on your PATH (install omega-ai first).
- Python 3.9 or newer. The default is the system interpreter; pass `--python` for another.
- A Multica API token: Multica, Settings, API tokens, create one. Install asks
  for it once and keeps it in the macOS Keychain. It is never written to a file
  or a command line.
- Owner or admin rights in the workspace (install creates two properties).

Run it from the repository:

```
sh integrations/multica/install.sh --workspace-id <id> --agent "omega game-dev" --project <project dir>
```

Flags:

| Flag | Meaning |
|---|---|
| `--workspace-id <id>` | The Multica workspace. Required the first time. |
| `--server-url <url>` | Default is Multica Cloud. Set it to self-host. |
| `--roots <dir[,dir...]>` | Project folders the bridge may read run files from. |
| `--cli <path>` | The Multica CLI, if not the one in Multica.app or on PATH. |
| `--python <path>` | The interpreter the bridge service uses. Default is the system Python. |
| `--daemon-id <id>` | The daemon whose runtimes install waits for and binds the agent to. Default is this Mac's, read from `~/.multica/daemon.id`; pass it to use another Mac's, or when that file is missing and several daemons serve both runtimes (install tells you). |
| `--agent <name>` | Create a game-dev agent with this name on the "omega game-dev" runtime. |
| `--project <dir>` | The agent's project. Needed with `--agent`, and only with it. |
| `--poll-seconds <5-300>` | How often the bridge polls. Default is 15. |
| `--new-token` | Ask for the token again and replace the stored one. |

Values you leave out come from `~/.claude-gamedev/multica/config`, then from the
defaults.

What install does, in order:

1. Checks Python, the Multica CLI and `claude-gd`.
2. Stores your token in the Keychain.
3. Checks the token against Multica and learns your member id.
4. Writes `~/.claude-gamedev/multica/config`.
5. Creates the `omega_run` and `omega_story` issue properties if they are missing.
6. Links `claude-multica`, `omega-multica-agent` and `multica-bridge` into `~/.local/bin`.
   (Make sure `~/.local/bin` is on your PATH; `multica-bridge status` needs it.)
7. Creates the "omega game-dev" and "claude (multica)" runtime profiles and waits for them to come online.
8. With `--agent`, creates the agent. An existing agent is left alone.
9. Copies the bridge to `~/.claude-gamedev/multica/lib` and starts it as a launchd service.
10. Waits for the bridge's first self-test and prints the result. The self-test reads the
    project folders in `--roots` and the `--project` folder, so a macOS file-access block
    fails the install here instead of at night.

Re-running install is safe. It reuses what exists, rewrites the config, the copied
bridge and the launchd file only when they differ, and restarts the service. Use `--new-token` to replace a bad token.

## File-access grants

macOS asks for two one-time grants. Install prints both. Until they are given,
the board stays empty (bridge) or a mode 3 session stalls on a prompt nobody sees
(Multica.app).

1. The bridge's Python interpreter. If the self-test cannot read your project
   files, install prints the interpreter's real path and this instruction: System
   Settings, Privacy & Security, Files and Folders (or Full Disk Access), add that
   program, then restart the service with the `launchctl kickstart` line it prints.
2. Multica.app, for projects under `~/Documents` (projects elsewhere, such as `~/GameDev`,
   need nothing). Install prints this line, which is the text to follow:

   `One-time step: System Settings → Privacy & Security → Files and Folders → Multica → turn on "Documents Folder" (needed for projects under ~/Documents).`

   This step was not checked against a live Multica.app yet (probe P5 has not run), so the
   wording may need a small fix.

`multica-bridge status` shows a file-access error until the first grant is done.

## Nightly workflow

Plan at the desk, start from the board, steer from the phone, review in the
morning. A run asks no questions overnight, so every decision is made before it
starts. Another run can be planned and started while one is live; the bridge
mirrors each live run on its own Run issue.

1. **Plan (terminal, in the project).** Run `claude-gd`, then `/omega:autopilot`.
   - Answer its first question: integration mode (recommended: stories land on
     `integration/<slug>` and you get one draft PR into main) and the lane count.
   - List the night's stories — or point autopilot at an existing plan (made
     outside the studio, e.g. with superpowers): it converts it, keeps the
     original, and takes the finished work from the SDD ledger. It writes the
     manifest `docs/runs/<slug>.md` on branch `run/<slug>`.
   - Work the planning loop: for each story it prints `/clear` and the next
     command (`/game-dev:brainstorm <id>` or `/game-dev:plan`). Answer, reply
     **approve**, then run `/omega:autopilot` again. Repeat until every story is
     planned.
   - It then seeds the stories, pushes, runs the readiness check and asks how
     to start: pick **hand to Multica**.
2. **Start (board).** Autopilot's **hand to Multica** files the kickoff issue
   `Overnight run: <slug>` in the game's Multica project and assigns it to the
   omega game-dev agent. It leaves the run worktree first, so you can `/clear`
   the planning session and reuse it. The agent starts the run in the background
   (the setup check can take minutes), replies with the run name and ends; the
   runner keeps going. It waits only while a Claude session is working inside
   the run worktree or a story worktree of the run, re-checking every 10 minutes
   for up to 2 hours. An open session anywhere else is never a reason to wait.

   To file it by hand instead: create an issue such as "Tonight: <slug>", assign it to
   the omega game-dev agent, and ask it to start the overnight run
   `docs/runs/<slug>.md` from the run worktree
   `<project>/.claude/worktrees/run-<slug>`. The manifest is only on
   `run/<slug>`, so paste the start line autopilot printed (`cd '<run worktree>'
   && studio-overnight start --detach docs/runs/<slug>.md`). The agent runs it in the
   background (the setup check can take minutes), replies with the run name and ends; the runner keeps going.
   Starting from the terminal instead also works. The run then shows as a
   top-level Run issue, and no agent posts a summary at the end.
3. **Steer (phone).** Watch the Run issue and the story sub-issues (see
   [What the board shows](#what-the-board-shows)). When a story goes Blocked,
   read its `studio: held:` comment, then post `/say <guidance>` and `/resume`,
   or `/stop`. A hold also turns the Run issue Blocked and posts a notice there and on
   your request issue; the kickoff agent's one-line reply is what reaches your phone.
   See [Commands](#commands).
4. **Review (morning).** The agent's summary is on your request issue, and the
   report path is in the Run issue's `studio: run ended:` comment. In
   integration mode, review and merge the draft PR `integration/<slug>` → main,
   then close the request issue.

Before the first real run:

- The project has GUT installed and at least one test. Without them every story
  holds at the test gate.
- `gh auth status` passes. Without it the final PR step fails and the run ends
  `partial`.
- Multica.app's daemon is running, so the agent picks up the issue. The bridge
  runs on its own as a launchd service.
- The Mac stays plugged in. The runner holds `caffeinate -i`, which stops idle
  sleep but not sleep from closing the lid on battery.
- Several runs can be live in one project, each planned with its own
  `/omega:autopilot` "new run" and started from its own request issue. Runs may
  not share a slug, story id or branch (the start is refused); runs that touch
  the same files only get a warning. All runs share the project's session cap
  (`overnight.max_sessions`, default 6) and run their tests one at a time.
  Related stories still go best in one manifest, with lanes.

## Queue a run behind another

To start a run only when another has finished, queue its kickoff instead of assigning it:

1. Create the kickoff issue for the new run as in step 2's by-hand path (autopilot's hand to
   Multica always assigns), but leave it **unassigned**. Assigning an issue starts the agent at
   once. Do not assign a queued kickoff, not even later.
2. Add a wakeup rule that starts it when the prior issue is done. The prior issue is the one whose
   finishing should start this run, normally the kickoff issue of the run ahead. The queued run
   starts only when that issue is marked Done, so tell the prior kickoff's agent to mark it Done
   after its post-run steps, or close it yourself. Get the agent id from `multica agent list`:
   `multica issue wakeup create <new> --until-issue <prior> --until-issue-state done --agent-id <agent id> --mode once --expires-in 336h --instruction "Start the overnight run this issue describes."`

When the queued run's Run issue exists, the bridge arms the end-of-run wake on the kickoff by
itself: a once-only rule that wakes the agent when the Run issue ends (done or cancelled), so it
can post the summary and do what the kickoff says comes after the run. The kickoff needs no extra
step. If the bridge cannot arm it, it posts the exact command to run by hand on the Run issue.

## Commands

Post a command as a comment on an issue, as the operator (you). The bridge replies
in a comment starting `studio: `. A reply starts with a check mark for success, a
cross for a failure, or a warning sign when the result is unknown. A warning means
the command may or may not have applied. Check `/said` or the board.

On a story's own issue:

| Command | Does |
|---|---|
| `/say <text>` | Send a message to the story's next unit. |
| `/say --task [T<n>] <text>` | Send a message scoped to one task: it is briefed until that task is done, then retires. A bare `--task` means the story's current task. A held timeout (`timed out on T<n> …`) or a held task bound (`no finish on T<n> …`) suggests it. |
| `/unit <text>` | Send a message to the unit that is running now. |
| `/hold` | Hold the story. |
| `/resume` | Resume a held story. |
| `/stop` | Stop this story. |
| `/unsay <id>` | Take back a message. The id is the number `/said` lists. |
| `/said` | List the messages sent to the story. |

On the Run issue: `/stop run` stops the whole run. A plain `/stop` there is
refused and says so. A single-plan run has no story issues, so its Run issue
takes every command above.

Rules that catch people out:

- Only your own comments count. Other members, agents and the bridge are ignored.
- A command older than 10 minutes when the bridge reads it gets "too old, repost".
  Post it again.
- Commands in the wrong place get a cross and a hint. A near miss like "/stpo" gets
  a one-line help reply.
- edited comments are not re-read. Post a new comment instead.
- finished runs get no reply. Once a run is finished and retired, the bridge stops reading its issues.
  Until then it still reads commands on its closed issues.
- Commands on an issue assigned to an agent are ignored. The bridge stays hands-off
  while an agent owns the issue (see the next section).

## What the board shows

- A "Run <name>" issue under the request issue (the issue that asked the agent
  for the run). It carries the run's start, end, report path and any run-level notes.
- One sub-issue per story in a manifest run, titled with the story name. A
  single-plan run has no story issues; its events go on the Run issue.
- A comment per unit start and end, and for holds, stops and skips. Every bridge
  comment starts with `studio: `.
- Status follows the run:

| Story state | Issue status |
|---|---|
| `queued`, `waiting` | `todo` |
| `running`, `repair`, `gate-repair`, `sync-repair`, `debug-repair`, `landing` | `in_progress` |
| `held` | `blocked` |
| `landed` | `done` |
| `stopped`, `skipped` | `cancelled` |

- The Run issue goes In Progress when the run starts and Done when it ends, with
  the ending and the report path. In a manifest run it also goes Blocked while any
  story is held, and back to In Progress when none is.
- Hold notice: when a story is held (or a hold expires), the bridge posts a comment
  starting `studio: [notify only]` on your request issue, and a plain `studio: story B held: …`
  comment on the Run issue (manifest runs; a single-plan run has no separate Run notice, its Run
  issue is the story and gets the usual `held:` line). It names
  the story, why it is held and how to answer (`/say`, `/resume`, `/stop`). The marker
  means the comment is a notice only, never a command. The operator's Mac also shows a
  macOS banner. An unassigned (queued) kickoff wakes no agent; the banner is then the only alert.
- Hold reminder: when 25% of a hold is left, the runner writes a `hold_reminder` event and the bridge posts a reminder notice on the Run issue and the notify-only one on the kickoff issue. An older bridge ignores it.
- When the Run issue closes, the game-dev agent wakes once on the request issue and posts a short summary of the report. An agent-assigned request issue whose Run issue is its sub-issue is woken by Multica when its last sub-issue closes. Otherwise (a queued kickoff, or a Run issue that could not be made a sub-issue) it is woken by a once-only rule the bridge arms (see [Queue a run behind another](#queue-a-run-behind-another)).

Hands-off: if you assign a mirrored issue to an agent, the bridge stops writing to
it, because an agent-assigned issue wakes the agent on every comment. When you
unassign it, the bridge posts one catch-up comment, `studio: while assigned: ...`,
listing the status changes and unit events it held back.

## Troubleshooting

- Start with `multica-bridge status`. It shows the CLI version, the last
  self-test, the last successful poll and each tracked run with its unread event count.
- The bridge's log is `~/.claude-gamedev/multica/bridge.log`. The launchd service's
  stderr is `~/.claude-gamedev/multica/launchd.err`. Read the second when the
  service will not start at all.
- A file-access error in the self-test means a grant is missing. See File-access grants.
- A token or Keychain error: run `install.sh --new-token`.
- An agent runs an old command instead of `omega-multica-agent` (its sessions miss
  the omega context): a per-machine path pinned with `multica runtime profile set-path`
  beats the profile's command. Remove it with `multica runtime profile unset-path
  <profile id>`, then restart the daemon (see the next item).
- This machine's "omega game-dev" and "claude (multica)" runtimes stay offline after
  install: the daemon looks up their commands only when it starts, so one started before
  install linked them into `~/.local/bin` skipped both (its log says `skip custom runtime
  profile: command not found on PATH`). Multica.app has no restart button, and quitting it
  does not restart the daemon unless "Auto-stop on quit" is on. Restart it with the bundled CLI:
  `"/Applications/Multica.app/Contents/Resources/app.asar.unpacked/resources/bin/multica"
  --profile desktop-api.multica.ai daemon restart` (the profile is named after the server;
  `ls ~/.multica/profiles` lists it).
- A command got no reply: check the poll time (15 seconds by default), that you posted
  as yourself, that the issue is not assigned to an agent, and that it is under 10 minutes old.
- Do not run `multica-bridge once` while the service is running if you can avoid it: both write
  `bridge.log`, and its rotation is not safe across two processes.
- Phone notifications: bridge comments are posted with your own token, so Multica may
  not notify you. The board still shows everything. A hold posts a `studio: [notify only]`
  notice and a macOS banner (see [What the board shows](#what-the-board-shows)).

## Known risks

- Your personal Multica token sits in plain text in `~/.multica`. An agent that
  reaches it can post commands as you, including `/stop run`. The deny list in
  `multica-deny.txt` is a deterrent, not a sandbox. It stops accidents, not a determined agent.
- Agents run with `bypassPermissions` in the real workspace. They can change real files.
- When run outside a git checkout, `studio-overnight deny-rules` drops the push-to-default rules,
  because there is no default branch to name. The rest of the deny list still applies.
- Closing the Run issue that is a sub-issue of an agent-assigned request issue wakes the game-dev agent once on it. Reopening and closing it again wakes it again.
- A queued kickoff, or a request issue whose Run issue is not its sub-issue, is woken by a once-only rule. Reopening and closing its Run issue does not wake it again.
- The bridge decides once whether to arm the wake. Assigning an armed kickoff later wakes it twice. Unassigning a skipped one leaves nothing to wake it. The fix is one `multica issue wakeup delete` or `wakeup create`.
- A queued kickoff is found only by the task's workdir name. If that misses, the Run issue goes top level and nothing is armed.
- A runner that dies with no clean end never closes its Run issue, so the rule never fires (as for an assigned kickoff).
- An agent created before this change keeps its old instructions until you update them. The rule's own instruction says what to do anyway.
- Multica may not notify you of bridge comments, since they use your own token. The hold notice is the same kind of comment, so the macOS banner is the alert you can rely on.
- The Multica CLI is 0.x and its output may change. Every call goes through one adapter,
  and `multica-bridge status` shows the CLI version.
- Multica's rate limits are not published. A long night at the default poll reads a lot
  of comments. The bridge backs off on errors. Raise `--poll-seconds` or self-host if needed.
- An agent-assigned issue can start agent runs from member comments. The bridge never
  writes on such issues and strips mentions, but a race of under a second can start one run.
- Units of an agent-started run inherit `MULTICA_*` variables. They have no reason to use them.
- Without the file-access grants the board stays empty or a session stalls on an unseen prompt.

## Uninstall and swapping Multica out

```
sh integrations/multica/uninstall.sh --profiles --purge
```

Without flags, uninstall stops and removes the service, the `claude-multica`,
`omega-multica-agent` and `multica-bridge` links (only if they are ours), the copied
bridge (`lib/` inside `~/.claude-gamedev/multica`) and the Keychain item. It leaves your
Multica workspace and the config, state and logs in `~/.claude-gamedev/multica` alone.

- `--profiles` also deletes the two runtime profiles. Archive any agent bound to
  them in Multica first; uninstall tells you which.
- `--purge` also deletes `~/.claude-gamedev/multica` (config, state, logs).

To swap Multica for another tool, run the command above, then
delete the integrations/multica folder. The studio core keeps working as mode 1, with
`claude-gd` and `studio-overnight` as before.
