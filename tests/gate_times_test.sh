#!/bin/sh
# Suite for studio-gate's gate.times records (#71 R6, D9): the row
# `<epoch> <who> <seconds> <rc> <wait s> <lane> <class> <unit|-> <key>` (the
# command's key, #130; an old 8-field row has none), the 14-day / 50-per-who-and-key /
# 20000-line retention, the rewrite under the reclaim mutex with its unlocked
# fallback, and the per-command learned cap. Offline; temp git repos.
# Test-only knob set here: STUDIO_GATE_POLL_SECONDS (production 1), in
# test_gate_times_concurrent_no_loss only.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
unset STUDIO_START_DIR STUDIO_GATE_HELD STUDIO_GATE_LANE STUDIO_GATE_DEMOTE STUDIO_UNIT_TAG \
      STUDIO_GATE_MINUTES STUDIO_GATE_SECONDS STUDIO_GATE_POLL_SECONDS
BIN="$REPO_ROOT/studios/game-dev/bin"
GATE="$BIN/studio-gate"
mk_tmp gate_times_test
trap 'rm_tmp "$TMP"' EXIT

gate_proj() { GP="$TMP/gate-$1"; mkdir -p "$GP"; ( cd "$GP" && git init -q -b main && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && sh "$BIN/studio-state" init ) >/dev/null 2>&1; }
# wait_file FILE [PATTERN] — event wait (ceiling 30 s) for FILE, or for PATTERN in it.
wait_file() {
  _wf_i=0
  while [ "$_wf_i" -lt 300 ]; do
    if [ -z "${2:-}" ]; then [ -e "$1" ] && return 0; else grep -q -- "$2" "$1" 2>/dev/null && return 0; fi
    sleep 0.1; _wf_i=$((_wf_i + 1))
  done
  return 1
}
# key WT WORD… — gate_cmd_key in a fresh sh that sources gate-times.sh (#130).
key() { sh -c '. "$1/gate-times.sh"; shift; gate_cmd_key "$@"' sh "$BIN" "$@"; }
# who_rows FILE WHO — every row (any field count) whose who is WHO.
who_rows() { awk -v w="$2" '$2 == w { n++ } END { print n + 0 }' "$1" 2>/dev/null; }

test_gt_rows_rejects_wrong_rc() {
  F="$TMP/gtr.times"
  printf '1 t 2 1 0 main exclusive -\n' > "$F"
  assert_eq 0 "$(gt_rows "$F" t 0)" "an rc-1 row is not an rc-0 row"
  assert_eq 1 "$(gt_rows "$F" t 1)" "the rc-1 row counts as rc 1"
  printf '1 t 2 0\n' > "$F"
  assert_eq 0 "$(gt_rows "$F" t 0)" "a 4-field row is not an 8-field row"
  printf '1 t 2 124 0 main exclusive -\n' > "$F"
  assert_eq 1 "$(gt_rows "$F" t 124)" "a planted 124 row is seen (the no-124 check can fail)"
}

test_gate_times_row_shape() {
  gate_proj shape
  F="$GP/.studio/gate.times"
  ( cd "$GP" && STUDIO_UNIT_TAG=u1 sh "$GATE" w -- true ) >/dev/null 2>&1
  _r="$(gt_row "$F" w)"
  assert_eq 1 "$(printf '%s\n' "$_r" | grep -cE '^[0-9]+ w [0-9]+ 0 [0-9]+ main exclusive u1 k[0-9]+$')" "a 9-field row with wait, lane, class, unit and key ($_r)"
  assert_eq "$(key "$GP" true)" "$(printf '%s\n' "$_r" | awk '{ print $9 }')" "field 9 is the command's key"
  ( cd "$GP" && sh "$GATE" n -- true ) >/dev/null 2>&1
  _r="$(gt_row "$F" n)"
  assert_eq 1 "$(printf '%s\n' "$_r" | grep -cE '^[0-9]+ n [0-9]+ 0 [0-9]+ main exclusive - k[0-9]+$')" "with no unit tag field 8 is - ($_r)"
}

