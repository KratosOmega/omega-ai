#!/bin/sh
# run_all.sh — the merge gate: every tests/*_test.sh suite.
#
# Parallel (default): each suite, or each shard of a sharded suite, is one job in a pool of
# at most TEST_JOBS, in a session and process group of its own (POSIX::setsid), with its own
# TMPDIR and log; then the TESTS_EXCLUSIVE tests of each suite that has them run alone. Each
# job's output is printed whole when it ends, then a summary and the slowest tests. What a
# job leaves running when it ends (in its group, or under its job dir) is killed then. A job is
# red on a non-zero exit, a missing or failing summary line, no status or a timeout; a suite
# is red when it wrote no run_tests row, a listed test did not run exactly once (finals once
# per partition), or its floor count differs from its floor in the table below (floors are
# exact), or, in a full run, it has no table row. A suite's floor count is the sum, over its
# listed tests, of each test's assertions (a final counts once; assertions outside a test do
# not count), so it is the same serial or parallel and for any shard split.
#
#   sh tests/run_all.sh --update-floors   runs no suites: rewrites the floor column of each
#                     suite in the last run's counts file (and adds a row for a suite that has
#                     none), then exits 0. It refuses (exit 2) with no counts file, with counts
#                     from another tree (HEAD or the work tree changed since; tests/run_all.sh
#                     aside), or when a listed suite was red for a reason other than its floor.
#                     Every run that reaches its checks (not TESTS_ONLY, not a test-only table
#                     or suites dir) writes the counts file <git dir>/run-all-counts.tsv.
#
#   TEST_JOBS         concurrent jobs; default max(1, ncpu - 2). 1 = serial mode: today's
#                     gate (each suite whole, in name order, output streamed; no perl)
#   TEST_SUITES       space-separated suite names (with or without _test.sh); default all.
#                     A partial run is not the merge gate.
#   TEST_LOG_DIR      job logs, timing.tsv, summary.tsv; default a new temp dir, removed
#                     when the run is green
#   TEST_SLOWEST      length of the slowest-tests list (20)
#   TEST_JOB_TIMEOUT  seconds before a parallel job's group is killed (7200)
#   TEST_SH           the shell that runs each suite (sh); the dash acceptance run sets dash
#   TEST_NO_LOCK      non-empty: a full run skips the heavy-suite lock (below). run_all exports
#                     TEST_NO_LOCK=1 to every job, so a nested run_all never waits on its parent
#   TEST_LOCK_LABEL   the holder's name in the lock's owner file (default $USER@<worktree>)
#   RUN_ALL_SUITES_DIR, RUN_ALL_TABLE — test-only: the suites dir; a table file (either one
#                     set: no lock). RUN_ALL_LOCK_POLL, RUN_ALL_LOCK_NOTE — test-only: seconds
#                     between lock polls (5) and between "still waiting" lines (300)
# The heavy-suite lock: a full run (no TEST_SUITES) takes <git common dir>/heavy-suite.lock/
# before it starts, so full runs on one machine take turns, and waits (never refuses) while
# another run holds it, naming the holder. The owner file is key=value lines (label, pid,
# started, host, cwd, epoch). A holder on this host whose pid is gone, or was reused by a
# process that started after the lock, is stale and taken over; a lock with no owner file, a
# hand-made one, another host's, or a live holder that cannot be dated is waited on.
# Never mkdir it by hand. Partial runs and run_affected.sh never take it.
# Exit: 0 green · 1 a check failed · 2 usage or table error · 128+N on INT/TERM/HUP.
set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd -P)"
SDIR="${RUN_ALL_SUITES_DIR:-$SELF_DIR}"
TEST_SH="${TEST_SH:-sh}"; TEST_SLOWEST="${TEST_SLOWEST:-20}"; TIMEOUT="${TEST_JOB_TIMEOUT:-7200}"
unset TEST_PHASE TEST_SHARD TEST_TIMING_LOG
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR   # run_all's own git calls use git -C "$SELF_DIR"

