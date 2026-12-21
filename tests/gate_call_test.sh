#!/bin/sh
# Suite for studio-gate's per-call state (#145): a top-level gated call keeps
# .studio/gate.calls/<pid> (queued, then holding) and `studio-gate --calls`
# reads it; only holding time is bounded (a call that queued past its cap and
# then ran is no timeout); in a unit of a live run, a new `say --unit` message
# ends the call, waiting or running, with exit 121; and a unit's Bash call that
# starts a second gated process is warned. Offline: the stub studio and temp
# repo of tests/gate_lanes_fixture.sh (machine dir $TMP/machine). A message is a
# file this suite writes in the shape the channel's chan_write_msg writes.
# Test-only knobs set here: STUDIO_GATE_MSG_POLL_SECONDS=1 (production 5).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_call_test
trap 'rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() {
  lanes_init; mk_msleep
  unset STUDIO_RUN_DIR STUDIO_STORY STUDIO_GATE_MSG_POLL_SECONDS STUDIO_GATE_CALL_WARN
  lanes_repo "r-$TEST_NAME"
  RD="$TMP/run-$TEST_NAME"
}
# gate_fg ARGS… — studio-gate ARGS… from $LR, in the foreground: RC, $TMP/out, $TMP/err.
gate_fg() { RC=0; ( cd "$LR" && sh "$BIN/studio-gate" "$@" ) > "$TMP/out" 2> "$TMP/err" || RC=$?; }
# calls [ARGS…] — `studio-gate --calls ARGS…` from $LR.
calls() { ( cd "$LR" && sh "$BIN/studio-gate" --calls "$@" ); }
# msg DIR ID SCOPE — a pending message ID of SCOPE in inbox DIR.
msg() { mkdir -p "$1" && printf 'id: %s\nscope: %s\ntarget: -\nstory: -\n--\nplease stop\n' "$2" "$3" > "$1/.m.$2" && mv "$1/.m.$2" "$1/$2.msg"; }
# unit_env [STORY] — a unit of a live run: tag u1, run dir $RD (a manifest
# run's, rows.tsv, with STORY; else a single-plan run's), 1 s message polls.
unit_env() {
  mkdir -p "$RD"
  STUDIO_UNIT_TAG=u1; STUDIO_RUN_DIR="$RD"; STUDIO_GATE_MSG_POLL_SECONDS=1
  export STUDIO_UNIT_TAG STUDIO_RUN_DIR STUDIO_GATE_MSG_POLL_SECONDS
  if [ -n "${1:-}" ]; then : > "$RD/rows.tsv"; STUDIO_STORY="$1"; export STUDIO_STORY; fi
}
unit_off() { unset STUDIO_UNIT_TAG STUDIO_RUN_DIR STUDIO_STORY STUDIO_GATE_MSG_POLL_SECONDS; }
# WAITCMD FILE — a gated command that marks FILE, then waits (at most 30 s) for FILE.go.
WAITCMD=': > "$1"; _i=0; while [ ! -f "$1.go" ] && [ $_i -lt 300 ]; do "$0" 0.1; _i=$((_i + 1)); done; echo done'

# The issue's acceptance, scaled: a call queued behind another story's run for
# longer than its own run cap (10 s queued, an 8 s cap), then run for 2 s, is not
# ended: the cap counts holding time only. Its state reads queued, then
# holding with the queue time before it, and its file goes when it ends.
# exclusive-scan: test_queue_time_is_not_run_time in (d) the 2 s run must stay inside the 8 s cap, which a loaded machine could stretch
test_queue_time_is_not_run_time() {
  lanes_hold h "$LR"; lanes_wait_mark '^s h$'
  rm -f "$TMP/started" "$TMP/started.go"
  lanes_bg q "$LR" -- env STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=8 STUDIO_UNIT_TAG=uq \
    sh "$BIN/studio-gate" probe -- sh -c "$WAITCMD" "$TMP/bin/msleep" "$TMP/started"
  lanes_wait_err q '^gate: waiting'
  _qp="$(cat "$TMP/pid.q")"
  assert_eq "queued" "$(awk '{ print $1 }' "$LR/.studio/gate.calls/$_qp" 2>/dev/null)" "the call's state is queued"
  assert_eq "pid $_qp · probe · unit uq · queued 0m" "$(calls --unit uq)" "--calls --unit lists it queued"
  assert_eq "" "$(calls --unit other)" "another unit's filter lists nothing"
  sleep 10
  lanes_unhold h
  lanes_wait_file "$TMP/started"
  assert_eq "holding main" "$(awk '{ print $1, $4 }' "$LR/.studio/gate.calls/$_qp" 2>/dev/null)" "running, it is holding, in the main lane"
  assert_eq 1 "$(calls | grep -c "^pid $_qp · probe · unit uq · holding 0m (main), queued 0m before\$")" "--calls lists it holding"
  sleep 2; : > "$TMP/started.go"
  assert_eq 0 "$(lanes_done q)" "queued past its 8 s cap, then run 2 s: not ended"
  assert_eq 0 "$(grep -c 'ran past' "$TMP/err.q")" "no cap stop line"
  assert_eq 1 "$(rows_wait probe 0 10)" "its row: rc 0, a wait of 10 s or more"
  assert_missing "$LR/.studio/gate.calls/$_qp" "its state file goes with it"
  assert_eq 0 "$(lanes_done h)" "the holder ran on"
}
# rows_wait WHO RC MIN — gate.times rows of WHO with RC whose wait is MIN s or more.
rows_wait() { awk -v w="$1" -v r="$2" -v m="$3" '$2 == w && $4 == r && $5 >= m { n++ } END { print n + 0 }' "$LR/.studio/gate.times" 2>/dev/null; }

