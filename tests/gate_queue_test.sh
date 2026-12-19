#!/bin/sh
# Suite for studio-gate's fair queue (#140): every caller takes a ticket
# (.studio/gate.queue/<pid>) on its first evaluated poll and the project lanes
# serve tickets oldest first; a ticket that was admitted once (stage 0) keeps
# its place while it waits for the machine; the finish and landing gates (who
# merge, final-gate, gate, studio-test) go ahead of ordinary waiters but never
# ahead of a running command; the waiting line names the place. Offline: the
# stub studio and temp repos of tests/gate_lanes_fixture.sh (machine dir
# $TMP/machine); the commands are the fixture's stub, never a real Godot.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_queue_test
trap 'rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() { lanes_init; }
# mark TAG N — field N of TAG's first start mark (3: its lane).
mark() { awk -v t="$1" -v n="$2" '$1 == "s" && $2 == t { print $n; exit }' "$LANES_MARKS"; }
# order — the start marks' tags, in order, space-separated.
order() { awk '$1 == "s" { printf "%s%s", s, $2; s = " " }' "$LANES_MARKS"; }
# qfile TAG — TAG's ticket file (its gate's pid; lanes_bg execs the gate).
qfile() { lanes_wait_file "$TMP/pid.$1"; printf '%s/.studio/gate.queue/%s\n' "$2" "$(cat "$TMP/pid.$1")"; }
# slow_x TAG DIR — an exclusive stub run whose gate polls once a second (the
# fixture's default is 0.1 s): a waiter that would lose every race for a lane
# that frees, unless the queue serves it.
slow_x() { lanes_bg "$1" "$2" -- env STUDIO_GATE_POLL_SECONDS=1 sh "$LANES_GATE" x -- sh -c 'exec sh "$0"' "$LANES_STUB"; }

# The issue's first case: A releases and asks again at once while B has been
# waiting. B polls ten times slower than A's new call, so without the queue A
# wins the freed lane; with it B runs next, whatever the timing.
test_queue_releaser_cannot_cut_ahead() {
  lanes_repo rel
  lanes_x A "$LR"; lanes_wait_mark '^s A '
  slow_x B "$LR"; lanes_wait_err B '^gate: waiting for x'
  lanes_wait_file "$(qfile B "$LR")"
  assert_contains "$(qfile B "$LR")" '^1 0 [0-9][0-9]* [0-9][0-9]* exclusive godot x ' "B's ticket: stage 1, prio 0, seq, epoch, class, kind, who, worktree"
  lanes_go A; lanes_wait_mark '^e A$'
  lanes_go A2; lanes_x A2 "$LR"
  lanes_wait_mark '^s B '
  assert_eq 0 "$(starts A2)" "the releaser's new call did not take the lane ahead of B"
  lanes_wait_err A2 '^gate: waiting'
  lanes_go B
  assert_eq "0 0 0" "$(lanes_done A) $(lanes_done B) $(lanes_done A2)" "all exit 0"
  assert_eq "A B A2" "$(order)" "B, who waited, runs before the releaser's next call"
  assert_eq "" "$(ls -A "$LR/.studio/gate.queue" 2>/dev/null)" "no ticket is left behind"
}

# The incident (2026-12-19): a short-lane test behind a story that loops windowed
# runs. The short caller (polling slowly) is served after the current window,
# not after the chain: the next window, asked for once the current one ended,
# and a third, asked for while the short run runs, both queue behind it.
# exclusive-scan: test_queue_short_behind_windowed_chain out (d) the 1 s poll slows the short caller on purpose (the queue must serve it anyway); nothing must beat a short window
test_queue_short_behind_windowed_chain() {
  lanes_repo chain; B="$(lanes_wt B)"
  lanes_win W1 "$LR"; lanes_wait_mark '^s W1 '
  lanes_bg S "$B" -- env STUDIO_GATE_POLL_SECONDS=1 sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err S '; short lane: beside exclusive$'
  lanes_go W1; lanes_wait_mark '^e W1$'
  lanes_go W2; lanes_win W2 "$LR"
  lanes_wait_mark '^s S short '
  assert_eq 0 "$(starts W2)" "the next window did not take the slot ahead of the short caller"
  lanes_go W3; lanes_win W3 "$LR"; lanes_wait_err W3 '^gate: waiting'
  lanes_go S
  assert_eq "0 0 0 0" "$(lanes_done W1) $(lanes_done S) $(lanes_done W2) $(lanes_done W3)" "all exit 0"
  assert_eq "W1 S W2 W3" "$(order)" "the short run goes after the current window, then the chain in order"
  assert_eq "no no" "$(lanes_overlap S W2) $(lanes_overlap S W3)" "never beside a window"
}

