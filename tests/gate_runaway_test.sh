#!/bin/sh
# Suite for studio-gate's runaway guard (the tree cap): a sampler sums the gated
# command's process tree (the child, its descendants, its process group) and,
# past STUDIO_GATE_MAX_PROCS processes or STUDIO_GATE_MAX_RSS_MB of RSS, freezes,
# TERMs and KILLs it; the gate exits 125 with one stderr line, writes the
# gate.times row and releases its lane. Offline; the stub studio and temp repo of
# tests/gate_lanes_fixture.sh. The fake commands spawn $TMP/bin/msleep children
# (mk_msleep), so `pgrep -f` finds exactly this suite's processes and nothing else
# on the machine is ever signalled.
# Test-only knob set here: STUDIO_GATE_TREE_POLL_SECONDS=0.2 (production 2).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_runaway_test
# reap: whatever a failed test left of this suite's own fixture processes.
reap() { pkill -KILL -f "$TMP/bin/msleep" 2>/dev/null; return 0; }
trap 'reap; rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() {
  reap; lanes_init; mk_msleep
  unset STUDIO_GATE_MAX_PROCS STUDIO_GATE_MAX_RSS_MB
  STUDIO_GATE_TREE_POLL_SECONDS=0.2; export STUDIO_GATE_TREE_POLL_SECONDS
  lanes_repo "r-$TEST_NAME"
  rm -f "$TMP/go" "$TMP/got-term"
}

# gate [-1] ENV… -- CMD… — `studio-gate probe -- CMD…` from $LR with ENV, in the
# background (lanes_bg tag g: $TMP/out.g, err.g, rc.g). CMD starts once $TMP/go
# exists; before that the test records KIDS, the gate's children (the command and
# the sampler; -1: the command alone, both caps off), then starts it and waits:
# RC is the gate's status.
gate() {
  KIDS_MIN=2; if [ "$1" = -1 ]; then KIDS_MIN=1; shift; fi
  rm -f "$TMP/go"
  _g_env=""
  while [ "$1" != -- ]; do _g_env="$_g_env $1"; shift; done
  shift
  lanes_bg g "$LR" -- env $_g_env sh "$BIN/studio-gate" probe -- \
    sh -c 'while [ ! -f "$0" ]; do sleep 0.1; done; exec "$@"' "$TMP/go" "$@"
  _lanes_poll _gate_has_kids
  # Three reads 0.1 s apart, merged: a helper the gate forks for a moment (a
  # `$(…)`) can never stand in for the sampler; a dead one is never counted later.
  KIDS=""
  for _g_i in 1 2 3; do
    KIDS="$KIDS $(pgrep -P "$(cat "$TMP/pid.g")" 2>/dev/null | tr '\n' ' ')"; sleep 0.1
  done
  : > "$TMP/go"
  RC="$(lanes_done g)"
}
_gate_has_kids() {
  [ -s "$TMP/pid.g" ] && [ -f "$LR/.studio/gate.run.$(cat "$TMP/pid.g")" ] && [ "$(pgrep -P "$(cat "$TMP/pid.g")" 2>/dev/null | wc -l | tr -d ' ')" -ge "$KIDS_MIN" ]
}
# alive_kids — how many of this suite's msleep children are still running.
alive_kids() { pgrep -f "$TMP/bin/msleep" 2>/dev/null | wc -l | tr -d ' '; }
# left_kids — how many of KIDS (the command, the sampler) outlived the gate.
left_kids() {
  _lk=0
  for _k in $(printf '%s\n' $KIDS | sort -u); do if kill -0 "$_k" 2>/dev/null; then _lk=$((_lk + 1)); fi; done
  echo "$_lk"
}
gtf() { printf '%s\n' "$LR/.studio/gate.times"; }
# gate_free — the lane and the machine slots are free: a second gated run passes at once.
gate_free() {
  [ ! -d "$LR/.studio/gate.lock" ] || { echo held; return; }
  _gf=0; ( cd "$LR" && sh "$BIN/studio-gate" probe2 -- true ) > /dev/null 2>&1 || _gf=$?
  echo "$_gf"
}
# FORK12 — the fake runaway: a shell that records the TERM it gets in its $1, then
# forks twelve sleeping msleep children ($0) in a loop.
FORK12='trap "echo term > '"'"'$1'"'"'; exit 0" TERM; i=0; while [ $i -lt 12 ]; do "$0" 61 & i=$((i + 1)); done; wait'