test_gate_times_wait_recorded() {
  gate_proj wait
  F="$GP/.studio/gate.times"
  rm -f "$TMP/h.up" "$TMP/h.go" "$TMP/w.err"
  ( cd "$GP" && sh "$GATE" h -- sh -c "touch '$TMP/h.up'; while [ ! -f '$TMP/h.go' ]; do sleep 0.1; done" ) >/dev/null 2>&1 &
  _h=$!
  wait_file "$TMP/h.up"
  assert_file "$TMP/h.up" "the holder runs inside 30 s"
  ( cd "$GP" && sh "$GATE" w -- true ) >/dev/null 2> "$TMP/w.err" &
  _w=$!
  wait_file "$TMP/w.err" 'gate: waiting'
  assert_contains "$TMP/w.err" '^gate: waiting for h ' "the waiter queues behind the holder"
  sleep 3
  touch "$TMP/h.go"
  wait "$_h"; wait "$_w"
  _ww="$(gt_row "$F" w | awk '{ print $5 }')"; _hw="$(gt_row "$F" h | awk '{ print $5 }')"
  assert_eq 1 "$([ "${_ww:-0}" -ge 3 ] && echo 1 || echo 0)" "the waiter's row records its wait of 3 s or more ($_ww)"
  # Final review I2c: one uncontended admission can pass 1 s under the full
  # gate's load, so the holder's wait is bounded by the waiter's, not by 0 or 1.
  assert_eq 1 "$([ "${_hw:-99}" -lt "${_ww:-0}" ] && echo 1 || echo 0)" "the holder's row records less wait than the waiter's ($_hw < $_ww)"
}

test_gate_times_keeps_4_field_rows() {
  gate_proj four
  F="$GP/.studio/gate.times"
  printf '5 old 3 0\n6 studio-test 9 0\n' > "$F"
  ( cd "$GP" && sh "$GATE" w -- true ) >/dev/null 2>&1
  assert_eq 1 "$(grep -cxF '5 old 3 0' "$F")" "a 4-field row is kept byte for byte"
  assert_eq 1 "$(grep -cxF '6 studio-test 9 0' "$F")" "a 4-field studio-test row is kept byte for byte"
  assert_eq 1 "$(gt_rows "$F" w 0)" "the run's 8-field row is appended"
}

test_gate_times_14_day_retention() {
  gate_proj ret
  F="$GP/.studio/gate.times"
  _now="$(date +%s)"; _k="$(key "$GP" true)"
  awk -v t="$((_now - 86400))" -v k="$_k" 'BEGIN { for (i = 1; i <= 60; i++) print t " w 1 0 0 main exclusive - " k }' > "$F"
  ( cd "$GP" && sh "$GATE" w -- true ) >/dev/null 2>&1
  assert_eq 61 "$(who_rows "$F" w)" "rows younger than 14 days are all kept, past 50 per who and command"
  awk -v t="$((_now - 15 * 86400))" -v k="$_k" 'BEGIN { for (i = 1; i <= 60; i++) print t " w 1 0 0 main exclusive - " k }' > "$F"
  ( cd "$GP" && sh "$GATE" w -- true ) >/dev/null 2>&1
  assert_eq 50 "$(who_rows "$F" w)" "past 14 days only the newest 50 per who and command are kept"
}
# #130: retention counts each command (who and key) on its own, so a rare long command keeps its
# history beside 50 quick probes of the same tool; old keyless rows are one group per who.
test_gate_times_retention_per_key() {
  gate_proj rpk
  F="$GP/.studio/gate.times"
  _now="$(date +%s)"; _old=$((_now - 15 * 86400))
  awk -v t="$_old" 'BEGIN { for (i = 1; i <= 3; i++) print t " godot 2100 0 0 main exclusive - k111"
                            for (i = 1; i <= 60; i++) print t " godot 8 0 0 main exclusive - k222"
                            for (i = 1; i <= 55; i++) print t " godot 8 0 0 main exclusive -" }' > "$F"
  ( cd "$GP" && sh "$GATE" godot -- true ) >/dev/null 2>&1
  assert_eq 3 "$(awk '$9 == "k111" { n++ } END { print n + 0 }' "$F")" "the long command's 3 old rows outlive 60 newer probes"
  assert_eq 50 "$(awk '$9 == "k222" { n++ } END { print n + 0 }' "$F")" "the probe keeps its newest 50"
  assert_eq 50 "$(awk 'NF == 8 { n++ } END { print n + 0 }' "$F")" "old keyless rows keep their newest 50 as one group"
  assert_eq 104 "$(who_rows "$F" godot)" "3 + 50 + 50 + the new run's row"
}

