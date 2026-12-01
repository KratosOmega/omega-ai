---
name: integration
description: Use when several related stories must land on main together rather than one at a time, or when story branches need a shared base other than main.
---

# Integration

**Announce at start:** "Using omega:integration <verb>."

Verbs: `start <slug> [goal…]`, `add <branch-or-ticket>`, `status [<slug>]`,
`finish`. No verb: print the four verbs and stop.

Run first: `omega-mode show` — the line `integration slug=<slug>` names
the current set; `add`, `status` and `finish` need it. When no
`integration` line is set, recover the slug from the checked-out
`integration/<slug>` branch or from `status <slug>`, then run
`omega-mode set integration slug=<slug>`. Refuse only when neither names
a set. `start` sets it (its step 6). `omega-mode` is on `PATH` inside a
studio; the session-start line names its path otherwise.

> This mode changes how work is scheduled, saved, merged or stopped. It never
> removes a gate: approvals, reviewers, tests, `Verify:` rules and the
> invoking skill's state writes happen exactly as that skill says. It never
> replaces the invoking skill; that skill keeps running and this mode shapes
> one of its steps. When this mode and the invoking skill disagree about
> scheduling, merge mechanics or when to stop, this mode wins; when they
> disagree about a gate, the invoking skill wins.

## `start <slug> [goal…]`

1. `git fetch origin`. When `integration/<slug>` already exists (locally
   or on `origin`: `git ls-remote --exit-code --heads origin
   integration/<slug>`), skip steps 2–5, `git switch integration/<slug>`
   (tracking the remote when only it exists), and go to step 6.
2. `git switch -c integration/<slug> origin/main`.
3. Write `docs/integrations/<slug>.md`; the goal is the text after the
   slug, or the slug itself when none was given:

   ```markdown
   # Integration: <slug>

   Goal: <goal>

   | Story | Branch | Ticket | Depends on | Status | PR |
   |-------|--------|--------|------------|--------|----|
   ```

4. `git add docs/integrations/<slug>.md` and
   `git commit -m "docs(integration): start <slug>"`.
5. `git push -u origin integration/<slug>`.
6. `omega-mode set integration slug=<slug>` — the hook already did this
   when the command was typed; running it again is harmless.

## `add <branch-or-ticket>`

1. Ticket from the name: `KAN-<n>` → `KAN-<n>`; a leading `<n>-` or
   `issue-<n>` → `#<n>`; otherwise `-`.
2. Branch: the argument as given. When neither
   `git show-ref --verify --quiet refs/heads/<branch>` nor
   `git show-ref --verify --quiet refs/remotes/origin/<branch>` succeeds,
   `git branch <branch> integration/<slug>`.
3. Append the row `| <branch> | <branch> | <ticket> | - | planned | - |`.
   A dependency the user named goes into *Depends on* as the other story's
   branch.
4. On the integration branch: `git add docs/integrations/<slug>.md`,
   `git commit -m "docs(integration): add <branch>"` and `git push`.

## Story flow

Each story runs its studio's workflow on its own branch, unchanged. Its PR
targets `integration/<slug>`: `omega:local-merge` reads the mode and sets
the base, and lands the story with its usual procedure. When a story's
implementation starts, set its row to `in progress`; after its merge, set
the row to `merged` with the PR number, commit
`docs(integration): <branch> merged (#<n>)` on the integration branch, and
push.

## Autopilot run

In a studio run under the overnight runner (`OMEGA_AUTOPILOT=1`) with an
integration plan, the runner merges each story into `integration/<slug>`,
runs the final step, and opens the one draft PR into `main` (into the branch the manifest's `Final base:` names, when it names one). No story PRs
are opened. Sessions never merge: no session merges anything in any run mode — nothing is merged into `main` (the default branch); the runner lands (AC22). The attended flow in the rest of this skill is unchanged (AC20).

## `repair <slug>`

Run by the runner's one final repair, in the integration worktree
`.claude/worktrees/integration-<slug>` (detached HEAD), with a fresh fixer.
Read `STUDIO_REPAIR`:

- `conflict`: the worktree is clean at the unmerged integration head. Run
  `git merge --no-edit origin/$STUDIO_FINAL_BASE` when `STUDIO_FINAL_BASE` is
  set (the run's `Final base:`, written out), else `git merge --no-edit origin/main`
  (the default branch); resolve the conflicts, and commit the merge. Done means
  no `MERGE_HEAD` and that ref an ancestor of `HEAD`.
- `red:<abs path>`: the path is the red full gate's output
  (`final-gate.log`). Read it, fix the cause, and commit. Uncommitted work
  is discarded and counts as red.

Never push, and never open a PR: the runner gates once more and pushes. Never
merge into `main` (the default branch).

## `status [<slug>]`

The slug is the mode's; with no `integration` line, the argument names
the set and the mode is set from it, as above. Print the table;
`gh pr list --base integration/<slug>`; and, for every row
not `merged`, `git rev-list --count integration/<slug>..<branch>` — the
commits not yet on the integration branch.

## `finish`

1. Refuse while any row's status is not `merged`: print those rows and
   stop.
2. `git fetch origin`. When
   `git merge-base --is-ancestor origin/main integration/<slug>` fails,
   `git merge origin/main`, resolve conflicts on the integration branch,
   and run the tests.
3. Run the local CI procedure — `omega:local-merge` §1 and §2 — the
   procedure, not the mode: do not run `omega-mode set local-merge`.
4. `gh pr create --fill --base main --head integration/<slug>` when no PR
   exists for the branch.
5. Land it through `omega:local-merge` §4 and §5, confirmation included —
   the procedure, not the mode: do not run `omega-mode set local-merge`.
   When `omega-mode show` lists `autopilot`, the PR stays open and `finish`
   stops here, saying so.
6. `git switch main`; when it fails because `main` is checked out in
   another worktree, run `git switch --detach origin/main` instead.
   Delete the integration branch where it still exists — `local-merge`'s
   merge may already have removed it with `--delete-branch`. Run
   `git ls-remote --exit-code --heads origin integration/<slug>`: on exit 0,
   run `git push origin --delete integration/<slug>`; on exit 2 the remote
   branch is gone, so skip the push; on any other exit, skip the push too. Then run
   `git show-ref --verify --quiet refs/heads/integration/<slug>`: on exit 0,
   run `git branch -D integration/<slug>`; otherwise skip it. Each is its
   own call. Then `omega-mode clear integration`.

## What this changes, and what it never changes

Changes: where story branches merge, and what "done" means for the set.
Never changes: how each story is designed, planned, implemented or
reviewed — each runs its studio's workflow on its own branch.

## Common mistakes

| Mistake | Instead |
|---------|---------|
| `finish` with a `planned` row "because it was never started" | Remove the row with the user, or merge the story. Refuse otherwise. |
| A story PR whose base is `main` | The base is `integration/<slug>` while the mode is set. |
| Cutting the integration branch from local `main` | `origin/main`, after `git fetch`. |
| Forgetting the row after a story lands | Status `merged`, PR number, committed on the integration branch. |
