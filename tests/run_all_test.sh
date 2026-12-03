#!/bin/sh
# run_all_test.sh — tests/run_all.sh against fake suites. The fixtures write their own
# timing rows (the formats in the harness contract), so these tests do not depend on assert.sh.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"

mk_tmp run_all_test
SD="$TMP/suites"
trap 'rm_tmp "$TMP"' EXIT

# fx NAME LISTED [BODY] — fixture suite $SD/NAME_test.sh. It runs BODY (shell text), then
# writes one L row and one T row per idx 1..LISTED for its partition (one assertion each),
# and prints the summary line. It names its partition from TEST_PHASE/TEST_SHARD only.
# FX_ROWS="idx:secs …" overrides the T rows written.
fx() {
  mkdir -p "$SD"
  _fxr="${FX_ROWS:-}"
  if [ -z "$_fxr" ]; then _k=1; while [ "$_k" -le "$2" ]; do _fxr="$_fxr $_k:0"; _k=$((_k + 1)); done; fi
  cat > "$SD/$1_test.sh" <<FXEOF
pt=all
case "\${TEST_PHASE:-}" in parallel) s="\${TEST_SHARD:-1/1}"; pt="p\${s%/*}of\${s#*/}" ;; exclusive) pt=x ;; esac
row() { [ -z "\${TEST_TIMING_LOG:-}" ] || printf '%s\n' "\$1" >> "\$TEST_TIMING_LOG"; }
row "\$(printf 'L\t%s\t%s\t%s\t-' $1_test "\$pt" $2)"
${3:-:}
for r in $_fxr; do i=\${r%:*}; sec=\${r#*:}; row "\$(printf 'T\t%s\t%s\t%s\tt%s\t%s\t1\t0' $1_test "\$pt" "\$i" "\$i" "\$sec")"; done
printf '\n%s assertions, 0 failed\n' $2
FXEOF
}
# SLOT: a fixture body that holds a slot for 1 s, recording the max live count in $TMP/slots.max.
SLOT='while ! mkdir "'"$TMP"'/slots.lk" 2>/dev/null; do sleep 0.05; done
n=$(( $(cat "'"$TMP"'/slots.n" 2>/dev/null || echo 0) + 1 )); echo $n > "'"$TMP"'/slots.n"
[ $n -le $(cat "'"$TMP"'/slots.max" 2>/dev/null || echo 0) ] || echo $n > "'"$TMP"'/slots.max"
rmdir "'"$TMP"'/slots.lk"; sleep 1
while ! mkdir "'"$TMP"'/slots.lk" 2>/dev/null; do sleep 0.05; done
echo $(( $(cat "'"$TMP"'/slots.n") - 1 )) > "'"$TMP"'/slots.n"; rmdir "'"$TMP"'/slots.lk"'
SLOTX="$(printf '%s' "$SLOT" | sed 's/slots\./slotsx./g')"

reset() { rm -rf "$SD" "$TMP"/slots* "$TMP/order" "$TMP/phase"; mkdir -p "$SD"; : > "$TMP/table"; }
# HERMETIC: the run_all knobs a caller may have exported (TEST_SUITES=run_all from run_affected,
# TESTS_ONLY from a developer focusing one test), reset to their defaults (empty) for a nested
# run. TEST_SH is kept on purpose: the dash acceptance run passes it down.
# TEST_NO_LOCK=1: a fixture run never takes the heavy-suite lock unless a test clears it.
HERMETIC="TEST_SUITES= TESTS_ONLY= TEST_JOB_TIMEOUT= TEST_SLOWEST= TEST_JOBS= TEST_LOG_DIR= TEST_PHASE= TEST_SHARD= TEST_TIMING_LOG= TEST_NO_LOCK=1 TEST_LOCK_LABEL="
# ra NAME [VAR=val …] — run run_all.sh on the fixtures; output in $TMP/NAME.out, status in $RC.
ra() {
  _n="$1"; shift; RC=0
  env $HERMETIC RUN_ALL_SUITES_DIR="$SD" RUN_ALL_TABLE="$TMP/table" TEST_LOG_DIR="$TMP/log-$_n" TEST_JOBS=3 "$@" \
    ${TEST_SH:-sh} "$REPO_ROOT/tests/run_all.sh" > "$TMP/$_n.out" 2>&1 || RC=$?
}
cnt() { grep -cF -- "$2" "$1" 2>/dev/null; true; }
notty() { case "$1" in '??'|'?') echo 1 ;; *) echo 0 ;; esac; }
under() { case "$1" in "$2"*) echo 1 ;; *) echo 0 ;; esac; }
rows() { wc -l < "$1" | tr -d ' '; }
# ra_bg NAME JOBS — run_all in a session of its own, as a terminal gives it; pid in $_ra.
ra_bg() {
  env $HERMETIC RUN_ALL_SUITES_DIR="$SD" RUN_ALL_TABLE="$TMP/table" TEST_LOG_DIR="$TMP/log-$1" TEST_JOBS="$2" \
    perl -MPOSIX -e '$SIG{INT}="DEFAULT"; POSIX::setsid() or die; exec @ARGV' \
    ${TEST_SH:-sh} "$REPO_ROOT/tests/run_all.sh" > "$TMP/$1.out" 2>&1 &
  _ra=$!
}