die2() { printf 'run_all: %s\n' "$*" >&2; exit 2; }
posint() { case "$1" in ''|*[!0-9]*|0*) return 1 ;; esac; }
in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }
# ---- the heavy-suite lock (LOCK, LOCK_HELD, LOCK_LABEL, HOST; see the header)
# lk_get KEY TEXT — the value of the first KEY= line of TEXT.
lk_get() { printf '%s\n' "$2" | sed -n "s/^$1=//p" | head -n 1; }
# lk_stale TEXT — an owner that can be checked (a pid= line, this host) and is gone: either no
# process has that pid (kill -0 fails, and not with EPERM: a pid we may not signal still
# exists), or the pid was reused: a live process whose argv does not name run_all.sh and that
# started after the lock was taken (owner epoch= against ps etime). A live holder that cannot
# be dated (no epoch=, no etime) or whose argv cannot be read is never stale.
lk_stale() {
  _ls_p="$(lk_get pid "$1")"; posint "$_ls_p" || return 1
  [ "$(lk_get host "$1")" = "$HOST" ] || return 1
  if ! _ls_k="$(LC_ALL=C kill -0 "$_ls_p" 2>&1)"; then
    case "$_ls_k" in *ermit*) ;; *) return 0 ;; esac
  fi
  _ls_a="$(ps -o args= -p "$_ls_p" 2>/dev/null)"
  case "$_ls_a" in ''|*run_all.sh*) return 1 ;; esac
  _ls_e="$(lk_get epoch "$1")"; posint "$_ls_e" || return 1
  _ls_t="$(ps -o etime= -p "$_ls_p" 2>/dev/null | awk '{ s = $1; d = 0
    if (index(s, "-")) { split(s, a, "-"); d = a[1]; s = a[2] }
    n = split(s, b, ":"); t = 0; for (i = 1; i <= n; i++) t = t * 60 + b[i]; print d * 86400 + t }')"
  posint "$_ls_t" || [ "$_ls_t" = 0 ] || return 1
  [ $(( $(date +%s) - _ls_t )) -ge "$_ls_e" ]
}
# lk_holder — the holder, as the waiting line names it.
lk_holder() {
  if [ ! -f "$LOCK/owner" ]; then printf 'a lock with no owner file (rmdir %s once its holder is done)' "$LOCK"; return 0; fi
  _lh_t="$(cat "$LOCK/owner" 2>/dev/null)"
  if [ -n "$(lk_get pid "$_lh_t")" ]; then
    printf '%s (pid %s, since %s, host %s)' "$(lk_get label "$_lh_t")" "$(lk_get pid "$_lh_t")" \
      "$(lk_get started "$_lh_t")" "$(lk_get host "$_lh_t")"
  else   # a hand-made owner file (owner:/since:/what: lines): it has no pid, so it is never stale
    printf '%s (since %s, what: %s)' "$(printf '%s\n' "$_lh_t" | sed -n 's/^owner: *//p' | head -n 1)" \
      "$(printf '%s\n' "$_lh_t" | sed -n 's/^since: *//p' | head -n 1)" "$(printf '%s\n' "$_lh_t" | sed -n 's/^what: *//p' | head -n 1)"
  fi
}
# lk_takeover TEXT — remove a stale lock whose owner still reads TEXT, under a mutex: a second
# waiter that judged the same owner stale re-reads it, finds the winner's owner (or none), and
# keeps it.
lk_takeover() {
  mkdir "$LOCK.takeover" 2>/dev/null || return 1
  _lt_r=1
  if [ "$(cat "$LOCK/owner" 2>/dev/null)" = "$1" ]; then
    rm -f "$LOCK/owner" "$LOCK"/owner.*; rmdir "$LOCK" 2>/dev/null && _lt_r=0
  fi
  rmdir "$LOCK.takeover" 2>/dev/null; return "$_lt_r"
}
lk_acquire() {
  _la_said=0; _la_t0=$(date +%s); _la_nt=$_la_t0; _la_tk=0
  while ! mkdir "$LOCK" 2>/dev/null; do
    [ -d "$LOCK" ] || { mkdir "$LOCK" 2>/dev/null && break; [ -d "$LOCK" ] || die2 "cannot create $LOCK"; }
    _la_txt="$(cat "$LOCK/owner" 2>/dev/null)"
    if lk_stale "$_la_txt"; then
      if lk_takeover "$_la_txt"; then
        echo "run_all: took over a stale heavy-suite lock (pid $(lk_get pid "$_la_txt") is not running run_all.sh)"
        _la_tk=0; continue
      fi
      # a takeover mutex left for 12 polls belongs to a waiter that died inside it
      _la_tk=$((_la_tk + 1)); [ "$_la_tk" -lt 12 ] || { rmdir "$LOCK.takeover" 2>/dev/null; _la_tk=0; }
    fi
    [ "$_la_said" = 1 ] || { echo "run_all: waiting for the heavy-suite lock — held by $(lk_holder)"; _la_said=1; }
    if [ $(( $(date +%s) - _la_nt )) -ge "$LOCK_NOTE" ]; then
      echo "run_all: still waiting ($(( ($(date +%s) - _la_t0) / 60 )) min)"; _la_nt=$(date +%s)
    fi
    sleep "$LOCK_POLL"
  done
  printf 'label=%s\npid=%s\nstarted=%s\nhost=%s\ncwd=%s\nepoch=%s\n' "$LOCK_LABEL" "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$HOST" "$(pwd -P)" "$(date +%s)" > "$LOCK/owner.$$" && mv "$LOCK/owner.$$" "$LOCK/owner" \
    || { rm -f "$LOCK/owner.$$"; rmdir "$LOCK" 2>/dev/null; die2 "cannot write $LOCK/owner"; }
  LOCK_HELD=1
}
# lk_release — on every exit path (the EXIT trap); only the owner (pid $$) removes the lock.
lk_release() {
  [ "$LOCK_HELD" = 1 ] || return 0; LOCK_HELD=0
  [ "$(lk_get pid "$(cat "$LOCK/owner" 2>/dev/null)")" = "$$" ] || return 0
  rm -f "$LOCK/owner"; rmdir "$LOCK" 2>/dev/null
}

ncpu() {
  _c="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
  posint "$_c" || _c="$(sysctl -n hw.ncpu 2>/dev/null)"   # getconf may print "undefined" and exit 0
  posint "$_c" || _c=1
  echo "$_c"
}

