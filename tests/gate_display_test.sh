#!/bin/sh
# Suite for studio-gate's display check (#147): a --windowed run reads the
# display state before its command starts; asleep, it wakes it and says so, and
# a display that stays asleep stops the run (exit 120) before it starts. An
# awake reading is cached machine-wide for 60 s. Offline: the stub studio and
# temp repo of tests/gate_lanes_fixture.sh (machine dir $TMP/machine). The
# display is a file this suite writes: STUDIO_GATE_DISPLAY_CMD prints it (and
# counts each reading), STUDIO_GATE_WAKE_CMD counts each wake and, unless the
# display is "stuck", empties it (awake). No real display is read or woken.
# Test-only knobs set here: STUDIO_GATE_DISPLAY_CMD, STUDIO_GATE_WAKE_CMD,
# STUDIO_GATE_DISPLAY_TRIES=2 (production 5).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_display_test
trap 'rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() {
  lanes_init
  lanes_repo "r-$TEST_NAME"
  DISP="$TMP/display-$TEST_NAME"; STUCK="$TMP/stuck-$TEST_NAME"; : > "$DISP"; : > "$TMP/reads"; : > "$TMP/wakes"
  STUDIO_GATE_DISPLAY_CMD="echo r >> '$TMP/reads'; cat '$DISP'"
  STUDIO_GATE_WAKE_CMD="echo w >> '$TMP/wakes'; [ -f '$STUCK' ] || : > '$DISP'"
  STUDIO_GATE_DISPLAY_TRIES=2
  export STUDIO_GATE_DISPLAY_CMD STUDIO_GATE_WAKE_CMD STUDIO_GATE_DISPLAY_TRIES
}
asleep() { printf 'Graphics/Displays:\n    Displays:\n        X:\n          Display Asleep: Yes\n          Online: Yes\n' > "$DISP"; }
n() { grep -c . "$1" | tr -d ' '; }
# gate_fg ARGS… — studio-gate ARGS… from $LR, in the foreground: RC, $TMP/out, $TMP/err.
gate_fg() { RC=0; ( cd "$LR" && sh "$BIN/studio-gate" "$@" ) > "$TMP/out" 2> "$TMP/err" || RC=$?; }
rows() { if [ -f "$LR/.studio/gate.times" ]; then gt_rows "$LR/.studio/gate.times" "$1" "$2"; else echo 0; fi; }

# The issue's acceptance: with the display asleep, a windowed run wakes it
# before its command starts and its log says so; the command then runs.
test_asleep_display_is_woken() {
  asleep
  gate_fg --windowed probe -- sh -c 'echo ran'
  assert_eq 0 "$RC" "the windowed run exits 0"
  assert_eq ran "$(cat "$TMP/out")" "its command ran"
  assert_eq 1 "$(grep -c '^gate: display was asleep, woke it$' "$TMP/err")" "one line says the display was woken"
  assert_eq 1 "$(n "$TMP/wakes")" "one wake"
  assert_eq 1 "$(rows probe 0)" "its row"
  assert_file "$TMP/machine/display.awake" "the awake reading is cached"
}

# Awake: no wake, no line; a second windowed run within 60 s reads nothing
# (the cache); a cache 60 s old or more is read again.
# exclusive-scan: test_awake_is_cached out (a) the date arithmetic backdates the cache by 61 s; nothing is timed
test_awake_is_cached() {
  gate_fg --windowed probe -- true
  assert_eq 0 "$RC" "an awake display: the run goes"
  assert_eq 0 "$(grep -c 'display' "$TMP/err")" "no display line"
  assert_eq "1 0" "$(n "$TMP/reads") $(n "$TMP/wakes")" "one reading, no wake"
  gate_fg --windowed probe -- true
  assert_eq 1 "$(n "$TMP/reads")" "the next run within 60 s reads the cache, not the display"
  echo $(( $(date +%s) - 61 )) > "$TMP/machine/display.awake"
  gate_fg --windowed probe -- true
  assert_eq 2 "$(n "$TMP/reads")" "a cache 61 s old is read again"
}

# A display that stays asleep after the wake: exit 120 with one line, the
# command never runs, no row, nothing cached, and the slots are free again.
test_display_that_stays_asleep_stops_the_run() {
  asleep; : > "$STUCK"
  gate_fg --windowed probe -- sh -c 'echo ran'
  assert_eq 120 "$RC" "exit 120"
  assert_eq 1 "$(grep -c '^gate: display is asleep and could not be woken — the windowed run did not start$' "$TMP/err")" "one line"
  assert_eq "" "$(cat "$TMP/out")" "the command never ran"
  assert_eq 00 "$(rows probe 0)$(rows probe 120)" "no row"
  assert_eq 1 "$(n "$TMP/wakes")" "it tried one wake"
  assert_eq 3 "$(n "$TMP/reads")" "the reading, then STUDIO_GATE_DISPLAY_TRIES (2) re-reads"
  assert_missing "$TMP/machine/display.awake" "nothing cached"
  assert_missing "$LR/.studio/gate.lock" "the lane is free"
  assert_missing "$TMP/machine/heavy.windowed" "the machine is free"
}

# Only a windowed run checks: a main-lane run, a short-lane studio-test-file
# and a windowed gate nested in a gated command read nothing, even asleep.
test_only_windowed_runs_check() {
  asleep
  gate_fg probe -- true
  assert_eq 0 "$RC" "a main-lane run goes"
  B="$(lanes_wt B)"
  lanes_bg s "$B" -- env LANES_SLEEP=0 sh "$BIN/studio-test" --file tests/unit/a.gd
  assert_eq 0 "$(lanes_done s)" "a short-lane studio-test-file goes"
  gate_fg --windowed outer -- sh -c 'sh "$0" --windowed inner -- true' "$BIN/studio-gate"
  assert_eq 0 "$RC" "the outer windowed run (woken) and its nested one"
  assert_eq 1 "$(n "$TMP/wakes")" "only the outer windowed gate read and woke it"
}

run_tests test_asleep_display_is_woken test_awake_is_cached test_display_that_stays_asleep_stops_the_run \
  test_only_windowed_runs_check