# A gate nested in a gated command is part of its parent's call: it keeps no
# state file of its own; a top-level gate outside a unit still keeps one.
test_nested_gate_keeps_no_state() {
  gate_fg outer -- sh -c 'ls "$1" > "$2"; sh "$0" inner -- sh -c "ls \"\$0\" > \"\$1\"" "$1" "$3"' \
    "$BIN/studio-gate" "$LR/.studio/gate.calls" "$TMP/outer.ls" "$TMP/inner.ls"
  assert_eq 0 "$RC" "both ran"
  assert_eq 1 "$(grep -c '^[0-9]*$' "$TMP/outer.ls")" "the outer gate's state file, during its run"
  assert_eq 1 "$(grep -c '^[0-9]*$' "$TMP/inner.ls")" "no second one for the nested gate"
  assert_eq "" "$(ls "$LR/.studio/gate.calls" 2>/dev/null | grep -v '^pg\.')" "none left after the run"
}

# A `say --unit` message sent while the unit's gated command runs ends it
# within a poll: TERM to its group, rc 121 row, one line, exit 121. A message
# already pending at the start, another scope's, and another story's (manifest
# run) do not end it; the message stays pending for the unit's hook.
# exclusive-scan: test_unit_message_ends_running_call in (d) the call must end within ~5 s of the message
test_unit_message_ends_running_call() {
  unit_env A
  msg "$RD/inbox/A" 1 unit; msg "$RD/inbox/A" 2 story
  rm -f "$TMP/started" "$TMP/started.go"
  lanes_bg m "$LR" -- sh "$BIN/studio-gate" probe -- sh -c "$WAITCMD" "$TMP/bin/msleep" "$TMP/started"
  lanes_wait_file "$TMP/started"
  msg "$RD/inbox/A" 3 story; msg "$RD/inbox/B" 4 unit
  sleep 3
  assert_eq "" "$(cat "$TMP/rc.m" 2>/dev/null)" "an old unit message, story messages and another story's: still running"
  _t0="$(date +%s)"; msg "$RD/inbox/A" 5 unit
  assert_eq 121 "$(lanes_done m)" "a new unit message ends the call: exit 121"
  assert_eq 1 "$(( $(date +%s) - _t0 <= 6 ))" "within one poll (and the TERM)"
  assert_eq 1 "$(grep -c '^gate: probe stopped for an operator message (say --unit, id 5) — not a gate failure: read it$' "$TMP/err.m")" "one line names the message"
  assert_eq 1 "$(rows probe 121)" "its row: rc 121"
  assert_file "$RD/inbox/A/5.msg" "the message stays pending for the unit's hook"
  assert_eq 0 "$(pgrep -f "$TMP/started" 2>/dev/null | wc -l | tr -d ' ')" "nothing of the run is left"
  assert_missing "$LR/.studio/gate.lock" "the lane is released"
  unit_off
}
rows() { if [ -f "$LR/.studio/gate.times" ]; then gt_rows "$LR/.studio/gate.times" "$1" "$2"; else echo 0; fi; }

