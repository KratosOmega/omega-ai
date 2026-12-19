#!/bin/sh
# Suite for studio-gate's idle watchdog and MTLCompilerService reap (#139): a
# run whose combined stdout and stderr stop growing for the limit (--idle,
# STUDIO_GATE_IDLE_SECONDS, else 600 s for --windowed and off for the rest) is
# stopped like a capped run, rc and exit 123 with one line; the output still
# reaches the gate's stdout and stderr whole and apart. A windowed run counts
# the compiler's RSS in the runaway guard and KILLs the compilers it started.
# Offline: the stub studio and temp repo of tests/gate_lanes_fixture.sh (machine
# dir $TMP/machine). The "compiler" is a process this suite starts under a name
# no other process has (STUDIO_GATE_MTL_NAME; tests/assert.sh gives every suite
# a name no process has), so the gate never signals anything else. The suite
# itself signals only the pids it started (MINE), never a name or a pattern; a
# gated command it leaves behind on a failure sleeps at most 20 s.
# Test-only knobs set here: STUDIO_GATE_IDLE_WINDOWED_SECONDS (production 600),
# STUDIO_GATE_TREE_POLL_SECONDS=0.2 (production 2), STUDIO_GATE_MTL_NAME.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_idle_test
# MINE: the pids this suite started itself (fake compilers); mine PID adds one,
# end_mine KILLs those still running.
MINE=""
mine() { MINE="$MINE $1"; }
end_mine() { for _m in $MINE; do kill -KILL "$_m" 2>/dev/null; done; MINE=""; return 0; }
trap 'end_mine; rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() {
  end_mine; lanes_init; mk_msleep
  unset STUDIO_GATE_IDLE_SECONDS STUDIO_GATE_IDLE_WINDOWED_SECONDS STUDIO_GATE_MAX_PROCS STUDIO_GATE_MAX_RSS_MB
  STUDIO_GATE_TREE_POLL_SECONDS=0.2; export STUDIO_GATE_TREE_POLL_SECONDS
  # The fake compiler: a link to sleep (a copy would be killed by code signing)
  # whose name no other process on the machine has.
  MTL="FakeMTL$$"; ln -sf "$(command -v sleep)" "$TMP/bin/$MTL"
  STUDIO_GATE_MTL_NAME="$MTL"; export STUDIO_GATE_MTL_NAME
  lanes_repo "r-$TEST_NAME"
}
# gate_fg ARGS… — studio-gate ARGS… from $LR, in the foreground: RC, $TMP/out, $TMP/err.
gate_fg() { RC=0; ( cd "$LR" && sh "$BIN/studio-gate" "$@" ) > "$TMP/out" 2> "$TMP/err" || RC=$?; }
# rows WHO RC — gt_rows on the project's gate.times (0 while there is none).
rows() { if [ -f "$LR/.studio/gate.times" ]; then gt_rows "$LR/.studio/gate.times" "$1" "$2"; else echo 0; fi; }
IDLE_LINE='^gate: probe printed nothing for [0-9]* s — stopped (idle) (load [^ ]*→[^ ]*, busy at [0-9?]*)$'
# SILENT — prints `hello` (stdout) and `warn` (stderr) once, then is silent for 20 s.
SILENT='echo hello; echo warn >&2; exec "$0" 20'

# The issue's case: a command that prints once and then sleeps is stopped at the
# limit, with rc 123, the line and the row; what it printed reached the caller.
# exclusive-scan: test_idle_stops_a_silent_run out (d) the 2 s limit is the code under test's own deadline; the 20 s sleep has no deadline to beat
test_idle_stops_a_silent_run() {
  gate_fg --idle 2 probe -- sh -c "$SILENT" "$TMP/bin/msleep"
  assert_eq 123 "$RC" "a silent run is stopped with exit 123"
  assert_eq 1 "$(grep -c "$IDLE_LINE" "$TMP/err")" "one stop line with the load readings"
  assert_contains "$TMP/err" '^gate: probe printed nothing for 2 s — stopped (idle)' "it names the limit"
  assert_eq hello "$(cat "$TMP/out")" "its stdout reached the caller's stdout"
  assert_contains "$TMP/err" '^warn$' "its stderr reached the caller's stderr"
  assert_eq 1 "$(rows probe 123)" "the gate.times row has rc 123"
  assert_eq 0 "$(pgrep -f "$TMP/bin/msleep" 2>/dev/null | wc -l | tr -d ' ')" "nothing of the run is left"
  assert_eq "" "$(ls -d "$LR"/.studio/gate.idle.* 2>/dev/null)" "the relay dir is gone"
  assert_missing "$LR/.studio/gate.lock" "the lane is released"
}