# A priority waiter (who merge: the runner's landing gate) goes ahead of an
# ordinary waiter that came first, but never ahead of the running command; the
# waiting line names the place of a caller that is not first.
test_queue_priority_ahead_never_preempts() {
  lanes_repo prio
  lanes_x H "$LR"; lanes_wait_mark '^s H '
  lanes_x O1 "$LR"; lanes_wait_file "$(qfile O1 "$LR")"
  lanes_x O2 "$LR"; lanes_wait_err O2 '^gate: waiting'
  assert_contains "$TMP/err.O2" '^gate: waiting (2nd in queue) for x (pid [0-9]*)$' "the second waiter's line names its place"
  assert_contains "$TMP/err.O1" '^gate: waiting for x (pid [0-9]*)$' "the first waiter's line has no place"
  lanes_bg P "$LR" -- sh "$LANES_GATE" merge -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_file "$(qfile P "$LR")"
  assert_contains "$(qfile P "$LR")" '^1 1 ' "a merge gate's ticket has prio 1"
  assert_eq 0 "$(starts P)" "the priority waiter does not pre-empt the running command"
  lanes_go O1; lanes_go O2; lanes_go P; lanes_go H
  assert_eq "0 0 0 0" "$(lanes_done H) $(lanes_done P) $(lanes_done O1) $(lanes_done O2)" "all exit 0"
  assert_eq "H P O1 O2" "$(order)" "the priority waiter goes first once the holder ends, then the others in order"
}

# Short lane: a ticket that only wants the main lane does not keep a newer short
# caller from a free slot beside a shareable holder (the queue costs no
# concurrency there); an exclusive ticket ahead does (`exclusive waiting`).
test_queue_short_slot_beside_older_shareable_ticket() {
  lanes_repo slot; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  lanes_suite h "$A"; lanes_wait_mark '^s h '
  lanes_suite s2 "$B"; lanes_wait_file "$(qfile s2 "$LR")"
  lanes_gut g "$C"; lanes_go g
  assert_eq 0 "$(lanes_done g)" "the newer short run passes the waiting shareable caller in the slot"
  assert_eq 0 "$(starts s2)" "the older shareable caller still waits for the main lane"
  lanes_x X "$LR"; lanes_wait_file "$(qfile X "$LR")"
  lanes_gut g2 "$C"; lanes_go g2
  lanes_wait_err g2 '; short lane: exclusive waiting$'
  assert_eq 0 "$(starts g2)" "an exclusive ticket ahead keeps a newer short caller out of the slot"
  lanes_go h; lanes_go s2; lanes_go X
  assert_eq "0 0 0 0" "$(lanes_done h) $(lanes_done s2) $(lanes_done X) $(lanes_done g2)" "all exit 0"
  assert_eq "h g s2 X g2" "$(order)" "then the queue in order"
}

# Aging (review of #140): priority reorders only recent waiters. A prio-0
# waiter that has waited STUDIO_GATE_PRIO_AGE_SECONDS counts as prio 1, so a
# later finish gate no longer goes ahead of it (a stream of whole-suite
# studio-test runs cannot starve a window).
# exclusive-scan: test_queue_priority_ages out (d) the 5 s wait only puts W past the 3 s age; nothing must beat a short window
test_queue_priority_ages() {
  lanes_repo age
  STUDIO_GATE_PRIO_AGE_SECONDS=3; export STUDIO_GATE_PRIO_AGE_SECONDS
  lanes_x H "$LR"; lanes_wait_mark '^s H '
  lanes_go W; lanes_x W "$LR"; lanes_wait_file "$(qfile W "$LR")"
  sleep 5
  lanes_go P; lanes_bg P "$LR" -- sh "$LANES_GATE" merge -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_file "$(qfile P "$LR")"
  lanes_wait_err P '^gate: waiting'
  assert_contains "$TMP/err.P" '^gate: waiting (2nd in queue) for ' "the finish gate queues behind the aged waiter"
  lanes_go H
  assert_eq "0 0 0" "$(lanes_done H) $(lanes_done W) $(lanes_done P)" "all exit 0"
  unset STUDIO_GATE_PRIO_AGE_SECONDS
  assert_eq "H W P" "$(order)" "the aged waiter runs before the later finish gate"
}