# The suite table: shard counts and floors (each suite's exact floor count; rewrite the floor
# column with --update-floors, never by hand). A floor count is the same at any TEST_JOBS: it
# sums each listed test's assertions once, so a TESTS_FINAL test that runs once per partition
# when sharded counts once, as in a serial (TEST_JOBS=1) run. Heaviest first: this is also the
# launch order. A suite with no row runs as one job; a full run is red until --update-floors
# adds its row.
table() {
  if [ -n "${RUN_ALL_TABLE:-}" ]; then cat "$RUN_ALL_TABLE"; return; fi
  cat <<'EOF'
# suite                      shards  floor
overnight_lanes_test         8       1893
overnight_test               4       1995
gate_lanes_test              1       462
isolate_test                 1       131
toolkit_test                 1       441
studio_adopt_test            1       313
overnight_ids_test           1       91
gate_times_test              1       93
install_test                 1       477
studio_setup_test            1       94
hook_test                    1       2664
run_all_test                 1       200
studio_test                  1       946
state_test                   1       245
gate_class_test              1       122
omega_test                   1       617
run_affected_test            1       36
harness_test                 1       117
state_move_test              1       244
state_pointer_test           1       179
studio_brief_test            1       292
lib_test                     1       112
state_stories_test           1       105
overnight_progress_test      1       41
sdd_script_test              1       62
studio_env_test              1       43
overnight_runs_test          1       71
overnight_cleanup_test       1       180
state_guard_test             1       66
studio_peers_test            1       23
studio_deadline_test         1       39
docs_sync_test               1       25
studio_event_test            1       42
locale_guard_test            1       48
overnight_sessions_test      1       23
sync_test                    1       8
pointer_skills_route_test    1       15
pointer_skills_omega_test    1       16
pointer_skills_execute_test  1       36
pointer_skills_plan_test     1       11
gate_runaway_test            1       36
gate_argv_test               1       39
gate_queue_test              1       38
gate_idle_test               1       41
gate_call_test               1       37
gate_display_test            1       24
EOF
}

# counts_path — <absolute git dir>/run-all-counts.tsv; fails outside a git work tree.
counts_path() {
  _cp_g="$(git -C "$SELF_DIR" rev-parse --absolute-git-dir 2>/dev/null)" && [ -n "$_cp_g" ] \
    && printf '%s/run-all-counts.tsv\n' "$_cp_g"
}
# tree_id — the work tree's content now (tracked, modified, untracked; ignored files aside),
# tests/run_all.sh left out, as a git tree sha written from a scratch copy of the index (never
# the real one). "-" on failure. A cksum of `git status` would miss a second edit of a file
# that is already modified.
tree_id() {
  _ti_top="$(git -C "$SELF_DIR" rev-parse --show-toplevel 2>/dev/null)" || { echo -; return 0; }
  _ti_self="${SELF_DIR#"$_ti_top"/}/$(basename "$0")"
  _ti_d="$(mktemp -d "${TMPDIR:-/tmp}/run_all.idx.XXXXXX" 2>/dev/null)" || { echo -; return 0; }
  _ti_ix="$(git -C "$_ti_top" rev-parse --path-format=absolute --git-path index 2>/dev/null)"
  [ -z "$_ti_ix" ] || [ ! -f "$_ti_ix" ] || cp "$_ti_ix" "$_ti_d/index" 2>/dev/null
  _ti_t="$( GIT_INDEX_FILE="$_ti_d/index"; export GIT_INDEX_FILE
    git -C "$_ti_top" add -A -- . >/dev/null 2>&1 \
      && git -C "$_ti_top" rm -q --cached --ignore-unmatch -- "$_ti_self" >/dev/null 2>&1 \
      && git -C "$_ti_top" write-tree 2>/dev/null )" || _ti_t=""
  rm -rf "$_ti_d"; printf '%s\n' "${_ti_t:--}"
}
# update_floors — --update-floors (header). The table is rewritten into a new file that
# replaces this one (mv swaps the inode, so a running shell keeps reading the old file).
update_floors() {
  [ -z "${RUN_ALL_TABLE:-}" ] || die2 "--update-floors rewrites the built-in table; unset RUN_ALL_TABLE"
  _uf_c="$(counts_path)" || die2 "--update-floors needs a git work tree"
  [ -f "$_uf_c" ] || die2 "no counts file ($_uf_c) — run the suites first: sh tests/run_all.sh, or TEST_SUITES=…"
  _uf_hd="$(sed -n '1s/^# run-all-counts v1 head=\([^ ]*\) tree=\([^ ]*\) .*$/\1 \2/p' "$_uf_c")"
  [ -n "$_uf_hd" ] || die2 "$_uf_c is not a run-all-counts v1 file"
  _uf_t="$(tree_id)"; [ "$_uf_t" != - ] || die2 "cannot read the work tree"
  _uf_h="$(git -C "$SELF_DIR" rev-parse -q --verify HEAD 2>/dev/null)" || _uf_h=-
  [ "$_uf_hd" = "$_uf_h $_uf_t" ] || die2 "counts are from another tree — re-run the suites"
  _uf_red="$(awk -F'\t' 'NR > 1 && $3 != "ok" { printf " %s", $1 }' "$_uf_c")"
  [ -z "$_uf_red" ] || die2 "red in the last run:$_uf_red — fix and re-run before --update-floors"
  _uf_f="$SELF_DIR/$(basename "$0")"; _uf_n="$_uf_f.new.$$"; _uf_x="$_uf_f.chg.$$"
  cp -p "$_uf_f" "$_uf_n" && : > "$_uf_x" || die2 "cannot write next to $_uf_f"
  awk -v chg="$_uf_x" '
    NR == FNR { if (FNR > 1) { want[$1] = $2; ord[++n] = $1 }; next }
    /^table\(\) \{/ { intab = 1 }
    intab && !inh && /^  cat <<\047EOF\047$/ { inh = 1; print; next }
    inh && /^EOF$/ {
      for (i = 1; i <= n; i++) if (!(ord[i] in seen)) {
        printf "%-29s%-8s%s\n", ord[i], 1, want[ord[i]]; print ord[i] ": none → " want[ord[i]] > chg }
      inh = 0; intab = 0; print; next }
    inh && $0 !~ /^[ \t]*(#|$)/ {
      seen[$1] = 1
      if (($1 in want) && $3 != want[$1]) {
        l = $0; sub(/[0-9]+[ \t]*$/, want[$1], l); print $1 ": " $3 " → " want[$1] > chg; print l; next } }
    { print }' FS='\t' "$_uf_c" FS=' ' "$_uf_f" > "$_uf_n" || { rm -f "$_uf_n" "$_uf_x"; die2 "cannot rewrite the table"; }
  if [ ! -s "$_uf_x" ]; then rm -f "$_uf_n" "$_uf_x"; echo "run_all: floors already match the last run"; exit 0; fi
  cat "$_uf_x"; rm -f "$_uf_x"
  mv "$_uf_n" "$_uf_f" || die2 "cannot replace $_uf_f"
  exit 0
}
case "${1:-}" in
  --update-floors) [ $# = 1 ] || die2 "usage: sh tests/run_all.sh [--update-floors]"; update_floors ;;
  '') ;;
  *) die2 "usage: sh tests/run_all.sh [--update-floors]" ;;