# Steady output (a line, or a partial line, at least every 0.2 s) is never stopped;
# both streams come through whole, in order, and apart.
# exclusive-scan: test_idle_steady_output_never_stopped in (d) the 0.2 s prints must beat a 3 s limit, which a loaded machine could stretch
test_idle_steady_output_never_stopped() {
  gate_fg --idle 3 probe -- sh -c 'i=0; while [ $i -lt 25 ]; do echo "o$i"; echo "e$i" >&2; "$0" 0.2; i=$((i + 1)); done; exit 7' "$TMP/bin/msleep"
  assert_eq 7 "$RC" "the command's own status"
  assert_eq "$(i=0; while [ $i -lt 25 ]; do echo "o$i"; i=$((i + 1)); done)" "$(cat "$TMP/out")" "stdout whole and in order"
  assert_eq "$(i=0; while [ $i -lt 25 ]; do echo "e$i"; i=$((i + 1)); done)" "$(grep '^e' "$TMP/err")" "stderr whole and in order, apart from stdout"
  assert_eq 0 "$(grep -c 'printed nothing' "$TMP/err")" "no stop line"
  gate_fg --idle 3 probe -- sh -c 'i=0; while [ $i -lt 25 ]; do printf .; "$0" 0.2; i=$((i + 1)); done' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "a partial line counts as output (bytes, not lines)"
  assert_eq ".........................end" "$(cat "$TMP/out")end" "every byte came through"
}

# The defaults: on for --windowed (STUDIO_GATE_IDLE_WINDOWED_SECONDS stands in for
# 600 s), off for the main lane; --idle 0 turns it off; STUDIO_GATE_IDLE_SECONDS
# sets it for any run, and --idle wins over it.
# exclusive-scan: test_idle_defaults_and_off out (d) the 2 s limits are the code under test's own deadlines; the silent sleeps are 3-4 s with no deadline to beat
test_idle_defaults_and_off() {
  STUDIO_GATE_IDLE_WINDOWED_SECONDS=2; export STUDIO_GATE_IDLE_WINDOWED_SECONDS
  gate_fg --windowed probe -- sh -c "$SILENT" "$TMP/bin/msleep"
  assert_eq 123 "$RC" "windowed: on by default"
  assert_eq 1 "$(grep -c "$IDLE_LINE" "$TMP/err")" "windowed: the stop line"
  gate_fg probe -- sh -c 'echo hi; exec "$0" 4' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "the main lane: off by default (4 s of silence pass)"
  gate_fg --windowed --idle 0 probe -- sh -c 'echo hi; exec "$0" 4' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "--idle 0 turns it off for a windowed run"
  assert_eq hi "$(cat "$TMP/out")" "and the output is untouched"
  unset STUDIO_GATE_IDLE_WINDOWED_SECONDS
  STUDIO_GATE_IDLE_SECONDS=2; export STUDIO_GATE_IDLE_SECONDS
  gate_fg probe -- sh -c "$SILENT" "$TMP/bin/msleep"
  assert_eq 123 "$RC" "STUDIO_GATE_IDLE_SECONDS turns it on for the main lane"
  gate_fg --idle 0 probe -- sh -c 'echo hi; exec "$0" 4' "$TMP/bin/msleep"
  assert_eq 0 "$RC" "--idle wins over STUDIO_GATE_IDLE_SECONDS"
  unset STUDIO_GATE_IDLE_SECONDS
  gate_fg --idle x probe -- true
  assert_eq 2 "$RC" "--idle needs whole seconds: usage, exit 2"
  assert_contains "$TMP/err" '^usage: studio-gate \[--windowed\] \[--idle <s>\]' "the usage line names it"
}

# Short lane: a silent short-lane run is stopped too (rc 123), and never re-run
# in the main lane (a stop is not a demotion).
# exclusive-scan: test_idle_short_lane out (d) the 2 s limit is the code under test's own deadline; the stub's 8 s sleep has no deadline to beat
test_idle_short_lane() {
  B="$(lanes_wt B)"
  lanes_bg s "$B" -- env STUDIO_GATE_IDLE_SECONDS=2 LANES_SLEEP=8 sh "$BIN/studio-test" --file tests/unit/a.gd
  assert_eq 123 "$(lanes_done s)" "a silent short run exits 123"
  assert_contains "$TMP/err.s" '^gate: studio-test-file printed nothing for 2 s — stopped (idle)' "the stop line"
  assert_eq 1 "$(starts s)" "it ran once, in the short lane, and was not re-run"
  assert_contains "$LANES_MARKS" '^s s short ' "in the short lane"
  assert_eq "short 123" "$(gt_row "$LR/.studio/gate.times" studio-test-file | awk '{ print $6, $4 }')" "its row: lane short, rc 123"
}

