#!/bin/sh
# Suite for studio-gate's lane state model (#71 R3, spec §7): the main lane
# (gate.lock/), the one short slot (gate.short/), the exclusive reservation
# (gate.wantx/), admission under the reclaim mutex, D10/D11 staleness, the
# waiting line and its reasons, re-entry, signals and the lane/class rows.
# Offline; a stub studio and temp repos with linked worktrees
# (tests/gate_lanes_fixture.sh). Every order is event-driven: a run holds on a
# file, the test waits for a mark or a `gate: waiting` line, then releases.
# Test-only knobs set here (lanes_init): STUDIO_GATE_POLL_SECONDS=0.1
# (production 1), STUDIO_GATE_LEARNED_FLOOR_SECONDS (production 900, set in
# test_gate_learned_cap_fires only), STUDIO_GATE_LOADAVG and STUDIO_GATE_PHYS_CORES (production:
# the machine is read); the retry tests also set STUDIO_GATE_LOADAVG_FILE and
# STUDIO_GATE_LOAD_WAIT_SECONDS (production: unset).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
unset STUDIO_START_DIR STUDIO_GATE_HELD STUDIO_GATE_LANE STUDIO_GATE_DEMOTE STUDIO_UNIT_TAG \
      STUDIO_GATE_MINUTES STUDIO_GATE_SECONDS STUDIO_GATE_LEARNED_FLOOR_SECONDS STUDIO_GATE_CAP_FACTOR \
      STUDIO_GATE_LOADAVG_FILE STUDIO_GATE_LOAD_WAIT_SECONDS
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_lanes_test
trap 'rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

before_each() { lanes_init; rm -f "$TMP"/nest-go-*; }

# gtf — the project's gate.times.
gtf() { printf '%s\n' "$LR/.studio/gate.times"; }
# row67 WHO — fields 6 and 7 (lane, class) of WHO's newest row.
row67() { gt_row "$(gtf)" "$1" | awk '{ print $6, $7 }'; }
# mark TAG N — field N of TAG's first start mark.
mark() { awk -v t="$1" -v n="$2" '$1 == "s" && $2 == t { print $n; exit }' "$LANES_MARKS"; }
# mark_pwd TAG — the worktree (the rest of the line after field 6) of TAG's first start mark.
mark_pwd() { awk -v t="$1" '$1 == "s" && $2 == t { sub(/^[^ ]+ [^ ]+ [^ ]+ [^ ]+ [^ ]+ [^ ]+ /, ""); print; exit }' "$LANES_MARKS"; }
# starts TAG — how many start marks TAG has.
starts() { awk -v t="$1" '$1 == "s" && $2 == t { n++ } END { print n + 0 }' "$LANES_MARKS"; }
# gone PID — true once PID is no longer a live process.
gone() { ! kill -0 "$1" 2>/dev/null; }

# exclusive-scan: test_lanes_beside_shareable out (d) order only: the short completes while the suite holds on its file; the 10 s wait bound is far above one admission under load
test_lanes_beside_shareable() {
  lanes_repo beside; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_gut short "$B"; lanes_go short
  assert_eq 0 "$(lanes_done short)" "a GUT short in another worktree completes while the suite holds"
  assert_eq yes "$(lanes_overlap suite short)" "the short ran beside the suite"
  assert_eq "short short" "$(row67 studio-test-file)" "the short's row has lane short, class short"
  _w="$(gt_row "$(gtf)" studio-test-file | awk '{ print $5 }')"
  assert_eq 1 "$([ "${_w:-99}" -le 10 ] && echo 1 || echo 0)" "the short waited 10 s or less, not for the suite ($_w)"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
  assert_eq "main shareable" "$(row67 studio-test)" "the suite's row has class shareable"
}

# exclusive-scan: test_lanes_never_beside_exclusive out (d) order only: event waits on marks and the waiting line
test_lanes_never_beside_exclusive() {
  lanes_repo nbx; B="$(lanes_wt B)"
  lanes_x x "$LR"; lanes_wait_mark '^s x '
  lanes_gut short "$B"; lanes_go short
  lanes_wait_err short '; short lane: beside exclusive$'
  assert_contains "$TMP/err.short" '^gate: waiting for x (pid [0-9]*); short lane: beside exclusive$' "the short names the exclusive holder and its reason"
  assert_eq 0 "$(starts short)" "the short does not start beside an exclusive holder"
  lanes_go x
  assert_eq 0 "$(lanes_done x)" "the exclusive run exits 0"
  assert_eq 0 "$(lanes_done short)" "the short runs once the exclusive holder is gone"
  assert_eq no "$(lanes_overlap x short)" "never beside an exclusive holder"
  # Recorded deviation: once main is free the short prefers the free slot (spec §7 table).
  assert_eq "short short" "$(row67 studio-test-file)" "after the holder leaves, the short takes the free slot"
}

# exclusive-scan: test_lanes_drain_and_no_starvation out (d) order only: event waits on marks, wantx and the waiting line
test_lanes_drain_and_no_starvation() {
  lanes_repo drain; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  lanes_vitest S1 "$B"; lanes_wait_mark '^s S1 short '
  lanes_x X "$LR"
  lanes_wait_file "$LR/.studio/gate.wantx/*"
  _xp="$(cat "$TMP/pid.X" 2>/dev/null)"
  assert_file "$LR/.studio/gate.wantx/$_xp" "the waiting exclusive caller is registered as gate.wantx/<its pid>"
  lanes_gut S2 "$C"; lanes_go S2
  lanes_wait_err S2 '; short lane: exclusive waiting$'
  assert_contains "$TMP/err.S2" '; short lane: exclusive waiting$' "a newcomer is refused while an exclusive caller waits"
  lanes_go S1
  lanes_wait_mark '^s X '
  assert_eq 0 "$(starts S2)" "the exclusive caller starts before the newcomer"
  lanes_go X
  assert_eq 0 "$(lanes_done X)" "the exclusive run exits 0"
  assert_eq 0 "$(lanes_done S2)" "the newcomer runs after it"
  assert_eq 0 "$(lanes_done S1)" "the first short exits 0"
  assert_eq "s S1 e S1 s X e X s S2" "$(awk '{ printf "%s%s %s", sep, $1, $2; sep = " " }' "$LANES_MARKS" | cut -d' ' -f1-10)" "the slot drains, then the exclusive caller, then the newcomer"
  assert_eq "no no" "$(lanes_overlap X S1) $(lanes_overlap X S2)" "the exclusive run overlaps nothing"
  assert_missing "$LR/.studio/gate.wantx/$_xp" "the reservation is gone once it took the main lane"
}

# exclusive-scan: test_lanes_three_way_never_overlaps_exclusive out (d) order only; 1 s holds, no upper bound
test_lanes_three_way_never_overlaps_exclusive() {
  lanes_repo three; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  LANES_SLEEP=1; export LANES_SLEEP
  lanes_x x1 "$LR"; lanes_x x2 "$LR"; lanes_suite s1 "$A"; lanes_suite s2 "$B"
  lanes_gut g1 "$B"; lanes_gut g2 "$C"; lanes_vitest v1 "$C"
  _rcs=""
  for _t in x1 x2 s1 s2 g1 g2 v1; do _rcs="$_rcs$(lanes_done "$_t") "; done
  unset LANES_SLEEP
  assert_eq "0 0 0 0 0 0 0 " "$_rcs" "all seven callers exit 0"
  assert_eq "7 7" "$(grep -c '^s ' "$LANES_MARKS") $(grep -c '^e ' "$LANES_MARKS")" "all seven ran to the end"
  _bad=""
  for _x in x1 x2; do
    for _o in x1 x2 s1 s2 g1 g2 v1; do
      [ "$_o" != "$_x" ] || continue
      [ "$(lanes_overlap "$_x" "$_o")" = no ] || _bad="$_bad $_x/$_o"
    done
  done
  assert_eq "" "$_bad" "no exclusive interval overlaps any other run"
}

# exclusive-scan: test_lanes_same_worktree_gut_goes_main out (d) order only: event waits on marks and the waiting line
test_lanes_same_worktree_gut_goes_main() {
  lanes_repo samewt; A="$(lanes_wt A)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_gut g "$A"; lanes_go g
  lanes_wait_err g '; short lane: same worktree$'
  assert_contains "$TMP/err.g" '^gate: waiting for studio-test (pid [0-9]*); short lane: same worktree$' "a GUT short beside a suite in its own worktree is refused"
  assert_eq 0 "$(starts g)" "it does not start beside the suite"
  lanes_go suite
  assert_eq "0 0" "$(lanes_done suite) $(lanes_done g)" "both exit 0"
  assert_eq no "$(lanes_overlap suite g)" "no overlap in one worktree"
  # Recorded deviation: same-wt also bars the main lane (spec §7 table), so once
  # the suite is gone the short takes the free slot, not main:same-worktree.
  assert_eq "short short" "$(row67 studio-test-file)" "once the suite is gone it takes the free slot"
  # Beside a GUT short of its own worktree in the slot, a GUT short waits even
  # with the main lane free.
  lanes_gut g1 "$A"; lanes_wait_mark '^s g1 short '
  lanes_gut g2 "$A"; lanes_go g2
  lanes_wait_err g2 'short lane'
  assert_contains "$TMP/err.g2" '^gate: waiting for studio-test-file (pid [0-9]*, short lane); short lane: same worktree$' "a same-worktree short is refused beside the slot holder"
  assert_missing "$LR/.studio/gate.lock" "the main lane is free"
  assert_eq 0 "$(starts g2)" "and it does not take it"
  lanes_go g1
  assert_eq "0 0" "$(lanes_done g1) $(lanes_done g2)" "both exit 0"
  assert_eq no "$(lanes_overlap g1 g2)" "the two never overlap"
}

# exclusive-scan: test_lanes_node_beside_suite_same_worktree out (d) order only: the vitest completes while the suite holds
test_lanes_node_beside_suite_same_worktree() {
  lanes_repo nodewt; A="$(lanes_wt A)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_vitest v "$A"; lanes_go v
  assert_eq 0 "$(lanes_done v)" "a vitest from the suite's own worktree completes while the suite holds"
  assert_eq yes "$(lanes_overlap suite v)" "a node check beside a Godot suite in one worktree is not same-wt (O14)"
  assert_eq "short short" "$(row67 vitest)" "its row has lane short"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
}

# exclusive-scan: test_lanes_second_node_same_worktree_waits out (d) order only: event waits on marks and the waiting line
test_lanes_second_node_same_worktree_waits() {
  lanes_repo node2; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$B"; lanes_wait_mark '^s suite '
  lanes_vitest V1 "$A"; lanes_wait_mark '^s V1 short '
  lanes_vitest V2 "$A"; lanes_go V2
  lanes_wait_err V2 '; short lane: same worktree$'
  assert_contains "$TMP/err.V2" '; short lane: same worktree$' "a second node check from the slot holder's worktree is refused"
  assert_eq 0 "$(starts V2)" "it cannot take the main lane either (the suite holds it), so it waits"
  lanes_go V1
  assert_eq "0 0" "$(lanes_done V1) $(lanes_done V2)" "both exit 0"
  assert_eq no "$(lanes_overlap V1 V2)" "the two never overlap"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
}

# exclusive-scan: test_lanes_isolation_needed_for_gut out (d) order only: event waits on marks and the waiting line
test_lanes_isolation_needed_for_gut() {
  lanes_repo iso; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  rm -f "$B/override.cfg"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_gut g "$B"; lanes_go g
  lanes_wait_err g '; short lane: iso$'
  assert_contains "$TMP/err.g" '^gate: waiting for studio-test (pid [0-9]*); short lane: iso$' "a GUT short without isolation is refused the slot"
  lanes_vitest v "$B"; lanes_go v
  assert_eq 0 "$(lanes_done v)" "a vitest from the same worktree still completes beside the suite"
  assert_eq short "$(mark v 3)" "the vitest took the slot"
  lanes_go suite
  assert_eq "0 0" "$(lanes_done suite) $(lanes_done g)" "the suite and the GUT short exit 0"
  assert_eq "main:iso short" "$(row67 studio-test-file)" "the GUT short ran in the main lane, row lane main:iso"
}

# exclusive-scan: test_lanes_load_gate out (d) order only: event waits on the waiting lines
test_lanes_load_gate() {
  lanes_repo load; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  for _t in l99 labc l54 l0; do lanes_go "$_t"; done
  lanes_bg l99 "$B" -- env STUDIO_GATE_LOADAVG=99 sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err l99 'short lane: load'
  assert_contains "$TMP/err.l99" '^gate: waiting for studio-test (pid [0-9]*); short lane: load 99/8$' "a load at the threshold is refused (99/8)"
  lanes_bg labc "$B" -- env STUDIO_GATE_LOADAVG=abc sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err labc 'short lane: load'
  assert_contains "$TMP/err.labc" '; short lane: load ?/8$' "an unreadable load is refused (?/8)"
  lanes_bg l54 "$C" -- env STUDIO_GATE_PHYS_CORES=2 STUDIO_GATE_LOADAVG=5 sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err l54 'short lane: load'
  assert_contains "$TMP/err.l54" '; short lane: load 5/4$' "the threshold is 2 x the physical cores (5/4)"
  lanes_bg l0 "$C" -- env STUDIO_GATE_LOADAVG=0 sh "$BIN/studio-test" --file tests/unit/a.gd
  assert_eq 0 "$(lanes_done l0)" "a load of 0 is admitted while the suite holds"
  assert_eq short "$(mark l0 3)" "it ran in the slot"
  lanes_go suite
  assert_eq "0 0 0 0" "$(lanes_done suite) $(lanes_done l99) $(lanes_done labc) $(lanes_done l54)" "every caller exits 0"
}

# exclusive-scan: test_lanes_nice_only_in_slot out (d) order only: event waits on marks
test_lanes_nice_only_in_slot() {
  _base="$(ps -o nice= -p $$ | tr -d ' ')"
  lanes_repo nice; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_vitest v "$B"; lanes_wait_mark '^s v '
  assert_eq "main $_base" "$(mark suite 3) $(mark suite 4)" "a suite (main lane) is not niced"
  assert_eq "short $((_base + 10))" "$(mark v 3) $(mark v 4)" "the slot run is niced by 10"
  lanes_go v; lanes_go suite
  assert_eq "0 0" "$(lanes_done v) $(lanes_done suite)" "both exit 0"
  # A short that took the main lane: refused the slot (iso) with main free.
  rm -f "$C/override.cfg"
  lanes_gut g "$C"; lanes_wait_mark '^s g '
  assert_eq "main $_base" "$(mark g 3) $(mark g 4)" "a short that took the main lane is not niced"
  lanes_go g
  assert_eq 0 "$(lanes_done g)" "the short exits 0"
  assert_eq "main:iso short" "$(row67 studio-test-file)" "it ran in the main lane"
}

# exclusive-scan: test_lanes_lane_off_is_today out (d) order only: event waits on marks and the waiting line
test_lanes_lane_off_is_today() {
  lanes_repo off; A="$(lanes_wt A off)"; B="$(lanes_wt B off)"
  printf '{"engine": "godot4"}\n' > "$LR/.studio/config.json"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_gut g "$B"; lanes_go g
  lanes_wait_err g '^gate: waiting'
  assert_eq 0 "$(starts g)" "with the lane off the short waits behind the suite"
  lanes_go suite
  assert_eq "0 0" "$(lanes_done suite) $(lanes_done g)" "both exit 0"
  assert_eq no "$(lanes_overlap suite g)" "no overlap"
  assert_eq 1 "$(grep -c '' "$TMP/err.g")" "one stderr line"
  assert_contains "$TMP/err.g" '^gate: waiting for studio-test (pid [0-9]*)$' "the waiting line is today's, byte for byte"
  assert_not_contains "$TMP/err.g" 'short lane' "no short lane reason is printed"
  assert_eq "main:off exclusive" "$(row67 studio-test-file)" "the short's row: lane main:off, class exclusive"
  assert_eq "main exclusive" "$(row67 studio-test)" "the suite's row: lane main, class exclusive"
  assert_eq 0 "$(ls "$LR/.studio" | grep -c '^gate\.short')" "no gate.short appears"
}