test_gate_times_line_cap() {
  gate_proj cap
  F="$GP/.studio/gate.times"
  _now="$(date +%s)"
  awk -v t="$((_now - 60))" 'BEGIN { for (i = 1; i <= 20010; i++) print t " x" i " 1 0 0 main exclusive -" }' > "$F"
  ( cd "$GP" && sh "$GATE" w -- true ) >/dev/null 2>&1
  assert_eq 20000 "$(wc -l < "$F" | tr -d ' ')" "the file keeps at most 20000 lines"
  assert_eq 1 "$(tail -n 1 "$F" | grep -cE '^[0-9]+ w [0-9]+ 0 [0-9]+ main exclusive - k[0-9]+$')" "the run's row is the last line"
}

# A serialization sanity check (preflight F7): ten exclusive gates append while
# each holds the one lock, so this does not prove the mutex; T7's
# test_lanes_rows_no_loss_two_lanes does, with two lanes appending at once.
test_gate_times_concurrent_no_loss() {
  gate_proj conc
  F="$GP/.studio/gate.times"
  for _i in 1 2 3 4 5 6 7 8 9 10; do
    ( cd "$GP" && STUDIO_GATE_POLL_SECONDS=0.1 sh "$GATE" "w$_i" -- true ) >/dev/null 2>&1 &
  done
  wait
  assert_eq 10 "$(awk 'NF == 9 && $2 ~ /^w[0-9]+$/ { n++ } END { print n + 0 }' "$F")" "every one of ten gates leaves its row"
}

# Preflight C1: the foreign mutex owner is planted from inside the gated
# command (after the lock is taken), so only the gate.times rewrite meets it.
test_gate_times_mutex_fallback() {
  gate_proj mfb
  F="$GP/.studio/gate.times"
  sleep 60 & _sp=$!
  _t0="$(date +%s)"; _st=0
  ( cd "$GP" && sh "$GATE" w -- sh -c "ln -s $_sp '$GP/.studio/gate.lock.mutex'" ) >/dev/null 2>&1 || _st=$?
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 0 "$_st" "the gate exits with the command's status"
  assert_eq 1 "$([ "$_el" -lt 15 ] && echo 1 || echo 0)" "a held mutex falls back to the unlocked rewrite inside 15 s ($_el s)"
  assert_eq 1 "$(gt_rows "$F" w 0)" "the row is written without the mutex"
  assert_eq "$_sp" "$(readlink "$GP/.studio/gate.lock.mutex" 2>/dev/null)" "the live owner's mutex is left untouched"
  rm -f "$GP/.studio/gate.lock.mutex"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
}

# ---- gate_times_holds / gate_learned_cap (overnight throughput, Task 5) ----
# lcap_rows FILE WHO LANE RC SECS… — one 8-field row per SECS.
lcap_rows() {
  _lr_f="$1"; _lr_w="$2"; _lr_l="$3"; _lr_r="$4"; shift 4
  for _lr_s in "$@"; do printf '1000 %s %s %s 0 %s exclusive -\n' "$_lr_w" "$_lr_s" "$_lr_r" "$_lr_l" >> "$_lr_f"; done
}
# cap FILE WHO FACTOR MAXMIN — gate_learned_cap in a fresh sh that sources gate-times.sh.
cap() { sh -c '. "$1/gate-times.sh"; gate_learned_cap "$2" "$3" "$4" "$5"' sh "$BIN" "$1" "$2" "$3" "$4"; }
holds() { sh -c '. "$1/gate-times.sh"; gate_times_holds "$2" "$3"' sh "$BIN" "$1" "$2"; }