# exclusive-scan: test_runaway_procs_cap_kills_the_tree out (-) the tree is spawned at once and sleeps 61 s, so the 0.2 s sampler finds it under any load; no deadline to beat
test_runaway_procs_cap_kills_the_tree() {
  gate STUDIO_GATE_MAX_PROCS=5 -- sh -c "$FORK12" "$TMP/bin/msleep" "$TMP/got-term"
  assert_eq 125 "$RC" "a tree past the process cap exits 125"
  assert_eq 1 "$(grep -c "^studio-gate: runaway — [0-9]* processes / [0-9.]* GB in the gated command's tree (cap 5 / 24 GB); killed$" "$TMP/err.g")" \
    "one runaway line naming the count and the caps"
  assert_eq 0 "$(alive_kids)" "no child of the tree survives"
  assert_file "$TMP/got-term" "the tree got TERM before any KILL"
  assert_eq 1 "$(gt_rows "$(gtf)" probe 125)" "the gate.times row has rc 125"
  assert_eq 0 "$(gate_free)" "the lane and the machine slot are released"
  assert_eq 0 "$(left_kids)" "neither the command nor the sampler outlives the gate"
}

# exclusive-scan: test_runaway_rss_cap_kills_the_tree out (-) the tree sleeps 61 s; the sampler has all of it to read the RSS
test_runaway_rss_cap_kills_the_tree() {
  gate STUDIO_GATE_MAX_PROCS=0 STUDIO_GATE_MAX_RSS_MB=1 -- sh -c 'for i in 1 2 3 4 5 6; do "$0" 61 & done; wait' "$TMP/bin/msleep"
  assert_eq 125 "$RC" "a tree past the RSS cap exits 125 (process cap off)"
  assert_eq 1 "$(grep -c "^studio-gate: runaway — .* GB in the gated command's tree (cap off / 0.000976562 GB); killed$" "$TMP/err.g")" \
    "the line says the process cap is off"
  assert_eq 0 "$(alive_kids)" "no child of the tree survives"
}

# Orphans: the subshell that forked them exits at once, so they are reparented
# away from the tree and only their process group ties them to the command.
# exclusive-scan: test_runaway_counts_orphans_in_the_group out (-) the orphans sleep 61 s; no deadline to beat
test_runaway_counts_orphans_in_the_group() {
  gate STUDIO_GATE_MAX_PROCS=5 -- sh -c '
    [ "$(ps -o pgid= -p $$ | tr -d " ")" = "$$" ] || { echo nogroup; exit 0; }
    ( for i in 1 2 3 4 5 6 7 8; do "$0" 61 & done )
    "$0" 61' "$TMP/bin/msleep"
  if grep -q nogroup "$TMP/out.g"; then
    # A shell that cannot give the command a group of its own (dash without a tty) cannot track orphans.
    assert_eq 0 "$RC" "no process group under this shell (orphan tracking not testable)"
    assert_eq 0 0 "no process group under this shell (orphan tracking not testable)"
  else
    assert_eq 125 "$RC" "orphans in the command's process group count toward the cap"
    assert_eq 0 "$(alive_kids)" "the orphans are killed too"
  fi
}

# A child that ignores TERM is KILLed after the grace.
# exclusive-scan: test_runaway_kills_a_term_ignorer out (-) the ignorer sleeps 61 s; the 5 s grace is the gate's own wait, not a bound the test checks
test_runaway_kills_a_term_ignorer() {
  gate STUDIO_GATE_MAX_PROCS=3 -- sh -c 'trap "" TERM; for i in 1 2 3 4; do "$0" 61 & done; wait' "$TMP/bin/msleep"
  assert_eq 125 "$RC" "a TERM-ignoring tree exits 125"
  assert_eq 0 "$(alive_kids)" "the KILL after the grace leaves nothing"
  assert_eq 0 "$(gate_free)" "the lane is released"
  assert_eq 0 "$(left_kids)" "neither the command nor the sampler outlives the gate"
}

# A normal command under the caps passes through untouched with its status. A 9 s
# poll: a sampler the gate failed to stop would still be asleep when the gate exits.
test_runaway_under_cap_passes_through() {
  gate STUDIO_GATE_MAX_PROCS=8 STUDIO_GATE_TREE_POLL_SECONDS=9 -- sh -c '"$0" 1 & "$0" 1 & wait; echo done; exit 7' "$TMP/bin/msleep"
  assert_eq 7 "$RC" "the command's own status"
  assert_eq done "$(cat "$TMP/out.g")" "its output"
  assert_eq 0 "$(grep -c runaway "$TMP/err.g")" "no runaway line"
  assert_eq 1 "$(gt_rows "$(gtf)" probe 7)" "the row has the command's rc"
  assert_eq 0 "$(left_kids)" "neither the command nor the sampler outlives the gate"
}