# exclusive-scan: test_lanes_mixed_lane_off_waiter_waits_for_drain out (d) order only: event waits on marks and the waiting line
test_lanes_mixed_lane_off_waiter_waits_for_drain() {
  lanes_repo mixed; B="$(lanes_wt B)"; C="$(lanes_wt C off)"
  lanes_vitest v "$B"; lanes_wait_mark '^s v short '
  _vp="$(cat "$TMP/pid.v" 2>/dev/null)"
  lanes_gut g "$C"; lanes_go g
  lanes_wait_err g '^gate: waiting'
  assert_missing "$LR/.studio/gate.lock" "the main lane is free"
  assert_contains "$TMP/err.g" "^gate: waiting for vitest (pid $_vp, short lane)\$" "the lane-off caller waits for the slot to drain and names its holder"
  assert_eq 0 "$(starts g)" "it is not admitted beside the slot holder"
  lanes_go v
  assert_eq "0 0" "$(lanes_done v) $(lanes_done g)" "both exit 0"
  assert_eq no "$(lanes_overlap v g)" "no overlap"
  assert_eq "main:off exclusive" "$(row67 studio-test-file)" "the lane-off short's row: lane main:off, class exclusive"
}

# exclusive-scan: test_lanes_run_fallback_turns_lane_on out (d) event waits only
test_lanes_run_fallback_turns_lane_on() {
  lanes_repo fallback; W="$(lanes_wt S)"
  rm -f "$W/.studio/config.json"
  lanes_go v1; lanes_go v2
  lanes_bg v1 "$W/web-tools" -- env STUDIO_START_DIR="$LR" sh "$LANES_GATE" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
  assert_eq 0 "$(lanes_done v1)" "the vitest exits 0"
  assert_eq short "$(mark v1 3)" "with STUDIO_START_DIR's lane on, a story worktree without the key uses the slot"
  lanes_vitest v2 "$W"
  assert_eq 0 "$(lanes_done v2)" "the vitest exits 0"
  assert_eq main "$(mark v2 3)" "without it the lane is off"
  assert_eq "main:off exclusive" "$(row67 vitest)" "row lane main:off"
}

# exclusive-scan: test_lanes_stale_slot_reclaimed out (d) event waits only
test_lanes_stale_slot_reclaimed() {
  lanes_repo stale; A="$(lanes_wt A)"
  sleep 30 & _sp=$!
  for _c in dead nopid notgate; do
    mkdir -p "$LR/.studio/gate.short"
    printf 'x\n' > "$LR/.studio/gate.short/who"
    case "$_c" in
      dead) printf '999999\n' > "$LR/.studio/gate.short/pid" ;;
      notgate) printf '%s\n' "$_sp" > "$LR/.studio/gate.short/pid" ;;
    esac
    lanes_go "v$_c"; lanes_vitest "v$_c" "$A"
    assert_eq 0 "$(lanes_done "v$_c")" "the vitest exits 0 ($_c)"
    assert_eq short "$(mark "v$_c" 3)" "a slot whose holder is $_c is reclaimed: the short runs in the slot"
    assert_missing "$LR/.studio/gate.short" "the slot is released ($_c)"
  done
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
}

# exclusive-scan: test_lanes_dead_wantx_ignored out (d) event waits only
test_lanes_dead_wantx_ignored() {
  lanes_repo deadx; A="$(lanes_wt A)"
  mkdir -p "$LR/.studio/gate.wantx"; printf '1 x\n' > "$LR/.studio/gate.wantx/999999"
  lanes_go v; lanes_vitest v "$A"
  assert_eq 0 "$(lanes_done v)" "the vitest exits 0"
  assert_eq short "$(mark v 3)" "a dead reservation does not keep a short out of the slot"
  assert_missing "$LR/.studio/gate.wantx/999999" "and it is removed"
}

# exclusive-scan: test_lanes_classless_main_blocks_slot out (d) event waits only
test_lanes_classless_main_blocks_slot() {
  lanes_repo classless; A="$(lanes_wt A)"
  sleep 30 & _sp=$!
  mkdir -p "$LR/.studio/gate.lock"; printf '%s\n' "$_sp" > "$LR/.studio/gate.lock/pid"; printf 'planted\n' > "$LR/.studio/gate.lock/who"
  lanes_gut g "$A"; lanes_go g
  lanes_wait_err g 'short lane'
  assert_contains "$TMP/err.g" "^gate: waiting for planted (pid $_sp); short lane: beside exclusive\$" "a main holder with no class counts as exclusive (D11)"
  assert_eq 0 "$(starts g)" "the short waits"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
  assert_eq 0 "$(lanes_done g)" "once the holder is dead the short proceeds"
  assert_eq short "$(mark g 3)" "in the slot"
}

# exclusive-scan: test_lanes_reentry_under_slot out (d) event waits only
test_lanes_reentry_under_slot() {
  lanes_repo nest; A="$(lanes_wt A)"
  lanes_go n
  lanes_bg n "$A/web-tools" -- env LANES_NEST=1 sh "$LANES_GATE" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
  assert_eq 0 "$(lanes_done n)" "the vitest exits 0"
  assert_eq short "$(mark n 3)" "it ran in the slot"
  assert_not_contains "$TMP/err.n" 'gate: waiting' "the nested gate under the slot holder never waits"
  assert_eq 1 "$(grep -c '' "$(gtf)")" "exactly one row"
}

# exclusive-scan: test_lanes_signal_in_slot out (b) the TERM goes to a gate this test started, after its mark; no window
test_lanes_signal_in_slot() {
  lanes_repo sigslot; A="$(lanes_wt A)"
  lanes_vitest v "$A"; lanes_wait_mark '^s v short '
  _gp="$(cat "$LR/.studio/gate.short/pid" 2>/dev/null)"
  assert_eq "$(cat "$TMP/pid.v")" "$_gp" "gate.short/pid is the gate's pid"
  kill -TERM "$_gp"
  assert_eq 143 "$(lanes_done v)" "TERM to the slot holder exits 143"
  assert_missing "$LR/.studio/gate.short" "the slot is released"
  assert_eq 1 "$(starts v)" "no re-run"
  assert_eq 1 "$(gt_rows "$(gtf)" vitest 143)" "the signalled run is logged with 143"
}

# exclusive-scan: test_lanes_unit_registration_in_slot out (b) the TERM goes to a gate this test started (as unit_reap sends it); no window
test_lanes_unit_registration_in_slot() {
  lanes_repo unit; A="$(lanes_wt A)"
  lanes_bg u "$A/web-tools" -- env STUDIO_UNIT_TAG=u1 sh "$LANES_GATE" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
  lanes_wait_mark '^s u short '
  _gp="$(cat "$LR/.studio/gate.short/pid" 2>/dev/null)"
  assert_eq "$(mark u 5)" "$(cat "$LR/.studio/gate.units/u1/$_gp" 2>/dev/null)" "gate.units/u1/<gate pid> holds the slot child's pid"
  assert_eq u1 "$(cat "$LR/.studio/gate.short/unit" 2>/dev/null)" "the slot records the unit"
  kill -TERM "$_gp"
  assert_eq 143 "$(lanes_done u)" "TERM to the registered gate ends it with 143"
  assert_missing "$LR/.studio/gate.units/u1/$_gp" "the registration is removed"
}

# exclusive-scan: test_lanes_waiting_messages in (a) the reason is printed on the first poll, within 10 s (the next tick is at 60 s)
test_lanes_waiting_messages() {
  lanes_repo wmsg; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_go l99
  _t0="$(date +%s)"
  lanes_bg l99 "$B" -- env STUDIO_GATE_LOADAVG=99 sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err l99 'short lane: load'
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 1 "$([ "$_el" -le 10 ] && echo 1 || echo 0)" "the reason is printed on the first poll, before any 60 s tick ($_el s)"
  assert_contains "$TMP/err.l99" '^gate: waiting for [^ ]* (pid [0-9]*' "the line's prefix is unchanged"
  lanes_go suite
  assert_eq "0 0" "$(lanes_done suite) $(lanes_done l99)" "both exit 0"
  lanes_vitest v "$B"; lanes_wait_mark '^s v short '
  _vp="$(cat "$TMP/pid.v" 2>/dev/null)"
  lanes_go x1; lanes_x x1 "$LR"
  lanes_wait_err x1 'short lane\)$'
  assert_contains "$TMP/err.x1" "^gate: waiting for vitest (pid $_vp, short lane)\$" "an exclusive caller blocked only by the slot names the slot's holder"
  printf '%s\n' "$(( $(date +%s) - 400 ))" > "$LR/.studio/gate.short/since"
  lanes_go x2; lanes_x x2 "$LR"
  lanes_wait_err x2 'stuck\?\)$'
  assert_contains "$TMP/err.x2" "^gate: waiting for vitest (pid $_vp, short lane) (short lane past its cap — stuck?)\$" "a live slot holder past its cap + 60 s is flagged"
  lanes_go v
  assert_eq "0 0 0" "$(lanes_done v) $(lanes_done x1) $(lanes_done x2)" "all exit 0"
}

# exclusive-scan: test_lanes_rows_record_lane_and_class out (d) order only: event waits on marks
test_lanes_rows_record_lane_and_class() {
  lanes_repo rows; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_go v; lanes_vitest v "$B"
  assert_eq 0 "$(lanes_done v)" "the slot run exits 0"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
  rm -f "$C/override.cfg"
  lanes_go g; lanes_gut g "$C"
  assert_eq 0 "$(lanes_done g)" "the main-lane short exits 0"
  lanes_go x; lanes_x x "$LR"
  assert_eq 0 "$(lanes_done x)" "the exclusive run exits 0"
  assert_eq "main shareable" "$(row67 studio-test)" "suite: lane main, class shareable"
  assert_eq "short short" "$(row67 vitest)" "slot: lane short, class short"
  assert_eq "main:iso short" "$(row67 studio-test-file)" "main-lane short: lane main:<reason>, class short"
  assert_eq "main exclusive" "$(row67 x)" "exclusive: lane main, class exclusive"
}

# exclusive-scan: test_lanes_space_in_worktree_path out (d) order only: event waits on marks
test_lanes_space_in_worktree_path() {
  lanes_repo spaced; W="$(lanes_wt "w b")"
  lanes_gut g1 "$W"; lanes_wait_mark '^s g1 short '
  assert_eq "$W" "$(cat "$LR/.studio/gate.short/wt" 2>/dev/null)" "gate.short/wt is the spaced worktree path"
  assert_eq "$W" "$(mark_pwd g1)" "the slot run's cwd is that worktree"
  # Recorded deviation: same-wt bars both lanes (spec §7), so it waits, not main.
  lanes_gut g2 "$W"; lanes_go g2
  lanes_wait_err g2 'short lane'
  assert_contains "$TMP/err.g2" '; short lane: same worktree$' "a GUT short from the same spaced worktree is same-wt"
  assert_eq 0 "$(starts g2)" "it waits for the slot holder"
  lanes_go g1
  assert_eq "0 0" "$(lanes_done g1) $(lanes_done g2)" "both exit 0"
  assert_eq no "$(lanes_overlap g1 g2)" "the two never overlap"
}

# exclusive-scan: test_lanes_slot_holder_under_spaced_bin out (d) order only: event waits on marks and the waiting line
test_lanes_slot_holder_under_spaced_bin() {
  lanes_repo spbin; A="$(lanes_wt A)"; B="$(lanes_wt B)"; C="$(lanes_wt C)"
  mkdir -p "$TMP/a b/bin"; cp -R "$BIN/." "$TMP/a b/bin/"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_bg v1 "$B/web-tools" -- sh "$TMP/a b/bin/studio-gate" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
  lanes_wait_mark '^s v1 short '
  lanes_vitest v2 "$C"; lanes_go v2
  lanes_wait_err v2 'short lane'
  assert_contains "$TMP/err.v2" '; short lane: slot busy$' "a slot holder whose gate path holds a space is a live gate (D10)"
  assert_eq 0 "$(starts v2)" "the slot is not reclaimed from it"
  lanes_go v1
  assert_eq "0 0" "$(lanes_done v1) $(lanes_done v2)" "both exit 0"
  assert_eq no "$(lanes_overlap v1 v2)" "never two slot holders"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
}

# Preflight F7: a suite (main) and a short (slot) end on one hold-file touch and
# append at once, five rounds; the mutex keeps every row (spec D9).
# exclusive-scan: test_lanes_rows_no_loss_two_lanes out (d) order only: event waits on marks
test_lanes_rows_no_loss_two_lanes() {
  lanes_repo noloss; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  for _n in 1 2 3 4 5; do
    lanes_bg "s$_n" "$A" -- env LANES_HOLD="r$_n" sh "$BIN/studio-test"
    lanes_wait_mark "^s s$_n "
    lanes_bg "v$_n" "$B/web-tools" -- env LANES_HOLD="r$_n" sh "$LANES_GATE" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
    lanes_wait_mark "^s v$_n short "
    lanes_go "r$_n"
    assert_eq "0 0" "$(lanes_done "s$_n") $(lanes_done "v$_n")" "round $_n: both exit 0"
  done
  assert_eq 5 "$(gt_rows "$(gtf)" studio-test 0)" "every suite row is kept"
  assert_eq 5 "$(gt_rows "$(gtf)" vitest 0)" "every slot row is kept"
}

# T2 review ruling: a TERM after the command ended (the gate.times mutex wait)
# keeps the command's status and its row; a signalled waiter's release removes
# its gate.times.<pid> temp file.
# exclusive-scan: test_lanes_signal_after_command_keeps_rc in (b) the TERM must land inside the ~5 s post-command mutex wait
test_lanes_signal_after_command_keeps_rc() {
  lanes_repo late
  sleep 60 & _sp=$!
  lanes_bg w "$LR" -- sh "$LANES_GATE" w -- sh -c "ln -s $_sp '$LR/.studio/gate.lock.mutex'; echo \$\$ > '$TMP/late.cpid'; exit 3"
  lanes_wait_file "$TMP/late.cpid"
  _lanes_poll gone "$(cat "$TMP/late.cpid")"
  sleep 1
  _gp="$(cat "$TMP/pid.w" 2>/dev/null)"
  _alive=no; kill -0 "$_gp" 2>/dev/null && _alive=yes
  assert_eq yes "$_alive" "the gate is still in its post-command mutex wait"
  kill -TERM "$_gp"
  assert_eq 3 "$(lanes_done w)" "a TERM after the command ended keeps the command's status"
  assert_eq 1 "$(gt_rows "$(gtf)" w 3)" "and its row"
  assert_eq 0 "$(ls "$LR/.studio" | grep -c '^gate\.times\.')" "no gate.times temp file is left"
  assert_missing "$LR/.studio/gate.lock" "the lock is released"
  assert_eq "$_sp" "$(readlink "$LR/.studio/gate.lock.mutex" 2>/dev/null)" "the live owner's mutex is untouched"
  rm -f "$LR/.studio/gate.lock.mutex"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
  lanes_x xh "$LR"; lanes_wait_mark '^s xh '
  lanes_bg ww "$LR" -- sh "$LANES_GATE" ww -- true
  lanes_wait_err ww '^gate: waiting'
  _wp="$(cat "$TMP/pid.ww" 2>/dev/null)"
  : > "$LR/.studio/gate.times.$_wp"
  kill -TERM "$_wp"
  assert_eq 143 "$(lanes_done ww)" "a TERM while waiting exits 143"
  assert_missing "$LR/.studio/gate.times.$_wp" "release removes the gate's gate.times.<pid>"
  lanes_go xh
  assert_eq 0 "$(lanes_done xh)" "the holder exits 0"
}

# ---- short cap and demote (T9) ----
# The slot's cap (min of STUDIO_GATE_SHORT_SECONDS and the run cap) and the
# demote hand-off: either re-runs the command once in the main lane (spec §7
# Caps, D4); a signal or a binding run cap never does.

# markn TAG K N — field N of TAG's K-th start mark.
markn() { awk -v t="$1" -v k="$2" -v n="$3" '$1 == "s" && $2 == t && ++c == k { print $n; exit }' "$LANES_MARKS"; }
# rows WHO — rc, lane and class of each of WHO's rows, oldest first.
rows() { awk -v w="$1" '(NF == 8 || NF == 9) && $2 == w { print $4, $6, $7 }' "$(gtf)" 2>/dev/null; }
# capv TAG DIR [VAR=VAL…] — the O10 vitest form from DIR/web-tools, VAR=VAL… in its env.
capv() {
  _cv_t="$1"; _cv_d="$2"; shift 2
  lanes_bg "$_cv_t" "$_cv_d/web-tools" -- env "$@" sh "$LANES_GATE" vitest -- \
    node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
}
# demotes — how many demote files the project's .studio/ holds.
demotes() { ls "$LR/.studio" 2>/dev/null | grep -c '^gate\.short\.demote\.'; }
# gut_bg TAG DIR [VAR=VAL…] — a GUT short (lanes_gut) with VAR=VAL… in its env.
gut_bg() { _gb_t="$1"; _gb_d="$2"; shift 2; lanes_bg "$_gb_t" "$_gb_d" -- env "$@" sh "$BIN/studio-test" --file tests/unit/a.gd; }