# A queued call ends too: it stops waiting, exit 121, and never runs (no row);
# the holder runs on. Single-plan run: the inbox is inbox/-.
# exclusive-scan: test_unit_message_ends_queued_call in (d) the queued call must end within ~5 s of the message
test_unit_message_ends_queued_call() {
  lanes_hold h "$LR"; lanes_wait_mark '^s h$'
  unit_env
  lanes_bg q "$LR" -- sh "$BIN/studio-gate" probe -- sh -c 'echo ran'
  lanes_wait_err q '^gate: waiting'
  _t0="$(date +%s)"; msg "$RD/inbox/-" 1 unit
  assert_eq 121 "$(lanes_done q)" "the queued call exits 121"
  assert_eq 1 "$(( $(date +%s) - _t0 <= 5 ))" "within one poll"
  assert_contains "$TMP/err.q" '^gate: probe stopped for an operator message (say --unit, id 1) — not a gate failure: read it$' "the line"
  assert_eq 0 "$(grep -c '^ran$' "$TMP/out.q")" "its command never ran"
  assert_eq 0 "$(rows probe 121)" "no row"
  unit_off
  lanes_unhold h
  assert_eq 0 "$(lanes_done h)" "the holder ran on"
}

# Outside a unit, nothing watches an inbox.
# exclusive-scan: test_no_watch_outside_a_unit out (d) the message lands 1 s into a 3 s run; a late one changes nothing, since nothing must react to it
test_no_watch_outside_a_unit() {
  mkdir -p "$RD"; STUDIO_RUN_DIR="$RD"; STUDIO_GATE_MSG_POLL_SECONDS=1; export STUDIO_RUN_DIR STUDIO_GATE_MSG_POLL_SECONDS
  ( sleep 1; msg "$RD/inbox/-" 1 unit ) &
  gate_fg probe -- sh -c '"$0" 3; echo ok' "$TMP/bin/msleep"
  wait
  assert_eq 0 "$RC" "no unit tag: the message does not end the call"
  assert_eq ok "$(cat "$TMP/out")" "it ran to the end"
  unit_off
}

# One gated process per call: in a unit, a Bash call (a process group) that
# starts a second top-level gate is warned, once per gate past the first; a
# gate nested in a gated command, another call's gate, a call outside a unit
# and STUDIO_GATE_CALL_WARN=0 are not.
test_second_gated_process_warns() {
  G="$BIN/studio-gate"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 own_group sh -c 'sh "$0" a -- true; sh "$0" b -- true; sh "$0" c -- true' "$G" ) > /dev/null 2> "$TMP/err.w"
  assert_eq 2 "$(grep -c '^gate: this Bash call has started [23] gated processes — run one gated process per call' "$TMP/err.w")" "the 2nd and 3rd gates of one call warn"
  assert_contains "$TMP/err.w" 'started 3 gated processes' "counting each"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 own_group sh -c 'sh "$0" a -- sh -c "sh \"\$0\" inner -- true" "$0"' "$G" ) > /dev/null 2> "$TMP/err.n"
  assert_eq 0 "$(grep -c 'gated processes' "$TMP/err.n")" "a nested gate is part of its parent's call"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 own_group sh "$G" a -- true ) 2> "$TMP/err.1"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 own_group sh "$G" b -- true ) 2>> "$TMP/err.1"
  assert_eq 0 "$(grep -c 'gated processes' "$TMP/err.1")" "two calls, one gate each: no warning"
  ( cd "$LR" && own_group sh -c 'sh "$0" a -- true; sh "$0" b -- true' "$G" ) 2> "$TMP/err.o"
  assert_eq 0 "$(grep -c 'gated processes' "$TMP/err.o")" "outside a unit: no warning"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 STUDIO_GATE_CALL_WARN=0 own_group sh -c 'sh "$0" a -- true; sh "$0" b -- true' "$G" ) 2> "$TMP/err.z"
  assert_eq 0 "$(grep -c 'gated processes' "$TMP/err.z")" "STUDIO_GATE_CALL_WARN=0 turns it off"
  ( cd "$LR" && STUDIO_UNIT_TAG=u1 own_group sh "$G" a -- true ) 2> /dev/null
  assert_eq 1 "$(ls "$LR/.studio/gate.calls" | grep -c '^pg\.')" "a finished call's count file is dropped by the next gate"
}

TESTS_EXCLUSIVE="test_queue_time_is_not_run_time test_unit_message_ends_running_call test_unit_message_ends_queued_call"
run_tests test_queue_time_is_not_run_time test_nested_gate_keeps_no_state test_unit_message_ends_running_call \
  test_unit_message_ends_queued_call test_no_watch_outside_a_unit test_second_gated_process_warns