esac

[ -n "${TEST_JOBS:-}" ] || { TEST_JOBS=$(( $(ncpu) - 2 )); [ "$TEST_JOBS" -ge 1 ] || TEST_JOBS=1; }
posint "$TEST_JOBS" || die2 "TEST_JOBS must be a positive integer, got '$TEST_JOBS'"
posint "$TIMEOUT" || die2 "TEST_JOB_TIMEOUT must be a positive integer, got '$TIMEOUT'"
posint "$TEST_SLOWEST" || die2 "TEST_SLOWEST must be a positive integer, got '$TEST_SLOWEST'"
command -v "$TEST_SH" >/dev/null 2>&1 || die2 "TEST_SH '$TEST_SH' not found"
[ "$TEST_JOBS" = 1 ] || command -v perl >/dev/null 2>&1 \
  || die2 "perl is required for parallel mode (TEST_JOBS=1 runs without it)"

TABLE="$(table | awk '/^[[:space:]]*(#|$)/ { next }
  NF != 3 || $2 !~ /^[1-9][0-9]*$/ || $3 !~ /^[0-9]+$/ { print "BAD row " NR ": " $0; next }
  seen[$1]++ { print "BAD row " NR ": duplicate row for " $1; next }
  { print $1, $2, $3 }')"
case "$TABLE" in *"BAD row"*) die2 "table $(printf '%s\n' "$TABLE" | grep '^BAD' | head -n 1 | sed 's/^BAD //')" ;; esac
for _s in $(printf '%s\n' "$TABLE" | awk '{ print $1 }'); do
  [ -f "$SDIR/$_s.sh" ] || die2 "table names a missing suite: $_s"
done
row_of() { printf '%s\n' "$TABLE" | awk -v s="$1" -v c="$2" '$1 == s { print $c; f = 1 } END { if (!f) print 1 }'; }