# Final review I2: a niced slot child can be TERMed by the cap before its first
# mark under load, so these assert the property (no slot re-run; one main run;
# the rows), never a start count that depends on how fast the stub started.
# exclusive-scan: test_lanes_short_cap_reruns_in_main in (a) a 4 s cap must fire on a 12 s run
test_lanes_short_cap_reruns_in_main() {
  lanes_repo scap; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  capv v "$B" STUDIO_GATE_SHORT_SECONDS=4 LANES_SLEEP=12 LANES_RC=3
  lanes_wait_err v "^gate: vitest ran past the short lane's 5 min — stopped; running it again in the main lane\$"
  # Preflight F22: the re-run waits for the main lane, so the suite is released only now.
  lanes_go suite
  assert_eq 3 "$(lanes_done v)" "the exit status is the main-lane re-run's"
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
  _sm="$(grep -c '^s v short ' "$LANES_MARKS")"
  assert_eq 1 "$(grep -c '^s v main ' "$LANES_MARKS")" "exactly one main-lane run"
  assert_eq 1 "$([ "$_sm" -le 1 ] && echo 1 || echo 0)" "at most one slot attempt ($_sm)"
  [ "$_sm" = 0 ] || assert_eq "short main" "$(markn v 1 3) $(markn v 2 3)" "first in the slot, then in the main lane"
  assert_eq "124 short short
3 main:demoted short" "$(rows vitest)" "rows: the capped attempt (124, short), then the re-run (main:demoted)"
  assert_not_contains "$TMP/err.v" 'ran past [0-9]* min' "no run-cap stop line"
}

# exclusive-scan: test_lanes_short_cap_under_run_cap_is_124 in (a) a 3 s run cap must fire on a 15 s run before the 6 s short cap
test_lanes_short_cap_under_run_cap_is_124() {
  lanes_repo rcap; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  capv v "$B" STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=3 STUDIO_GATE_SHORT_SECONDS=6 LANES_SLEEP=15
  assert_eq 124 "$(lanes_done v)" "the run cap binds (STUDIO_GATE_MINUTES <= 5): 124, as today"
  assert_eq 0 "$(grep -c '^s v main ' "$LANES_MARKS")" "no re-run in the main lane"
  assert_eq "124 short short" "$(rows vitest)" "one row: 124 in the slot"
  assert_contains "$TMP/err.v" '^gate: vitest ran past 1 min — stopped (load 0→0, busy at 8: not retried)$' "today's run-cap line"
  assert_not_contains "$TMP/err.v" 'main lane' "no hand-off line"
  lanes_go suite
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
}

# exclusive-scan: test_lanes_short_cap_production_default out (d) a 2 s run under a 300 s cap
test_lanes_short_cap_production_default() {
  assert_contains "$BIN/studio-gate" 'STUDIO_GATE_SHORT_SECONDS:-300' "the slot's cap defaults to 300 s"
  assert_contains "$BIN/studio-gate" '^#.*STUDIO_GATE_SHORT_SECONDS (default 300)' "the seam is named in the header"
  lanes_repo sdef; B="$(lanes_wt B)"
  capv v "$B" LANES_SLEEP=2
  assert_eq 0 "$(lanes_done v)" "a 2 s slot run under the default cap exits 0"
  assert_eq "1 short" "$(starts v) $(mark v 3)" "one run, in the slot"
  assert_eq "0 short short" "$(rows vitest)" "one row"
  # A non-digit seam is the default, not an instant cap.
  capv w "$B" STUDIO_GATE_SHORT_SECONDS=abc LANES_SLEEP=2
  assert_eq 0 "$(lanes_done w)" "a non-digit STUDIO_GATE_SHORT_SECONDS reads as 300"
  assert_eq 1 "$(starts w)" "no re-run"
}

# ---- the learned cap (overnight throughput, Task 5) ----
# cmdkey DIR CMD… — the command's key for a gate run from DIR (gate-times.sh gate_cmd_key, #130).
cmdkey() {
  _ck_w="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)"; _ck_w="$(cd "${_ck_w:-$1}" && pwd -P)"; shift
  sh -c '. "$1/gate-times.sh"; shift; gate_cmd_key "$@"' sh "$BIN" "$_ck_w" "$@"
}
# seed_probe N SECS CMD… — N main-lane rc-0 rows of `probe` running CMD from $LR (its key) in
# the project's gate.times: the learned cap is per command (#130).
seed_probe() {
  _sp_n="$1"; _sp_s="$2"; shift 2; _sp_k="$(cmdkey "$LR" "$@")"; _sp_i=0
  while [ "$_sp_i" -lt "$_sp_n" ]; do printf '1000 probe %s 0 0 main exclusive - %s\n' "$_sp_s" "$_sp_k" >> "$(gtf)"; _sp_i=$((_sp_i + 1)); done
}
# exclusive-scan: test_gate_learned_cap_fires in (a) a 3 s test floor must stop a 20 s run (the learned value is 15 min)
test_gate_learned_cap_fires() {
  lanes_repo lcap
  seed_probe 5 1 sh -c 'sleep 20'
  lanes_bg p "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 sh "$LANES_GATE" probe -- sh -c 'sleep 20'
  assert_eq 124 "$(lanes_done p)" "the learned cap stops the run"
  assert_contains "$TMP/err.p" '^gate: probe ran past its learned cap of 15 min (4 × median of the last 5 runs of this command) — stopped (load 0→0, busy at 8: not retried)$' "the learned-cap line"
  assert_not_contains "$TMP/err.p" 'ran past [0-9]* min' "not the plain cap line"
  assert_eq "124 main exclusive" "$(rows probe | tail -n 1)" "a 124 row"
}
# exclusive-scan: test_gate_learned_cap_factor_and_setup out (d) every run is a 1 s run under a cap that cannot fire
test_gate_learned_cap_factor_and_setup() {
  lanes_repo lcapf
  seed_probe 5 1 sh -c 'sleep 6'
  seed_probe 5 1 sh -c 'sleep 20'
  printf '1000 setup 1 0 0 main exclusive -\n1000 setup 1 0 0 main exclusive -\n1000 setup 1 0 0 main exclusive -\n1000 setup 1 0 0 main exclusive -\n1000 setup 1 0 0 main exclusive -\n' >> "$(gtf)"
  # Factor 0: no learned cap, so the 3 s floor seam never applies and the run passes.
  lanes_bg a "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 STUDIO_GATE_CAP_FACTOR=0 sh "$LANES_GATE" probe -- sh -c 'sleep 6'
  assert_eq 0 "$(lanes_done a)" "factor 0: no learned cap"
  assert_not_contains "$TMP/err.a" 'ran past' "factor 0: no cap line"
  # Factor 11 reads as 4: the learned cap (15 min, 3 s seam) fires.
  lanes_bg b "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 STUDIO_GATE_CAP_FACTOR=11 sh "$LANES_GATE" probe -- sh -c 'sleep 20'
  assert_eq 124 "$(lanes_done b)" "factor 11 falls back to 4"
  assert_contains "$TMP/err.b" 'learned cap of 15 min (4 × median of the last [0-9]* runs of this command)' "with factor 4 in the line"
  # Who setup is exempt from any cap.
  lanes_bg c "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 sh "$LANES_GATE" setup -- sh -c 'sleep 6'
  assert_eq 0 "$(lanes_done c)" "setup: no learned cap"
  assert_not_contains "$TMP/err.c" 'ran past' "setup: no cap line"
}
# A history whose learned cap is clamped to STUDIO_GATE_MINUTES (here 10: the 15 min floor is
# clamped down to it) is no learned cap: the plain 10 min cap applies, so the 3 s floor seam,
# which only a learned cap uses, does not stop a 6 s run (before: the clamped 10 was learned).
# exclusive-scan: test_gate_learned_cap_clamped_is_today out (d) every run is a 1 s run under a cap that cannot fire
test_gate_learned_cap_clamped_is_today() {
  lanes_repo lcapc
  seed_probe 5 1 sh -c 'sleep 6'
  lanes_bg k "$LR" -- env STUDIO_GATE_MINUTES=10 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 sh "$LANES_GATE" probe -- sh -c 'sleep 6'
  assert_eq 0 "$(lanes_done k)" "a clamped learned cap is no learned cap: the run passes under the plain cap"
  assert_not_contains "$TMP/err.k" 'ran past' "no cap line"
}
# #130's acceptance: 50 quick passes of one probe command, and 50 old who-only rows, leave
# another command of the same who with no history of its own: it runs under the flat cap, where
# the pooled median (1 s, so the 3 s floor seam) stopped it before.
# exclusive-scan: test_gate_learned_cap_per_command out (d) a 6 s run under a 60 min flat cap that cannot fire
test_gate_learned_cap_per_command() {
  lanes_repo lcpc
  seed_probe 50 1 sh -c 'true'
  _i=0; while [ "$_i" -lt 50 ]; do printf '1000 probe 1 0 0 main exclusive -\n' >> "$(gtf)"; _i=$((_i + 1)); done
  lanes_bg u "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 sh "$LANES_GATE" probe -- sh -c 'sleep 6'
  assert_eq 0 "$(lanes_done u)" "a command with no history of its own runs under the flat cap"
  assert_not_contains "$TMP/err.u" 'ran past' "no cap line"
  assert_eq "$(cmdkey "$LR" sh -c 'sleep 6')" "$(gt_row "$(gtf)" probe | awk '{ print $9 }')" "its row carries its own key"
}
# exclusive-scan: test_gate_learned_cap_production_default out (d) a 2 s run under a 15 min floor
test_gate_learned_cap_production_default() {
  assert_contains "$BIN/studio-gate" 'STUDIO_GATE_LEARNED_FLOOR_SECONDS:-900' "the floor defaults to 900 s"
  assert_contains "$BIN/studio-gate" '^#.*STUDIO_GATE_LEARNED_FLOOR_SECONDS (default 900)' "the seam is named in the header"
  lanes_repo lcapd
  seed_probe 5 1 sh -c 'sleep 2'
  lanes_bg q "$LR" -- env STUDIO_GATE_MINUTES=60 sh "$LANES_GATE" probe -- sh -c 'sleep 2'
  assert_eq 0 "$(lanes_done q)" "a 2 s run under the production 15 min floor exits 0"
  assert_not_contains "$TMP/err.q" 'ran past' "no cap line"
  # An explicit STUDIO_GATE_SECONDS stays the cap, learned or not.
  lanes_bg r "$LR" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_SECONDS=2 sh "$LANES_GATE" probe -- sh -c 'sleep 15'
  assert_eq 124 "$(lanes_done r)" "STUDIO_GATE_SECONDS binds"
  assert_contains "$TMP/err.r" '^gate: probe ran past 60 min — stopped (load 0→0, busy at 8: not retried)$' "the plain line"
}

# ---- the retry under load (spec 2026-10-24 A2) ----
# seed_suite N — N main-lane rc-0 1 s rows of studio-test: a learned cap of 15 min
# under STUDIO_GATE_MINUTES=60, which the 3 s floor seam replaces (a learned cap the
# run cap clamps is dropped, so the run cap must sit above the 15 min floor).
# The rows carry the key of studio-test's own command (sh …/studio-dispatch test, #130).
seed_suite() {
  _ss_k="$(cmdkey "$LR" sh "$BIN/studio-dispatch" test)"; _ss_i=0
  while [ "$_ss_i" -lt "$1" ]; do printf '1000 studio-test 1 0 0 main shareable - %s\n' "$_ss_k" >> "$(gtf)"; _ss_i=$((_ss_i + 1)); done
}
# retry_suite TAG DIR [VAR=VAL…] — a shareable suite under a 3 s learned cap
# inside a 3600 s flat cap (room for a retry), the load read from $TMP/load.TAG.
retry_suite() {
  _rs_t="$1"; _rs_d="$2"; shift 2
  lanes_bg "$_rs_t" "$_rs_d" -- env STUDIO_GATE_MINUTES=60 STUDIO_GATE_LEARNED_FLOOR_SECONDS=3 \
    STUDIO_GATE_LOADAVG_FILE="$TMP/load.$_rs_t" "$@" sh "$BIN/studio-test"
}
# exclusive-scan: test_gate_retry_under_load_passes out (d) order only: the retry waits on the load file and the hold file; the short's refusal is an event wait
test_gate_retry_under_load_passes() {
  lanes_repo rtry; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  seed_suite 5
  echo 12 > "$TMP/load.r"
  retry_suite r "$A"
  lanes_wait_err r ' — running it again once, exclusive, when the load is below 8 \(waiting up to [0-9]+ s\)$'
  assert_contains "$TMP/err.r" '^gate: studio-test ran past its learned cap of 15 min (4 × median of the last 5 runs of this command) under load 12→12 (busy at 8) — running it again once, exclusive, when the load is below 8 (waiting up to 3594 s)$' "the retry line names the cap, both loads and the wait (3600 s - 2 x 3 s)"
  assert_eq "124 main shareable" "$(rows studio-test | tail -n 1)" "the first attempt's row: 124, as before"
  sleep 1
  assert_eq 1 "$(starts r)" "no second run while the load is still busy"
  assert_eq "" "$(slots)" "#115: the retry's load wait holds no machine slot"
  echo 1 > "$TMP/load.r"
  _i=0; while [ "$(starts r)" -lt 2 ] && [ "$_i" -lt 300 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq 2 "$(starts r)" "the retry starts once the load drops"
  lanes_gut s "$B"; lanes_go s
  lanes_wait_err s '; short lane: beside exclusive$'
  assert_eq 0 "$(starts s)" "no short check beside the exclusive retry"
  lanes_go r
  assert_eq 0 "$(lanes_done r)" "the retry passes: exit 0"
  assert_contains "$TMP/err.r" '^gate: studio-test passed on the retry ([0-9]* s, exclusive, load 1→1)$' "the pass line"
  assert_eq "0 main:retry exclusive" "$(rows studio-test | tail -n 1)" "the retry's row: lane main:retry, class exclusive"
  assert_eq 1 "$(sh -c '. "$1/gate-times.sh"; gate_times_holds "$2" studio-test' sh "$BIN" "$(gtf)" | wc -l | awk '{ print ($1 == 6) }')" "a passing retry is a timing row (5 seeded + 1)"
  assert_eq 0 "$(lanes_done s)" "the short runs after the retry"
  assert_eq "" "$(slots)" "#115: every machine slot is given back"
}
# exclusive-scan: test_gate_retry_times_out_twice in (a) two 3 s caps and a 1 s load wait must fire on runs that hold for 30 s
test_gate_retry_times_out_twice() {
  lanes_repo rtw; A="$(lanes_wt A)"
  seed_suite 5
  echo 12.5 > "$TMP/load.t"
  retry_suite t "$A" STUDIO_GATE_LOAD_WAIT_SECONDS=1
  assert_eq 124 "$(lanes_done t)" "the retry also hits the cap: 124"
  assert_contains "$TMP/err.t" '^gate: load still 12.5/8 after 1 s — running it again anyway$' "the wait ran out and said so"
  assert_contains "$TMP/err.t" '^gate: studio-test timed out twice — [0-9]* s under load 12.5→12.5, then [0-9]* s exclusive under load 12.5→12.5 (busy at 8) — stopped$' "the stop line has both durations and the loads"
  assert_eq 2 "$(starts t)" "two runs, no third"
  assert_eq "124 main shareable
124 main:retry exclusive" "$(rows studio-test | tail -n 2)" "two 124 rows"
  assert_missing "$LR/.studio/gate.lock" "the lane is released"
}
# exclusive-scan: test_gate_retry_not_when_idle_or_no_room in (a) 3 s caps must fire on runs that hold for 30 s
test_gate_retry_not_when_idle_or_no_room() {
  lanes_repo ridl; A="$(lanes_wt A)"
  seed_suite 5
  echo 0.5 > "$TMP/load.i"
  retry_suite i "$A"
  assert_eq 124 "$(lanes_done i)" "idle: a cap stop is a stop"
  assert_contains "$TMP/err.i" '^gate: studio-test ran past its learned cap of 15 min (4 × median of the last 5 runs of this command) — stopped (load 0.5→0.5, busy at 8: not retried)$' "the stop line carries the readings"
  assert_eq 1 "$(starts i)" "idle: no retry"
  echo 9 > "$TMP/load.n"
  lanes_bg n "$A" -- env STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=3 STUDIO_GATE_LOADAVG_FILE="$TMP/load.n" sh "$BIN/studio-test"
  assert_eq 124 "$(lanes_done n)" "busy but the cap is the flat cap: a stop"
  assert_contains "$TMP/err.n" '^gate: studio-test ran past 1 min — stopped (load 9→9, busy at 8: no room for a second run inside the 3 s cap)$' "no room, said so"
  assert_eq 1 "$(starts n)" "no room: no retry"
}

# exclusive-scan: test_gate_retry_not_after_a_signal in (b) a TERM reaches the gate while a TERM-ignoring run holds; the cap then fires on it
test_gate_retry_not_after_a_signal() {
  lanes_repo rsig; A="$(lanes_wt A)"
  seed_suite 5
  echo 12 > "$TMP/load.g"
  retry_suite g "$A" LANES_TRAP=1
  lanes_wait_mark '^s g '
  kill -TERM "$(cat "$TMP/pid.g")"
  lanes_done g > /dev/null
  assert_eq 1 "$(starts g)" "a run a signal reached is not run again, though the cap then fired under load"
  assert_not_contains "$TMP/err.g" 'running it again' "no retry line"
  assert_contains "$TMP/err.g" '— stopped (load 12→12, busy at 8: not retried)$' "the stop line says not retried"
  assert_eq 0 "$(rows studio-test | grep -c 'main:retry')" "no retry row"
}

# exclusive-scan: test_lanes_demote_reruns_once out (d) order only: event waits on the hand-off line and marks
test_lanes_demote_reruns_once() {
  lanes_repo dem; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_go g
  gut_bg g "$B" LANES_DEMOTE=import
  lanes_wait_err g '^gate: studio-test-file needs the main lane \(import\) — waiting for it$'
  assert_eq 0 "$(demotes)" "the gate removed the demote file"
  lanes_go suite
  assert_eq 0 "$(lanes_done g)" "the exit status is the main-lane re-run's"
  assert_eq 0 "$(lanes_done suite)" "the suite exits 0"
  assert_eq 2 "$(starts g)" "the command ran twice"
  assert_eq "short main" "$(markn g 1 3) $(markn g 2 3)" "first in the slot, then in the main lane"
  assert_eq "1 short short
0 main:demoted short" "$(rows studio-test-file)" "rows: the demoted attempt (rc 1, short), then main:demoted"
  assert_eq 0 "$(demotes)" "no demote file is left"
}

# exclusive-scan: test_lanes_demoted_rerun_cannot_demote out (d) event waits only
test_lanes_demoted_rerun_cannot_demote() {
  lanes_repo dem2; B="$(lanes_wt B)"
  lanes_go g
  gut_bg g "$B" LANES_DEMOTE=import
  assert_eq 0 "$(lanes_done g)" "the re-run exits 0"
  _gp="$(cat "$TMP/pid.g" 2>/dev/null)"
  case "$(markn g 1 6)" in */.studio/gate.short.demote."$_gp") _d1=yes ;; *) _d1="no: $(markn g 1 6)" ;; esac
  assert_eq yes "$_d1" "the slot run's env names the gate's demote file"
  assert_eq "main none" "$(markn g 2 3) $(markn g 2 6)" "the re-run's env has no STUDIO_GATE_DEMOTE"
  assert_eq 2 "$(starts g)" "exactly two runs"
  assert_eq 2 "$(rows studio-test-file | grep -c '')" "two rows"
}

