#!/bin/sh
# Suite for studio-gate's argv guard (#138): a Godot command (argv[0], after an
# `env NAME=value…` prefix, has a basename starting "godot" in any case) whose
# engine argument (before the user-args separator `--` or `++`) starts with `-`
# and holds a space, tab or newline is refused with exit 122 and one stderr line,
# before the gate takes any lane, ticket or machine slot. Offline: the stub studio
# and temp repo of tests/gate_lanes_fixture.sh (its machine dir is $TMP/machine);
# the "Godot" here is a shell script that records its argv, never a real engine.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/tests/gate_times_rows.sh"
BIN="$REPO_ROOT/studios/game-dev/bin"
mk_tmp gate_argv_test
trap 'rm_tmp "$TMP"' EXIT
. "$REPO_ROOT/tests/gate_lanes_fixture.sh"

# fake_godot PATH — a script at PATH that appends one line per argument
# (`<n>:<arg>`) and `end` to $TMP/argv.log, then exits 0.
fake_godot() {
  mkdir -p "$(dirname "$1")"
  printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done > "%s/argv.log"\necho end >> "%s/argv.log"\n' "$TMP" "$TMP" > "$1"
  chmod +x "$1"
}
before_each() {
  lanes_init
  lanes_repo "r-$TEST_NAME"
  G="$TMP/bin/godot"; fake_godot "$G"
  rm -f "$TMP/argv.log"
}
# gate_fg ARGS… — studio-gate ARGS… from $LR in the foreground: RC, $TMP/out, $TMP/err.
gate_fg() {
  RC=0; ( cd "$LR" && sh "$BIN/studio-gate" "$@" ) > "$TMP/out" 2> "$TMP/err" || RC=$?
}
# REFUSE — the refusal line, a basic regular expression (assert_contains and grep's).
REFUSE='^gate: godot argument ".*" contains a space; is an unquoted variable un-split? Pass the flags as separate words or as an array ("\${a\[@\]}")\.$'
# rows WHO RC — gt_rows on the project's gate.times; 0 while there is none.
rows() { if [ -f "$LR/.studio/gate.times" ]; then gt_rows "$LR/.studio/gate.times" "$1" "$2"; else echo 0; fi; }
# no_trace — the refused call left nothing behind: no row, no ticket, no machine entry, no run.
no_trace() {
  assert_missing "$TMP/argv.log" "$1: the command never ran"
  assert_eq 0 "$(rows godot 122)" "$1: no gate.times row"
  assert_eq "" "$(ls -A "$LR/.studio/gate.queue" "$LR/.studio/gate.wantx" "$LR/.studio/gate.slotwait" 2>/dev/null | grep -v '^$' | grep -v ':$')" "$1: no ticket, reservation or slotwait entry"
  assert_eq "" "$(ls -A "$STUDIO_MACHINE_DIR/heavy" "$STUDIO_MACHINE_DIR/heavy.wantw" "$STUDIO_MACHINE_DIR/heavy.waiters" "$STUDIO_MACHINE_DIR/heavy.light" 2>/dev/null | grep -v '^$' | grep -v ':$')" "$1: no machine entry"
}

# The incident (2026-12-19): `$G $V` unsplit under zsh gave Godot one argument.
test_argv_spaced_flag_refused_main_lane() {
  gate_fg godot -- "$G" "--rendering-driver vulkan --script res://tools/probe.gd -- --record"
  assert_eq 122 "$RC" "a spaced flag is refused with exit 122"
  assert_eq 1 "$(grep -c "$REFUSE" "$TMP/err")" "one refusal line"
  assert_contains "$TMP/err" '^gate: godot argument "--rendering-driver vulkan --script res://tools/probe.gd -- --record" contains' "it quotes the argument"
  assert_eq 1 "$(wc -l < "$TMP/err" | tr -d ' ')" "and prints nothing else"
  no_trace main
}

# A refusal never waits: with the lane held, it still returns at once (it is decided
# before admission), and the holder is untouched.
test_argv_refused_before_taking_a_slot() {
  lanes_hold h "$LR"; lanes_wait_mark '^s h'
  gate_fg godot -- "$G" "--headless --script x.gd"
  assert_eq 122 "$RC" "refused while another run holds the lane (no wait)"
  assert_not_contains "$TMP/err" '^gate: waiting' "it never queued"
  assert_eq "" "$(ls -A "$LR/.studio/gate.queue" "$LR/.studio/gate.wantx" 2>/dev/null | grep -v '^$' | grep -v ':$')" "no ticket or reservation"
  lanes_unhold h
  assert_eq 0 "$(lanes_done h)" "the holder runs on and exits 0"
}