ALL=""; for _f in "$SDIR"/*_test.sh; do [ -f "$_f" ] && ALL="$ALL $(basename "$_f" .sh)"; done
PARTIAL=0; SEL="$ALL"
if [ -n "${TEST_SUITES:-}" ]; then
  PARTIAL=1; _want=""
  for _s in $TEST_SUITES; do
    _s="${_s%.sh}"; _s="${_s%_test}_test"
    [ -f "$SDIR/$_s.sh" ] || die2 "unknown suite: $_s"
    _want="$_want $_s"
  done
  SEL=""; for _s in $ALL; do in_list "$_s" "$_want" && SEL="$SEL $_s"; done
fi
ORDER=""; for _s in $(printf '%s\n' "$TABLE" | awk '{ print $1 }'); do in_list "$_s" "$SEL" && ORDER="$ORDER $_s"; done
NOROW=""; for _s in $SEL; do in_list "$_s" "$ORDER" || { ORDER="$ORDER $_s"; NOROW="$NOROW $_s"; }; done

# The heavy-suite lock (header): full runs only. A signal while waiting or before the job
# traps below exits through the EXIT trap, which releases a held lock.
LOCK=""; LOCK_HELD=0; LOCK_POLL="${RUN_ALL_LOCK_POLL:-5}"; LOCK_NOTE="${RUN_ALL_LOCK_NOTE:-300}"
case "$LOCK_POLL" in ''|*[!0-9.]*|.*|*.|*.*.*) die2 "RUN_ALL_LOCK_POLL must be a positive number, got '$LOCK_POLL'" ;; esac
case "$LOCK_POLL" in *[1-9]*) ;; *) die2 "RUN_ALL_LOCK_POLL must be a positive number, got '$LOCK_POLL'" ;; esac
posint "$LOCK_NOTE" || die2 "RUN_ALL_LOCK_NOTE must be a positive integer, got '$LOCK_NOTE'"
if [ "$PARTIAL" = 0 ] && [ -z "${TEST_NO_LOCK:-}" ] && [ -z "${RUN_ALL_TABLE:-}" ] && [ -z "${RUN_ALL_SUITES_DIR:-}" ]; then
  _lk_c="$(git -C "$SELF_DIR" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  if [ -n "$_lk_c" ] && [ -d "$_lk_c" ]; then
    LOCK="$_lk_c/heavy-suite.lock"
    HOST="$(hostname -s 2>/dev/null)"; [ -n "$HOST" ] || HOST="$(uname -n)"
    _lk_top="$(git -C "$SELF_DIR" rev-parse --show-toplevel 2>/dev/null)"
    LOCK_LABEL="${TEST_LOCK_LABEL:-${USER:-$(id -un)}@$(basename "${_lk_top:-$SELF_DIR}")}"
    trap 'lk_release' EXIT
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    lk_acquire
  else
    echo "run_all: not in a git work tree — running without the heavy-suite lock"
  fi
fi
TEST_NO_LOCK=1; export TEST_NO_LOCK

if [ -n "${TEST_LOG_DIR:-}" ]; then
  mkdir -p "$TEST_LOG_DIR" 2>/dev/null && LOGDIR="$(cd "$TEST_LOG_DIR" && pwd -P)" \
    || die2 "cannot create TEST_LOG_DIR $TEST_LOG_DIR"
  OWN_LOG=0
else
  LOGDIR="$(mktemp -d "${TMPDIR:-/tmp}/run_all.XXXXXX" 2>/dev/null)" && LOGDIR="$(cd "$LOGDIR" && pwd -P)" \
    || die2 "cannot create a log dir"
  OWN_LOG=1
fi
: > "$LOGDIR/timing.tsv"; : > "$LOGDIR/summary.tsv"; : > "$LOGDIR/floors.tsv"
for _s in $ORDER; do
  if in_list "$_s" "$NOROW"; then printf '%s\t-\n' "$_s"; else printf '%s\t%s\n' "$_s" "$(row_of "$_s" 3)"; fi
done >> "$LOGDIR/floors.tsv"
[ "$PARTIAL" = 0 ] || for _s in $NOROW; do echo "run_all: $_s has no table row: one job, no floor check"; done
# The counts file (header): this run's floor counts, keyed to HEAD and the work tree's content.
COUNTS=""; RUN_HEAD=-; RUN_TREE=-
if [ -z "${RUN_ALL_TABLE:-}" ] && [ -z "${RUN_ALL_SUITES_DIR:-}" ] && [ -z "${TESTS_ONLY:-}" ] && COUNTS="$(counts_path)"; then
  RUN_TREE="$(tree_id)"; RUN_HEAD="$(git -C "$SELF_DIR" rev-parse -q --verify HEAD 2>/dev/null)" || RUN_HEAD=-
  [ "$RUN_TREE" != - ] || { COUNTS=""; echo "run_all: cannot read the work tree — no counts file"; }
fi
write_counts() {
  { printf '# run-all-counts v1 head=%s tree=%s sh=%s\n' "$RUN_HEAD" "$RUN_TREE" "$TEST_SH"
    sort "$LOGDIR/counts.body"; } > "$COUNTS.$$" && mv "$COUNTS.$$" "$COUNTS" || rm -f "$COUNTS.$$"
}

LIVE=""; QUEUE=""; RED=0; XSECS=0; SUITE_RED=""; T_START=$(date +%s)
# RUNID tags this run's rc files (line 2), so an rc left by an earlier run into a reused
# TEST_LOG_DIR, or written late by a straggler of one, is never read as a job's status.
RUNID="$$.$T_START"; LAUNCHING=""; LAUNCH_PREV=""
# Set $! before any launch: under set -u it is unbound until the first background job, and
# launch and on_signal compare it to tell whether a job had been started.
: & wait "$!"
PERL_LAUNCH='$SIG{INT}=$SIG{QUIT}="DEFAULT"; POSIX::setsid() or die "setsid: $!\n"; exec @ARGV or die "exec: $!\n"'
alive() { kill -0 "$1" 2>/dev/null || return 1; case "$(ps -o stat= -p "$1" 2>/dev/null)" in Z*|'') return 1 ;; esac; }
count() { echo $#; }
# rc_ok DIR — DIR/rc exists and this run wrote it. rc_of DIR — its status, else nothing.
rc_ok() { [ -f "$1/rc" ] && [ "$(sed -n 2p "$1/rc" 2>/dev/null)" = "$RUNID" ]; }
rc_of() { rc_ok "$1" && sed -n 1p "$1/rc"; }
# rx PATH — PATH as an extended regex that matches only itself (for pgrep/pkill -f).
rx() { printf '%s\n' "$1" | sed 's/[]\\.*^$+?(){}|[]/\\&/g'; }
# sweep JOB — TERM, then KILL, every process whose argv names the job's dir: what left the
# job's group (own_group, setsid) under its TMPDIR (D4). Waits up to 1 s after each signal.
sweep() {
  _sp="$(rx "$LOGDIR/$1/")"
  pgrep -f "$_sp" >/dev/null 2>&1 || return 0
  for _sig in TERM KILL; do
    pkill -"$_sig" -f "$_sp" 2>/dev/null; _sw=0
    while pgrep -f "$_sp" >/dev/null 2>&1 && [ "$_sw" -lt 10 ]; do sleep 0.1; _sw=$((_sw + 1)); done
  done
}
# drop JOB — remove JOB from LIVE.
drop() { _dl=""; for _x in $LIVE; do [ "$_x" = "$1" ] || _dl="$_dl $_x"; done; LIVE="$_dl"; }
# JOB_SH: the job wrapper. rc is written to a temp name and renamed (never read half-written);
# line 1 is the status, line 2 this run's RUNID.
JOB_SH='"$TEST_SH" "$1" > "$2" 2>&1 < /dev/null; _r=$?; printf "%s\n%s\n" "$_r" "$4" > "$3.tmp" && mv "$3.tmp" "$3"'

# launch JOB SUITE PHASE SHARD PART — one parallel job: own session and group, own TMPDIR.
# The job dir starts empty: nothing of a previous run into the same TEST_LOG_DIR survives.
launch() {
  _d="$LOGDIR/$1"; rm -rf "$_d"; mkdir -p "$_d/tmp"
  printf '%s %s\n' "$2" "$5" > "$_d/meta"; date +%s > "$_d/t0"
  LAUNCH_PREV="$!"; LAUNCHING="$1"
  env TMPDIR="$_d/tmp" TEST_TIMING_LOG="$LOGDIR/timing.tsv" TEST_PHASE="$3" TEST_SHARD="$4" TEST_SH="$TEST_SH" \
    perl -MPOSIX -e "$PERL_LAUNCH" \
    sh -c "$JOB_SH" _ "$SDIR/$2.sh" "$_d/log" "$_d/rc" "$RUNID" &
  printf '%s\n' "$!" > "$_d/pid"
  LIVE="$LIVE $1"; LAUNCHING=""
}
# left_ps PGID JOB — "pid ppid elapsed command" of each process in the job's group or naming
# its dir, so the note names what a job left behind.
# The dir goes in through the environment: on awk's own command line it would match itself.
left_ps() {
  ps -A -o pid=,ppid=,pgid=,etime=,args= 2>/dev/null \
    | LP_DIR="$LOGDIR/$2/" awk -v g="$1" -v me="$$" '$1 != me && ($3 == g || index($0, ENVIRON["LP_DIR"])) { $3 = ""; sub(/  /, " "); print }'
}
# reap PID JOB — the job has ended: wait for it, then KILL what it left behind, in its group
# or escaped from it, so nothing of a finished job runs on into the exclusive phase or past
# run_all (R4.5). Leftovers are noted in the job's log, each named, not made red.
reap() {
  wait "$1" 2>/dev/null; _left=0; _lps=""
  if kill -0 "-$1" 2>/dev/null || pgrep -f "$(rx "$LOGDIR/$2/")" >/dev/null 2>&1; then _lps="$(left_ps "$1" "$2")"; fi
  if kill -0 "-$1" 2>/dev/null; then _left=1; kill -KILL "-$1" 2>/dev/null; fi
  if pgrep -f "$(rx "$LOGDIR/$2/")" >/dev/null 2>&1; then _left=1; sweep "$2"; fi
  [ "$_left" = 0 ] || { printf '\nrun_all: %s left processes running after it ended; killed them\n' "$2"
    [ -z "$_lps" ] || printf '%s\n' "$_lps" | sed 's/^ */  left: /'; } >> "$LOGDIR/$2/log"
}
# finish JOB REASON [quiet] — one summary row; print the job's block unless quiet.
# A job is finished once (the done marker), even if a signal lands mid-pool.
finish() {
  _d="$LOGDIR/$1"; _why="$2"; read -r _s _pt < "$_d/meta"
  [ ! -f "$_d/done" ] || return 0
  _secs=$(( $(date +%s) - $(cat "$_d/t0") ))
  _rc="$(rc_of "$_d")"
  _sum="$(grep -E '^[0-9]+ assertions, [0-9]+ failed$' "$_d/log" 2>/dev/null | tail -n 1)"
  _a="${_sum%% *}"; _f="$(printf '%s\n' "$_sum" | sed -n 's/^.* assertions, \([0-9]*\) failed$/\1/p')"
  _nt="$(awk -F'\t' -v s="$_s" -v p="$_pt" '$1 == "T" && $2 == s && $3 == p { n++ } END { print n + 0 }' "$LOGDIR/timing.tsv")"
  if [ -z "$_why" ]; then
    if [ -z "$_rc" ]; then _why="no status"
    elif [ -z "$_sum" ]; then _why="no summary line"
    elif [ "$_f" != 0 ]; then _why="$_f failed"
    elif [ "$_rc" != 0 ]; then _why="exit $_rc"
    fi
  fi
  if [ -z "$_why" ]; then _v=green; else _v="red: $_why"; RED=1; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$_s" "$_pt" "$_secs" "$_nt" "${_a:-0}" "${_f:-0}" "$_v" >> "$LOGDIR/summary.tsv"
  : > "$_d/done"
  [ "${3:-}" = quiet ] || { printf '\n=== %s [%s] %s s ===\n' "$_s" "$_pt" "$_secs"; cat "$_d/log"; }
}
# stop_group PID JOB — TERM the job's group, KILL it after 5 s, then sweep what escaped it (D4).
stop_group() {
  kill -TERM "-$1" 2>/dev/null; _sg=0
  while kill -0 "-$1" 2>/dev/null && [ "$_sg" -lt 25 ]; do sleep 0.2; _sg=$((_sg + 1)); done
  kill -KILL "-$1" 2>/dev/null
  sweep "$2"
}
# pool MAX — run the QUEUE words "job|suite|phase|shard|part" with at most MAX jobs live.
pool() {
  _pmax="$1"; _plast=$(date +%s)
  while [ -n "$QUEUE" ] || [ -n "$LIVE" ]; do
    for _j in $LIVE; do
      _d="$LOGDIR/$_j"; _p="$(cat "$_d/pid")"
      if rc_ok "$_d"; then reap "$_p" "$_j"; finish "$_j" ""
      elif ! alive "$_p"; then
        reap "$_p" "$_j"
        if rc_ok "$_d"; then finish "$_j" ""; else finish "$_j" "no status"; fi
      elif [ $(( $(date +%s) - $(cat "$_d/t0") )) -ge "$TIMEOUT" ]; then
        stop_group "$_p" "$_j"; wait "$_p" 2>/dev/null; finish "$_j" "timed out after $TIMEOUT s"
      else continue; fi
      drop "$_j"
    done
    while [ -n "$QUEUE" ] && [ "$(count $LIVE)" -lt "$_pmax" ]; do
      set -- $QUEUE; _q="$1"; shift; QUEUE="$*"
      _oifs="$IFS"; IFS='|'; set -- $_q; IFS="$_oifs"
      launch "$1" "$2" "$3" "$4" "$5"
    done
    if [ $(( $(date +%s) - _plast )) -ge 60 ]; then
      printf 'run_all: still running:%s\n' "$LIVE" >&2; _plast=$(date +%s)
    fi
    if [ -n "$QUEUE" ] || [ -n "$LIVE" ]; then sleep 0.2; fi
  done
}
parallel_mode() {
  for _s in $ORDER; do
    _n="$(row_of "$_s" 2)"
    if [ "$_n" -gt 1 ]; then
      _k=1; while [ "$_k" -le "$_n" ]; do
        QUEUE="$QUEUE $_s.p${_k}of$_n|$_s|parallel|$_k/$_n|p${_k}of$_n"; _k=$((_k + 1)); done
    else QUEUE="$QUEUE $_s.p1of1|$_s|parallel||p1of1"; fi
  done
  pool "$TEST_JOBS"
  _x0=$(date +%s)
  for _s in $ORDER; do
    if grep -q "^TESTS_EXCLUSIVE=[\"']*[^\"' ]" "$SDIR/$_s.sh"; then QUEUE="$QUEUE $_s.x|$_s|exclusive||x"; fi
  done
  pool 1
  XSECS=$(( $(date +%s) - _x0 ))
}
serial_mode() {
  for _s in $SEL; do
    _d="$LOGDIR/$_s"; rm -rf "$_d"; mkdir -p "$_d"; date +%s > "$_d/t0"; printf '%s all\n' "$_s" > "$_d/meta"
    printf '\n=== %s ===\n' "$_s.sh"
    { TEST_TIMING_LOG="$LOGDIR/timing.tsv" "$TEST_SH" "$SDIR/$_s.sh"; printf '%s\n%s\n' "$?" "$RUNID" > "$_d/rc"; } 2>&1 | tee "$_d/log"
    finish "$_s" "" quiet
  done
}
# checks — one line per red suite: no L row, differing listed counts, a test not run exactly
# once (finals once per partition), a floor count that differs from the table's floor, or (full
# runs) no table row. Writes counts.body: suite, floor count, ok|red (red: a job not green or a
# check other than the floor's).
checks() {
  : > "$LOGDIR/counts.body"
  awk -F'\t' -v partial="$PARTIAL" -v cf="$LOGDIR/counts.body" '
    FILENAME ~ /floors\.tsv$/ { floor[$1] = $2; next }
    FILENAME ~ /summary\.tsv$/ { ran[$1] = 1; if ($7 != "green") bad[$1] = 1; next }
    $1 == "L" { if (($2 in nl) && listed[$2] != $4) diff[$2] = 1
                nl[$2]++; listed[$2] = $4; fin[$2] = $5; next }
    $1 == "T" { k = $2 SUBSEP $4; cnt[k]++; name[k] = $5
                if (!(k in ta) || $7 + 0 > ta[k]) ta[k] = $7 + 0; next }
    END {
      for (s in ran) {
        n = 0
        if (!(s in nl)) { print s ": no run_tests row"; bad[s] = 1 }
        else {
          if (s in diff) { print s ": listed counts differ across partitions"; bad[s] = 1 }
          split("", isf)
          if (fin[s] != "-") { m = split(fin[s], fa, ","); for (i = 1; i <= m; i++) isf[fa[i]] = 1 }
          for (i = 1; i <= listed[s]; i++) {
            k = s SUBSEP i; want = (i in isf) ? nl[s] : 1; got = cnt[k] + 0; n += ta[k] + 0
            if (got == 0) { print s ": test " i " never ran"; bad[s] = 1 }
            else if (got != want) { print s ": test " i " (" name[k] ") ran " got " times"; bad[s] = 1 }
          }
        }
        if (floor[s] == "-") { if (partial == 0) print s ": no floors row — run --update-floors" }
        else if (n != floor[s] + 0) print s ": " n " assertions, floor " floor[s] " (floors are exact — run sh tests/run_all.sh --update-floors after a deliberate change)"
        printf "%s\t%d\t%s\n", s, n, ((s in bad) ? "red" : "ok") > cf
      }
    }' "$LOGDIR/floors.tsv" "$LOGDIR/summary.tsv" "$LOGDIR/timing.tsv" | sort
}
summary() {
  printf '\n=== summary%s ===\n' "${1:+ ($1)}"
  awk -F'\t' '{ printf "%-30s %-8s %6s s %5s tests %6s assertions %4s failed  %s\n", $1, $2, $3, $4, $5, $6, $7 }' "$LOGDIR/summary.tsv"
  [ -z "$SUITE_RED" ] || printf '%s\n' "$SUITE_RED" | sed 's/^/RED /'
  awk -F'\t' -v w=$(( $(date +%s) - T_START )) -v x="$XSECS" '
    { s[$1] = 1; j++; a += $5; f += $6 }
    END { n = 0; for (k in s) n++
          printf "total: %s s wall, %d suites, %d jobs, %d assertions, %d failed, exclusive phase %s s\n", w, n, j, a, f, x }' "$LOGDIR/summary.tsv"
  printf 'slowest %s tests:\n' "$TEST_SLOWEST"
  awk -F'\t' '$1 == "T" { printf "%s\t%s\t%s\t%s\n", $6, $2, $3, $5 }' "$LOGDIR/timing.tsv" \
    | sort -t "$(printf '\t')" -k1,1nr | head -n "$TEST_SLOWEST" \
    | awk -F'\t' '{ printf "  %5s s  %s [%s] %s\n", $1, $2, $3, $4 }'
}
# on_signal N NAME — forward to every live job's group, wait 10 s, KILL, sweep each job's dir.
on_signal() {
  trap '' INT TERM HUP
  for _j in $LIVE; do [ ! -f "$LOGDIR/$_j/done" ] || drop "$_j"; done
  # A signal between launch's `&` and its LIVE update: the job is $! (it differs from the
  # last background pid before the launch only once the job was started). It may not have
  # reached its setsid yet, so it also gets a pid KILL below (it is unreaped: no pid reuse).
  _late=""
  if [ -n "$LAUNCHING" ] && ! in_list "$LAUNCHING" "$LIVE" && [ "$!" != "$LAUNCH_PREV" ]; then
    printf '%s\n' "$!" > "$LOGDIR/$LAUNCHING/pid"; LIVE="$LIVE $LAUNCHING"; _late="$!"
  fi
  for _j in $LIVE; do kill -"$2" "-$(cat "$LOGDIR/$_j/pid")" 2>/dev/null; done
  _w=0
  while [ "$_w" -lt 50 ]; do
    _any=0
    for _j in $LIVE; do kill -0 "-$(cat "$LOGDIR/$_j/pid")" 2>/dev/null && _any=1; done
    [ "$_any" = 1 ] || break
    sleep 0.2; _w=$((_w + 1))
  done
  for _j in $LIVE; do kill -KILL "-$(cat "$LOGDIR/$_j/pid")" 2>/dev/null; done
  [ -z "$_late" ] || kill -KILL "$_late" 2>/dev/null
  for _j in $LIVE; do sweep "$_j"; done
  for _j in $LIVE; do wait "$(cat "$LOGDIR/$_j/pid")" 2>/dev/null; finish "$_j" interrupted; done
  summary interrupted
  printf 'run_all: interrupted — logs kept in %s\n' "$LOGDIR" >&2
  exit $(( 128 + $1 ))
}
trap 'on_signal 2 INT' INT; trap 'on_signal 15 TERM' TERM; trap 'on_signal 1 HUP' HUP

if [ "$TEST_JOBS" = 1 ]; then serial_mode; else parallel_mode; fi
if [ -n "${TESTS_ONLY:-}" ]; then
  echo "run_all: TESTS_ONLY is set — suite checks skipped (a partial run is not a gate)"
else
  SUITE_RED="$(checks)"; [ -z "$SUITE_RED" ] || RED=1
  [ -z "$COUNTS" ] || write_counts
fi
summary
[ "$PARTIAL" = 0 ] || echo "run_all: partial run (TEST_SUITES) — not the merge gate"
if [ "$RED" = 0 ]; then [ "$OWN_LOG" = 0 ] || rm -rf "$LOGDIR"; exit 0; fi
echo "run_all: logs kept in $LOGDIR"
exit 1