# exclusive-scan: test_lanes_demote_empty_file_no_reason out (d) event waits only
test_lanes_demote_empty_file_no_reason() {
  lanes_repo dempty; B="$(lanes_wt B)"
  # Preflight C5: a child that only touches the file (spec §7) still demotes.
  cat > "$B/web-tools/node_modules/.bin/vitest" <<'EOF'
#!/bin/sh
printf 's %s %s\n' "${LANES_TAG:-t}" "${STUDIO_GATE_LANE:--}" >> "$LANES_MARKS"
[ -z "${STUDIO_GATE_DEMOTE:-}" ] || { : > "$STUDIO_GATE_DEMOTE"; exit 1; }
exit 0
EOF
  capv e "$B"
  assert_eq 0 "$(lanes_done e)" "the re-run exits 0"
  assert_contains "$TMP/err.e" '^gate: vitest needs the main lane (no reason given) — waiting for it$' "an empty demote file reads as no reason given"
  assert_eq "2 short main" "$(starts e) $(markn e 1 3) $(markn e 2 3)" "re-run once in the main lane"
  assert_eq "1 short short
0 main:demoted short" "$(rows vitest)" "rows: short then main:demoted"
}

# exclusive-scan: test_lanes_short_cap_term_ignorer in (a) the KILL must land inside the 10-15 s straggler window
test_lanes_short_cap_term_ignorer() {
  lanes_repo trapc; B="$(lanes_wt B)"
  # The 6 s cap leaves the niced stub time to mark and ignore TERM under load (final review I2).
  capv t "$B" LANES_TRAP=1 LANES_SLEEP=30 STUDIO_GATE_SHORT_SECONDS=6
  lanes_wait_mark '^s t short '
  _p1="$(markn t 1 5)"
  # Review Focus 5: the re-run's mark comes after the 6 s cap and the 10 s KILL.
  lanes_wait_mark '^s t main '
  _alive=no; kill -0 "$_p1" 2>/dev/null && _alive=yes
  assert_eq no "$_alive" "the TERM-ignoring slot child is KILLed before the main-lane re-run starts"
  assert_contains "$TMP/err.t" "^gate: vitest ran past the short lane's 5 min — stopped; running it again in the main lane\$" "the hand-off line"
  # Preflight F22: the re-run ignores TERM and sleeps 30 s too; end it here.
  _p2="$(markn t 2 5)"
  pkill -KILL -P "$_p2" 2>/dev/null; kill -KILL "$_p2" 2>/dev/null
  assert_eq 137 "$(lanes_done t)" "the KILLed re-run's status, never 124"
  assert_eq "124 short short
137 main:demoted short" "$(rows vitest)" "rows: 124 in the slot, then the re-run"
}

# exclusive-scan: test_lanes_demote_then_signal_no_rerun out (b) the TERM goes to a gate this test started, after its demote file; no window
test_lanes_demote_then_signal_no_rerun() {
  lanes_repo dsig; B="$(lanes_wt B)"
  lanes_go g
  gut_bg g "$B" LANES_DEMOTE=import LANES_DEMOTE_SLEEP=30
  lanes_wait_file "$LR/.studio/gate.short.demote.*"
  kill -TERM "$(cat "$TMP/pid.g")"
  assert_eq 143 "$(lanes_done g)" "TERM after the child asked to demote exits 143"
  assert_eq 1 "$(starts g)" "no re-run"
  assert_eq 0 "$(demotes)" "the demote file is removed"
  assert_eq "143 short short" "$(rows studio-test-file)" "one row, 143"
  assert_not_contains "$TMP/err.g" 'needs the main lane' "no hand-off line"
}

# ---- final review fixes (I1, I3, M1-M4, T9) ----

# polling TAG — true once TAG's gate has a sleep child: it is in its wait loop.
polling() { _pl_p="$(cat "$TMP/pid.$1" 2>/dev/null)"; [ -n "$_pl_p" ] && pgrep -P "$_pl_p" -x sleep >/dev/null 2>&1; }

# I1: a live mutex owner at an exclusive caller's first polls; once it is gone,
# the first line printed names the slot's holder, never a blank one.
# exclusive-scan: test_lanes_busy_mutex_first_poll_names_slot_holder out (d) event waits only: the waiter's sleep child, then its line
test_lanes_busy_mutex_first_poll_names_slot_holder() {
  lanes_repo bmx; B="$(lanes_wt B)"
  lanes_vitest v "$B"; lanes_wait_mark '^s v short '
  _vp="$(cat "$TMP/pid.v" 2>/dev/null)"
  sleep 60 & _sp=$!
  ln -s "$_sp" "$LR/.studio/gate.lock.mutex"
  lanes_go x; lanes_x x "$LR"
  _lanes_poll polling x
  assert_eq "" "$(cat "$TMP/err.x" 2>/dev/null)" "nothing is printed while every poll finds the mutex busy"
  rm -f "$LR/.studio/gate.lock.mutex"
  lanes_wait_err x 'short lane\)$'
  assert_eq "gate: waiting for vitest (pid $_vp, short lane)" "$(head -n 1 "$TMP/err.x")" "the first line names the slot's holder"
  lanes_go v
  assert_eq "0 0" "$(lanes_done v) $(lanes_done x)" "both exit 0"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
}

# M3: a lane dir naming the caller's own pid (a SIGKILLed gate's, reused) while
# it holds nothing is stale: the caller never waits on itself.
# exclusive-scan: test_lanes_own_pid_lane_is_stale out (d) event waits only
test_lanes_own_pid_lane_is_stale() {
  lanes_repo ownpid
  for _l in gate.lock gate.short; do
    mkdir -p "$LR/.studio/$_l"; printf 'ghost\n' > "$LR/.studio/$_l/who"
    lanes_go "o$_l"
    lanes_bg "o$_l" "$LR" -- sh -c 'printf "%s\n" "$$" > "$1/pid"; shift; exec "$@"' x "$LR/.studio/$_l" \
      sh "$LANES_GATE" x -- sh -c 'exec sh "$0"' "$LANES_STUB"
    assert_eq 0 "$(lanes_done "o$_l")" "a $_l naming the caller's own pid is reclaimed: the run exits 0"
    assert_eq main "$(mark "o$_l" 3)" "and runs in the main lane ($_l)"
    assert_missing "$LR/.studio/$_l" "the lane is released ($_l)"
  done
}

# M2: a demote file left under the gate's pid (a SIGKILLed gate's) never turns
# a passing slot run into a re-run.
# exclusive-scan: test_lanes_stale_own_demote_file_ignored out (d) event waits only
test_lanes_stale_own_demote_file_ignored() {
  lanes_repo sdem; B="$(lanes_wt B)"
  lanes_go v
  lanes_bg v "$B/web-tools" -- sh -c 'printf "stale\n" > "$1.$$"; shift; exec "$@"' x "$LR/.studio/gate.short.demote" \
    sh "$LANES_GATE" vitest -- node_modules/.bin/vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts
  assert_eq 0 "$(lanes_done v)" "the slot run exits 0"
  assert_eq "1 short" "$(starts v) $(mark v 3)" "one run, in the slot: no re-run"
  assert_not_contains "$TMP/err.v" 'needs the main lane' "no hand-off line"
  assert_eq "0 short short" "$(rows vitest)" "one row"
  assert_eq 0 "$(demotes)" "no demote file is left"
}

# M1: a TERM landing after a demoting slot run ended (the gate.times mutex
# wait) keeps the exit 128+n and prints no re-run line.
# exclusive-scan: test_lanes_late_signal_no_rerun_line in (b) the TERM must land inside the ~5 s post-command mutex wait
test_lanes_late_signal_no_rerun_line() {
  lanes_repo lsig; B="$(lanes_wt B)"
  sleep 60 & _sp=$!
  cat > "$B/web-tools/node_modules/.bin/vitest" <<'STUB'
#!/bin/sh
printf 's %s %s\n' "${LANES_TAG:-t}" "${STUDIO_GATE_LANE:--}" >> "$LANES_MARKS"
[ -n "${STUDIO_GATE_DEMOTE:-}" ] || exit 0
printf 'import\n' > "$STUDIO_GATE_DEMOTE"
ln -s "$LATE_SP" "$LATE_MX"
echo $$ > "$LATE_CP"
exit 1
STUB
  # Its own cpid file: test_lanes_signal_after_command_keeps_rc leaves late.cpid in this TMP.
  rm -f "$TMP/lsig.cpid"
  capv d "$B" LATE_SP="$_sp" LATE_MX="$LR/.studio/gate.lock.mutex" LATE_CP="$TMP/lsig.cpid"
  lanes_wait_file "$TMP/lsig.cpid"
  lanes_wait_mark '^s d short'
  _lanes_poll gone "$(cat "$TMP/lsig.cpid")"
  sleep 1
  _gp="$(cat "$TMP/pid.d" 2>/dev/null)"
  _alive=no; kill -0 "$_gp" 2>/dev/null && _alive=yes
  assert_eq yes "$_alive" "the gate is still in its post-command mutex wait"
  kill -TERM "$_gp"
  assert_eq 143 "$(lanes_done d)" "a TERM after the demoting run ended exits 143"
  assert_not_contains "$TMP/err.d" 'needs the main lane' "no re-run line is printed"
  assert_eq 1 "$(starts d)" "no re-run"
  assert_eq "1 short short" "$(rows vitest)" "the slot run's row is kept"
  rm -f "$LR/.studio/gate.lock.mutex"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
}

# I3: a leak in the slot attempt is sticky: the demoted re-run passes, yet the
# gate exits 1 and the re-run's row records 1 (fail closed, spec §8).
# exclusive-scan: test_lanes_leak_sticky_across_demote out (d) event waits only
test_lanes_leak_sticky_across_demote() {
  lanes_repo leak; B="$(lanes_wt B)"
  lanes_go g
  gut_bg g "$B" LANES_DEMOTE=import LANES_LEAK=1
  assert_eq 1 "$(lanes_done g)" "a leaked slot attempt fails the gate although the re-run passed"
  assert_eq "short main" "$(markn g 1 3) $(markn g 2 3)" "first in the slot, then in the main lane"
  assert_contains "$TMP/err.g" '^gate: project.godot gained the per-worktree user:// setting (config/use_custom_user_dir) — removed; this run is not trusted$' "the leak is named"
  assert_eq "1 short short
1 main:demoted short" "$(rows studio-test-file)" "rows: the leaked attempt, then the re-run with 1"
}

# M4: the physical core count is a static fact (§7), read once per gate, not per poll.
# exclusive-scan: test_lanes_phys_cores_read_once out (d) event waits on the waiting line; the 2 s pause only lets polls repeat
test_lanes_phys_cores_read_once() {
  lanes_repo cores; A="$(lanes_wt A)"; B="$(lanes_wt B)"
  mkdir -p "$TMP/fakebin"
  printf '#!/bin/sh\necho Darwin\n' > "$TMP/fakebin/uname"
  printf '#!/bin/sh\ncase "$*" in *hw.physicalcpu*) echo x >> "%s"; echo 4 ;; *) exec /usr/sbin/sysctl "$@" ;; esac\n' "$TMP/cores.log" > "$TMP/fakebin/sysctl"
  chmod +x "$TMP/fakebin/uname" "$TMP/fakebin/sysctl"; rm -f "$TMP/cores.log"
  lanes_suite suite "$A"; lanes_wait_mark '^s suite '
  lanes_go c
  lanes_bg c "$B" -- env -u STUDIO_GATE_PHYS_CORES PATH="$TMP/fakebin:$PATH" STUDIO_GATE_LOADAVG=99 sh "$BIN/studio-test" --file tests/unit/a.gd
  lanes_wait_err c 'short lane: load'
  assert_contains "$TMP/err.c" '; short lane: load 99/8$' "the stub's count is read (4 cores: 99/8)"
  sleep 2
  lanes_go suite
  assert_eq "0 0" "$(lanes_done suite) $(lanes_done c)" "both exit 0"
  assert_eq 1 "$(grep -c '' "$TMP/cores.log" 2>/dev/null)" "the core count is read once, not on every poll"
}

# T9 / claim 7's edge: a run cap equal to the slot's cap binds: 124, no re-run.
# exclusive-scan: test_lanes_short_cap_equal_run_cap_is_124 in (a) a 4 s run cap must fire on a 15 s run
test_lanes_short_cap_equal_run_cap_is_124() {
  lanes_repo eqcap; B="$(lanes_wt B)"
  capv v "$B" STUDIO_GATE_MINUTES=5 STUDIO_GATE_SECONDS=4 STUDIO_GATE_SHORT_SECONDS=4 LANES_SLEEP=15
  assert_eq 124 "$(lanes_done v)" "CAP_SECS == SHORT_SECS: the run cap binds, 124"
  assert_eq 0 "$(grep -c '^s v main ' "$LANES_MARKS")" "no re-run in the main lane"
  assert_eq "124 short short" "$(rows vitest)" "one row: 124 in the slot"
  assert_contains "$TMP/err.v" '^gate: vitest ran past 5 min — stopped (load 0→0, busy at 8: not retried)$' "today's run-cap line"
  assert_not_contains "$TMP/err.v" 'main lane' "no hand-off line"
}