test_argv_windowed_refused() {
  gate_fg --windowed godot -- "$G" "--rendering-driver vulkan" --script x.gd
  assert_eq 122 "$RC" "--windowed: refused"
  assert_contains "$TMP/err" "$REFUSE" "the refusal line"
  no_trace windowed
  assert_missing "$STUDIO_MACHINE_DIR/heavy.windowed" "windowed: no window marker"
}

# Nested: a gate inside a running gate's command execs before any lane logic; the
# guard runs before that, so a nested Godot call is refused too and the outer run
# sees 122.
test_argv_nested_refused() {
  gate_fg outer -- sh -c 'sh "$0" godot -- "$1" "--script a.gd"; echo "inner=$?"' "$BIN/studio-gate" "$G"
  assert_eq 0 "$RC" "the outer run itself exits 0"
  assert_contains "$TMP/out" '^inner=122$' "nested: the inner Godot call is refused with 122"
  assert_contains "$TMP/err" "$REFUSE" "nested: the refusal line"
  assert_missing "$TMP/argv.log" "nested: the command never ran"
}

# Short lane: the short lane's own commands (studio-test --file, a whitelisted node
# check) are never Godot argv; a spaced value there passes, and a short run is unchanged.
test_argv_short_lane_unchanged() {
  B="$(lanes_wt B)"
  lanes_gut s "$B"; lanes_go s
  assert_eq 0 "$(lanes_done s)" "a short-lane run exits 0"
  assert_contains "$LANES_MARKS" '^s s short ' "it ran in the short lane"
  gate_fg probe -- sh -c 'printf "%s\n" "$1"' sh "--title two words"
  assert_eq 0 "$RC" "a non-Godot argv[0] is never checked"
  assert_eq "--title two words" "$(cat "$TMP/out")" "its argument passes whole"
}

# Quoted values with spaces pass: a value that is not an option, and anything after
# the user-args separator (-- or ++).
test_argv_quoted_values_pass() {
  gate_fg godot -- "$G" --headless --path "/a b/proj" --script "res://t/x y.gd" -- --name "two words" "--flag with space"
  assert_eq 0 "$RC" "values with spaces and user args after -- pass"
  assert_eq "--headless
--path
/a b/proj
--script
res://t/x y.gd
--
--name
two words
--flag with space
end" "$(cat "$TMP/argv.log")" "Godot gets every argument unchanged"
  gate_fg godot -- "$G" --headless ++ "--x y"
  assert_eq 0 "$RC" "++ is a user-args separator too"
  assert_eq 2 "$(rows godot 0)" "both runs wrote their rows with rc 0"
}

# Godot argv with no spaces runs unchanged; every spelling of a Godot binary is checked.
test_argv_plain_and_spellings() {
  gate_fg godot -- "$G" --headless --script res://x.gd
  assert_eq 0 "$RC" "plain Godot argv runs"
  assert_eq "--headless
--script
res://x.gd
end" "$(cat "$TMP/argv.log")" "unchanged"
  for _g in "$TMP/Godot.app/Contents/MacOS/Godot" "$TMP/bin/godot4" "$TMP/bin/Godot_v4.5-stable_macos.universal"; do
    fake_godot "$_g"; rm -f "$TMP/argv.log"
    gate_fg godot -- "$_g" "--a b"
    assert_eq 122 "$RC" "${_g##*/}: refused"
  done
  gate_fg godot -- env FOO=1 "$G" "--a	tab"
  assert_eq 122 "$RC" "env NAME=value prefix: still a Godot call, and a tab counts"
  gate_fg godot -- "$G" "-s x.gd"
  assert_eq 122 "$RC" "a short option with a space is refused too"
  assert_missing "$TMP/argv.log" "none of them ran"
}

run_tests test_argv_spaced_flag_refused_main_lane test_argv_refused_before_taking_a_slot \
  test_argv_windowed_refused test_argv_nested_refused test_argv_short_lane_unchanged \
  test_argv_quoted_values_pass test_argv_plain_and_spellings