# Review of #140: a short caller refused the slot only because a suite in its
# own worktree holds the main lane marks its ticket `waiting`, so a newer short
# check from another worktree still takes the free slot (it does not idle for
# the whole suite); the waiting one runs once the suite ends.
test_queue_short_waiting_does_not_idle_the_slot() {
  lanes_repo idle; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite h "$A"; lanes_wait_mark '^s h '
  lanes_go q1; lanes_gut q1 "$A"; lanes_wait_err q1 '; short lane: same worktree$'
  lanes_wait_file "$(qfile q1 "$LR")"
  _i=0; while ! grep -q ' waiting godot ' "$(qfile q1 "$LR")" 2>/dev/null && [ "$_i" -lt 300 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_contains "$(qfile q1 "$LR")" '^1 0 [0-9]* [0-9]* waiting godot ' "its ticket says waiting"
  lanes_go g; lanes_gut g "$B"
  assert_eq 0 "$(lanes_done g)" "a newer short check from another worktree runs at once"
  assert_eq short "$(mark g 3)" "in the free slot"
  assert_eq 0 "$(starts q1)" "the waiting caller still waits for its worktree's suite"
  lanes_go h
  assert_eq "0 0" "$(lanes_done h) $(lanes_done q1)" "then it runs"
}

# Windowed, stage 0: an admitted window waiting for the machine (another
# project holds the only slot) keeps its place; a later priority gate of its
# project queues behind it. Were it to go ahead, the window would wait on its
# ticket and it on the window's want (E6): a cycle until WANTW_MAX.
test_queue_admitted_window_keeps_its_place() {
  lanes_repo kpa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo kpc; PC="$LR"; lanes_heavy "$PC" 1
  lanes_hold c "$PC"; lanes_wait_mark '^s c'
  lanes_go W; lanes_win W "$PA"; lanes_wait_err W 'windowed: waiting'
  lanes_wait_file "$(qfile W "$PA")"
  assert_contains "$(qfile W "$PA")" '^0 0 ' "the waiting window's ticket is at stage 0"
  lanes_go P; lanes_bg P "$PA" -- sh "$LANES_GATE" merge -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_err P '^gate: waiting'
  assert_contains "$TMP/err.P" '^gate: waiting (2nd in queue) for probe (pid [0-9]*\(, queued\)\{0,1\})$' "the priority gate waits behind the window's ticket"
  lanes_unhold c
  assert_eq "0 0 0" "$(lanes_done c) $(lanes_done W) $(lanes_done P)" "all exit 0: no cycle"
  assert_eq "c W P" "$(order)" "the window, then the priority gate"
}

# Nested: a gate nested under a machine holder is never held back by a ticket
# (its parent holds what the ticket's owner waits for), though its own ticket
# holds later callers back.
test_queue_nested_gate_passes_tickets() {
  lanes_repo nqa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo nqb; PB="$LR"; lanes_heavy "$PB" 1
  rm -f "$TMP/nq-go"; lanes_go R
  lanes_bg R "$PA" -- sh "$LANES_GATE" outer -- sh -c '
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3"' sh "$TMP/nq-go" "$PB" "$BIN/studio-test"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy/0/pid"
  lanes_go X; lanes_x X "$PB"; lanes_wait_err X 'waiting'
  lanes_wait_file "$(qfile X "$PB")"
  : > "$TMP/nq-go"
  assert_eq 0 "$(lanes_done R)" "the nested gate runs past the older ticket: no cycle"
  assert_eq 0 "$(lanes_done X)" "then the ticket's owner runs"
  assert_eq "R X" "$(order)" "in that order"
}

# A dead owner's ticket, a reused pid's (live, no studio-gate) and a malformed
# one are never waited on, and the dead ones are removed.
test_queue_stale_tickets_ignored() {
  lanes_repo stale
  mkdir -p "$LR/.studio/gate.queue"
  printf '1 1 1 1 exclusive godot x %s\n' "$LR" > "$LR/.studio/gate.queue/999999"
  sleep 300 & _np=$!
  printf '0 0 2 1 exclusive godot x %s\n' "$LR" > "$LR/.studio/gate.queue/$_np"
  printf 'junk\n' > "$LR/.studio/gate.queue/1"
  lanes_go a; lanes_x a "$LR"
  assert_eq 0 "$(lanes_done a)" "a caller behind stale tickets runs"
  assert_missing "$LR/.studio/gate.queue/999999" "a dead owner's ticket is removed"
  assert_missing "$LR/.studio/gate.queue/$_np" "and a reused pid's"
  kill "$_np" 2>/dev/null; wait "$_np" 2>/dev/null
}

run_tests test_queue_releaser_cannot_cut_ahead test_queue_short_behind_windowed_chain \
  test_queue_priority_ahead_never_preempts test_queue_short_slot_beside_older_shareable_ticket \
  test_queue_priority_ages test_queue_short_waiting_does_not_idle_the_slot \
  test_queue_admitted_window_keeps_its_place test_queue_nested_gate_passes_tickets \
  test_queue_stale_tickets_ignored