# Review fixes (#115): a windowed run excludes every gate run on the machine,
# whatever its project's N or lane; a nested gate in another project never
# waits on its own parent; studio-run takes no slot; a want blocks others for
# at most STUDIO_GATE_WANTW_MAX_SECONDS; a dead waiter's slotwait is dropped.
test_machine_windowed_excludes_every_run() {
  lanes_repo xa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo xb; PB="$LR"; lanes_heavy "$PB" 3; B="$(lanes_wt B)"; lanes_heavy "$B" 3
  lanes_repo xc; PC="$LR"; lanes_heavy "$PC" 3
  lanes_win W "$PA"; lanes_wait_mark '^s W '
  _wp="$(cat "$TMP/pid.W")"
  assert_eq "$_wp" "$(cat "$STUDIO_MACHINE_DIR/heavy.windowed/pid" 2>/dev/null)" "the windowed holder owns the machine-wide marker"
  lanes_go h; lanes_go v; lanes_go S
  lanes_suite h "$PB"
  lanes_vitest v "$B"
  lanes_bg S "$PC" -- sh "$LANES_GATE" setup -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_err h 'waiting for a machine slot'
  lanes_wait_err v 'waiting for a windowed run'
  lanes_wait_err S 'waiting for a windowed run'
  assert_contains "$TMP/err.h" '^gate: waiting for a machine slot — probe in xa (pid [0-9][0-9]*, windowed)$' "a heavy run of a project with a larger N waits"
  assert_contains "$TMP/err.v" '^gate: waiting for a windowed run — probe in xa (pid [0-9][0-9]*, windowed)$' "a short-lane check waits"
  assert_contains "$TMP/err.S" '^gate: waiting for a windowed run — probe in xa (pid [0-9][0-9]*, windowed)$' "who setup waits"
  assert_eq "0 0 0" "$(starts h) $(starts v) $(starts S)" "nothing runs inside the window"
  lanes_go W
  assert_eq 0 "$(lanes_done W)" "the windowed run exits 0"
  assert_eq "0 0 0" "$(lanes_done h) $(lanes_done v) $(lanes_done S)" "then the rest run"
  assert_eq "no no no" "$(lanes_overlap W h) $(lanes_overlap W v) $(lanes_overlap W S)" "none overlapped the window"
  assert_missing "$STUDIO_MACHINE_DIR/heavy.windowed" "the marker goes with the run"
  assert_eq "" "$(ls "$STUDIO_MACHINE_DIR/heavy.light" 2>/dev/null)" "no light entry is left"
}

test_machine_nested_other_project_no_deadlock() {
  lanes_repo na; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo nc; PC="$LR"; lanes_heavy "$PC" 1
  lanes_go o; lanes_go w
  lanes_bg o "$PA" -- sh "$LANES_GATE" outer -- sh -c 'cd "$1" && exec sh "$2" inner -- sh "$3"' sh "$PC" "$LANES_GATE" "$LANES_STUB"
  assert_eq 0 "$(lanes_done o)" "a gate nested in another project runs under its parent's slot"
  assert_eq 1 "$(starts o)" "the inner command ran"
  assert_not_contains "$TMP/err.o" 'waiting' "and never waited on its own parent"
  lanes_bg w "$PA" -- sh "$LANES_GATE" --windowed outer -- sh -c 'cd "$1" && exec sh "$2" inner -- sh "$3"' sh "$PC" "$LANES_GATE" "$LANES_STUB"
  assert_eq 0 "$(lanes_done w)" "under a windowed holder too"
  assert_not_contains "$TMP/err.w" 'waiting' "no wait for its own window"
}

test_machine_studio_run_takes_no_slot() {
  lanes_repo ra; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo rb; PB="$LR"; lanes_heavy "$PB" 1
  lanes_suite h "$PA"; lanes_wait_mark '^s h '
  lanes_go r
  lanes_bg r "$PB" -- sh "$LANES_GATE" studio-run -- sh -c 'exec sh "$0"' "$LANES_STUB"
  assert_eq 0 "$(lanes_done r)" "studio-run runs while the one slot is held"
  assert_eq yes "$(lanes_overlap h r)" "beside the heavy run"
  lanes_go h; assert_eq 0 "$(lanes_done h)" "the heavy run exits 0"
}

# lanes_hold TAG DIR [--windowed] — a gate run (who hold) that marks `s TAG`, holds
# until $LANES_HOLD_DIR/hold-TAG exists (up to 120 s, past the stub's 30 s: a
# loaded machine can take longer than that to set the rest of a test up), then
# marks `e TAG`. Release it with lanes_unhold TAG.
lanes_hold() {
  lanes_bg "$1" "$2" -- sh "$LANES_GATE" ${3:-} hold -- sh -c '
    printf "s %s\n" "$2" >> "$LANES_MARKS"
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
    printf "e %s\n" "$2" >> "$LANES_MARKS"' sh "$LANES_HOLD_DIR/hold-$1" "$1"
}
lanes_unhold() { : > "$LANES_HOLD_DIR/hold-$1"; }