# ---- the heavy-suite lock: fixture repos, never the real repo's lock.
# trow SUITE SHARDS FLOOR — one table row in the heredoc's column layout.
trow() { printf '%-29s%-8s%s\n' "$1" "$2" "$3"; }
# ufrepo NAME — $UR: a git repo (main, one commit) whose tests/ holds $SD's suites and the real
# run_all.sh with its table heredoc's body replaced by $TMP/table. LK: its lock dir.
ufrepo() {
  UR="$TMP/ur-$1"; rm -rf "$UR"; mkdir -p "$UR/tests"; cp "$SD"/*_test.sh "$UR/tests/"
  awk -v t="$TMP/table" '
    /^table\(\) \{/ { intab = 1 }
    intab && !inh && /^  cat <<\047EOF\047$/ { print; print "# suite                      shards  floor"
      while ((getline l < t) > 0) print l; inh = 1; next }
    inh && /^EOF$/ { inh = 0; intab = 0 }
    !inh { print }' "$REPO_ROOT/tests/run_all.sh" > "$UR/tests/run_all.sh"
  ( cd "$UR" && git init -q -b main && git config user.email t@t && git config user.name t \
      && git add -A && git commit -qm init ) >/dev/null 2>&1
  LK="$UR/.git/heavy-suite.lock"
}
# ur_ra NAME [VAR=val …] — $UR's own run_all (no RUN_ALL_TABLE/SUITES_DIR): $TMP/NAME.out, RC.
ur_ra() { _n="$1"; shift; RC=0
  env $HERMETIC TEST_LOG_DIR="$TMP/log-$_n" TEST_JOBS=3 "$@" ${TEST_SH:-sh} "$UR/tests/run_all.sh" \
    > "$TMP/$_n.out" 2>&1 || RC=$?; }
# ur_bg NAME [VAR=val …] — ur_ra in a session of its own, in the background: pid in $_ra.
ur_bg() { _n="$1"; shift
  env $HERMETIC TEST_LOG_DIR="$TMP/log-$_n" TEST_JOBS=3 "$@" \
    perl -MPOSIX -e '$SIG{INT}="DEFAULT"; POSIX::setsid() or die; exec @ARGV' \
    ${TEST_SH:-sh} "$UR/tests/run_all.sh" > "$TMP/$_n.out" 2>&1 &
  _ra=$!; }
# wait_out FILE TEXT [TICKS] — an event wait (0.1 s ticks, default 600) for TEXT in FILE.
wait_out() { _wo=0; while ! grep -qF -- "$2" "$1" 2>/dev/null && [ "$_wo" -lt "${3:-600}" ]; do sleep 0.1; _wo=$((_wo + 1)); done; }
# bg_end PID — wait for PID (a hang guard of 120 s, then KILL): its status in $_x.
bg_end() { _be=0; while kill -0 "$1" 2>/dev/null && [ "$_be" -lt 1200 ]; do sleep 0.1; _be=$((_be + 1)); done
  kill -KILL "$1" 2>/dev/null; _x=0; wait "$1" || _x=$?; }
# holder — a live process whose argv names run_all.sh (a symlink to sleep): pid in $_hp.
holder() { mkdir -p "$TMP/holder"; ln -sf "$(command -v sleep)" "$TMP/holder/run_all.sh"
  "$TMP/holder/run_all.sh" 300 & _hp=$!; }
# own_lk PID [HOST] [EPOCH] — a run_all owner file for PID in $LK (made); EPOCH adds epoch=.
own_lk() { mkdir -p "$LK"; printf 'label=other\npid=%s\nstarted=2026-10-21T01:00:00Z\nhost=%s\ncwd=/x\n' "$1" "${2:-$HOSTN}" > "$LK/owner"
  [ -z "${3:-}" ] || printf 'epoch=%s\n' "$3" >> "$LK/owner"; }
dead_pid() { sh -c 'exit 0' & _dp=$!; wait "$_dp"; echo "$_dp"; }
HOSTN="$(hostname -s 2>/dev/null)"; [ -n "$HOSTN" ] || HOSTN="$(uname -n)"
# lk_suite NAME [BODY] — reset, one fixture suite NAME_test (1 assertion) and its table row.
lk_suite() { reset; fx "$1" 1 "${2:-:}"; trow "$1_test" 1 1 > "$TMP/table"; }

test_run_all_green_parallel() {
  reset; fx ga 2; fx gb 3; fx gc 1
  ra gp TEST_JOBS=3
  assert_eq 0 "$RC" "a green set exits 0"
  for _s in ga gb gc; do
    assert_eq 1 "$(cnt "$TMP/gp.out" "=== ${_s}_test [p1of1] ")" "$_s header printed once"
  done
  assert_eq 1 "$(grep -A2 '^=== ga_test \[p1of1\]' "$TMP/gp.out" | grep -c '^2 assertions, 0 failed$')" "ga header is followed by its own summary line"
  assert_eq 1 "$(grep -A2 '^=== gb_test \[p1of1\]' "$TMP/gp.out" | grep -c '^3 assertions, 0 failed$')" "gb header is followed by its own summary line"
  assert_eq 1 "$(grep -A2 '^=== gc_test \[p1of1\]' "$TMP/gp.out" | grep -c '^1 assertions, 0 failed$')" "gc header is followed by its own summary line"
  assert_eq 3 "$(rows "$TMP/log-gp/summary.tsv")" "summary.tsv has 3 rows"
  assert_eq 3 "$(grep -c 'green$' "$TMP/log-gp/summary.tsv")" "all 3 rows are green"
}

test_run_all_red_suite_fails_gate() {
  reset; fx rs 1 'exit 1'
  ra rs
  assert_eq 1 "$RC" "a failing suite fails the gate"
  assert_eq 1 "$(cnt "$TMP/log-rs/summary.tsv" "red")" "its row is red"
}

test_run_all_missing_summary_line_is_red() {
  reset; fx ms 1 'exit 0'
  ra ms
  assert_eq 1 "$RC" "a suite with no summary line fails the gate"
  assert_eq 1 "$(cnt "$TMP/log-ms/summary.tsv" "red: no summary line")" "the verdict says no summary line"
}

test_run_all_no_l_row_is_red() {
  reset
  printf '\n1 assertions, 0 failed\n' > "$SD/nl_test.sh"
  ra nl
  assert_eq 1 "$RC" "a suite that wrote no run_tests row fails the gate"
  assert_eq 1 "$(cnt "$TMP/nl.out" "nl_test: no run_tests row")" "the check names the suite"
}

test_run_all_below_floor_is_red() {
  reset; fx bf 2; printf 'bf_test 1 5\n' > "$TMP/table"
  ra bf
  assert_eq 1 "$RC" "assertions below the floor fail the gate"
  assert_eq 1 "$(cnt "$TMP/bf.out" "bf_test: 2 assertions, below its floor 5")" "the check names the floor"
}

test_run_all_unran_test_is_red() {
  reset; FX_ROWS="1:0 2:0" fx un 3
  ra un
  assert_eq 1 "$RC" "a listed test that never ran fails the gate"
  assert_eq 1 "$(cnt "$TMP/un.out" "un_test: test 3 never ran")" "the check names test 3"
}

test_run_all_double_run_is_red() {
  reset; FX_ROWS="1:0 2:0 2:0" fx dr 2
  ra dr
  assert_eq 1 "$RC" "a test that ran twice fails the gate"
  assert_eq 1 "$(cnt "$TMP/dr.out" "dr_test: test 2 (t2) ran 2 times")" "the check names test 2 and the count"
}

test_run_all_respects_job_bound() {
  reset
  for _n in a b c d e f; do fx "s$_n" 1 "$SLOT"; done
  ra jb TEST_JOBS=2
  assert_eq 0 "$RC" "the slot fixtures are green"
  assert_eq 2 "$(cat "$TMP/slots.max" 2>/dev/null)" "never more than TEST_JOBS jobs live, and the pool fills"
}

test_run_all_exclusive_runs_alone_after_pool() {
  reset
  for _n in ex1 ex2; do
    cat > "$SD/${_n}_test.sh" <<XEOF
TESTS_EXCLUSIVE=t2
pt=all
case "\${TEST_PHASE:-}" in parallel) pt=p1of1 ;; exclusive) pt=x ;; esac
row() { [ -z "\${TEST_TIMING_LOG:-}" ] || printf '%s\n' "\$1" >> "\$TEST_TIMING_LOG"; }
now() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
row "\$(printf 'L\t%s\t%s\t2\t-' ${_n}_test "\$pt")"
if [ "\$pt" = x ]; then
  echo "x-start \$(now)" >> "$TMP/order"
  $SLOTX
  row "\$(printf 'T\t%s\tx\t2\tt2\t0\t1\t0' ${_n}_test)"
else
  $SLOT
  echo "p-end \$(now)" >> "$TMP/order"
  row "\$(printf 'T\t%s\t%s\t1\tt1\t0\t1\t0' ${_n}_test "\$pt")"
fi
printf '\n1 assertions, 0 failed\n'
XEOF
  done
  ra ex TEST_JOBS=3
  assert_eq 0 "$RC" "the exclusive run is green"
  assert_eq 2 "$(grep -c '^p-end ' "$TMP/order")" "both suites ran their parallel part"
  assert_eq 2 "$(grep -c '^x-start ' "$TMP/order")" "both suites ran their exclusive part"
  assert_eq ok "$(awk '$1 == "p-end" { if ($2 > p) p = $2 } $1 == "x-start" { if (x == "" || $2 < x) x = $2 } END { print (x > p) ? "ok" : "overlap " p " " x }' "$TMP/order")" "every exclusive part starts after every parallel part ended"
  assert_eq 1 "$(cat "$TMP/slotsx.max" 2>/dev/null)" "exclusive parts never overlap"
  assert_eq 4 "$(rows "$TMP/log-ex/summary.tsv")" "two parallel and two exclusive rows"
}

test_run_all_serial_mode_is_today() {
  reset
  for _n in c a b; do fx "$_n" 1 "echo $_n >> \"$TMP/order\"; echo \"\${TEST_PHASE-unset}\" >> \"$TMP/phase\""; done
  ra sm TEST_JOBS=1
  assert_eq 0 "$RC" "serial mode is green"
  assert_eq "a b c" "$(tr '\n' ' ' < "$TMP/order" | sed 's/ $//')" "suites run in name order"
  assert_eq "unset unset unset" "$(tr '\n' ' ' < "$TMP/phase" | sed 's/ $//')" "no suite sees a TEST_PHASE"
  assert_eq 1 "$(cnt "$TMP/sm.out" "=== a_test.sh ===")" "headers are today's"
  assert_eq 3 "$(rows "$TMP/log-sm/summary.tsv")" "one summary row per suite"
}

test_run_all_job_sees_trappable_int() {
  reset; fx ti 1 "trap 'echo y > \"$TMP/int.flag\"' INT; kill -INT \$\$; sleep 0.2"
  ra ti
  assert_eq 0 "$RC" "the job is green"
  assert_file "$TMP/int.flag" "the job's INT trap ran: INT is not ignored in a job"
}

test_run_all_job_has_own_session() {
  reset; fx os 1 "echo \"\$PPID \$(ps -o pgid=,tty= -p \$\$)\" > \"$TMP/sess\""
  ra os
  assert_eq 0 "$RC" "the job is green"
  set -- $(cat "$TMP/sess")
  _mine="$(ps -o pgid= -p $$ | tr -d ' ')"
  assert_eq "$1" "$2" "the job's parent leads its own process group"
  assert_eq 1 "$([ "$2" != "$_mine" ] && echo 1 || echo 0)" "that group is not the test's group"
  assert_eq 1 "$(notty "${3:-}")" "the job has no controlling terminal"
}

test_run_all_job_tmpdir_is_per_job() {
  reset; fx ta 1 "echo \"\$TMPDIR\" > \"$TMP/td-a\""; fx tb 1 "echo \"\$TMPDIR\" > \"$TMP/td-b\""
  ra td
  assert_eq 0 "$RC" "the jobs are green"
  _a="$(cat "$TMP/td-a")"; _b="$(cat "$TMP/td-b")"
  assert_eq 1 "$(under "$_a" "$TMP/log-td/")" "a's TMPDIR is under the log dir"
  assert_eq 1 "$(under "$_b" "$TMP/log-td/")" "b's TMPDIR is under the log dir"
  assert_eq 1 "$([ "$_a" != "$_b" ] && echo 1 || echo 0)" "the two differ"
}

test_run_all_ctrl_c_cleans_up() {
  reset
  _b='mkdir -p "$TMPDIR/bin"; ln -s "$(command -v sleep)" "$TMPDIR/bin/msleep"
( exec perl -e '"'"'$SIG{INT}=$SIG{QUIT}="DEFAULT"; setpgrp(0,0); exec @ARGV'"'"' "$TMPDIR/bin/msleep" 300 ) &
touch "'"$TMP"'/ready-$$"; sleep 300'
  fx cca 1 "$_b"; fx ccb 1 "$_b"
  printf 'cca_test 1 1\nccb_test 1 1\n' > "$TMP/table"
  # a neighbour: a process under another log dir whose path shares log-cc as a prefix
  mkdir -p "$TMP/log-cc2/bin"; ln -sf "$(command -v sleep)" "$TMP/log-cc2/bin/msleep"
  "$TMP/log-cc2/bin/msleep" 300 & _nb=$!
  ra_bg cc 2
  _i=0; while [ "$(ls "$TMP"/ready-* 2>/dev/null | wc -l)" -lt 2 ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  kill -INT "$_ra"
  _i=0; while kill -0 "$_ra" 2>/dev/null && [ "$_i" -lt 150 ]; do sleep 0.1; _i=$((_i + 1)); done
  _rc=0; wait "$_ra" || _rc=$?
  assert_eq 130 "$_rc" "INT ends run_all with 130 within 15 s"
  assert_eq "" "$(pgrep -f "$TMP/log-cc/" 2>/dev/null)" "no job process, and no sleeper in a group of its own, survives"
  assert_contains "$TMP/cc.out" "interrupted" "the summary says interrupted"
  assert_eq 1 "$(kill -0 "$_nb" 2>/dev/null && echo 1 || echo 0)" "a process under a neighbouring log dir is untouched"
  kill "$_nb" 2>/dev/null; wait "$_nb" 2>/dev/null; true
}

test_run_all_serial_ctrl_c() {
  reset; mkdir -p "$TMP/bin"; ln -sf "$(command -v sleep)" "$TMP/bin/msleep-sc"
  fx sca 1 "echo \$\$ > \"$TMP/pid-a\"; touch \"$TMP/ready-a\"; \"$TMP/bin/msleep-sc\" 300"
  ra_bg sc 1
  _i=0; while [ ! -f "$TMP/ready-a" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  # a terminal's Ctrl-C reaches the whole foreground group
  kill -INT "-$_ra"
  _i=0; while kill -0 "$_ra" 2>/dev/null && [ "$_i" -lt 150 ]; do sleep 0.1; _i=$((_i + 1)); done
  _rc=0; wait "$_ra" || _rc=$?
  assert_eq 130 "$_rc" "INT ends serial run_all with 130 within 15 s"
  assert_contains "$TMP/sc.out" "interrupted" "the summary says interrupted"
  _p="$(cat "$TMP/pid-a" 2>/dev/null)"
  # by argv, not pgrep -P: an orphan is reparented to pid 1, so -P of a dead suite is always empty
  # absence waits (reap race): a killed child may linger briefly; a real leak (msleep-sc 300) outlives 10 s
  _i=0; while pgrep -f "$TMP/bin/msleep-sc" >/dev/null 2>&1 && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq "" "$(pgrep -f "$TMP/bin/msleep-sc" 2>/dev/null)" "no sleep the suite started survives"
  _i=0; while kill -0 "${_p:-0}" 2>/dev/null && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq 1 "$(kill -0 "${_p:-0}" 2>/dev/null && echo 0 || echo 1)" "the suite itself is gone"
  pkill -KILL -f "$TMP/bin/msleep-sc" 2>/dev/null; true
}

test_run_all_job_timeout() {
  reset
  _b='mkdir -p "$TMPDIR/bin"; ln -s "$(command -v sleep)" "$TMPDIR/bin/msleep"; ( exec perl -e '"'"'setpgrp(0,0); exec @ARGV'"'"' "$TMPDIR/bin/msleep" 300 ) & sleep 30'
  fx to 1 "$_b"
  _t0=$(date +%s)
  ra to TEST_JOB_TIMEOUT=2 "TEST_LOG_DIR=$TMP/log t o"
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 1 "$RC" "a timed-out job fails the gate"
  assert_eq 1 "$([ "$_el" -le 15 ] && echo 1 || echo 0)" "the timeout ends the run within 15 s (took $_el)"
  assert_eq 1 "$(cnt "$TMP/log t o/summary.tsv" "red: timed out after 2 s")" "the verdict names the timeout"
  assert_eq "" "$(pgrep -f "$TMP/log t o/" 2>/dev/null)" "nothing survives, not even a sleeper in a group of its own (log dir with spaces)"
}

# HANG: a fixture body that hangs 20 s in a sleeper tagged by its job dir.
HANG='mkdir -p "$TMPDIR/bin"; ln -sf "$(command -v sleep)" "$TMPDIR/bin/msleep"; "$TMPDIR/bin/msleep" 20'

test_run_all_reused_log_dir_keeps_timeout() {
  reset; fx rl 1
  ra rl
  assert_eq 0 "$RC" "the first run into the dir is green"
  fx rl 1 "$HANG"
  _t0=$(date +%s)
  ra rl TEST_JOB_TIMEOUT=2
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 1 "$RC" "a hung job in a reused log dir still fails the gate"
  assert_eq 1 "$(cnt "$TMP/log-rl/summary.tsv" "red: timed out after 2 s")" "the previous run's rc does not end the job: it times out"
  assert_eq 1 "$([ "$_el" -le 15 ] && echo 1 || echo 0)" "within 15 s (took $_el)"
}

test_run_all_stale_rc_is_not_a_status() {
  reset; fx fr 1 'printf "0\nan-earlier-run\n" > "$TMPDIR/../rc"; '"$HANG"
  _t0=$(date +%s)
  ra fr TEST_JOB_TIMEOUT=2
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 1 "$RC" "an rc from another run, written while the job runs, is not its status"
  assert_eq 1 "$(cnt "$TMP/log-fr/summary.tsv" "red: timed out after 2 s")" "the job still times out"
  assert_eq 1 "$([ "$_el" -le 15 ] && echo 1 || echo 0)" "within 15 s (took $_el)"
}

test_run_all_empty_exclusive_list_queues_no_job() {
  reset
  fx ee 1
  { printf 'TESTS_EXCLUSIVE=""\n'; cat "$SD/ee_test.sh"; } > "$SD/ee_test.sh.new" && mv "$SD/ee_test.sh.new" "$SD/ee_test.sh"
  ra ee
  assert_eq 0 "$RC" "a suite with an empty exclusive list is green"
  assert_eq 0 "$(cnt "$TMP/ee.out" "ee_test.x")" "an empty TESTS_EXCLUSIVE queues no exclusive job"
  assert_eq 0 "$(ls "$TMP/log-ee" 2>/dev/null | grep -c 'ee_test\.x')" "and leaves no exclusive log"
}

test_run_all_finished_job_leaves_nothing() {
  reset
  fx lk 1 'mkdir -p "$TMPDIR/bin"; ln -s "$(command -v sleep)" "$TMPDIR/bin/msleep"
( exec perl -e '"'"'setpgrp(0,0); exec @ARGV'"'"' "$TMPDIR/bin/msleep" 300 ) &
sleep 300 & echo $! > "'"$TMP"'/grp.pid"'
  cat > "$SD/lx_test.sh" <<XEOF
TESTS_EXCLUSIVE=t1
pt=p1of1; [ "\${TEST_PHASE:-}" = exclusive ] && pt=x
row() { [ -z "\${TEST_TIMING_LOG:-}" ] || printf '%s\n' "\$1" >> "\$TEST_TIMING_LOG"; }
row "\$(printf 'L\t%s\t%s\t1\t-' lx_test "\$pt")"
if [ "\$pt" = x ]; then
  { pgrep -f "$TMP/log-lk/lk_test.p1of1/"; kill -0 "\$(cat "$TMP/grp.pid")" 2>/dev/null && echo group-sleeper; } > "$TMP/during-x"
  row "\$(printf 'T\t%s\tx\t1\tt1\t0\t1\t0' lx_test)"
fi
printf '\n1 assertions, 0 failed\n'
XEOF
  ra lk
  assert_eq 0 "$RC" "leftovers are killed, not a red"
  assert_file "$TMP/during-x" "the exclusive job ran"
  assert_eq "" "$(cat "$TMP/during-x" 2>/dev/null)" "nothing a finished job left is running when the exclusive phase starts"
  assert_eq "" "$(pgrep -f "$TMP/log-lk/" 2>/dev/null)" "nothing from a job dir outlives run_all"
  assert_eq 1 "$(kill -0 "$(cat "$TMP/grp.pid" 2>/dev/null || echo 0)" 2>/dev/null && echo 0 || echo 1)" "the sleeper left in the job's own group is gone"
  assert_contains "$TMP/lk.out" "lk_test.p1of1 left processes running" "the job's block says it left processes"
  assert_contains "$TMP/lk.out" "^  left: [0-9]* [0-9]* [0-9:-]* $TMP/log-lk/lk_test.p1of1/tmp/bin/msleep 300$" "and names the one that escaped its group"
  assert_contains "$TMP/lk.out" "^  left: [0-9]* [0-9]* [0-9:-]* sleep 300$" "and the one left in its group"
  assert_not_contains "$TMP/lk.out" "^  left: .*awk" "never its own listing"
  pkill -KILL -f "$TMP/log-lk/" 2>/dev/null; _gp="$(cat "$TMP/grp.pid" 2>/dev/null)"; case "$_gp" in ''|*[!0-9]*|0) ;; *) kill -KILL "$_gp" 2>/dev/null ;; esac; true
}

test_run_all_test_helpers_hermetic() {
  reset; fx he 1; printf 'he_test 1 5\n' > "$TMP/table"
  _r="$(export TEST_SUITES=nope TESTS_ONLY=nope TEST_JOB_TIMEOUT=x TEST_SLOWEST=x; ra he; echo "$RC")"
  assert_eq 1 "$_r" "ra ignores the caller's TEST_SUITES, TESTS_ONLY and knobs"
  assert_eq 1 "$(cnt "$TMP/he.out" "he_test: 1 assertions, below its floor 5")" "ra's run ran the suite checks"
  _r="$(export TEST_SUITES=nope TESTS_ONLY=nope TEST_JOB_TIMEOUT=x TEST_SLOWEST=x; ra_bg hb 2; _x=0; wait "$_ra" || _x=$?; echo "$_x")"
  assert_eq 1 "$_r" "ra_bg ignores them too"
  assert_eq 1 "$(cnt "$TMP/hb.out" "he_test: 1 assertions, below its floor 5")" "ra_bg's run ran the suite checks"
}

test_run_all_duplicate_table_row() {
  reset; fx du 1; printf 'du_test 1 1\ndu_test 1 1\n' > "$TMP/table"
  ra du
  assert_eq 2 "$RC" "a suite named twice in the table exits 2"
  assert_eq 1 "$(cnt "$TMP/du.out" "duplicate row for du_test")" "it names the suite"
}

test_run_all_bad_jobs_value() {
  reset; fx bj 1
  for _v in 0 x -1; do
    ra bj TEST_JOBS="$_v"
    assert_eq 2 "$RC" "TEST_JOBS='$_v' exits 2"
    assert_eq 1 "$(cnt "$TMP/bj.out" "TEST_JOBS must be a positive integer")" "TEST_JOBS='$_v' names the rule"
  done
  ra bj TEST_JOBS=
  assert_eq 0 "$RC" "an empty TEST_JOBS means the default"
}

test_run_all_unknown_suite() {
  reset; fx uk 1
  ra uk TEST_SUITES=nope
  assert_eq 2 "$RC" "an unknown suite exits 2"
  assert_eq 1 "$(cnt "$TMP/uk.out" "unknown suite: nope_test")" "it names the suite"
  printf 'ghost_test 1 1\n' > "$TMP/table"
  ra uk
  assert_eq 2 "$RC" "a table row for a missing file exits 2"
  assert_eq 1 "$(cnt "$TMP/uk.out" "table names a missing suite")" "it says so"
}

test_run_all_summary_and_slowest() {
  reset; FX_ROWS="1:3" fx sa 1; FX_ROWS="1:1" fx sb 1; FX_ROWS="1:2" fx sc 1
  ra sl TEST_SLOWEST=2
  assert_eq 0 "$RC" "the run is green"
  for _s in sa sb sc; do
    assert_eq 1 "$(grep -c "^${_s}_test  *p1of1 " "$TMP/sl.out")" "the summary has one row for ${_s}_test"
  done
  _lst="$(sed -n '/^slowest 2 tests:$/,$p' "$TMP/sl.out" | sed 1d)"
  assert_eq 2 "$(printf '%s\n' "$_lst" | wc -l | tr -d ' ')" "the slowest list has 2 lines"
  assert_eq "3 2" "$(printf '%s\n' "$_lst" | awk '{ printf "%s%s", (NR > 1 ? " " : ""), $1 }')" "sorted slowest first"
}

test_run_all_log_dir_with_space() {
  reset; fx la 1; fx lb 1
  ra ls "TEST_LOG_DIR=$TMP/log dir"
  assert_eq 0 "$RC" "a log dir with a space works"
  assert_eq 2 "$(rows "$TMP/log dir/summary.tsv")" "summary.tsv has 2 rows"
  assert_eq 1 "$([ -d "$TMP/log dir" ] && echo 1 || echo 0)" "the caller's dir is kept"
}

test_run_all_lock_waits_and_names_holder() {
  lk_suite wl 'touch "'"$TMP"'/wl.ran"'; ufrepo wl; holder; own_lk "$_hp"
  ur_bg wl TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  wait_out "$TMP/wl.out" "waiting for the heavy-suite lock"
  assert_contains "$TMP/wl.out" "run_all: waiting for the heavy-suite lock — held by other (pid $_hp, since 2026-10-21T01:00:00Z, host $HOSTN)" "the holder line names the live owner"
  assert_missing "$TMP/wl.ran" "no suite starts while the lock is held"
  rm -f "$LK/owner"; rmdir "$LK"          # the holder releases
  bg_end "$_ra"
  assert_eq 0 "$_x" "the run starts after the release and is green"
  assert_file "$TMP/wl.ran" "the suite ran"
  assert_missing "$LK" "the run released its own lock"
  kill "$_hp" 2>/dev/null; wait "$_hp" 2>/dev/null; true
}
test_run_all_lock_takes_over_dead_pid() {
  lk_suite td; ufrepo td
  _d="$(dead_pid)"; own_lk "$_d"
  ur_ra td1 TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  assert_eq 0 "$RC" "a dead owner: the run takes over and is green"
  assert_contains "$TMP/td1.out" "took over a stale heavy-suite lock (pid $_d is not running run_all.sh)" "and says so"
  assert_eq 0 "$(cnt "$TMP/td1.out" "waiting for the heavy-suite lock")" "without waiting"
  assert_missing "$LK" "the lock is released after"
  # A reused pid: a live process that is not run_all.sh and started after the lock was taken.
  sleep 300 & _sp=$!; own_lk "$_sp" "$HOSTN" "$(( $(date +%s) - 100 ))"
  ur_ra td2 TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
  assert_eq 0 "$RC" "a pid reused after the lock was taken is stale too"
  assert_contains "$TMP/td2.out" "took over a stale heavy-suite lock (pid $_sp is not running run_all.sh)" "and is taken over"
  assert_missing "$LK" "released after"
}
# A holder pid that kill -0 cannot signal (EPERM: pid 1, another user's) still exists, and one
# that started before the lock is not a reuse: neither is stale, though its argv is not run_all.sh.
test_run_all_lock_live_older_pid_waits() {
  lk_suite lo; ufrepo lo; own_lk 1 "$HOSTN" "$(date +%s)"; cp "$LK/owner" "$TMP/lo.owner"
  ur_bg lo TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  wait_out "$TMP/lo.out" "waiting for the heavy-suite lock"
  assert_contains "$TMP/lo.out" "held by other (pid 1," "an older live pid (EPERM to signal) is waited on"
  sleep 1
  assert_eq "" "$(cmp "$TMP/lo.owner" "$LK/owner" 2>&1)" "and never taken over"
  rm -f "$LK/owner"; rmdir "$LK"
  bg_end "$_ra"; assert_eq 0 "$_x" "the run goes on after the release"
  _sp=""; sleep 300 & _sp=$!; own_lk "$_sp"; cp "$LK/owner" "$TMP/lo2.owner"
  ur_bg lo2 TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  wait_out "$TMP/lo2.out" "waiting for the heavy-suite lock"
  sleep 1
  assert_eq "" "$(cmp "$TMP/lo2.owner" "$LK/owner" 2>&1)" "a live non-run_all pid with no epoch= (it cannot be dated) is waited on, not taken over"
  rm -f "$LK/owner"; rmdir "$LK"; kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
  bg_end "$_ra"; assert_eq 0 "$_x" "the run goes on after the release"
}
test_run_all_lock_poll_zero_refused() {
  lk_suite pz; ufrepo pz
  ur_ra pz TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0
  assert_eq 2 "$RC" "RUN_ALL_LOCK_POLL=0 is refused (a zero poll would spin)"
  assert_contains "$TMP/pz.out" "RUN_ALL_LOCK_POLL must be a positive number" "with the reason"
  ur_ra pz2 TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.0
  assert_eq 2 "$RC" "and so is 0.0"
}
test_run_all_lock_other_host_waits() {
  lk_suite oh; ufrepo oh; _d="$(dead_pid)"; own_lk "$_d" elsewhere; cp "$LK/owner" "$TMP/oh.owner"
  ur_bg oh TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  wait_out "$TMP/oh.out" "waiting for the heavy-suite lock"
  assert_contains "$TMP/oh.out" "held by other (pid $_d, since 2026-10-21T01:00:00Z, host elsewhere)" "another host's owner is waited on, by name"
  sleep 1
  assert_eq "" "$(cmp "$TMP/oh.owner" "$LK/owner" 2>&1)" "it is never taken over, though its pid is dead here"
  rm -f "$LK/owner"; rmdir "$LK"
  bg_end "$_ra"; assert_eq 0 "$_x" "the run goes on after the release"
}
test_run_all_lock_ownerless_waits() {
  lk_suite ol; ufrepo ol; mkdir -p "$LK"
  ur_bg ol TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2 RUN_ALL_LOCK_NOTE=1
  wait_out "$TMP/ol.out" "still waiting (0 min)"
  assert_contains "$TMP/ol.out" "run_all: waiting for the heavy-suite lock — held by a lock with no owner file (rmdir $LK once its holder is done)" "a lock with no owner file is waited on and named"
  assert_contains "$TMP/ol.out" "run_all: still waiting (0 min)" "the periodic still-waiting line"
  assert_eq 1 "$([ -d "$LK" ] && [ ! -f "$LK/owner" ] && echo 1 || echo 0)" "it is not taken over"
  rmdir "$LK"
  bg_end "$_ra"; assert_eq 0 "$_x" "the run goes on once it is removed"
}
test_run_all_lock_legacy_owner_waits() {
  lk_suite lg; ufrepo lg; mkdir -p "$LK"
  printf 'owner: #66 t (omega-ai)\nsince: 2026-10-09T01:00:00Z\nwhat: overnight_lanes_test\n' > "$LK/owner"; cp "$LK/owner" "$TMP/lg.owner"
  ur_bg lg TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  wait_out "$TMP/lg.out" "waiting for the heavy-suite lock"
  assert_contains "$TMP/lg.out" "held by #66 t (omega-ai) (since 2026-10-09T01:00:00Z, what: overnight_lanes_test)" "a hand-made owner file is named by its own lines"
  sleep 1
  assert_eq "" "$(cmp "$TMP/lg.owner" "$LK/owner" 2>&1)" "it is never taken over (it has no pid to check)"
  rm -f "$LK/owner"; rmdir "$LK"
  bg_end "$_ra"; assert_eq 0 "$_x" "the run goes on after the release"
}
test_run_all_lock_takeover_respects_mutex() {
  lk_suite tm; ufrepo tm; _d="$(dead_pid)"; own_lk "$_d"; mkdir -p "$LK.takeover"
  ur_ra tm TEST_NO_LOCK= RUN_ALL_LOCK_POLL=0.2
  assert_eq 0 "$RC" "the run is green"
  assert_eq 1 "$(cnt "$TMP/tm.out" "waiting for the heavy-suite lock")" "a stale owner under another waiter's takeover mutex is waited on first"
  assert_eq 1 "$(cnt "$TMP/tm.out" "took over a stale heavy-suite lock (pid $_d")" "the mutex left behind is broken after 12 polls, then one takeover"
  assert_missing "$LK" "the lock is released after"
  assert_missing "$LK.takeover" "and the mutex is gone"
}
test_run_all_lock_released_on_signal() {
  lk_suite sg 'echo ready > "'"$TMP"'/sg.ready"; sleep 300'; ufrepo sg
  ur_bg sg TEST_NO_LOCK=
  wait_out "$TMP/sg.ready" ready 1200
  assert_eq "$_ra" "$(sed -n 's/^pid=//p' "$LK/owner" 2>/dev/null)" "the run's own pid owns the lock"
  kill -TERM "$_ra"
  bg_end "$_ra"
  assert_eq 143 "$_x" "TERM ends the run"
  assert_missing "$LK" "and releases the lock"
}
test_run_all_lock_released_on_die() {
  lk_suite dd; ufrepo dd
  ur_ra dd TEST_NO_LOCK= TEST_LOG_DIR=/dev/null/x
  assert_eq 2 "$RC" "a run that dies after taking the lock exits 2"
  assert_contains "$TMP/dd.out" "cannot create TEST_LOG_DIR" "for its own reason"
  assert_missing "$LK" "and releases the lock"
}
test_run_all_lock_owner_format() {
  reset
  cat > "$SD/of_test.sh" <<XEOF
TESTS_EXCLUSIVE=t2
pt=p1of1; [ "\${TEST_PHASE:-}" = exclusive ] && pt=x
row() { [ -z "\${TEST_TIMING_LOG:-}" ] || printf '%s\n' "\$1" >> "\$TEST_TIMING_LOG"; }
row "\$(printf 'L\t%s\t%s\t2\t-' of_test "\$pt")"
cp "$TMP/ur-of/.git/heavy-suite.lock/owner" "$TMP/of.\$pt" 2>/dev/null
if [ "\$pt" = x ]; then row "\$(printf 'T\tof_test\tx\t2\tt2\t0\t1\t0')"; else row "\$(printf 'T\tof_test\tp1of1\t1\tt1\t0\t1\t0')"; fi
printf '\n1 assertions, 0 failed\n'
XEOF
  trow of_test 1 2 > "$TMP/table"; ufrepo of
  ur_ra of TEST_NO_LOCK=
  assert_eq 0 "$RC" "the run is green"
  assert_file "$TMP/of.p1of1" "a parallel job sees the lock's owner file"
  assert_file "$TMP/of.x" "so does an exclusive job"
  _o="$(cat "$TMP/of.x" 2>/dev/null)"
  assert_eq "label=${USER:-$(id -un)}@ur-of" "$(printf '%s\n' "$_o" | grep '^label=')" "label: user@worktree"
  assert_eq 1 "$(printf '%s\n' "$_o" | grep -c '^pid=[0-9][0-9]*$')" "pid: a number"
  assert_eq 1 "$(printf '%s\n' "$_o" | grep -c '^started=[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$')" "started: UTC ISO-8601"
  assert_eq "host=$HOSTN" "$(printf '%s\n' "$_o" | grep '^host=')" "host: this host"
  assert_eq "cwd=$(pwd -P)" "$(printf '%s\n' "$_o" | grep '^cwd=')" "cwd: the run's"
  assert_eq 1 "$(printf '%s\n' "$_o" | grep -c '^epoch=[0-9][0-9]*$')" "epoch: the start in epoch seconds (to tell a reused pid)"
  assert_missing "$LK" "gone after the run"
  rm -f "$TMP"/of.*; ur_ra of2 TEST_NO_LOCK= TEST_LOCK_LABEL=x
  assert_eq "label=x" "$(grep '^label=' "$TMP/of.x" 2>/dev/null)" "TEST_LOCK_LABEL names the holder"
  assert_missing "$LK" "gone after that run too"
}
test_run_all_lock_skipped_partial_and_no_lock() {
  lk_suite sk; ufrepo sk; holder; own_lk "$_hp"; cp "$LK/owner" "$TMP/sk.owner"
  ur_ra sk1 TEST_NO_LOCK= TEST_SUITES=sk
  assert_eq 0 "$RC" "a partial run is green while the lock is held"
  assert_eq 0 "$(cnt "$TMP/sk1.out" "waiting for the heavy-suite lock")" "and never waits on it"
  ur_ra sk2 TEST_NO_LOCK=1
  assert_eq 0 "$RC" "a TEST_NO_LOCK=1 full run too"
  assert_eq 0 "$(cnt "$TMP/sk2.out" "waiting for the heavy-suite lock")" "never waits"
  assert_eq "" "$(cmp "$TMP/sk.owner" "$LK/owner" 2>&1)" "the holder's lock is untouched"
  kill "$_hp" 2>/dev/null; wait "$_hp" 2>/dev/null; true
}
test_run_all_lock_skipped_outside_git() {
  lk_suite ng; mkdir -p "$TMP/nogit/tests"; cp "$SD/ng_test.sh" "$TMP/nogit/tests/"
  _ur_save="${UR:-}"; UR="$TMP/nogit"; awk -v t="$TMP/table" '
    /^table\(\) \{/ { intab = 1 }
    intab && !inh && /^  cat <<\047EOF\047$/ { print; while ((getline l < t) > 0) print l; inh = 1; next }
    inh && /^EOF$/ { inh = 0; intab = 0 }
    !inh { print }' "$REPO_ROOT/tests/run_all.sh" > "$TMP/nogit/tests/run_all.sh"
  ur_ra ng TEST_NO_LOCK= GIT_CEILING_DIRECTORIES="$TMP"
  UR="$_ur_save"
  assert_eq 0 "$RC" "outside a git work tree the run is green"
  assert_eq 1 "$(cnt "$TMP/ng.out" "run_all: not in a git work tree — running without the heavy-suite lock")" "with one note"
}
test_run_all_jobs_inherit_no_lock() {
  lk_suite jn 'echo "${TEST_NO_LOCK:-empty}" >> "'"$TMP"'/jn.seen"'; ufrepo jn
  rm -f "$TMP/jn.seen"; ur_ra jn1 TEST_NO_LOCK=
  ur_ra jn2 TEST_NO_LOCK= TEST_JOBS=1
  ur_ra jn3 TEST_NO_LOCK= TEST_SUITES=jn
  assert_eq "1 1 1" "$(tr '\n' ' ' < "$TMP/jn.seen" | sed 's/ $//')" "a job sees TEST_NO_LOCK=1: parallel, serial and partial runs"
  assert_missing "$LK" "no lock left"
}

# exclusive-scan: test_run_all_respects_job_bound in (d) the slot fixtures each hold a slot for one second, and the exact peak of two needs the pool's jobs to overlap in that window
# exclusive-scan: test_run_all_job_sees_trappable_int out (b) the job signals itself and the trap fires at once; no window and no timing assertion
# exclusive-scan: test_run_all_ctrl_c_cleans_up in (a, c) INT must end run_all and sweep every job's processes inside a fixed ceiling, which a loaded machine can miss
# exclusive-scan: test_run_all_serial_ctrl_c in (a, c) INT must end serial run_all inside a fixed ceiling, which a loaded machine can miss
# exclusive-scan: test_run_all_job_timeout in (a, d) a two-second job timeout must end the run and sweep escaped processes inside a fixed ceiling
# exclusive-scan: test_run_all_reused_log_dir_keeps_timeout in (a, d) a two-second job timeout must still fire in a reused log dir, inside a fixed ceiling
# exclusive-scan: test_run_all_stale_rc_is_not_a_status in (a, d) a two-second job timeout must still fire past a stale rc file, inside a fixed ceiling
# exclusive-scan: test_run_all_lock_released_on_signal in (b) TERM must end run_all and release the lock inside the hang guard, which a loaded machine can stretch
TESTS_EXCLUSIVE="test_run_all_lock_released_on_signal test_run_all_respects_job_bound test_run_all_ctrl_c_cleans_up test_run_all_serial_ctrl_c test_run_all_job_timeout test_run_all_reused_log_dir_keeps_timeout test_run_all_stale_rc_is_not_a_status"
run_tests test_run_all_green_parallel test_run_all_red_suite_fails_gate \
  test_run_all_missing_summary_line_is_red test_run_all_no_l_row_is_red \
  test_run_all_below_floor_is_red test_run_all_unran_test_is_red test_run_all_double_run_is_red \
  test_run_all_respects_job_bound test_run_all_exclusive_runs_alone_after_pool \
  test_run_all_serial_mode_is_today test_run_all_job_sees_trappable_int \
  test_run_all_job_has_own_session test_run_all_job_tmpdir_is_per_job \
  test_run_all_ctrl_c_cleans_up test_run_all_serial_ctrl_c test_run_all_job_timeout \
  test_run_all_bad_jobs_value test_run_all_unknown_suite test_run_all_summary_and_slowest \
  test_run_all_log_dir_with_space test_run_all_reused_log_dir_keeps_timeout \
  test_run_all_stale_rc_is_not_a_status test_run_all_finished_job_leaves_nothing \
  test_run_all_test_helpers_hermetic test_run_all_duplicate_table_row \
  test_run_all_empty_exclusive_list_queues_no_job \
  test_run_all_lock_waits_and_names_holder test_run_all_lock_takes_over_dead_pid \
  test_run_all_lock_other_host_waits test_run_all_lock_live_older_pid_waits test_run_all_lock_poll_zero_refused test_run_all_lock_ownerless_waits test_run_all_lock_legacy_owner_waits \
  test_run_all_lock_takeover_respects_mutex test_run_all_lock_released_on_signal test_run_all_lock_released_on_die \
  test_run_all_lock_owner_format test_run_all_lock_skipped_partial_and_no_lock test_run_all_lock_skipped_outside_git \
  test_run_all_jobs_inherit_no_lock