# Nested: a gate nested in a running gate's command execs it (re-entry), so the
# outer gate's watchdog covers the nested command's silence too.
# exclusive-scan: test_idle_nested_covered_by_outer out (d) the 2 s limit is the code under test's own deadline
test_idle_nested_covered_by_outer() {
  gate_fg --idle 2 probe -- sh -c 'echo outer; sh "$0" inner -- "$1" 20; echo "inner=$?"' "$BIN/studio-gate" "$TMP/bin/msleep"
  assert_eq 123 "$RC" "the outer gate stops the silent nested command"
  assert_eq outer "$(cat "$TMP/out")" "the outer command's output came through"
  assert_eq 1 "$(grep -c "$IDLE_LINE" "$TMP/err")" "one stop line, the outer gate's"
  assert_eq 0 "$(pgrep -f "$TMP/bin/msleep" 2>/dev/null | wc -l | tr -d ' ')" "the nested command is gone too"
}

# A windowed run KILLs every compiler that started while its command ran, and
# only those: one that started before the run (another app's) survives, and a
# main-lane run reaps none.
# exclusive-scan: test_mtl_reaped_after_windowed_run out (d) the 3 s gap only orders the old compiler's start before the run's; nothing must beat it
test_mtl_reaped_after_windowed_run() {
  "$TMP/bin/$MTL" 60 & _old=$!; mine "$_old"
  sleep 3
  rm -f "$TMP/started" "$TMP/started.go"
  lanes_bg g "$LR" -- sh "$BIN/studio-gate" --windowed probe -- \
    sh -c ': > "$1"; _i=0; while [ ! -f "$1.go" ] && [ $_i -lt 300 ]; do "$0" 0.1; _i=$((_i + 1)); done; echo done' "$TMP/bin/msleep" "$TMP/started"
  lanes_wait_file "$TMP/started"
  "$TMP/bin/$MTL" 60 & _new=$!; mine "$_new"
  : > "$TMP/started.go"
  assert_eq 0 "$(lanes_done g)" "the windowed run exits 0"
  _n=0; while kill -0 "$_new" 2>/dev/null && [ "$_n" -lt 50 ]; do "$TMP/bin/msleep" 0.1; _n=$((_n + 1)); done
  assert_eq gone "$(kill -0 "$_new" 2>/dev/null && echo alive || echo gone)" "the compiler the run started is KILLed"
  assert_eq alive "$(kill -0 "$_old" 2>/dev/null && echo alive || echo gone)" "one that started before the run is not"
  assert_contains "$TMP/err.g" "^gate: reaped $MTL (pid $_new, 0.0 GB) after the windowed run\$" "one line names it"
  wait "$_new" 2>/dev/null
  "$TMP/bin/$MTL" 60 & _main=$!; mine "$_main"
  gate_fg probe -- sh -c 'echo x'
  assert_eq alive "$(kill -0 "$_main" 2>/dev/null && echo alive || echo gone)" "a main-lane run reaps nothing"
  end_mine; wait "$_old" "$_main" 2>/dev/null
}

# The runaway guard counts a windowed run's compiler RSS (it is outside the
# gated tree): a 100 MB compiler under a 50 MB cap ends the run with 125; the
# same compiler beside a main-lane run is not counted.
# exclusive-scan: test_mtl_rss_counts_in_windowed_guard out (-) no deadline: the run waits on a file, the compiler holds its memory for 60 s
test_mtl_rss_counts_in_windowed_guard() {
  for _mode in windowed main; do
    rm -f "$TMP/started" "$TMP/started.go"
    if [ "$_mode" = windowed ]; then _f="--windowed --idle"; else _f=--idle; fi
    lanes_bg g "$LR" -- env STUDIO_GATE_MAX_RSS_MB=50 sh "$BIN/studio-gate" $_f 0 probe -- \
      sh -c ': > "$1"; _i=0; while [ ! -f "$1.go" ] && [ $_i -lt 300 ]; do "$0" 0.1; _i=$((_i + 1)); done' "$TMP/bin/msleep" "$TMP/started"
    lanes_wait_file "$TMP/started"
    perl -e '$0 = shift; my $x = "a" x (100 * 1048576); sleep 60' "$MTL" & _bp=$!; mine "$_bp"
    # Long enough for the sampler (0.2 s polls) to see the compiler; then the run may end.
    _n=0; while [ "$_n" -lt 30 ] && [ ! -s "$TMP/rc.g" ]; do "$TMP/bin/msleep" 0.1; _n=$((_n + 1)); done
    : > "$TMP/started.go"
    if [ "$_mode" = windowed ]; then
      assert_eq 125 "$(lanes_done g)" "windowed: the compiler's RSS trips the cap"
      assert_contains "$TMP/err.g" '^studio-gate: runaway — ' "windowed: the runaway line"
    else
      assert_eq 0 "$(lanes_done g)" "main lane: the compiler is not counted"
    fi
    end_mine; wait "$_bp" 2>/dev/null
  done
}

TESTS_EXCLUSIVE="test_idle_steady_output_never_stopped"
run_tests test_idle_stops_a_silent_run test_idle_steady_output_never_stopped test_idle_defaults_and_off \
  test_idle_short_lane test_idle_nested_covered_by_outer test_mtl_reaped_after_windowed_run \
  test_mtl_rss_counts_in_windowed_guard