test_machine_want_blocks_for_a_bounded_time() {
  lanes_repo ta; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo tb; PB="$LR"
  lanes_repo tc; PC="$LR"; lanes_heavy "$PC" 2
  # 20 s: h2's own start can take more than 8 s on a loaded machine (review 4).
  STUDIO_GATE_WANTW_MAX_SECONDS=20; export STUDIO_GATE_WANTW_MAX_SECONDS
  lanes_hold h1 "$PA"; lanes_wait_mark '^s h1'
  lanes_win W "$PB"; lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.wantw/*"
  lanes_go h2; lanes_suite h2 "$PC"
  lanes_wait_err h2 'windowed, waiting'
  assert_eq 0 "$(starts h2)" "a fresh want holds a new heavy run back"
  lanes_wait_mark '^s h2 '
  assert_eq 1 "$(starts h2)" "past the bound, the heavy run takes the free slot"
  lanes_wait_err W 'no longer holding back'
  assert_contains "$TMP/err.W" '^gate: windowed: waited [0-9][0-9]* s for every machine slot — no longer holding back other runs; still waiting$' "the windowed waiter says so once"
  assert_eq 0 "$(starts W)" "and keeps waiting"
  unset STUDIO_GATE_WANTW_MAX_SECONDS
  lanes_unhold h1; lanes_go W
  assert_eq "0 0 0" "$(lanes_done h1) $(lanes_done h2) $(lanes_done W)" "all exit 0"
  assert_eq "no no" "$(lanes_overlap W h1) $(lanes_overlap W h2)" "the window still overlapped nothing"
}

# Review round 2 (#115).
# 1: no hold-and-wait. outer (A) holds the one slot; other (B) takes B's lane and
# waits for a slot; outer's nested gate in B must get B's lane, or all three hang.
test_machine_no_hold_and_wait() {
  lanes_repo ha; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo hb; PB="$LR"; lanes_heavy "$PB" 1
  lanes_go o; lanes_go b
  lanes_bg o "$PA" -- sh "$LANES_GATE" outer -- sh -c '
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3" inner -- sh "$4"' sh "$TMP/nest-go" "$PB" "$LANES_GATE" "$LANES_STUB"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy/0/pid"
  lanes_suite b "$PB"
  lanes_wait_err b '^gate: waiting for a machine slot'
  : > "$TMP/nest-go"
  assert_eq 0 "$(lanes_done o)" "outer's nested gate in B gets B's lane: the waiter for a slot does not hold it"
  assert_eq 0 "$(lanes_done b)" "the waiter runs once outer is done"
  assert_eq no "$(lanes_overlap o b)" "one slot: never together"
  assert_contains "$TMP/err.b" '^gate: waiting for a machine slot — outer in ha (pid [0-9][0-9]*)$' "the waiter named the slot holder"
}
# 2: the exemption reaches a grandchild: windowed (A) → mid (B) → inner (C).
test_machine_nested_grandchild() {
  lanes_repo ga; PA="$LR"; lanes_repo gb; PB="$LR"; lanes_repo gc; PC="$LR"
  lanes_go g
  lanes_bg g "$PA" -- sh "$LANES_GATE" --windowed outer -- sh -c '
    cd "$1" && exec sh "$2" mid -- sh -c '"'"'cd "$1" && exec sh "$2" inner -- sh "$3"'"'"' sh "$3" "$2" "$4"' \
    sh "$PB" "$LANES_GATE" "$PC" "$LANES_STUB"
  assert_eq 0 "$(lanes_done g)" "a grandchild gate in a third project runs under the grandparent's window"
  assert_eq 1 "$(starts g)" "the innermost command ran"
  assert_not_contains "$TMP/err.g" 'waiting' "nobody waited on the grandparent"
}
# 3: setup's budget starts when its command starts, not while it waits for a window.
# The budget is 10 s (whole-second stamps and the post-command work count too;
# review 4) and the wait for the window is longer: 11 s.
test_machine_setup_budget_skips_the_wait() {
  lanes_repo sa; PA="$LR"
  lanes_repo sb; PB="$LR"
  printf '{"engine": "godot4", "gate_short_lane": "on", "worktree_setup": "true"}\n' > "$PB/.studio/config.json"
  lanes_hold W "$PA" --windowed; lanes_wait_mark '^s W'
  lanes_bg S "$PB" -- env STUDIO_SETUP_TIMEOUT_SECONDS=10 STUDIO_SETUP_POLL_SECONDS=0.1 sh "$BIN/studio-setup"
  lanes_wait_file "$PB/.studio/gate.slotwait/*"
  sleep 11
  lanes_unhold W
  assert_eq 0 "$(lanes_done W)" "the windowed run exits 0"
  assert_eq 0 "$(lanes_done S)" "setup waited for the window, then ran inside its own 10 s budget"
  assert_not_contains "$TMP/err.S" 'worktree setup failed' "no timeout"
}
# 4 (extends test_machine_dir_unwritable_fails_open): a machine dir that exists but is read-only.
test_machine_dir_read_only_fails_open() {
  lanes_repo mro
  _ro="$TMP/ro-machine"; mkdir -p "$_ro/heavy"; chmod 555 "$_ro"; STUDIO_MACHINE_DIR="$_ro"
  lanes_go u; lanes_suite u "$LR"
  assert_eq 0 "$(lanes_done u)" "a read-only machine dir never hangs a gate"
  assert_contains "$TMP/err.u" '^gate: machine dir .*/ro-machine cannot be written — running without a machine slot$' "one line says so"
  chmod 755 "$_ro"
  _lf="$TMP/lightfile-machine"; mkdir -p "$_lf/heavy"; : > "$_lf/heavy.light"; STUDIO_MACHINE_DIR="$_lf"
  lanes_go r
  lanes_bg r "$LR" -- sh "$LANES_GATE" studio-run -- sh -c 'exec sh "$0"' "$LANES_STUB"
  assert_eq 0 "$(lanes_done r)" "a light entry that cannot be written never hangs a gate"
  assert_contains "$TMP/err.r" '^gate: machine dir .*/lightfile-machine cannot be written — running without a machine slot$' "one line says so"
  # Round 3: a read-only dir holding a dead owner's mutex link never spins.
  _rl="$TMP/ro-link-machine"; mkdir -p "$_rl/heavy"; ln -s 999999 "$_rl/heavy.mutex"; chmod 555 "$_rl"; STUDIO_MACHINE_DIR="$_rl"
  lanes_go u2; lanes_suite u2 "$LR"
  assert_eq 0 "$(lanes_done u2)" "a read-only dir with a leftover mutex link never hangs a gate"
  assert_contains "$TMP/err.u2" '^gate: machine dir .*/ro-link-machine cannot be written — running without a machine slot$' "one line says so"
  chmod 755 "$_rl"
}
# 5: first come, first served — a want holds back only runs that began waiting after it.
test_machine_want_first_come_first_served() {
  lanes_repo fa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo fb; PB="$LR"
  lanes_repo fc; PC="$LR"; lanes_heavy "$PC" 1
  lanes_suite h1 "$PA"; lanes_wait_mark '^s h1 '
  lanes_go h2; lanes_suite h2 "$PC"; lanes_wait_file "$PC/.studio/gate.slotwait/*"
  next_second
  lanes_go W; lanes_win W "$PB"; lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.wantw/*"
  lanes_go h1
  assert_eq "0 0 0" "$(lanes_done h1) $(lanes_done h2) $(lanes_done W)" "all exit 0"
  assert_eq "h1 h2 W" "$(awk '$1 == "s" { printf "%s%s", s, $2; s = " " }' "$LANES_MARKS")" "the earlier heavy waiter runs before the later windowed want"
  assert_eq "no no" "$(lanes_overlap W h1) $(lanes_overlap W h2)" "the window overlapped nothing"
}
# 6: a light run that started first holds a windowed run back until it ends.
test_machine_windowed_waits_for_a_light_run() {
  lanes_repo la; PA="$LR"; lanes_repo lb; PB="$LR"
  lanes_bg r "$PA" -- sh "$LANES_GATE" studio-run -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_mark '^s r '
  lanes_win W "$PB"
  lanes_wait_err W '^gate: windowed: waiting for every machine slot'
  assert_contains "$TMP/err.W" '^gate: windowed: waiting for every machine slot — studio-run in la (pid [0-9][0-9]*)$' "it names the light run"
  assert_eq 0 "$(starts W)" "and waits for it"
  lanes_go r; lanes_go W
  assert_eq "0 0" "$(lanes_done r) $(lanes_done W)" "both exit 0"
  assert_eq no "$(lanes_overlap r W)" "never together"
}
# 10: a nested --windowed gate gets no window of its own, and says so.
test_machine_nested_windowed_says_so() {
  lanes_repo wa; PA="$LR"; lanes_repo wc; PC="$LR"
  lanes_go n
  lanes_bg n "$PA" -- sh "$LANES_GATE" outer -- sh -c 'cd "$1" && exec sh "$2" --windowed probe -- sh "$3"' sh "$PC" "$LANES_GATE" "$LANES_STUB"
  assert_eq 0 "$(lanes_done n)" "it runs"
  assert_contains "$TMP/err.n" '^gate: windowed: nested under pid [0-9][0-9]*'"'"'s machine entry — no window of its own$' "one line says so"
  assert_eq "windowed:nested" "$(gt_row "$PC/.studio/gate.times" probe | awk '{ print $6 }')" "its row is marked nested"
}

# Review round 3 (#115).
# 1: under contention for the machine mutex (0.1 s polls, many waiters) no gate
# reads a vanished link or slot dir as "cannot be written" and fails open.
test_machine_contention_never_fails_open() {
  # Every repo first: under load their setup can outlast a stub's 30 s hold. The
  # holder holds on its own file for up to 120 s. Tags differ in more than case
  # (macOS: err.w1 and err.W1 are one file).
  lanes_repo cta; PA="$LR"; lanes_heavy "$PA" 1
  for _k in 1 2 3 4 5 6; do lanes_repo "ct$_k"; lanes_heavy "$LR" 1; done
  lanes_repo ctv1; lanes_repo ctv2
  lanes_bg h "$PA" -- sh "$LANES_GATE" hold -- sh -c '
    printf "s h\n" >> "$LANES_MARKS"
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
    printf "e h\n" >> "$LANES_MARKS"' sh "$LANES_HOLD_DIR/hold-h"
  lanes_wait_mark '^s h'
  for _k in 1 2 3 4 5 6; do lanes_go "w$_k"; lanes_suite "w$_k" "$TMP/ct$_k"; done
  lanes_go v1; lanes_win v1 "$TMP/ctv1"
  lanes_go v2; lanes_win v2 "$TMP/ctv2"
  for _k in 1 2 3 4 5 6; do lanes_wait_err "w$_k" 'waiting for a machine slot'; done
  lanes_wait_err v1 'windowed: waiting'; lanes_wait_err v2 'windowed: waiting'
  next_second; next_second   # let them contend for the mutex for a while
  assert_eq 0 "$(awk '$1 == "s" && $2 != "h" { n++ } END { print n + 0 }' "$LANES_MARKS")" "nobody ran inside the holder's run"
  : > "$LANES_HOLD_DIR/hold-h"
  for _t in h w1 w2 w3 w4 w5 w6 v1 v2; do assert_eq 0 "$(lanes_done "$_t")" "$_t exits 0"; done
  _open=0; _over=0
  for _t in w1 w2 w3 w4 w5 w6 v1 v2; do
    ! grep -q 'cannot be written' "$TMP/err.$_t" || _open=$((_open + 1))
    for _u in h w1 w2 w3 w4 w5 w6 v1 v2; do
      [ "$_t" = "$_u" ] || [ "$(lanes_overlap "$_t" "$_u")" = no ] || _over=$((_over + 1))
    done
  done
  assert_eq 0 "$_open" "no waiter printed a false 'cannot be written'"
  assert_eq 0 "$_over" "heavy_slots 1, and windows: no two runs ever overlapped"
}
# 2: an exclusive caller waiting for the machine keeps its project reservation (D5):
# a later shareable caller in its project never overtakes it.
test_machine_exclusive_keeps_reservation() {
  lanes_repo era; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo erx; PX="$LR"; lanes_heavy "$PX" 1
  lanes_suite h "$PA"; lanes_wait_mark '^s h '
  lanes_go X; lanes_x X "$PX"; lanes_wait_err X 'waiting for a machine slot'
  next_second
  lanes_go Y; lanes_suite Y "$PX"
  lanes_wait_err Y 'waiting for'
  assert_eq 0 "$(starts Y)" "the later shareable caller waits"
  lanes_go h
  assert_eq "0 0 0" "$(lanes_done h) $(lanes_done X) $(lanes_done Y)" "all exit 0"
  assert_eq "h X Y" "$(awk '$1 == "s" { printf "%s%s", s, $2; s = " " }' "$LANES_MARKS")" "the waiting exclusive caller runs before the later one"
}
# 4: a machine mutex held by a stuck owner never keeps the project lane: after a
# few seconds the waiter gives the lane back, so a nested gate in its project runs.
test_machine_stuck_mutex_frees_the_lane() {
  lanes_repo sm; P="$LR"
  # The fake owner lives until the test kills it (X needs 50 busy polls first).
  # Its args name studio-gate (live_gate), and Z below is its own child: a nested
  # gate is one whose machine holder is an ancestor (review 7).
  rm -f "$TMP/sm-go"
  ( cd "$P" && LANES_TAG=Z exec sh -c '
      i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
      STUDIO_GATE_MACH_HELD=$$ sh "$2" z -- sh -c "exec sh \"\$0\"" "$3"
      sleep 300' sh "$TMP/sm-go" "$LANES_GATE" "$LANES_STUB" studio-gate ) >/dev/null 2>&1 & _fp=$!
  mkdir -p "$STUDIO_MACHINE_DIR/heavy/0"; printf '%s\n' "$_fp" > "$STUDIO_MACHINE_DIR/heavy/0/pid"
  ln -s "$_fp" "$STUDIO_MACHINE_DIR/heavy.mutex"
  lanes_go X; lanes_x X "$P"
  lanes_wait_err X "waiting for the machine's mutex"
  assert_contains "$TMP/err.X" "^gate: waiting for the machine's mutex (pid $_fp) — the project lane is free meanwhile\$" "one line names the stuck owner"
  # Review 4 (3): a waiter whose first try hit the busy mutex is registered too.
  _xp="$(cat "$TMP/pid.X")"
  assert_file "$STUDIO_MACHINE_DIR/heavy.waiters/$_xp" "its machine-wide waiter entry"
  assert_file "$P/.studio/gate.slotwait/$_xp" "and its slotwait entry (status, gate_wait_of)"
  lanes_go Z; : > "$TMP/sm-go"
  lanes_wait_mark '^e Z$'   # an end mark is `e TAG`, nothing after it
  assert_eq 1 "$(starts Z)" "a gate nested under the stuck owner's slot gets the project lane"
  pkill -P "$_fp" 2>/dev/null; kill "$_fp" 2>/dev/null; wait "$_fp" 2>/dev/null
  assert_eq 0 "$(lanes_done X)" "once the owner is gone the waiter runs"
}
# Review 4 (1): a windowed run and an earlier waiter of its own project. The
# waiter (h2) is shut out of its project lane by the windowed run's reservation
# (gate.wantx), so the windowed run must not wait for h2's machine-wide entry:
# within one project the lane and D5 order them.
test_machine_windowed_and_older_waiter_same_project() {
  lanes_repo oa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo ob; PB="$LR"; lanes_heavy "$PB" 1
  lanes_hold h1 "$PA"; lanes_wait_mark '^s h1'
  lanes_go h2; lanes_suite h2 "$PB"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.waiters/*"
  next_second
  lanes_go W; lanes_win W "$PB"
  lanes_wait_err W 'windowed: waiting'
  lanes_unhold h1
  assert_eq "0 0 0" "$(lanes_done h1) $(lanes_done h2) $(lanes_done W)" "no deadlock: all exit 0"
  assert_eq "no" "$(lanes_overlap W h2)" "never together"
}
# Review 5 (1): the cross-project four-party cycle. Slots are full (a holder in a
# third project); shareable H in A waits from t0, H' in B from t1; windowed W in B
# (t2, its wantx shuts H' out of B) and W2 in A (t3, shuts H out of A). Each
# windowed run must skip the waiter another's reservation shuts out, or the
# machine idles until t0 + 900 s.
test_machine_cross_project_cycle_breaks() {
  lanes_repo xpa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo xpb; PB="$LR"; lanes_heavy "$PB" 1
  lanes_repo xpc; PC="$LR"; lanes_heavy "$PC" 1
  lanes_hold c "$PC"; lanes_wait_mark '^s c'
  lanes_go h; lanes_suite h "$PA"; lanes_wait_err h 'waiting for a machine slot'
  next_second
  lanes_go hb; lanes_suite hb "$PB"; lanes_wait_err hb 'waiting for a machine slot'
  next_second
  lanes_go W; lanes_win W "$PB"; lanes_wait_err W 'windowed: waiting'
  next_second
  lanes_go V; lanes_win V "$PA"; lanes_wait_err V 'windowed: waiting'
  lanes_unhold c
  # Each lanes_done waits at most 30 s: far under the 900 s the cycle would take.
  assert_eq "0 0 0 0 0" "$(lanes_done c) $(lanes_done W) $(lanes_done V) $(lanes_done h) $(lanes_done hb)" "all five finish: no cycle"
  _over=0
  for _t in W V; do for _u in c h hb W V; do
    [ "$_t" = "$_u" ] || [ "$(lanes_overlap "$_t" "$_u")" = no ] || _over=$((_over + 1))
  done; done
  assert_eq 0 "$_over" "no window overlapped anything"
}
# Review 5 (2): an exclusive waiter of the windowed run's own project is never
# shut out by its reservation (exclusive callers ignore gate.wantx), so the
# windowed run must let the older one go first. Deterministic (review 6): both
# are registered before the slot frees, and the older one polls 10 times slower,
# so a windowed run that does not yield wins the race every time.
# exclusive-scan: test_machine_exclusive_same_project_waiter_not_overtaken out (d) the 1 s poll slows the older waiter on purpose (the code under test must make it go first anyway); nothing must beat a short window
test_machine_exclusive_same_project_waiter_not_overtaken() {
  lanes_repo esa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo esc; PC="$LR"; lanes_heavy "$PC" 1
  lanes_hold c "$PC"; lanes_wait_mark '^s c'
  lanes_go X
  lanes_bg X "$PA" -- env STUDIO_GATE_POLL_SECONDS=1 sh "$LANES_GATE" x -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_err X 'waiting for a machine slot'
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.waiters/$(cat "$TMP/pid.X")"
  next_second
  lanes_go W; lanes_win W "$PA"
  lanes_wait_file "$TMP/pid.W"   # written by lanes_bg's subshell, maybe not yet
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.wantw/$(cat "$TMP/pid.W")"
  lanes_unhold c
  assert_eq "0 0 0" "$(lanes_done c) $(lanes_done X) $(lanes_done W)" "all exit 0"
  assert_eq "c X W" "$(awk '$1 == "s" { printf "%s%s", s, $2; s = " " }' "$LANES_MARKS")" "the older exclusive waiter runs before the later window"
}
# Review 5 (3): a waiter that has waited longer than WANTW_MAX is still older:
# a later windowed run lets it go first (the scan has no time bound).
# Deterministic as above: the older waiter polls 10 times slower.
# exclusive-scan: test_machine_long_waiter_not_overtaken out (d) the 1 s poll slows the older waiter on purpose (the code under test must make it go first anyway); nothing must beat a short window
test_machine_long_waiter_not_overtaken() {
  lanes_repo lwa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo lwb; PB="$LR"
  lanes_repo lwc; PC="$LR"; lanes_heavy "$PC" 1
  STUDIO_GATE_WANTW_MAX_SECONDS=7; export STUDIO_GATE_WANTW_MAX_SECONDS
  lanes_hold c "$PC"; lanes_wait_mark '^s c'
  lanes_go h
  lanes_bg h "$PA" -- env STUDIO_GATE_POLL_SECONDS=1 sh "$BIN/studio-test"
  lanes_wait_err h 'waiting for a machine slot'
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.waiters/$(cat "$TMP/pid.h")"
  sleep 8   # h has now waited past WANTW_MAX
  lanes_go W; lanes_win W "$PB"
  lanes_wait_file "$TMP/pid.W"   # written by lanes_bg's subshell, maybe not yet
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.wantw/$(cat "$TMP/pid.W")"
  lanes_unhold c
  assert_eq "0 0 0" "$(lanes_done c) $(lanes_done h) $(lanes_done W)" "all exit 0"
  unset STUDIO_GATE_WANTW_MAX_SECONDS
  assert_eq "c h W" "$(awk '$1 == "s" { printf "%s%s", s, $2; s = " " }' "$LANES_MARKS")" "the long waiter still goes first"
}
# Review 4/5 (2, 4): one waiter, one `since`. A `date` that moves a second on
# every call makes two clock reads disagree. This guards the pre-review-4 code
# (its second clock read after slot_try); a24b0b5 and later already pass it.
test_machine_one_since_per_wait() {
  lanes_repo osa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo osb; PB="$LR"
  mkdir -p "$TMP/dateshim"
  printf '#!/bin/sh\nif [ "$*" = "+%%s" ]; then\n  n=$(cat "%s/dateshim/n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "%s/dateshim/n"\n  echo $(( $(/bin/date +%%s) + n ))\nelse exec /bin/date "$@"; fi\n' "$TMP" "$TMP" > "$TMP/dateshim/date"
  chmod +x "$TMP/dateshim/date"
  lanes_hold c "$PA"; lanes_wait_mark '^s c'
  lanes_bg W "$PB" -- env PATH="$TMP/dateshim:$PATH" sh "$LANES_GATE" --windowed probe -- sh -c 'exec sh "$0"' "$LANES_STUB"
  lanes_wait_err W 'windowed: waiting'
  _wp="$(cat "$TMP/pid.W")"
  lanes_wait_file "$PB/.studio/gate.slotwait/$_wp"
  assert_eq "$(cut -d' ' -f1 "$STUDIO_MACHINE_DIR/heavy.wantw/$_wp")" "$(cut -d' ' -f1 "$PB/.studio/gate.slotwait/$_wp")" "the want's since is the wait's since"
  lanes_go W; lanes_unhold c
  assert_eq "0 0" "$(lanes_done c) $(lanes_done W)" "both exit 0"
}
# Review 4/5/6 (5b, 6): a gate drops its own pid's leftover machine entries at
# start, before it waits for anything: checked while it still waits for its
# project lane (mach_enter's success and release would remove them later). A
# plain file at heavy/<i> (slots are dirs) is reclaimed, never waited on.
test_machine_own_leftovers_and_untakeable_slot() {
  lanes_repo ola; P="$LR"
  lanes_hold L "$P"; lanes_wait_mark '^s L'
  rm -f "$TMP/ol-go"
  lanes_bg o "$P" -- sh -c 'i=0; while [ ! -f "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; shift; exec "$@"' sh "$TMP/ol-go" \
    sh "$BIN/studio-test"
  # A shareable heavy gate (studio-test execs it in place) never writes
  # heavy.light/<pid> nor gate.wantx/<pid>: only the start cleanup removes them.
  lanes_wait_file "$TMP/pid.o"; _op="$(cat "$TMP/pid.o")"
  mkdir -p "$STUDIO_MACHINE_DIR/heavy.light" "$P/.studio/gate.slotwait" "$P/.studio/gate.wantx"
  printf '1 studio-run /old\n' > "$STUDIO_MACHINE_DIR/heavy.light/$_op"
  printf '1 studio-run -\n' > "$P/.studio/gate.slotwait/$_op"
  printf '1 x\n' > "$P/.studio/gate.wantx/$_op"
  lanes_go o; : > "$TMP/ol-go"
  lanes_wait_err o '^gate: waiting for hold'
  assert_missing "$STUDIO_MACHINE_DIR/heavy.light/$_op" "a light entry its pid's dead gate left is dropped at start"
  assert_missing "$P/.studio/gate.slotwait/$_op" "and the slotwait entry, before any wait"
  assert_missing "$P/.studio/gate.wantx/$_op" "and a dead exclusive caller's reservation (review 7)"
  lanes_unhold L
  assert_eq "0 0" "$(lanes_done L) $(lanes_done o)" "both run"
  lanes_repo olw; PW="$LR"; lanes_heavy "$PW" 2
  mkdir -p "$STUDIO_MACHINE_DIR/heavy"; : > "$STUDIO_MACHINE_DIR/heavy/1"
  lanes_go W; lanes_win W "$PW"
  assert_eq 0 "$(lanes_done W)" "a plain file at heavy/1 is reclaimed: the window runs"
  assert_not_contains "$TMP/err.W" 'mutex' "never a busy-mutex wait"
  assert_eq "" "$(ls -A "$STUDIO_MACHINE_DIR/heavy" 2>/dev/null)" "and leaves no slot behind"
}
# Review 5/6 (2): a nested gate never waits on a reservation whose owner waits for
# the nested gate's own parent. R (A) holds the only slot and runs a gate in B;
# an exclusive X in B, and then a windowed W in B, are blocked by R and hold B's
# gate.wantx. R's nested shareable gate must still get B's lane.
test_machine_nested_gate_ignores_reservation() {
  lanes_repo nra; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo nrb; PB="$LR"; lanes_heavy "$PB" 1
  for _who in X W; do
    rm -f "$TMP/nr-go"; : > "$LANES_MARKS"
    lanes_go R; lanes_go "$_who"
    # Up to 120 s for the go file (review 7: 30 s could pass at load 20-30 and
    # the nested gate then ran before any reservation existed: a false pass).
    lanes_bg R "$PA" -- sh "$LANES_GATE" outer -- sh -c '
      i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
      ls "$2/.studio/gate.wantx" > "$4" 2>/dev/null
      cd "$2" && exec sh "$3"' sh "$TMP/nr-go" "$PB" "$BIN/studio-test" "$TMP/nr-wx.$_who"
    lanes_wait_file "$STUDIO_MACHINE_DIR/heavy/0/pid"
    if [ "$_who" = X ]; then lanes_x X "$PB"; else lanes_win W "$PB"; fi
    lanes_wait_err "$_who" 'waiting'
    lanes_wait_file "$PB/.studio/gate.wantx/$(cat "$TMP/pid.$_who")"
    : > "$TMP/nr-go"
    assert_eq 0 "$(lanes_done R)" "$_who: the nested gate gets B's lane past the reservation: no cycle"
    assert_contains "$TMP/nr-wx.$_who" "^$(cat "$TMP/pid.$_who")\$" "$_who: its reservation stood when the nested gate started"
    assert_eq 0 "$(lanes_done "$_who")" "$_who: then the reservation's owner runs"
  done
}
# Round 3 (first come, first served): a waiter killed by a signal leaves its
# heavy.waiters entry behind; a windowed caller prunes it (and a reused pid's)
# instead of waiting on it forever.
test_machine_killed_waiter_never_holds_a_window() {
  lanes_repo kwa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo kwb; PB="$LR"; lanes_heavy "$PB" 1
  lanes_repo kwc; PC="$LR"
  lanes_hold h "$PA"; lanes_wait_mark '^s h'
  lanes_suite k "$PB"; lanes_wait_err k 'waiting for a machine slot'
  _kp="$(cat "$TMP/pid.k")"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.waiters/$_kp"
  kill -KILL "$_kp" 2>/dev/null
  lanes_done k >/dev/null
  assert_file "$STUDIO_MACHINE_DIR/heavy.waiters/$_kp" "a SIGKILLed waiter leaves its entry"
  sleep 300 & _np=$!   # a live pid that is no studio-gate (a reused pid), alive for the whole test
  printf '1 studio-test /x\n' > "$STUDIO_MACHINE_DIR/heavy.waiters/$_np"
  next_second
  lanes_go W; lanes_win W "$PC"
  lanes_wait_err W 'windowed: waiting'
  lanes_unhold h
  # Bounded (lanes_wait_mark's 30 s): it starts once the holder ends, never
  # waiting on the dead or reused-pid entry, both older than it.
  lanes_wait_mark '^s W '
  assert_eq 1 "$(awk '$1 == "e" && $2 == "h" { e = NR } $1 == "s" && $2 == "W" { s = NR } END { print (e && s > e) ? 1 : 0 }' "$LANES_MARKS")" "the windowed run started after the holder ended"
  assert_eq 0 "$(lanes_done h)" "the holder exits 0"
  assert_eq 0 "$(lanes_done W)" "the windowed run exits 0"
  assert_missing "$STUDIO_MACHINE_DIR/heavy.waiters/$_kp" "the killed waiter's entry is pruned"
  assert_missing "$STUDIO_MACHINE_DIR/heavy.waiters/$_np" "the reused pid's entry is pruned"
  kill "$_np" 2>/dev/null; wait "$_np" 2>/dev/null
}

# Review 7 (1): a starved windowed run stops holding its project back. Past
# WANTW_MAX its want no longer holds others, and its gate.wantx goes too, so a
# shareable caller of its project gets in while the window is still starved.
test_machine_starved_window_drops_its_reservation() {
  lanes_repo swa; PA="$LR"; lanes_heavy "$PA" 2
  lanes_repo swb; PB="$LR"; lanes_heavy "$PB" 2
  # 30 s (review 8): at load 20-30, s must still arrive while the reservation stands.
  STUDIO_GATE_WANTW_MAX_SECONDS=30; export STUDIO_GATE_WANTW_MAX_SECONDS
  lanes_hold k "$PB"; lanes_wait_mark '^s k'
  lanes_go W; lanes_win W "$PA"; lanes_wait_err W 'windowed: waiting'
  lanes_wait_file "$TMP/pid.W"; _wp="$(cat "$TMP/pid.W")"
  lanes_wait_file "$PA/.studio/gate.wantx/$_wp"
  lanes_go s; lanes_suite s "$PA"
  # Its first waiting line names whoever holds PA's lane at that poll (W itself,
  # inside mach_enter, or W's reservation), and a shareable caller prints only its
  # first refusal and then once a minute: so the check is on the reservation.
  lanes_wait_err s '^gate: waiting for'
  assert_eq 0 "$(starts s)" "a fresh reservation holds the shareable caller back"
  assert_file "$PA/.studio/gate.wantx/$_wp" "the window's reservation stands"
  _i=0; while ! grep -q 'no longer holding back' "$TMP/err.W" 2>/dev/null && [ "$_i" -lt 900 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_contains "$TMP/err.W" 'no longer holding back' "the window passes its bound (up to 90 s)"
  lanes_wait_mark '^s s '
  assert_eq 0 "$(starts W)" "the shareable caller ran while the window is still starved"
  assert_missing "$PA/.studio/gate.wantx/$(cat "$TMP/pid.W")" "its reservation is gone"
  unset STUDIO_GATE_WANTW_MAX_SECONDS
  lanes_unhold k
  assert_eq "0 0 0" "$(lanes_done k) $(lanes_done s) $(lanes_done W)" "all exit 0"
}
# Review 7 (2): a slot that cannot be taken (a stale dir that cannot be removed)
# fails open in heavy mode too, never "? in ?" forever; and a window that fails
# open still owns its gates: one its command starts elsewhere is nested.
test_machine_untakeable_slot_fails_open_and_nests() {
  lanes_repo uta; PA="$LR"; lanes_heavy "$PA" 1
  mkdir -p "$STUDIO_MACHINE_DIR/heavy/0/x"; : > "$STUDIO_MACHINE_DIR/heavy/0/x/f"
  printf '999999\n' > "$STUDIO_MACHINE_DIR/heavy/0/pid"; chmod 555 "$STUDIO_MACHINE_DIR/heavy/0/x"
  lanes_go h; lanes_suite h "$PA"
  assert_eq 0 "$(lanes_done h)" "heavy mode: an untakeable slot fails open"
  assert_contains "$TMP/err.h" '^gate: machine slot .*/heavy/0 cannot be taken .* — running without a machine slot$' "with one line naming it"
  chmod 755 "$STUDIO_MACHINE_DIR/heavy/0/x"; rm -rf "$STUDIO_MACHINE_DIR/heavy/0"
  lanes_repo utw; PW="$LR"; lanes_heavy "$PW" 2
  lanes_repo utg; PG="$LR"; lanes_heavy "$PG" 1
  lanes_repo utk; PK="$LR"; lanes_heavy "$PK" 1
  mkdir -p "$STUDIO_MACHINE_DIR/heavy/1/x"; : > "$STUDIO_MACHINE_DIR/heavy/1/x/f"
  printf '999999\n' > "$STUDIO_MACHINE_DIR/heavy/1/pid"; chmod 555 "$STUDIO_MACHINE_DIR/heavy/1/x"
  rm -f "$TMP/ut-go"; lanes_go W
  lanes_bg W "$PW" -- sh "$LANES_GATE" --windowed probe -- sh -c '
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3" g -- sh -c "exec sh \"\$0\"" "$4"' sh "$TMP/ut-go" "$PG" "$LANES_GATE" "$LANES_STUB"
  lanes_wait_err W 'cannot be taken'
  lanes_hold k "$PK"; lanes_wait_mark '^s k'
  : > "$TMP/ut-go"
  lanes_wait_mark '^e W$'   # an end mark is `e TAG`, nothing after it
  assert_eq 0 "$(awk '$1 == "e" && $2 == "k" { n++ } END { print n + 0 }' "$LANES_MARKS")" "the window's gate in another project ran while k held the slot: it is nested"
  assert_eq 0 "$(lanes_done W)" "the window exits 0"
  lanes_unhold k; assert_eq 0 "$(lanes_done k)" "k exits 0"
  chmod 755 "$STUDIO_MACHINE_DIR/heavy/1/x"
}
# Review 7 (3): a STUDIO_GATE_MACH_HELD that names a live slot holder which is
# not an ancestor (a leaked variable, a daemon) does not make a gate nested.
test_machine_mach_held_needs_an_ancestor() {
  lanes_repo maa; PA="$LR"; lanes_heavy "$PA" 1
  lanes_repo mab; PB="$LR"; lanes_heavy "$PB" 1
  lanes_hold h "$PA"; lanes_wait_mark '^s h'
  _hp="$(cat "$TMP/pid.h")"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy/0/pid"
  lanes_go g
  lanes_bg g "$PB" -- env STUDIO_GATE_MACH_HELD="$_hp" STUDIO_GATE_HELD="$_hp" sh "$BIN/studio-test"
  lanes_wait_err g 'waiting for a machine slot'
  assert_eq 0 "$(starts g)" "not nested: it waits for the slot the unrelated holder has"
  lanes_unhold h
  assert_eq "0 0" "$(lanes_done h) $(lanes_done g)" "both exit 0"
  assert_eq no "$(lanes_overlap h g)" "never together"
}