test_gate_times_holds_filters_and_orders() {
  F="$TMP/holds.times"; : > "$F"
  lcap_rows "$F" w main 0 11 22
  lcap_rows "$F" w main:demoted 0 33
  lcap_rows "$F" w short 0 44
  lcap_rows "$F" w main 1 55
  lcap_rows "$F" other main 0 66
  printf '1 w 77 0\ngarbage\n\n1 w x 0 0 main exclusive -\n' >> "$F"
  assert_eq "11 22 33" "$(holds "$F" w | tr '\n' ' ' | sed 's/ $//')" "main and main:* rc-0 8-field rows of w, oldest first"
  assert_eq "" "$(holds "$TMP/absent.times" w)" "no file: nothing"
}

test_learned_cap_needs_five_rows() {
  F="$TMP/lc5.times"; : > "$F"
  lcap_rows "$F" w main 0 60 60 60 60
  assert_eq "" "$(cap "$F" w 4 60)" "4 rows print nothing"
  lcap_rows "$F" w main 0 60
  assert_eq "15" "$(cap "$F" w 4 60)" "5 rows print a value"
}

test_learned_cap_median_and_clamp() {
  F="$TMP/lcp.times"; : > "$F"
  lcap_rows "$F" w main 0 60 290 290 60 290
  assert_eq "20" "$(cap "$F" w 4 60)" "4 x median 290 s = 19.3 min, rounded up to 20"
  F="$TMP/lco.times"; : > "$F"
  lcap_rows "$F" w main 0 241 254 293 267 273 277 273 285 282 279 280 269 629 307 268 269
  assert_eq "19" "$(cap "$F" w 4 60)" "phoenix's 16 suites: one 629 s outlier leaves the cap at 4 x median 273 s (p95 would give 42)"
  F="$TMP/lce.times"; : > "$F"
  lcap_rows "$F" w main 0 100 200 300 400 500 600
  assert_eq "20" "$(cap "$F" w 4 60)" "an even count takes the lower middle (the 3rd of 6: 300 s)"
  F="$TMP/lcf.times"; : > "$F"
  lcap_rows "$F" w main 0 30 30 30 30 30
  assert_eq "15" "$(cap "$F" w 4 60)" "the floor is 15 min"
  F="$TMP/lcm.times"; : > "$F"
  lcap_rows "$F" w main 0 1200 1200 1200 1200 1200
  assert_eq "60" "$(cap "$F" w 4 60)" "the ceiling is MAXMIN"
  assert_eq "45" "$(cap "$F" w 4 45)" "a MAXMIN below the floor-or-learned value binds"
  assert_eq "10" "$(cap "$F" w 4 10)" "a MAXMIN below the floor binds"
  F="$TMP/lcn.times"; : > "$F"
  lcap_rows "$F" w main 0 3000 3000 3000 3000 3000
  lcap_rows "$F" w main 0 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60
  assert_eq "15" "$(cap "$F" w 4 60)" "only the newest 50 rows count"
}

test_learned_cap_skips_bad_rows() {
  F="$TMP/lcb.times"; : > "$F"
  lcap_rows "$F" w main 0 60 60 60 60
  printf '1 w 9999 0\n' >> "$F"
  lcap_rows "$F" w short 0 9999
  lcap_rows "$F" w main 1 9999 9999
  printf 'garbage line\n' >> "$F"
  assert_eq "" "$(cap "$F" w 4 60)" "four good rows; the bad ones are skipped, not counted"
  lcap_rows "$F" w main:demoted 0 290
  assert_eq "15" "$(cap "$F" w 4 60)" "a main:<reason> row counts (the 5th row); the rest still do not"
  assert_eq "" "$(cap "$F" nobody 4 60)" "another who has no rows"
}

# #112: the whole-suite median studio-test's early stop reads (and gate_learned_cap is built on).
median() { sh -c '. "$1/gate-times.sh"; gate_median "$2" "$3"' sh "$BIN" "$1" "$2"; }
test_gate_median() {
  F="$TMP/med.times"; : > "$F"
  lcap_rows "$F" w main 0 100 300 200 500
  assert_eq "" "$(median "$F" w)" "4 rows print nothing"
  lcap_rows "$F" w main 0 400
  assert_eq "300 5" "$(median "$F" w)" "the nearest-rank median and the row count"
  lcap_rows "$F" w main 1 9000
  lcap_rows "$F" w short 0 9000
  assert_eq "300 5" "$(median "$F" w)" "an rc-1 row and a short-lane row are skipped"
  F="$TMP/med50.times"; : > "$F"
  _i=1; while [ "$_i" -le 60 ]; do lcap_rows "$F" w main 0 $((_i * 10)); _i=$((_i + 1)); done
  assert_eq "350 50" "$(median "$F" w)" "only the newest 50 rows count (110..600: the 25th is 350)"
  assert_eq "" "$(median "$TMP/absent.times" w)" "no file: nothing"
}

