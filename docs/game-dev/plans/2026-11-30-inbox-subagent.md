# #116: an operator message reaches a subagent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `studio-overnight say` message reaches a unit while its main session is blocked on a
subagent: the subagent's next tool call delivers it. Each message is still claimed exactly once, and
the main session is shown it, as already delivered, at its next tool call (the subagent's return).

**Architecture:** `studios/game-dev/hooks/operator-inbox.sh` keeps one claim protocol (an `mv` of
`inbox/<story>/<id>.msg` into `delivered/<unit tag>/`). A subagent's PostToolUse now claims too. For
each message a subagent claims, the hook leaves a relay marker `inbox/<story>/relay/<unit tag>/<id>.msg`
(content: the agent id). The main session's next claim (PostToolUse or SessionStart startup) takes each
marker of its tag once (`rm`, atomic: a lost race skips it) and prints those messages under their own
header, with the usual record instructions, in the same block as anything it claims itself.

**Tech Stack:** POSIX sh (dash-clean), the existing hook test harness (`tests/hook_test.sh`).

**Spec:** issue #116 (no spec section; the issue's first option). Stacked on S4 (`fix/watchdog-lifecycle`).

## Global Constraints

- The hook never fails a tool call: exit 0 on every path.
- Outside a unit it still exits before reading anything; a storyless unit still gets no inbox.
- A subagent claims `story`, `task`, `unit` and `retire` messages. It never claims a runner `note`
  (scope `note`): a note briefs the orchestrator, so it stays pending for the main session.
- A subagent records nothing: its block says to apply the message now and mention it in its report;
  the orchestrator records it (story/task/retire) when shown it.
- `message_delivered` is logged once per message, at the claim, with `via` = `subagent` and
  `agent` = the agent id for a subagent's claim. The main session's re-show is not logged
  (like a compact re-show).
- A compact re-show lists every message in `delivered/<tag>/`, subagent claims included (unchanged code).
- `requeue_check` is unchanged: a story/task/retire message a subagent claimed but the main session never
  recorded goes back to pending after the unit, as today.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Two hooks race for one relay marker** (a main tool call and an Agent return in parallel): exactly one
   prints it. Test: two main PostToolUse runs after one subagent claim; the second prints nothing.
2. **A runner note pending while a subagent runs** stays pending and reaches the main session. Test.
3. **The main session claims new messages and relays old ones in one call**: one block, relayed first,
   then the newly claimed, each under its header. Test.
4. **A message unrecorded after a subagent claim** still requeues: covered by `requeue_check`'s existing
   tests (claims land in the same `delivered/<tag>/`); no new test.
5. **Another unit's markers** (a different tag) are never shown. Test.

## Tasks

### Task 1: subagent claim + relay to the main session

**Files:** `studios/game-dev/hooks/operator-inbox.sh` (header comment, `inbox_part`, `block`);
`tests/hook_test.sh` (replace `test_inbox_hook_skips_subagent`'s subagent half and
`test_inbox_agent_id_top_level_only`'s `_late` half, which pinned the old skip; add new tests; run_tests);
`docs/game-dev/overnight-events.md` (`via`: `subagent`, field `agent`); `README.md` (the "reads it when
that returns" sentence); `studios/game-dev/skills/execute/SKILL.md` §8 Operator messages (a subagent
may receive a message; the orchestrator is shown it on return and records it); PROGRESS.md entry.

- [ ] **Step 1: failing tests** in hook_test:
  - `test_inbox_subagent_claims_and_relays`: pending story 1 → `inbox_run none "$PTU_SUB"`: output
    JSON contains `OPERATOR MESSAGES — from the user, for story - (overnight run), delivered to you
    as a subagent.`, `[1, story] use the bus`, `apply it to the work you are doing now`, and no
    `studio-state ledger`; `$IS/delivered/tagA/1.msg` exists; `$IS/relay/tagA/1.msg` reads `a1`;
    the event has `"via":"subagent","agent":"a1"`; `delivered` = 1. Then `inbox_run none "$PTU"`:
    output contains `already delivered to a subagent (a1)`, `[1, story] use the bus` and
    `studio-state ledger 'Directive 1: use the bus'`; the relay marker is gone; `delivered` still 1.
    A second `inbox_run none "$PTU"` prints nothing.
  - `test_inbox_subagent_leaves_notes`: a `note` 1 and a story 2 pending → a subagent claims only 2;
    `$IS/1.msg` stays; the main session's next call shows the RUNNER NOTE and relays 2.
  - `test_inbox_relay_and_claim_one_block`: subagent claims 1; story 2 queued; main call prints the
    relayed header before the claimed header, both in one JSON line.
  - `test_inbox_relay_other_tag_untouched`: a marker under `relay/tagB/` is not shown to tagA and stays.
  - `test_inbox_subagent_retire`: a retire message to a subagent prints `[retire 1]` and `Stop
    following directive 1.`, no ledger command.
- [ ] **Step 2:** run `TESTS_ONLY=…` on hook_test: FAIL (subagents claim nothing today).
- [ ] **Step 3:** implement. `inbox_part`: drop the `AGENT = 0` guard (keep NOSTORY). Claim loop: a
  subagent skips `note`; after a subagent's `mv`, write the marker; event `via=subagent agent=<id>`.
  Main claim mode: before the pending loop, for each `relay/$TAG/[0-9]*.msg`, `rm` it (skip on failure)
  and add its id to `RELAY` (with the agent ids). `block HEAD LIST MODE` renders a list under a header:
  main mode as today; subagent mode prints the message line plus `→ Apply it to the work you are doing
  now. Do not record it: your orchestrator is shown it when you return. Say in your report that you
  got it.` Output = relay block (header `OPERATOR MESSAGES — already delivered to a subagent (<ids>) of
  this unit; from the user, for story S (overnight run). Follow and record them as below:`) then the
  claimed block.
- [ ] **Step 4:** PASS under sh and dash; the whole hook_test (TEST_SUITES=hook_test, TEST_JOBS=2) and
  the inbox tests in overnight_test (`test_inbox_*`, the `inbox` stub action) still green.
- [ ] **Step 5:** docs; raise hook_test's floor; commit `fix(inbox): an operator message reaches a
  subagent; the orchestrator is shown it on return (#116)`.