# Review 8 (1): an empty ppid read (fork pressure) never un-nests a real child:
# a `ps` that answers nothing for ppid queries, and the child of a windowed holder
# that holds every slot still runs under it (else child and holder wait on each
# other for ever).
test_machine_ancestor_check_survives_empty_ps() {
  lanes_repo epa; PA="$LR"; lanes_repo epb; PB="$LR"
  mkdir -p "$TMP/psshim"
  printf '#!/bin/sh\ncase "$*" in *ppid=*) exit 0 ;; esac\nexec /bin/ps "$@"\n' > "$TMP/psshim/ps"
  chmod +x "$TMP/psshim/ps"
  lanes_go P
  lanes_bg P "$PA" -- sh "$LANES_GATE" --windowed outer -- sh -c 'cd "$1" && exec env PATH="$2:$PATH" sh "$3" inner -- sh "$4"' \
    sh "$PB" "$TMP/psshim" "$LANES_GATE" "$LANES_STUB"
  assert_eq 0 "$(lanes_done P)" "the child nests under its windowed parent despite an empty ppid read"
  assert_eq 1 "$(starts P)" "the inner command ran"
  assert_not_contains "$TMP/err.P" 'waiting' "nobody waited on the other"
}
# Review 8 (4): a stale heavy.windowed marker that cannot be removed fails a
# windowed caller open with one line, never a busy-mutex spin for ever.
test_machine_unremovable_window_marker_fails_open() {
  lanes_repo uwm; P="$LR"
  mkdir -p "$STUDIO_MACHINE_DIR/heavy.windowed/x"; : > "$STUDIO_MACHINE_DIR/heavy.windowed/x/f"
  printf '999999\n' > "$STUDIO_MACHINE_DIR/heavy.windowed/pid"; chmod 555 "$STUDIO_MACHINE_DIR/heavy.windowed/x"
  lanes_go W; lanes_win W "$P"
  assert_eq 0 "$(lanes_done W)" "the window fails open"
  assert_contains "$TMP/err.W" '^gate: machine slot .*/heavy.windowed cannot be taken .* — running without a machine slot$' "with one line naming the marker"
  assert_not_contains "$TMP/err.W" 'mutex' "never a busy-mutex wait"
  assert_not_contains "$TMP/err.W" 'Permission denied' "the reclaim's errors stay quiet"
  chmod 755 "$STUDIO_MACHINE_DIR/heavy.windowed/x"
}

TESTS_EXCLUSIVE="test_lanes_waiting_messages test_lanes_signal_after_command_keeps_rc \
  test_lanes_short_cap_reruns_in_main test_lanes_short_cap_under_run_cap_is_124 test_lanes_short_cap_term_ignorer \
  test_lanes_late_signal_no_rerun_line test_lanes_short_cap_equal_run_cap_is_124 test_gate_learned_cap_fires \
  test_gate_retry_times_out_twice test_gate_retry_not_when_idle_or_no_room test_gate_retry_not_after_a_signal"
# ---- #115: machine slots, one budget for heavy gate work across projects ----
# slots — the machine's held slot indexes, sorted, space-separated.
slots() { ls "$STUDIO_MACHINE_DIR/heavy" 2>/dev/null | grep -v gone | sort | tr '\n' ' ' | sed 's/ $//'; }
# wait_col DIR WHO — the wait s field of WHO's newest row in DIR's gate.times.
wait_col() { gt_row "$1/.studio/gate.times" "$2" | awk '{ print $5 }'; }

test_machine_two_projects_share_one_slot() {
  lanes_repo mA; PA="$(cd "$LR" && pwd -P)"; lanes_heavy "$PA" 1
  lanes_repo mB; PB="$(cd "$LR" && pwd -P)"; lanes_heavy "$PB" 1
  lanes_suite a "$PA"; lanes_wait_mark '^s a '
  assert_eq "0" "$(slots)" "the first suite holds slot 0"
  assert_eq "$PA" "$(cat "$STUDIO_MACHINE_DIR/heavy/0/project")" "the slot names its project"
  assert_eq "studio-test" "$(cat "$STUDIO_MACHINE_DIR/heavy/0/who")" "and its who"
  lanes_suite b "$PB"
  lanes_wait_err b '^gate: waiting for a machine slot'
  assert_contains "$TMP/err.b" '^gate: waiting for a machine slot — studio-test in mA (pid [0-9][0-9]*)$' "the second project names the holder"
  assert_eq 0 "$(starts b)" "the second project's suite waits: heavy_slots 1 across both"
  lanes_wait_file "$PB/.studio/gate.slotwait/*"
  assert_contains "$(ls "$PB"/.studio/gate.slotwait/* | head -n 1)" '^[0-9][0-9]* studio-test -$' "the waiter's slotwait entry (since, who, unit)"
  next_second   # the slot wait spans a second boundary, so wait s is 1 or more
  lanes_go a; lanes_go b
  assert_eq 0 "$(lanes_done a)" "a exits 0"
  assert_eq 0 "$(lanes_done b)" "b exits 0 once the slot is free"
  assert_eq no "$(lanes_overlap a b)" "they never overlap"
  assert_eq 1 "$([ "$(wait_col "$PB" studio-test)" -ge 1 ] && echo 1 || echo 0)" "b's row counts the slot wait in wait s"
  assert_eq "" "$(slots)" "every slot is given back"
  assert_eq "" "$(ls -A "$PB/.studio/gate.slotwait" 2>/dev/null)" "the slotwait entry is gone (the shared dir stays)"
  assert_eq "" "$(ls "$PA"/.studio/gate.run.* "$PB"/.studio/gate.run.* 2>/dev/null)" "no run marker is left after a normal exit"
}

test_machine_two_heavy_slots_run_together() {
  lanes_repo mC; PC="$LR"; lanes_repo mD; PD="$LR"
  lanes_suite c "$PC"; lanes_wait_mark '^s c '
  lanes_suite d "$PD"; lanes_wait_mark '^s d '
  assert_eq "0 1" "$(slots)" "the default 2 slots: two projects' suites run together"
  lanes_go c; lanes_go d
  assert_eq "0 0" "$(lanes_done c) $(lanes_done d)" "both exit 0"
  assert_eq yes "$(lanes_overlap c d)" "they overlapped"
}

test_machine_windowed_takes_every_slot() {
  lanes_repo w1; P1="$LR"; lanes_repo w2; P2="$LR"; lanes_repo w3; P3="$LR"
  lanes_suite h1 "$P1"; lanes_wait_mark '^s h1 '
  lanes_suite h2 "$P2"; lanes_wait_mark '^s h2 '
  lanes_win W "$P3"
  lanes_wait_file "$STUDIO_MACHINE_DIR/heavy.wantw/*"
  lanes_wait_err W '^gate: windowed: waiting for every machine slot'
  _wp="$(cat "$TMP/pid.W")"
  assert_contains "$STUDIO_MACHINE_DIR/heavy.wantw/$_wp" '^[0-9][0-9]* probe .*/w3$' "the windowed waiter registers heavy.wantw/<pid>"
  lanes_go h1; lanes_wait_mark '^e h1'
  assert_eq 0 "$(starts W)" "one free slot is not enough for a windowed run"
  lanes_suite h3 "$P1"
  lanes_wait_err h3 'waiting for a machine slot'
  assert_contains "$TMP/err.h3" '^gate: waiting for a machine slot — probe in w3 (pid [0-9][0-9]*, windowed, waiting)$' "a new heavy caller queues behind the windowed want"
  lanes_go h2; lanes_wait_mark '^s W '
  assert_eq "0 1" "$(slots)" "the windowed run holds every slot"
  assert_eq "$_wp $_wp" "$(cat "$STUDIO_MACHINE_DIR/heavy/0/pid") $(cat "$STUDIO_MACHINE_DIR/heavy/1/pid")" "both are its"
  assert_eq 0 "$(starts h3)" "the heavy caller still waits"
  assert_missing "$STUDIO_MACHINE_DIR/heavy.wantw/$_wp" "the want is gone once it runs"
  lanes_go W; lanes_go h3
  assert_eq 0 "$(lanes_done W)" "the windowed run exits 0"
  assert_eq 0 "$(lanes_done h3)" "the queued heavy run exits 0 after it"
  assert_eq "0 0" "$(lanes_done h1) $(lanes_done h2)" "the holders exit 0"
  assert_eq "no no no" "$(lanes_overlap W h1) $(lanes_overlap W h2) $(lanes_overlap W h3)" "the windowed run overlaps no heavy run"
  assert_eq "windowed exclusive" "$(gt_row "$P3/.studio/gate.times" probe | awk '{ print $6, $7 }')" "its row's lane is windowed"
  assert_eq "" "$(slots)" "every slot is given back"
}