# The production defaults (512 / 24 GB) never trip on a modest tree, and 0 turns both caps off.
test_runaway_defaults_and_off() {
  gate -- sh -c 'i=0; while [ $i -lt 12 ]; do "$0" 1 & i=$((i + 1)); done; wait' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "12 children pass under the default caps"
  gate -1 STUDIO_GATE_MAX_PROCS=0 STUDIO_GATE_MAX_RSS_MB=0 -- sh -c 'i=0; while [ $i -lt 12 ]; do "$0" 1 & i=$((i + 1)); done; wait' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "both caps off: no guard"
  assert_eq 1 "$(printf '%s\n' $KIDS | sort -u | wc -l | tr -d ' ')" "both caps off: no sampler, the command is the gate's one child"
  gate STUDIO_GATE_MAX_PROCS=x7 -- sh -c 'exit 0'
  assert_eq 0 "$RC" "a bad value reads as the default"
  assert_eq 0 "$(grep -c runaway "$TMP/err.g")" "no runaway line"
}

# POOL100 — a worker pool: a shell that starts 100 low-memory msleep workers ($0)
# of $1 s each, prints how many of them run at once, then waits.
POOL100='i=0; while [ $i -lt 100 ]; do "$0" "$1" & i=$((i + 1)); done; pgrep -P $$ -f "$0" | wc -l | tr -d " "; wait'

# Regression (2026-12-13): a merge gate's Python worker pool (tools/parallel_unittest.py,
# 76 processes, 0.7 GB) tripped the old default process cap of 64 four seconds in. A pool
# of about 100 short-lived, low-memory workers passes under the defaults, and the cap
# itself defaults to 512 (an RSS runaway's line names it).
test_runaway_worker_pool_passes_the_default_cap() {
  gate -- sh -c "$POOL100" "$TMP/bin/msleep" 3
  assert_eq 0 "$RC" "a 100-worker pool exits 0 under the default caps, not 125"
  assert_eq yes "$([ "$(head -n 1 "$TMP/out.g")" -gt 64 ] 2>/dev/null && echo yes || echo no)" \
    "the pool ran more than 64 workers at once (it would have tripped the old cap)"
  assert_eq 0 "$(grep -c runaway "$TMP/err.g")" "no runaway line"
  assert_eq 1 "$(gt_rows "$(gtf)" probe 0)" "the row has rc 0"
  assert_eq 0 "$(left_kids)" "neither the command nor the sampler outlives the gate"
  gate STUDIO_GATE_MAX_RSS_MB=1 -- sh -c 'for i in 1 2 3; do "$0" 61 & done; wait' "$TMP/bin/msleep"
  assert_eq 125 "$RC" "a tree past the RSS cap still exits 125 under the default process cap"
  assert_eq 1 "$(grep -c "^studio-gate: runaway — .* (cap 512 / 0.000976562 GB); killed$" "$TMP/err.g")" \
    "the line names the default process cap, 512"
  assert_eq 0 "$(alive_kids)" "no child of the tree survives"
}

# watchdog TAG TICKS — 0 once TAG's call (lanes_bg) has its status within TICKS x
# 0.1 s; else 1, after KILLing that gate and its children (this suite's own fixture).
watchdog() {
  _w=0
  while [ "$_w" -lt "$2" ]; do [ -s "$TMP/rc.$1" ] && return 0; sleep 0.1; _w=$((_w + 1)); done
  _wp="$(cat "$TMP/pid.$1" 2>/dev/null)"
  [ -z "$_wp" ] || kill -KILL $(pgrep -P "$_wp" 2>/dev/null) "$_wp" 2>/dev/null
  return 1
}

# A fast command's gate returns at once, under sh and dash, at the production 2 s
# poll (the sampler is mid-sleep when the command ends). Regression: under dash the
# gate's TERM could land in the just-forked sampler before its trap was set and be
# lost, and the gate then waited on the sampler forever (a toolkit_test hang).
# exclusive-scan: test_runaway_fast_command_returns_promptly out (-) a fast gate returns in about a second; the 10 s watchdog only tells a hang from a run, it is no deadline a loaded machine could miss
test_runaway_fast_command_returns_promptly() {
  unset STUDIO_GATE_TREE_POLL_SECONDS
  _late=0; _n=0
  for _sh in sh dash; do
    command -v "$_sh" > /dev/null 2>&1 || _sh=sh
    _i=0
    while [ "$_i" -lt 8 ]; do
      lanes_bg "f$_n" "$LR" -- "$_sh" "$BIN/studio-gate" fastrun -- echo ok
      watchdog "f$_n" 100 || _late=$((_late + 1))
      _i=$((_i + 1)); _n=$((_n + 1))
    done
  done
  assert_eq 0 "$_late" "every fast gate (sh and dash, the 2 s poll) returned before the 10 s watchdog"
  assert_eq 16 "$(gt_rows "$(gtf)" fastrun 0)" "each one wrote its row with rc 0"
}

run_tests test_runaway_procs_cap_kills_the_tree test_runaway_rss_cap_kills_the_tree \
  test_runaway_counts_orphans_in_the_group test_runaway_kills_a_term_ignorer \
  test_runaway_under_cap_passes_through test_runaway_defaults_and_off test_runaway_worker_pool_passes_the_default_cap \
  test_runaway_fast_command_returns_promptly