test_learned_cap_factor_zero() {
  F="$TMP/lc0.times"; : > "$F"
  lcap_rows "$F" w main 0 600 600 600 600 600
  assert_eq "" "$(cap "$F" w 0 60)" "factor 0 prints nothing"
  assert_eq "" "$(cap "$F" w 4 0)" "MAXMIN 0 prints nothing"
  assert_eq "" "$(cap "$F" w 4 '')" "MAXMIN empty prints nothing"
  assert_eq "" "$(cap "$F" w x 60)" "a non-numeric factor prints nothing"
}

# ---- the command's key (#130) ----
# Normalised so a run's temp paths, pids and worktree do not make it a new command, while a
# different script or argument stays a different command.
test_gate_cmd_key_normalises() {
  W=/Users/x/proj-lane2
  _a="$(key "$W" Godot --headless --path "$W" --fixed-fps 60 --script res://t/g3/r9_sort_lift.gd -- repel_r2)"
  assert_eq 1 "$(printf '%s\n' "$_a" | grep -cE '^k[0-9]+$')" "a key is k<digits> ($_a)"
  assert_eq "$_a" "$(key /Users/x/proj /Applications/Godot.app/Contents/MacOS/Godot --headless --path /Users/x/proj --fixed-fps 60 --script res://t/g3/r9_sort_lift.gd -- repel_r2)" \
    "another worktree and an absolute Godot binary give the same key"
  assert_eq "$_a" "$(key "$W" Godot --headless --path . --fixed-fps 60 --script res://t/g3/r9_sort_lift.gd -- repel_r2)" "the worktree path is ."
  _o="$(key "$W" Godot --headless --path . --fixed-fps 60 --script res://t/g3/r9_sort_lift.gd -- repel_r1)"
  [ "$_o" != "$_a" ]; assert_eq 0 $? "another argument after -- is another command"
  _o="$(key "$W" Godot --headless --path . --fixed-fps 60 --script res://t/g3/m5_lift.gd -- repel_r2)"
  [ "$_o" != "$_a" ]; assert_eq 0 $? "another script is another command"
  _o="$(key "$W" Godot --headless --path . --fixed-fps 30 --script res://t/g3/r9_sort_lift.gd -- repel_r2)"
  [ "$_o" != "$_a" ]; assert_eq 0 $? "a short number (--fixed-fps 30) stays part of the key"
  _o="$(key /Users/x/proj-lane20 Godot --headless --path /Users/x/proj-lane2 --fixed-fps 60 --script res://t/g3/r9_sort_lift.gd -- repel_r2)"
  [ "$_o" != "$_a" ]; assert_eq 0 $? "a worktree path is replaced only whole (proj-lane20 is not proj-lane2)"
  assert_eq "$(key "$W" sh -c "godot -s a.gd > /tmp/gate.12345.log 2>&1")" "$(key "$W" sh -c "godot -s a.gd > /tmp/gate.67890.log 2>&1")" \
    "a /tmp file inside a sh -c string is one file (its pid is a run of digits)"
  assert_eq "$(key "$W" run --out /private/var/folders/ab/xyz/T/tmp.AbCd/out.json)" "$(key "$W" run --out /var/folders/zz/qq/T/tmp.Q1w2/out.json)" \
    "a /var/folders file (with or without /private) is one file whatever its directory"
  assert_eq "$( TMPDIR=/scratch/me/; export TMPDIR; key "$W" run --out /scratch/me/a1/x.json )" \
    "$( TMPDIR=/scratch/me/; export TMPDIR; key "$W" run --out /scratch/me/b2/x.json )" "a file under \$TMPDIR is one file whatever its directory"
  _o="$(key "$W" run --out build/tmp/x.json)"
  [ "$_o" != "$(key "$W" run --out build/tmp/y.json)" ]; assert_eq 0 $? "a relative path that holds /tmp/ is not a temp path"
  assert_eq "$(key "$W" run --log out.12345.txt)" "$(key "$W" run --log out.99999.txt)" \
    "4 or more digits inside a name (a pid, an epoch) are one"
  assert_eq "$(key "$W" sh /Users/x/.claude/plugins/cache/omega/game-dev/1.2.3/bin/studio-dispatch test)" \
    "$(key "$W" sh /opt/other/bin/studio-dispatch test)" "an absolute path word is its basename (a reinstall keeps the key)"
  assert_eq "$(key "$W" ./tools/m5_lift.sh order)" "$(key "$W" m5_lift.sh order)" "the first word is its basename"
  assert_eq "" "$(key "$W")" "no command: no key"
}
# #133 review: a collision (two commands, one key) is the #130 bug itself, a split (one command,
# two keys) only falls back to the flat cap. So a temp path keeps its file name, a word that is a
# number keeps it, and the worktree root ends at any shell separator.
test_gate_cmd_key_no_collisions() {
  W=/wt/proj
  _a="$(key "$W" godot --headless --script /tmp/probe_a.gd)"
  [ "$_a" != "$(key "$W" godot --headless --script /tmp/board_long.gd)" ]; assert_eq 0 $? "two temp scripts are two commands"
  assert_eq "$_a" "$(key "$W" godot --headless --script /private/tmp/claude-501/x/scratchpad/probe_a.gd)" "one temp script in any temp dir is one command"
  _a="$(key "$W" /tmp/x.sh go)"
  [ "$_a" != "$(key "$W" /tmp/y.sh go)" ]; assert_eq 0 $? "two temp scripts as the first word are two commands"
  assert_eq "$_a" "$(key "$W" /private/tmp/other/x.sh go)" "one temp script as the first word, from another temp dir, is one"
  assert_eq "$(key "$W" sh -c "x > /tmp/a1/out.log; y")" "$(key "$W" sh -c "x > /tmp/b2/out.log; y")" "a temp path ends at ;"
  _a="$(key "$W" godot --quit-after 3000 -s a.gd)"
  [ "$_a" != "$(key "$W" godot --quit-after 300000 -s a.gd)" ]; assert_eq 0 $? "a word that is a number keeps it (3000 is not 300000)"
  _a="$(key "$W" godot --quit-after=3000 -s a.gd)"
  [ "$_a" != "$(key "$W" godot --quit-after=300000 -s a.gd)" ]; assert_eq 0 $? "so does a number after ="
  _a="$(key "$W" sh -c "godot --quit-after 3000 -s a.gd")"
  [ "$_a" != "$(key "$W" sh -c "godot --quit-after 300000 -s a.gd")" ]; assert_eq 0 $? "and a number word inside a sh -c string"
  assert_eq "$(key "$W" sh -c "cd /wt/proj; godot -s a.gd")" "$(key "$W" sh -c "cd .; godot -s a.gd")" "the worktree root ends at ;"
  assert_eq "$(key "$W" env PATH=/wt/proj:/usr/bin x)" "$(key "$W" env PATH=.:/usr/bin x)" "and at :"
  assert_eq "$(key "$W" sh -c "(cd /wt/proj) && x")" "$(key "$W" sh -c "(cd .) && x")" "and at )"
  assert_eq "$(key "$W" sh -c "cd /wt/proj&& x|y")" "$(key "$W" sh -c "cd .&& x|y")" "and at &"
  assert_eq "$(key "$W" sh -c "cd /wt/proj|x")" "$(key "$W" sh -c "cd .|x")" "and at |"
  assert_eq "$(key "$W" run a,/wt/proj,b)" "$(key "$W" run a,.,b)" "and at ,"
}
test_gate_key_verb() {
  gate_proj kv
  _k="$( cd "$GP" && sh "$GATE" --key -- Godot --path "$GP" --script res://a.gd )"
  assert_eq "$(key "$GP" Godot --path . --script res://a.gd)" "$_k" "studio-gate --key prints the key a run from here gets"
  _st=0; ( cd "$GP" && sh "$GATE" --key ) >/dev/null 2>&1 || _st=$?
  assert_eq 2 "$_st" "--key with no command is usage"
  assert_missing "$GP/.studio/gate.times" "--key runs nothing and writes no row"
}
# lkey_rows FILE WHO KEY SECS… — one 9-field main-lane rc-0 row of WHO with KEY per SECS.
lkey_rows() {
  _lk_f="$1"; _lk_w="$2"; _lk_k="$3"; shift 3
  for _lk_s in "$@"; do printf '1000 %s %s 0 0 main exclusive - %s\n' "$_lk_w" "$_lk_s" "$_lk_k" >> "$_lk_f"; done
}
# kholds / kcap / kmedian ARGS… — the reader with exactly ARGS (a missing KEY is no key; an empty one is a key).
kholds() { sh -c '. "$1/gate-times.sh"; shift; gate_times_holds "$@"' sh "$BIN" "$@"; }
kcap() { sh -c '. "$1/gate-times.sh"; shift; gate_learned_cap "$@"' sh "$BIN" "$@"; }
kmedian() { sh -c '. "$1/gate-times.sh"; shift; gate_median "$@"' sh "$BIN" "$@"; }
test_gate_times_keyed_holds() {
  F="$TMP/kh.times"; : > "$F"
  lcap_rows "$F" godot main 0 5 6
  lkey_rows "$F" godot k1 7 8
  lkey_rows "$F" godot k2 2100
  lkey_rows "$F" other k1 9
  printf '1000 godot 9999 0 0 main exclusive - k1 extra\n' >> "$F"
  assert_eq "7 8" "$(kholds "$F" godot k1 | tr '\n' ' ' | sed 's/ $//')" "with a key: only that command's rows of the who"
  assert_eq "" "$(kholds "$F" godot k9)" "an unseen key has no rows (old keyless rows never feed it)"
  assert_eq "" "$(kholds "$F" godot '')" "an empty key has no rows"
  assert_eq "5 6 7 8 2100" "$(holds "$F" godot | tr '\n' ' ' | sed 's/ $//')" "without a key: the who's old and keyed rows, as before"
  lkey_rows "$F" godot k1 9 10 11
  assert_eq "9 5" "$(kmedian "$F" godot k1)" "gate_median takes the key too"
}
# The acceptance of #130: 50 quick probes of one godot command teach nothing about another.
test_learned_cap_per_command() {
  F="$TMP/lpc.times"; : > "$F"
  _i=0; while [ "$_i" -lt 50 ]; do lkey_rows "$F" godot kprobe 8; lcap_rows "$F" godot main 0 8; _i=$((_i + 1)); done
  assert_eq "15" "$(kcap "$F" godot 4 60 kprobe)" "the probe's own history: 4 x 8 s, floored to 15 min"
  assert_eq "" "$(kcap "$F" godot 4 60 kboard)" "a command with no history of its own learns nothing (the flat cap)"
  lkey_rows "$F" godot kboard 2160 2100 2200 2150
  assert_eq "" "$(kcap "$F" godot 4 60 kboard)" "4 rows of its own are still too few"
  lkey_rows "$F" godot kboard 2180
  assert_eq "60" "$(kcap "$F" godot 4 60 kboard)" "5 rows of 36 min: 4 x median, clamped to MAXMIN"
  assert_eq "15" "$(kcap "$F" godot 4 60)" "the who-wide reading is unchanged (no key)"
}

# exclusive-scan: test_gate_times_mutex_fallback in (a) asserts the fallback returns inside 15 s
TESTS_EXCLUSIVE="test_gate_times_mutex_fallback"
run_tests test_gt_rows_rejects_wrong_rc test_gate_times_row_shape test_gate_times_wait_recorded \
  test_gate_times_keeps_4_field_rows test_gate_times_14_day_retention test_gate_times_line_cap \
  test_gate_times_concurrent_no_loss test_gate_times_mutex_fallback \
  test_gate_times_holds_filters_and_orders test_learned_cap_needs_five_rows test_learned_cap_median_and_clamp \
  test_learned_cap_skips_bad_rows test_learned_cap_factor_zero test_gate_median \
  test_gate_times_retention_per_key test_gate_cmd_key_normalises test_gate_cmd_key_no_collisions test_gate_key_verb test_gate_times_keyed_holds \
  test_learned_cap_per_command