test_machine_dead_holder_reclaimed() {
  lanes_repo mz; lanes_heavy "$LR" 2
  sh -c 'sleep 30; :' >/dev/null 2>&1 & _np=$!
  mkdir -p "$STUDIO_MACHINE_DIR/heavy/0" "$STUDIO_MACHINE_DIR/heavy/1" "$STUDIO_MACHINE_DIR/heavy/5" "$STUDIO_MACHINE_DIR/heavy.wantw"
  printf '999999\n' > "$STUDIO_MACHINE_DIR/heavy/0/pid"
  printf '%s\n' "$_np" > "$STUDIO_MACHINE_DIR/heavy/1/pid"
  printf '1 probe /x\n' > "$STUDIO_MACHINE_DIR/heavy.wantw/999998"
  mkdir -p "$LR/.studio/gate.slotwait"; printf '1 studio-test u\n' > "$LR/.studio/gate.slotwait/999997"
  # Round 3: a mutex whose owner pid is live but no studio-gate (a reused pid), and a
  # run marker a SIGKILLed gate left, are stale too.
  ln -s "$_np" "$STUDIO_MACHINE_DIR/heavy.mutex"
  : > "$LR/.studio/gate.run.999996"
  # Review 7 (5): a marker whose pid lives but is no gate (a re-entry that exec'd
  # into its command) stays: the nonce already covers reuse.
  printf 'n\n' > "$LR/.studio/gate.run.$_np"
  lanes_go s; lanes_suite s "$LR"
  assert_eq 0 "$(lanes_done s)" "a dead, a non-gate and a pidless holder, a dead want and a reused-pid mutex do not block"
  assert_not_contains "$TMP/err.s" 'machine slot' "it never waited"
  assert_not_contains "$TMP/err.s" 'mutex' "it never waited on the reused-pid mutex"
  assert_eq "" "$(slots)" "every stale slot was reclaimed, and its own given back"
  assert_missing "$STUDIO_MACHINE_DIR/heavy.wantw/999998" "the dead want is dropped"
  assert_missing "$LR/.studio/gate.slotwait/999997" "a dead waiter's slotwait entry is dropped"
  assert_missing "$LR/.studio/gate.run.999996" "a dead gate's run marker is dropped"
  assert_file "$LR/.studio/gate.run.$_np" "a live non-gate pid's marker is kept"
  rm -f "$LR/.studio/gate.run.$_np"
  assert_eq "" "$(ls "$LR"/.studio/gate.run.* 2>/dev/null | grep -v "\.$_np\$")" "and this gate's own marker is gone after its exit"
  kill "$_np" 2>/dev/null; wait "$_np" 2>/dev/null
}

test_machine_short_lane_untouched() {
  lanes_repo ms1; PS1_="$LR"; lanes_heavy "$PS1_" 1
  lanes_repo ms2; PS2_="$LR"; lanes_heavy "$PS2_" 1; B="$(lanes_wt B)"; lanes_heavy "$B" 1
  lanes_suite full "$PS1_"; lanes_wait_mark '^s full '
  lanes_go short; lanes_gut short "$B"
  assert_eq 0 "$(lanes_done short)" "a short check runs while the machine's one slot is held"
  assert_eq "short short" "$(gt_row "$PS2_/.studio/gate.times" studio-test-file | awk '{ print $6, $7 }')" "in the short lane"
  assert_eq yes "$(lanes_overlap full short)" "beside the heavy run"
  lanes_go full; assert_eq 0 "$(lanes_done full)" "the heavy run exits 0"
}

test_machine_dir_unwritable_fails_open() {
  lanes_repo mu
  : > "$TMP/not-a-dir"; STUDIO_MACHINE_DIR="$TMP/not-a-dir/m"
  lanes_go u; lanes_suite u "$LR"
  assert_eq 0 "$(lanes_done u)" "the run goes on"
  assert_contains "$TMP/err.u" '^gate: machine dir .*/not-a-dir/m cannot be created — running without a machine slot$' "one line says so"
}

# #132: lane nesting across projects.
# lanes_nest_bg TAG FROM INTO — a gate run (who outer) in FROM whose command marks
# `o TAG`, holds until $TMP/nest-go-TAG exists, then runs a nested gate (who inner)
# in INTO around the stub (which holds on TAG's hold file).
lanes_nest_bg() {
  lanes_bg "$1" "$2" -- sh "$LANES_GATE" outer -- sh -c '
    printf "o %s\n" "$LANES_TAG" >> "$LANES_MARKS"
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3" inner -- sh "$4"' sh "$TMP/nest-go-$1" "$3" "$LANES_GATE" "$LANES_STUB"
}
# The two-project cycle: h holds A's lane and nests into B; r holds B's lane and
# nests into A. One nested gate stops (124, one line), and the other then runs.
test_lanes_nesting_cycle_stops_one_side() {
  lanes_repo cya; PA="$LR"; lanes_repo cyb; PB="$LR"
  lanes_go h; lanes_go r
  lanes_nest_bg h "$PA" "$PB"; lanes_nest_bg r "$PB" "$PA"
  lanes_wait_mark '^o h$'; lanes_wait_mark '^o r$'
  : > "$TMP/nest-go-h"; : > "$TMP/nest-go-r"
  _rh="$(lanes_done h)"; _rr="$(lanes_done r)"
  assert_eq "0 124" "$(printf '%s\n%s\n' "$_rh" "$_rr" | sort -n | tr '\n' ' ' | sed 's/ $//')" "one side stops with 124 and the other runs (h=$_rh r=$_rr)"
  if [ "$_rh" = 124 ]; then _v=h; _k=r; _vp=cyb; else _v=r; _k=h; _vp=cya; fi
  assert_contains "$TMP/err.$_v" "^gate: inner would wait for outer (pid [0-9][0-9]*) in $_vp, whose run waits back on a lane this gate's caller holds — a lane-nesting deadlock — stopped before it started\$" "the stopped side says why, in one line"
  assert_eq "0 1" "$(starts "$_v") $(starts "$_k")" "only the other side's nested command ran"
  assert_contains "$TMP/err.$_k" '^gate: waiting for outer (pid [0-9][0-9]*)' "the other side waited for the lane"
  assert_eq "" "$(ls "$STUDIO_MACHINE_DIR/lane.waits" 2>/dev/null)" "no wait record is left"
}
# A → B → A: a gate nested back into a project an ancestor gate holds re-enters
# that hold, like a direct re-entry; it never waits on its own grandparent.
test_lanes_nesting_back_into_own_project_reenters() {
  lanes_repo rea; PA="$LR"; lanes_repo reb; PB="$LR"
  lanes_go g
  lanes_bg g "$PA" -- sh "$LANES_GATE" outer -- sh -c '
    cd "$1" && exec sh "$2" mid -- sh -c '"'"'cd "$1" && exec sh "$2" inner -- sh "$3"'"'"' sh "$3" "$2" "$4"' \
    sh "$PB" "$LANES_GATE" "$PA" "$LANES_STUB"
  assert_eq 0 "$(lanes_done g)" "the grandchild in the grandparent's project runs"
  assert_eq 1 "$(starts g)" "the innermost command ran"
  assert_not_contains "$TMP/err.g" 'waiting' "nobody waited on the grandparent"
  assert_not_contains "$TMP/err.g" 'deadlock' "and no deadlock was reported"
}
# No cycle, no stop: h (A) nests into B, held by r; r nests into C, held by a
# plain run q. Both nested gates wait well past the cycle check's 3 s, then run.
test_lanes_nested_wait_without_cycle_still_waits() {
  lanes_repo nwa; PA="$LR"; lanes_heavy "$PA" 3; lanes_repo nwb; PB="$LR"; lanes_repo nwc; PC="$LR"
  # h's outer run needs a third machine slot (q and r's outer run hold two).
  lanes_hold q "$PC"; lanes_wait_mark '^s q$'
  lanes_go r; lanes_go h
  lanes_nest_bg r "$PB" "$PC"; lanes_wait_mark '^o r$'; : > "$TMP/nest-go-r"
  lanes_wait_err r '^gate: waiting for hold'
  lanes_nest_bg h "$PA" "$PB"; lanes_wait_mark '^o h$'; : > "$TMP/nest-go-h"
  lanes_wait_err h '^gate: waiting for outer'
  sleep 5
  assert_eq "0 0" "$(starts r) $(starts h)" "both still wait"
  lanes_unhold q
  assert_eq "0 0 0" "$(lanes_done q) $(lanes_done r) $(lanes_done h)" "then all three run"
  assert_not_contains "$TMP/err.r" 'deadlock' "no deadlock for r"
  assert_not_contains "$TMP/err.h" 'deadlock' "no deadlock for h"
  assert_eq "no no" "$(lanes_overlap q r) $(lanes_overlap r h)" "each project's lane held one run at a time"
}

# Review 1: a short check refused the slot (`slot busy`) still has a way in once
# the slot frees, so its wait is no deadlock even though the main holder x's
# nested gate waits on y, its own caller: nobody stops; all run once s ends.
test_lanes_nesting_short_waiter_with_a_way_in_never_stops() {
  lanes_repo ow; PA="$LR"; W1="$(lanes_wt w1)"; W2="$(lanes_wt w2)"; W3="$(lanes_wt w3)"
  lanes_repo owb; PB="$LR"
  lanes_gut s "$W2"; lanes_wait_mark '^s s '
  lanes_go y; lanes_go x
  lanes_bg y "$PB" -- sh "$LANES_GATE" outer -- sh -c '
    printf "o %s\n" "$LANES_TAG" >> "$LANES_MARKS"
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3" --file tests/unit/a.gd' sh "$TMP/nest-go-y" "$W3" "$BIN/studio-test"
  lanes_wait_mark '^o y$'
  lanes_bg x "$W1" -- env LANES_NEST_IN="$PB" sh "$BIN/studio-test"
  lanes_wait_err x '^gate: waiting for outer'
  : > "$TMP/nest-go-y"
  lanes_wait_err y 'short lane: slot busy'
  sleep 5
  assert_not_contains "$TMP/err.y" 'deadlock' "the short check with a way in is never stopped"
  assert_not_contains "$TMP/err.x" 'deadlock' "nor is the main holder's nested gate"
  lanes_go s
  assert_eq "0 0 0" "$(lanes_done s) $(lanes_done y) $(lanes_done x)" "once the slot frees, all three run"
}
# Review 2: a re-entry through an ancestor further up passes on the holder's
# environment (its pid and lane), not the middle gate's of another project.
test_lanes_nesting_reentry_passes_the_holders_env() {
  lanes_repo rva; PA="$LR"; lanes_repo rvb; PB="$LR"
  printf '#!/bin/sh\nprintf "%%s %%s %%s\\n" "$STUDIO_GATE_HELD" "$STUDIO_GATE_LANE" "${STUDIO_GATE_DEMOTE:-none}" > "%s"\n' "$TMP/env-out" > "$TMP/envdump.sh"
  lanes_bg g "$PA" -- sh "$LANES_GATE" outer -- sh -c '
    cd "$1" && exec sh "$2" mid -- sh -c '"'"'cd "$1" && exec sh "$2" inner -- sh "$3"'"'"' sh "$3" "$2" "$4"' \
    sh "$PB" "$LANES_GATE" "$PA" "$TMP/envdump.sh"
  assert_eq 0 "$(lanes_done g)" "the grandchild runs"
  assert_eq "$(cat "$TMP/pid.g") main none" "$(cat "$TMP/env-out" 2>/dev/null)" "it sees the grandparent's hold: its pid, the main lane, no demote file"
}

# Review 1, round 2: a short check refused for `same worktree` (the main holder
# x runs in its worktree) has no other way in: a real cycle through it is still
# caught. x (a suite in A's checkout) nests into B, held by y; y nests a GUT
# check back into A's checkout.
test_lanes_nesting_cycle_through_a_same_worktree_short_waiter() {
  lanes_repo sw; PA="$LR"; : > "$PA/override.cfg"
  lanes_repo swb; PB="$LR"
  lanes_go y; lanes_go x
  lanes_bg y "$PB" -- sh "$LANES_GATE" outer -- sh -c '
    printf "o %s\n" "$LANES_TAG" >> "$LANES_MARKS"
    i=0; while [ ! -f "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    cd "$2" && exec sh "$3" --file tests/unit/a.gd' sh "$TMP/nest-go-y" "$PA" "$BIN/studio-test"
  lanes_wait_mark '^o y$'
  lanes_bg x "$PA" -- env LANES_NEST_IN="$PB" sh "$BIN/studio-test"
  lanes_wait_err x '^gate: waiting for outer'
  : > "$TMP/nest-go-y"
  # x's stub ignores its nested gate's status, so x ends 0 either way; y's GUT
  # check is y's command, so y ends 124 exactly when that check is the one stopped.
  _rx="$(lanes_done x)"; _ry="$(lanes_done y)"
  case "$_rx $_ry" in *timeout*) _end=hung ;; *) _end=ended ;; esac
  assert_eq ended "$_end" "the cycle breaks: both sides end (x=$_rx y=$_ry)"
  assert_contains "$TMP/err.y" 'short lane: same worktree' "the short check was refused for the shared worktree"
  assert_eq 1 "$(cat "$TMP/err.x" "$TMP/err.y" | grep -c 'a lane-nesting deadlock — stopped before it started$')" "exactly one gate stopped"
  _ys=0; grep -q 'a lane-nesting deadlock — stopped before it started$' "$TMP/err.y" && _ys=124
  assert_eq "0 $_ys" "$_rx $_ry" "x ends 0; y ends 124 only when its check was the one stopped"
}

run_tests test_lanes_beside_shareable test_lanes_never_beside_exclusive test_lanes_drain_and_no_starvation \
  test_lanes_three_way_never_overlaps_exclusive test_lanes_same_worktree_gut_goes_main \
  test_lanes_node_beside_suite_same_worktree test_lanes_second_node_same_worktree_waits \
  test_lanes_isolation_needed_for_gut test_lanes_load_gate test_lanes_nice_only_in_slot \
  test_lanes_lane_off_is_today test_lanes_mixed_lane_off_waiter_waits_for_drain \
  test_lanes_run_fallback_turns_lane_on test_lanes_stale_slot_reclaimed test_lanes_dead_wantx_ignored \
  test_lanes_classless_main_blocks_slot test_lanes_reentry_under_slot test_lanes_signal_in_slot \
  test_lanes_unit_registration_in_slot test_lanes_waiting_messages test_lanes_rows_record_lane_and_class \
  test_lanes_space_in_worktree_path test_lanes_slot_holder_under_spaced_bin test_lanes_rows_no_loss_two_lanes \
  test_lanes_signal_after_command_keeps_rc \
  test_lanes_short_cap_reruns_in_main test_lanes_short_cap_under_run_cap_is_124 test_lanes_short_cap_production_default \
  test_lanes_demote_reruns_once test_lanes_demoted_rerun_cannot_demote test_lanes_demote_empty_file_no_reason \
  test_lanes_short_cap_term_ignorer test_lanes_demote_then_signal_no_rerun \
  test_lanes_busy_mutex_first_poll_names_slot_holder test_lanes_own_pid_lane_is_stale \
  test_lanes_stale_own_demote_file_ignored test_lanes_late_signal_no_rerun_line test_lanes_leak_sticky_across_demote \
  test_lanes_phys_cores_read_once test_lanes_short_cap_equal_run_cap_is_124 \
  test_gate_learned_cap_fires test_gate_learned_cap_production_default test_gate_learned_cap_factor_and_setup \
  test_gate_learned_cap_clamped_is_today test_gate_learned_cap_per_command \
  test_gate_retry_under_load_passes test_gate_retry_times_out_twice test_gate_retry_not_when_idle_or_no_room \
  test_gate_retry_not_after_a_signal \
  test_machine_two_projects_share_one_slot test_machine_two_heavy_slots_run_together test_machine_windowed_takes_every_slot \
  test_machine_dead_holder_reclaimed test_machine_short_lane_untouched test_machine_dir_unwritable_fails_open \
  test_machine_windowed_excludes_every_run test_machine_nested_other_project_no_deadlock test_machine_studio_run_takes_no_slot \
  test_machine_want_blocks_for_a_bounded_time \
  test_machine_no_hold_and_wait test_machine_nested_grandchild test_machine_setup_budget_skips_the_wait \
  test_machine_dir_read_only_fails_open test_machine_want_first_come_first_served test_machine_windowed_waits_for_a_light_run \
  test_machine_nested_windowed_says_so \
  test_machine_contention_never_fails_open test_machine_exclusive_keeps_reservation test_machine_stuck_mutex_frees_the_lane \
  test_machine_killed_waiter_never_holds_a_window \
  test_machine_windowed_and_older_waiter_same_project \
  test_machine_cross_project_cycle_breaks test_machine_exclusive_same_project_waiter_not_overtaken test_machine_long_waiter_not_overtaken \
  test_machine_one_since_per_wait test_machine_own_leftovers_and_untakeable_slot \
  test_machine_nested_gate_ignores_reservation \
  test_machine_starved_window_drops_its_reservation test_machine_untakeable_slot_fails_open_and_nests test_machine_mach_held_needs_an_ancestor \
  test_machine_ancestor_check_survives_empty_ps test_machine_unremovable_window_marker_fails_open \
  test_lanes_nesting_cycle_stops_one_side test_lanes_nesting_back_into_own_project_reenters test_lanes_nested_wait_without_cycle_still_waits \
  test_lanes_nesting_short_waiter_with_a_way_in_never_stops test_lanes_nesting_reentry_passes_the_holders_env \
  test_lanes_nesting_cycle_through_a_same_worktree_short_waiter
