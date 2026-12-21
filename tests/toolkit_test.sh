#!/bin/sh
# The studio-* verbs and the Godot adapter, exercised with a stub Godot so no
# engine is needed. Every project is a fresh temporary directory.
# Test-only knobs set here: STUDIO_GATE_POLL_SECONDS (production 1) and #59's
# STUDIO_GATE_SECONDS (production: unset, so the cap is STUDIO_GATE_MINUTES x 60;
# test_gate_run_cap_production_seconds runs it at that default).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"

STUDIO="$REPO_ROOT/studios/game-dev"
BIN="$STUDIO/bin"
# Physical path: the adapter scripts resolve the project with pwd -P, so
# assertions that quote $TMP must use the same spelling (/var -> /private/var on macOS).
unset STUDIO_GATE_POLL_SECONDS STUDIO_SETUP_POLL_SECONDS STUDIO_START_DIR STUDIO_GATE_HELD STUDIO_GATE_LANE STUDIO_GATE_DEMOTE STUDIO_UNIT_TAG STUDIO_GATE_MINUTES STUDIO_GATE_SECONDS
mk_tmp toolkit
trap 'rm_tmp "$TMP"' EXIT

# A stub Godot. It records its arguments, honours --path and
# -gjunit_xml_file=res://… by writing a JUnit file into the project, prints a
# SCRIPT ERROR line when STUB_SCRIPT_ERROR=1, sleeps STUB_SLEEP seconds, and
# exits 1 when STUB_FAILS is greater than 0 (as GUT does with -gexit).
# STUB_CRASH=mid crashes inside res://tests/unit/test_dash.gd before any report,
# STUB_CRASH=inner inside its inner class TestInner (after test_cooldown.gd ran);
# STUB_CRASH=exit writes a passing report and a Run Summary that lists a script,
# then crashes at shutdown.
# STUB_TESTS=0 writes a report with no tests (GUT found nothing to run);
# STUB_XML_TS=1 adds a timestamp to the report's name, as junit_xml_timestamp does.
mkdir -p "$TMP/stub"
cat > "$TMP/stub/godot" <<'STUB'
#!/bin/sh
proj="."; xml=""; want=0; import=0
printf 'stub godot args: %s\n' "$*"
for a in "$@"; do
  if [ "$want" = 1 ]; then proj="$a"; want=0; continue; fi
  case "$a" in
    --path) want=1 ;;
    --import) import=1 ;;
    -gjunit_xml_file=res://*) xml="${a#-gjunit_xml_file=res://}" ;;
  esac
done
# --import: .godot/ always appears; unless STUB_IMPORT=partial (killed early) or
# STUB_IMPORT=fail (exits 1), every dest_files product and the class cache are written.
# An import run ends there: it runs no tests, so STUB_FAILS does not apply to it.
# Like a real import, it prints an ERROR line along the way.
if [ "$import" = 1 ]; then
  mkdir -p "$proj/.godot/imported"
  echo "ERROR: stub import: an error line any import may print"
  [ "${STUB_IMPORT:-}" = fail ] && exit 1
  if [ "${STUB_IMPORT:-}" != partial ]; then
    : > "$proj/.godot/global_script_class_cache.cfg"
    find "$proj" -name '*.import' -not -path '*/.godot/*' | while read -r f; do
      sed -n '/^dest_files=\[/p' "$f" | grep -o '"res://[^"]*"' | sed 's/^"res:\/\///; s/"$//' | while read -r d; do
        : > "$proj/$d"
        # A hashed product gets its .md5 sidecar, as Godot writes once a file is imported.
        m="$(printf '%s' "$d" | sed -n 's/^\(.*-[0-9a-f]\{32\}\)\..*$/\1.md5/p')"
        [ -z "$m" ] || : > "$proj/$m"
      done
    done
  fi
  exit 0
fi
crash() { printf '\n================================================================\nhandle_crash: Program crashed with signal 11\n'; exit 139; }
if [ "${STUB_CRASH:-}" = mid ]; then printf 'res://tests/unit/test_dash.gd\n'; crash; fi
if [ "${STUB_CRASH:-}" = inner ]; then printf 'res://tests/unit/test_cooldown.gd\nres://tests/unit/test_dash.gd.TestInner\n'; crash; fi
[ "${STUB_XML_TS:-0}" = 1 ] && xml="${xml%.xml}_1759449600.xml"
if [ -n "$xml" ] && [ "${STUB_TESTS:-}" = 0 ]; then
  mkdir -p "$(dirname "$proj/$xml")"
  printf '<testsuites name="GutTests" failures="0" tests="0" >\n</testsuites>\n' > "$proj/$xml"
elif [ -n "$xml" ]; then
  fails="${STUB_FAILS:-0}"
  mkdir -p "$(dirname "$proj/$xml")"
  {
    printf '<testsuites tests="2" failures="%s">\n' "$fails"
    printf '<testsuite name="res://tests/unit/test_dash.gd">\n'
    printf '<testcase name="test_cooldown" classname="test_dash"></testcase>\n'
    if [ "$fails" -gt 0 ]; then
      printf '<testcase name="test_distance" classname="test_dash"><failure message="expected 3 got 2"/></testcase>\n'
    else
      printf '<testcase name="test_distance" classname="test_dash"></testcase>\n'
    fi
    printf '</testsuite>\n</testsuites>\n'
  } > "$proj/$xml"
fi
if [ "${STUB_SCRIPT_ERROR:-0}" = 1 ]; then
  echo "SCRIPT ERROR: Invalid call. Nonexistent function 'dash' in base 'Node2D'."
fi
echo "Godot Engine v4.3.stable (stub)"
sleep "${STUB_SLEEP:-0}"
[ "${STUB_CRASH:-}" = exit ] && { printf '==============================================\n= Run Summary\n==============================================\nres://tests/unit/test_menu.gd\n- test_open\n    [Pending]:  not yet\n'; crash; }
[ "${STUB_FAILS:-0}" -eq 0 ]
STUB
chmod +x "$TMP/stub/godot"
GODOT_STUB="$TMP/stub/godot"
. "$REPO_ROOT/tests/gate_times_rows.sh"

# fresh_project NAME — a project directory with project.godot; prints its path.
fresh_project() {
  P="$TMP/proj-$1"
  mkdir -p "$P"
  printf '[application]\nconfig/name="Stub"\n' > "$P/project.godot"
  printf '%s\n' "$P"
}

# with_gut DIR — pretend GUT is installed.
with_gut() {
  mkdir -p "$1/addons/gut"
  : > "$1/addons/gut/gut_cmdln.gd"
}

# verb DIR NAME ARGS… — run bin/NAME inside DIR with the studio root and the
# stub Godot set. Output lands in $TMP/out, exit status in $TMP/status.
verb() {
  _dir="$1"; _name="$2"; shift 2
  status=0
  ( cd "$_dir" && OMEGA_STUDIO_ROOT="$STUDIO" GODOT_PATH="$GODOT_STUB" \
      STUB_FAILS="${STUB_FAILS:-0}" STUB_SCRIPT_ERROR="${STUB_SCRIPT_ERROR:-0}" STUB_SLEEP="${STUB_SLEEP:-0}" \
      STUB_IMPORT="${STUB_IMPORT:-}" STUB_CRASH="${STUB_CRASH:-}" \
      STUB_TESTS="${STUB_TESTS:-}" STUB_XML_TS="${STUB_XML_TS:-0}" \
      sh "$BIN/$_name" "$@" ) > "$TMP/out" 2>&1 || status=$?
  printf '%s\n' "$status" > "$TMP/status"
}

test_dispatch_rejects_unknown_engine() {
  P="$(fresh_project unknown-engine)"
  mkdir -p "$P/.studio"
  printf '{ "engine": "unity6" }\n' > "$P/.studio/config.json"
  verb "$P" studio-test
  assert_eq "2" "$(cat "$TMP/status")" "an engine with no adapter exits 2"
  assert_contains "$TMP/out" "no adapter for engine unity6" "the message names the engine"
  assert_contains "$TMP/out" "engines/unity/" "the message names the directory looked for"
}

test_dispatch_needs_a_studio_root() {
  P="$(fresh_project no-root)"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$TMP/nowhere" sh "$BIN/studio-test" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "2" "$(printf '%s' "$status")" "a missing studio root exits 2"
  assert_contains "$TMP/out" "OMEGA_STUDIO_ROOT" "the message names the variable to set"
}

test_resolve_honours_godot_path() {
  out="$(GODOT_PATH="$GODOT_STUB" sh "$STUDIO/engines/godot/resolve.sh")"
  assert_eq "$GODOT_STUB" "$out" "GODOT_PATH wins when executable"
}

test_resolve_ignores_a_non_executable_godot_path() {
  : > "$TMP/not-exec"
  mkdir -p "$TMP/no-apps"
  status=0
  out="$(GODOT_PATH="$TMP/not-exec" GODOT_APP_DIR="$TMP/no-apps" PATH="/usr/bin:/bin" \
    sh "$STUDIO/engines/godot/resolve.sh" 2>"$TMP/err")" || status=$?
  assert_eq "2" "$status" "a non-executable GODOT_PATH does not resolve"
  assert_contains "$TMP/err" "no Godot binary found; set GODOT_PATH" "the hint names GODOT_PATH"
}

test_resolve_finds_an_app_bundle() {
  mkdir -p "$TMP/apps/Godot_mono.app/Contents/MacOS"
  cp "$GODOT_STUB" "$TMP/apps/Godot_mono.app/Contents/MacOS/Godot"
  out="$(GODOT_PATH="" GODOT_APP_DIR="$TMP/apps" PATH="/usr/bin:/bin" sh "$STUDIO/engines/godot/resolve.sh")"
  assert_eq "$TMP/apps/Godot_mono.app/Contents/MacOS/Godot" "$out" "an app bundle under GODOT_APP_DIR resolves"
}

test_resolve_finds_godot_on_path() {
  mkdir -p "$TMP/onpath" "$TMP/no-apps"
  cp "$GODOT_STUB" "$TMP/onpath/godot"
  out="$(GODOT_PATH="" GODOT_APP_DIR="$TMP/no-apps" PATH="$TMP/onpath:/usr/bin:/bin" sh "$STUDIO/engines/godot/resolve.sh")"
  assert_eq "$TMP/onpath/godot" "$out" "godot on PATH resolves last"
}

test_guide_has_an_install_line() {
  assert_contains "$STUDIO/engines/godot/GUIDE.md" "^Install: git clone --depth 1" "GUIDE.md carries the GUT install command"
  assert_contains "$STUDIO/engines/godot/GUIDE.md" "addons/gut" "the install command lands GUT in addons/gut"
}

test_test_needs_a_project() {
  mkdir -p "$TMP/not-a-project"
  verb "$TMP/not-a-project" studio-test
  assert_eq "1" "$(cat "$TMP/status")" "a directory without project.godot exits 1"
  assert_contains "$TMP/out" "no project.godot" "the message says what is missing"
}

test_test_falls_back_to_studio_json() {
  P="$(fresh_project defaults)"
  with_gut "$P"
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "no .studio/config.json falls back to studio.json's engine"
}

test_test_exits_3_without_gut() {
  P="$(fresh_project nogut)"
  verb "$P" studio-test
  assert_eq "3" "$(cat "$TMP/status")" "missing GUT exits 3"
  assert_contains "$TMP/out" "addons/gut/gut_cmdln.gd" "the message names the missing file"
  assert_contains "$TMP/out" "git clone --depth 1" "the message prints the install command from GUIDE.md"
}

test_test_exits_2_without_engine() {
  P="$(fresh_project noengine)"
  with_gut "$P"
  mkdir -p "$TMP/no-apps"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" GODOT_PATH="" GODOT_APP_DIR="$TMP/no-apps" PATH="/usr/bin:/bin" \
      sh "$BIN/studio-test" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "2" "$status" "no Godot binary exits 2"
  assert_contains "$TMP/out" "set GODOT_PATH" "the hint names GODOT_PATH"
}

test_test_passes_and_reports() {
  P="$(fresh_project pass)"
  with_gut "$P"
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "a green suite exits 0"
  assert_contains "$TMP/out" "^studio-test: 2 passed, 0 failed" "summary line counts from the JUnit file"
  xml="$(ls "$P"/.studio/reports/test-*.xml 2>/dev/null | head -n 1)"
  assert_file "$xml" "JUnit XML lands in .studio/reports"
  log="$(ls "$P"/.studio/reports/test-*.log 2>/dev/null | head -n 1)"
  assert_file "$log" "the engine log lands in .studio/reports"
  assert_contains "$log" "\-gdir=res://tests" "the whole suite runs from res://tests"
  assert_contains "$log" "\-ginclude_subdirs" "subdirectories are included"
  assert_contains "$log" "\-gexit" "GUT exits when done"
  assert_contains "$log" "\-\-headless" "the run is headless"
}

test_test_reports_failures() {
  P="$(fresh_project fail)"
  with_gut "$P"
  STUB_FAILS=1 verb "$P" studio-test
  assert_eq "1" "$(cat "$TMP/status")" "a failing suite exits 1"
  assert_contains "$TMP/out" "^studio-test: 1 passed, 1 failed" "summary line counts the failure"
  assert_contains "$TMP/out" "^  FAIL test_distance" "failing test names are echoed"
}

test_test_targets_a_file() {
  P="$(fresh_project file)"
  with_gut "$P"
  mkdir -p "$P/tests/unit"
  : > "$P/tests/unit/test_dash.gd"
  verb "$P" studio-test tests/unit/test_dash.gd
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "\-gtest=res://tests/unit/test_dash.gd" "a file argument runs that test file"
  assert_not_contains "$log" "\-gdir=" "a file argument does not also pass -gdir"
  assert_not_contains "$log" "\-gconfig" "a file target with no config passes none"
}

# #59 AC6: --file runs exactly the named scripts; -gconfig only with -gdir=.
test_test_file_runs_named_files() {
  P="$(fresh_project files)"; with_gut "$P"; mkdir -p "$P/tests/unit"
  : > "$P/tests/unit/a.gd"; : > "$P/tests/unit/b.gd"
  with_gutconfig "$P" .gutconfig.json '["res://tests/unit"]'
  for _form in "--file tests/unit/a.gd,tests/unit/b.gd" "--file tests/unit/a.gd --file tests/unit/b.gd"; do
    rm -f "$P"/.studio/reports/test-*.log
    # shellcheck disable=SC2086
    verb "$P" studio-test $_form
    assert_eq 0 "$(cat "$TMP/status")" "$_form: passes"
    assert_contains "$(last_log "$P")" "-s addons/gut/gut_cmdln.gd -gconfig=res://.gutconfig.json -gdir= -gtest=res://tests/unit/a.gd,res://tests/unit/b.gd -gexit" "$_form: the probe's file form"
  done
  rm -f "$P/.gutconfig.json" "$P"/.studio/reports/test-*.log
  verb "$P" studio-test --file tests/unit/a.gd,tests/unit/b.gd
  assert_contains "$(last_log "$P")" "-gtest=res://tests/unit/a.gd,res://tests/unit/b.gd" "no config: the file list alone"
  assert_not_contains "$(last_log "$P")" "\-gconfig\|-gdir=" "no -gconfig, no -gdir="
}
test_test_file_missing_exits_4() {
  P="$(fresh_project missing)"; with_gut "$P"; mkdir -p "$P/tests/unit"; : > "$P/tests/unit/a.gd"
  verb "$P" studio-test --file tests/unit/a.gd,tests/unit/nope.gd
  assert_eq 4 "$(cat "$TMP/status")" "a missing file exits 4"
  assert_contains "$TMP/out" '^studio-test: no such test file tests/unit/nope.gd$' "names it"
  assert_eq "" "$(ls "$P"/.studio/reports/test-*.log 2>/dev/null)" "before Godot starts"
}
# Review Focus 5.
test_test_file_path_forms() {
  P="$(fresh_project forms)"; with_gut "$P"; mkdir -p "$P/tests/unit"; : > "$P/tests/unit/a.gd"; : > "$P/tests/unit/b.gd"
  verb "$P" studio-test --file "res://tests/unit/a.gd, ./tests/unit/b.gd,,$(cd "$P" && pwd -P)/tests/unit/a.gd"
  assert_eq 0 "$(cat "$TMP/status")" "res://, ./, spaces, an empty item and an absolute path inside the project are accepted"
  assert_contains "$(last_log "$P")" "-gtest=res://tests/unit/a.gd,res://tests/unit/b.gd -gexit" "normalized and deduped"
  : > "$TMP/outside.gd"
  verb "$P" studio-test --file "$TMP/outside.gd"; assert_eq 4 "$(cat "$TMP/status")" "an absolute path outside the project exits 4"
  verb "$P" studio-test --file ../forms/tests/unit/a.gd; assert_eq 4 "$(cat "$TMP/status")" "a .. path exits 4"
  verb "$P" studio-test --file tests/unit; assert_eq 4 "$(cat "$TMP/status")" "a directory is not a test file"
}
test_test_file_misuse_exits_4() {
  P="$(fresh_project misuse)"; with_gut "$P"; mkdir -p "$P/tests/unit"; : > "$P/tests/unit/a.gd"
  verb "$P" studio-test --file; assert_eq 4 "$(cat "$TMP/status")" "--file with no value"
  assert_contains "$TMP/out" '^usage: studio-test ' "prints usage"
  verb "$P" studio-test --file tests/unit/a.gd tests/unit; assert_eq 4 "$(cat "$TMP/status")" "--file mixed with a positional"
  verb "$P" studio-test --file " , "; assert_eq 4 "$(cat "$TMP/status")" "no item left"
}
test_test_file_through_gate() {
  P="$(fresh_project gated)"; with_gut "$P"; mkdir -p "$P/tests/unit" "$P/.studio"; : > "$P/tests/unit/a.gd"
  verb "$P" studio-test tests/unit/a.gd
  assert_eq 1 "$(gt_rows "$P/.studio/gate.times" studio-test-file 0)" "a positional file is a file run, timed as studio-test-file"
  assert_contains "$P/.studio/gate.times" '^[0-9][0-9]* studio-test-file [0-9][0-9]* 0 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  STUB_FAILS=1 verb "$P" studio-test --file tests/unit/a.gd
  assert_eq 1 "$(cat "$TMP/status")" "a failing test exits 1"
  assert_not_contains "$P/.studio/gate.times" ' studio-test [0-9]' "no full-suite line"
}

# Final review I2: several positionals that are all existing files are one
# file run; any other mix of several positionals is misuse (exit 4), never
# a full-suite run of the first.
test_test_file_several_positionals() {
  P="$(fresh_project multi)"; with_gut "$P"; mkdir -p "$P/tests/unit" "$P/.studio"
  : > "$P/tests/unit/a.gd"; : > "$P/tests/unit/b.gd"
  verb "$P" studio-test tests/unit/a.gd ./tests/unit/b.gd
  assert_eq 0 "$(cat "$TMP/status")" "two existing files pass"
  assert_contains "$(last_log "$P")" "-gtest=res://tests/unit/a.gd,res://tests/unit/b.gd -gexit" "both run, in one -gtest="
  assert_eq 1 "$(gt_rows "$P/.studio/gate.times" studio-test-file 0)" "timed as studio-test-file"
  assert_contains "$P/.studio/gate.times" '^[0-9][0-9]* studio-test-file [0-9][0-9]* 0 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  assert_not_contains "$P/.studio/gate.times" ' studio-test [0-9]' "no full-suite line"
  rm -f "$P"/.studio/reports/test-*.log
  verb "$P" studio-test tests/unit/a.gd tests/unit/nope.gd
  assert_eq 4 "$(cat "$TMP/status")" "a file and a missing path exit 4"
  assert_contains "$TMP/out" '^usage: studio-test ' "with the usage line"
  verb "$P" studio-test tests/unit/a.gd tests/unit; assert_eq 4 "$(cat "$TMP/status")" "a file and a directory exit 4"
  verb "$P" studio-test tests tests/unit; assert_eq 4 "$(cat "$TMP/status")" "two directories exit 4"
  assert_eq "" "$(ls "$P"/.studio/reports/test-*.log 2>/dev/null)" "no misuse starts Godot"
}

test_test_targets_a_directory() {
  P="$(fresh_project dir)"
  with_gut "$P"
  mkdir -p "$P/tests/integration"
  verb "$P" studio-test tests/integration
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "\-gdir=res://tests/integration" "a directory argument runs that directory"
}

# with_gutconfig DIR PATH [DIRS] — a GUT config at PATH with a pre-run hook; DIRS (a JSON
# array) becomes its "dirs" entry, or the config names none.
with_gutconfig() {
  mkdir -p "$(dirname "$1/$2")"
  {
    printf '{\n'
    [ -z "${3:-}" ] || printf '  "dirs": %s,\n' "$3"
    printf '  "pre_run_script": "res://tests/helpers/pre_run.gd"\n}\n'
  } > "$1/$2"
}

# last_log DIR — the newest test log in DIR's reports.
last_log() { ls "$1"/.studio/reports/test-*.log | sort | tail -n 1; }

test_test_passes_the_projects_gut_config() {
  P="$(fresh_project gutconfig)"
  with_gut "$P"
  mkdir -p "$P/.godot" "$P/tests/unit"
  : > "$P/tests/unit/test_dash.gd"
  with_gutconfig "$P" tests/.gutconfig.json '["res://tests/unit"]'
  verb "$P" studio-test
  log="$(last_log "$P")"
  assert_contains "$log" "\-gconfig=res://tests/.gutconfig.json" "a tests/.gutconfig.json is passed, so its hooks run"
  assert_not_contains "$log" "\-gdir" "with no PATH the config's own dirs are the suite"
  rm -rf "$P/.studio/reports"
  verb "$P" studio-test tests/unit/test_dash.gd
  log="$(last_log "$P")"
  assert_contains "$log" "\-gconfig=res://tests/.gutconfig.json \-gdir= \-gtest=res://tests/unit/test_dash.gd" "a file target keeps the config and empties its dirs, so only that file runs"
  rm -rf "$P/.studio/reports"
  verb "$P" studio-test tests/unit
  log="$(last_log "$P")"
  assert_contains "$log" "\-gconfig=res://tests/.gutconfig.json \-gdir=res://tests/unit \-ginclude_subdirs" "a directory target keeps the config and replaces its dirs"
}

test_test_gut_config_lookup() {
  P="$(fresh_project gutconfig-root)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  with_gutconfig "$P" .gutconfig.json '["res://tests/unit"]'
  with_gutconfig "$P" tests/.gutconfig.json '["res://tests/other"]'
  verb "$P" studio-test
  assert_contains "$(last_log "$P")" "\-gconfig=res://.gutconfig.json" "GUT's default root config wins over tests/"
  P="$(fresh_project gutconfig-nodirs)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  with_gutconfig "$P" tests/.gutconfig.json
  verb "$P" studio-test
  assert_contains "$(last_log "$P")" "\-gconfig=res://tests/.gutconfig.json \-gdir=res://tests \-ginclude_subdirs" "a config naming no dirs still runs res://tests"
  P="$(fresh_project gutconfig-none)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  verb "$P" studio-test
  assert_not_contains "$(last_log "$P")" "\-gconfig" "no config: none is passed"
}

test_test_imports_when_dot_godot_is_absent() {
  P="$(fresh_project import)"
  with_gut "$P"
  verb "$P" studio-test
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "^stub godot args: --headless --path $P --import$" "a project without .godot/ is imported before the suite runs"
  P="$(fresh_project imported)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  verb "$P" studio-test
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_not_contains "$log" "\-\-import" "a project with .godot/ is not imported again"
}

# with_asset DIR NAME [HASH] — an imported asset: art/NAME, and art/NAME.import naming one
# product, .godot/imported/NAME-HASH.ctex (HASH defaults to 0a1b, too short to carry a sidecar).
with_asset() {
  mkdir -p "$1/art"
  : > "$1/art/$2"
  printf '[remap]\n\nimporter="texture"\n\n[deps]\n\nsource_file="res://art/%s"\ndest_files=["res://.godot/imported/%s-%s.ctex"]\n' "$2" "$2" "${3:-0a1b}" > "$1/art/$2.import"
}

test_test_reimports_a_partial_cache() {
  P="$(fresh_project partial)"
  with_gut "$P"
  with_asset "$P" hero.png
  mkdir -p "$P/.godot/imported"   # what a killed import leaves: the directory, no products
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "a cache missing products is re-imported, then the suite runs"
  assert_contains "$TMP/out" "^studio-test: import cache incomplete (1 missing) — importing" "the re-import is announced with the missing count"
  assert_file "$P/.godot/imported/hero.png-0a1b.ctex" "the missing product is imported"
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "^stub godot args: --headless --path $P --import$" "the import runs before the suite"
}

test_test_skips_import_when_the_cache_is_complete() {
  P="$(fresh_project complete)"
  with_gut "$P"
  with_asset "$P" hero.png
  mkdir -p "$P/.godot/imported"
  : > "$P/.godot/imported/hero.png-0a1b.ctex"
  mkdir -p "$P/old"
  printf '[deps]\n\nsource_file="res://old/gone.png"\ndest_files=["res://.godot/imported/gone.png-ffff.ctex"]\n' > "$P/old/gone.png.import"
  verb "$P" studio-test
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_not_contains "$log" "\-\-import" "every product present (an orphan .import with no source ignored): no import"
  assert_not_contains "$TMP/out" "import cache incomplete" "and nothing is announced"
}

test_test_reimports_a_product_without_its_md5() {
  P="$(fresh_project nomd5)"
  with_gut "$P"
  h=b06b736de5fc6ebcd1337dfd9abfd984
  with_asset "$P" hero.png "$h"
  mkdir -p "$P/.godot/imported"
  : > "$P/.godot/imported/hero.png-$h.ctex"   # written, but the import was cut off before its .md5
  verb "$P" studio-test
  assert_contains "$TMP/out" "^studio-test: import cache incomplete (1 missing) — importing" "a product without its .md5 sidecar counts as missing"
  assert_file "$P/.godot/imported/hero.png-$h.md5" "the re-import completes it"
  rm -rf "$P/.studio/reports"   # a second run in the same second would append to the same log
  verb "$P" studio-test
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_not_contains "$log" "\-\-import" "a product with its .md5 is complete: no import"
}

test_test_names_a_crash() {
  P="$(fresh_project crash)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  STUB_CRASH=mid verb "$P" studio-test
  assert_eq "1" "$(cat "$TMP/status")" "a crash before the report exits 1"
  assert_contains "$TMP/out" "^studio-test: Godot crashed (signal 11) while running res://tests/unit/test_dash.gd$" "the crash names its signal and the script that was running"
  rm -rf "$P/.studio/reports"
  STUB_CRASH=inner verb "$P" studio-test
  assert_contains "$TMP/out" "^studio-test: Godot crashed (signal 11) while running res://tests/unit/test_dash.gd$" "a crash in an inner class names its .gd file"
  rm -rf "$P/.studio/reports"
  STUB_CRASH=exit verb "$P" studio-test
  assert_eq "1" "$(cat "$TMP/status")" "a crash at shutdown after a passing report exits 1"
  assert_contains "$TMP/out" "^studio-test: Godot crashed (signal 11) at shutdown, after the run$" "the shutdown crash is named as one"
  assert_not_contains "$TMP/out" "while running" "and not pinned on a script the Run Summary lists"
  assert_contains "$TMP/out" "^studio-test: Godot exited 139 after writing the report$" "with the engine's exit"
  rm -rf "$P/.studio/reports"
  verb "$P" studio-test
  assert_not_contains "$TMP/out" "Godot crashed" "a clean run reports no crash"
}

test_test_imports_when_the_class_cache_is_missing() {
  P="$(fresh_project classcache)"
  with_gut "$P"
  mkdir -p "$P/.godot" "$P/scripts"
  printf 'class_name Hero\nextends Node\n' > "$P/scripts/hero.gd"
  verb "$P" studio-test
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "\-\-import" "a class_name script with no global_script_class_cache.cfg is imported"
}

test_test_warns_when_the_import_leaves_products_missing() {
  P="$(fresh_project stays-partial)"
  with_gut "$P"
  with_asset "$P" hero.png
  STUB_IMPORT=partial verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "an import that exits 0 but leaves products missing does not stop the suite"
  assert_contains "$TMP/out" "^studio-test: WARNING: the import finished but left 1 import product(s) missing" "it warns that products are missing"
  assert_contains "$TMP/out" "hero.png-0a1b.ctex" "and names a missing product"
  log="$(ls "$P"/.studio/reports/test-*.log | head -n 1)"
  assert_contains "$log" "gut_cmdln" "the suite runs"
  rm -rf "$P/.studio/reports" "$P/.godot"
  STUB_IMPORT=fail verb "$P" studio-test
  assert_eq "1" "$(cat "$TMP/status")" "an import that exits non-zero exits 1"
  assert_contains "$TMP/out" "^studio-test: the asset import did not complete (engine exit 1)" "the message carries the engine's exit"
}

# with_import DIR SRC PRODUCT… — an asset DIR/SRC and its SRC.import, whose dest_files
# lists each PRODUCT under .godot/imported/, as Godot writes a multi-entry list.
with_import() {
  _wd="$1"; _ws="$2"; shift 2
  mkdir -p "$(dirname "$_wd/$_ws")"
  : > "$_wd/$_ws"
  _wl=""
  for _wp in "$@"; do _wl="${_wl:+$_wl, }\"res://.godot/imported/$_wp\""; done
  printf '[remap]\n\nimporter="texture"\n\n[deps]\n\nsource_file="res://%s"\ndest_files=[%s]\n' "$_ws" "$_wl" > "$_wd/$_ws.import"
}

# made DIR FILE… — create each FILE under DIR/.godot/imported.
made() { _md="$1"; shift; mkdir -p "$_md/.godot/imported"; for _mf in "$@"; do : > "$_md/.godot/imported/$_mf"; done; }

test_test_import_check_reads_every_dest_files_entry() {
  h=b06b736de5fc6ebcd1337dfd9abfd984
  hex=0123456789abcdef0123456789abcdef
  P="$(fresh_project dest-files)"
  with_gut "$P"
  with_import "$P" art/tiles.png "tiles.png-$h.s3tc.ctex" "tiles.png-$h.etc2.ctex"
  with_import "$P" "art/Hit, Loud.wav" "Hit, Loud.wav-$h.sample"
  with_import "$P" "art/tile-$hex.png" "tile-$hex.png-$h.ctex"
  made "$P" "tiles.png-$h.s3tc.ctex" "tiles.png-$h.etc2.ctex" "tiles.png-$h.md5" \
    "Hit, Loud.wav-$h.sample" "Hit, Loud.wav-$h.md5" "tile-$hex.png-$h.ctex" "tile-$hex.png-$h.md5"
  verb "$P" studio-test
  assert_not_contains "$TMP/out" "import cache incomplete" "a multi-entry list, a comma in a name and a hex source name all read as complete"
  log="$(last_log "$P")"
  assert_not_contains "$log" "\-\-import" "so no import runs"
  rm -rf "$P/.studio/reports"
  rm -f "$P/.godot/imported/tiles.png-$h.etc2.ctex"
  verb "$P" studio-test
  assert_contains "$TMP/out" "^studio-test: import cache incomplete (1 missing) — importing" "a missing second entry is found"
  assert_file "$P/.godot/imported/tiles.png-$h.etc2.ctex" "and imported"
}

test_test_import_check_skips_dirs_godot_does_not_scan() {
  P="$(fresh_project unscanned)"
  with_gut "$P"
  mkdir -p "$P/.godot/imported" "$P/raw" "$P/demo"
  : > "$P/raw/.gdignore"
  with_import "$P" raw/big.png "big.png-0a1b.ctex"
  printf '[application]\nconfig/name="Demo"\n' > "$P/demo/project.godot"
  with_import "$P" demo/icon.png "icon.png-0a1b.ctex"
  verb "$P" studio-test
  assert_not_contains "$TMP/out" "import cache incomplete" "a .import under a .gdignore'd dir or a nested project is not checked"
  assert_eq "0" "$(cat "$TMP/status")" "and the suite runs"
}

test_test_class_cache_counts_addons() {
  P="$(fresh_project class-addons)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  printf 'class_name GutTest\nextends Node\n' > "$P/addons/gut/test.gd"
  STUB_IMPORT=partial verb "$P" studio-test
  assert_contains "$TMP/out" "^studio-test: import cache incomplete (no class cache) — importing" "a class_name under addons/ counts, and the reason is the class cache"
  assert_not_contains "$TMP/out" "0 missing" "no product count when only the class cache is missing"
  assert_contains "$TMP/out" "^studio-test: WARNING: the import finished but left no .godot/global_script_class_cache.cfg" "the class cache is checked again after the import"
  assert_eq "0" "$(cat "$TMP/status")" "and the suite still runs"
}

test_test_no_tests_ran_is_not_green() {
  P="$(fresh_project no-tests)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  STUB_TESTS=0 verb "$P" studio-test tests/nope.gd
  assert_eq "1" "$(cat "$TMP/status")" "a PATH that matches nothing exits 1"
  assert_contains "$TMP/out" "^studio-test: no tests ran (check PATH or the config's dirs)$" "and says no tests ran"
  assert_contains "$(last_log "$P")" "\-gdir=res://tests/nope.gd \-ginclude_subdirs" "a nonexistent PATH is passed as a directory"
}

test_test_finds_a_timestamped_report() {
  P="$(fresh_project xml-ts)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  STUB_XML_TS=1 verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "a report GUT named with junit_xml_timestamp is found"
  assert_contains "$TMP/out" "^report: .studio/reports/test-[0-9-]*_1759449600.xml$" "and named"
}

# #112: a project whose gate_command covers the tests (gate_covers_tests) runs a
# bare studio-test as that command, one gate hold, with studio-test's exit codes.
# suite_project NAME CONFIG — a GUT project with .studio/ and CONFIG as its config.
suite_project() {
  P="$(fresh_project "$1")"; with_gut "$P"; mkdir -p "$P/.studio" "$P/tests/unit"; : > "$P/tests/unit/a.gd"
  ( cd "$P" && git init -q -b main ) >/dev/null 2>&1   # studio-setup runs inside a git worktree
  printf '%s\n' "$2" > "$P/.studio/config.json"
}
test_logs() { ls "$1"/.studio/reports/test-*.log 2>/dev/null | wc -l | tr -d ' '; }
test_test_delegates_to_gate_command() {
  suite_project deleg '{"gate_covers_tests": true, "gate_command": "echo ran >> gc.out; exit 0"}'
  verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "a green gate_command is a green suite"
  assert_eq 1 "$(wc -l < "$P/gc.out" | tr -d ' ')" "gate_command ran once"
  assert_eq 0 "$(test_logs "$P")" "the adapter never ran"
  assert_eq 1 "$(gt_rows "$P/.studio/gate.times" gate 0)" "one gate hold, timed as gate"
  assert_eq 0 "$(gt_rows "$P/.studio/gate.times" studio-test 0)" "no studio-test row"
  assert_contains "$TMP/out" "^studio-test: gate_covers_tests is set — the whole suite runs as gate_command (studio-setup gate)$" "it says so"
  assert_contains "$TMP/out" "^gate_command: green — log " "studio-setup gate's line"
  for _rc in 1:1 2:1 3:1 4:1 121:1 123:1 124:124 125:1 130:130 137:137 200:200; do
    printf '{"gate_covers_tests": true, "gate_command": "exit %s"}\n' "${_rc%:*}" > "$P/.studio/config.json"
    verb "$P" studio-test
    assert_eq "${_rc#*:}" "$(cat "$TMP/status")" "gate_command exit ${_rc%:*} is studio-test exit ${_rc#*:}"
  done
  assert_contains "$TMP/out" "^gate_command exit 200 — log " "the red line names the log"
  printf '{"gate_covers_tests": "true", "gate_command": "echo ran >> gc.out"}\n' > "$P/.studio/config.json"
  verb "$P" studio-test
  assert_eq 2 "$(wc -l < "$P/gc.out" | tr -d ' ')" "a quoted \"true\" delegates too"
  verb "$P" studio-test --file tests/unit/a.gd
  assert_eq 2 "$(wc -l < "$P/gc.out" | tr -d ' ')" "a --file run never delegates"
  assert_eq 1 "$(test_logs "$P")" "the adapter ran the file"
  rm -f "$P"/.studio/reports/test-*.log; verb "$P" studio-test tests/unit
  assert_eq 1 "$(test_logs "$P")" "a directory PATH is not a bare run: the adapter runs it"
  for _cfg in '{"gate_covers_tests": false, "gate_command": "echo ran >> gc.out"}' '{"gate_command": "echo ran >> gc.out"}'; do
    printf '%s\n' "$_cfg" > "$P/.studio/config.json"
    rm -f "$P"/.studio/reports/test-*.log; verb "$P" studio-test
    assert_eq 0 "$(cat "$TMP/status")" "$_cfg: green"
    assert_eq 1 "$(test_logs "$P")" "$_cfg: the adapter runs the suite"
  done
  assert_eq 2 "$(wc -l < "$P/gc.out" | tr -d ' ')" "false or unset: gate_command does not run"
}
# Review fixes: studio-setup's own refusal (exit 2) is a stop, never a red
# suite; a capped delegated run shows the gate's own stop line.
test_test_delegate_refusal_and_cap_line() {
  suite_project delref '{"gate_covers_tests": true, "gate_command": "echo a\\\\b"}'
  verb "$P" studio-test
  assert_eq 2 "$(cat "$TMP/status")" "studio-setup's refusal (a backslash) is exit 2, a stop"
  assert_contains "$TMP/out" "^studio-setup: gate_command must not contain a backslash$" "its message shows"
  printf '{"gate_covers_tests": true, "gate_command": "exit 2"}\n' > "$P/.studio/config.json"
  verb "$P" studio-test
  assert_eq 1 "$(cat "$TMP/status")" "the command's own exit 2 is a red suite"
  printf '{"gate_covers_tests": true, "gate_command": "sleep 8"}\n' > "$P/.studio/config.json"
  STUDIO_GATE_MINUTES=1; STUDIO_GATE_SECONDS=1; export STUDIO_GATE_MINUTES STUDIO_GATE_SECONDS
  verb "$P" studio-test
  unset STUDIO_GATE_MINUTES STUDIO_GATE_SECONDS
  assert_eq 124 "$(cat "$TMP/status")" "a capped gate_command is 124"
  assert_contains "$TMP/out" "^gate: gate ran past 1 min — stopped (load .*)$" "the gate's stop line, with the load readings, reaches the caller"
  assert_contains "$TMP/out" "^gate_command exit 124 — log " "and the log line"
}
# A delegated run the gate's runaway guard killed is 125 with the gate's line;
# the command's own 125 (no such line) stayed a red suite above.
test_test_delegate_runaway() {
  suite_project delrun '{"gate_covers_tests": true, "gate_command": "for i in 1 2 3 4 5 6; do sleep 61 & done; wait"}'
  STUDIO_GATE_MAX_PROCS=3; STUDIO_GATE_TREE_POLL_SECONDS=0.2; export STUDIO_GATE_MAX_PROCS STUDIO_GATE_TREE_POLL_SECONDS
  verb "$P" studio-test
  unset STUDIO_GATE_MAX_PROCS STUDIO_GATE_TREE_POLL_SECONDS
  assert_eq 125 "$(cat "$TMP/status")" "a runaway kill is studio-test exit 125"
  assert_contains "$TMP/out" "^studio-gate: runaway — [0-9]* processes / .* (cap 3 / 24 GB); killed$" "the gate's runaway line reaches the caller"
  assert_contains "$TMP/out" "^gate_command exit 125 — log " "and the log line"
}
# #139: a delegated run the gate's idle watchdog stopped is 123 with the gate's
# line (studio-setup shows it first); the command's own 123 stayed a red suite above.
# exclusive-scan: test_test_delegate_idle out (d) the 2 s limit is the code under test's own deadline; the 20 s sleep has no deadline to beat
test_test_delegate_idle() {
  suite_project delidle '{"gate_covers_tests": true, "gate_command": "echo start; sleep 20"}'
  STUDIO_GATE_IDLE_SECONDS=2; export STUDIO_GATE_IDLE_SECONDS
  verb "$P" studio-test
  unset STUDIO_GATE_IDLE_SECONDS
  assert_eq 123 "$(cat "$TMP/status")" "an idle stop is studio-test exit 123"
  assert_contains "$TMP/out" "^gate: gate printed nothing for 2 s — stopped (idle) (load .*)$" "the gate's stop line reaches the caller"
  assert_contains "$TMP/out" "^gate_command exit 123 — log " "and the log line"
}
# #145: a delegated run an operator's `say --unit` message ended is 121 with the
# gate's line (studio-setup shows it first); the command's own 121 stayed a red
# suite above.
# exclusive-scan: test_test_delegate_operator_message out (d) the message lands 2 s in; the 20 s sleep has no deadline to beat
test_test_delegate_operator_message() {
  suite_project delmsg '{"gate_covers_tests": true, "gate_command": "echo start; sleep 20"}'
  _rd="$TMP/delmsg-run"; mkdir -p "$_rd/inbox/-"
  STUDIO_UNIT_TAG=u-delmsg; STUDIO_RUN_DIR="$_rd"; STUDIO_GATE_MSG_POLL_SECONDS=1
  export STUDIO_UNIT_TAG STUDIO_RUN_DIR STUDIO_GATE_MSG_POLL_SECONDS
  ( sleep 2; printf 'id: 1\nscope: unit\ntarget: -\nstory: -\n--\nstop the sweep\n' > "$_rd/inbox/-/1.msg" ) &
  verb "$P" studio-test
  unset STUDIO_UNIT_TAG STUDIO_RUN_DIR STUDIO_GATE_MSG_POLL_SECONDS
  wait
  assert_eq 121 "$(cat "$TMP/status")" "an operator message is studio-test exit 121"
  assert_contains "$TMP/out" "^gate: gate stopped for an operator message (say --unit, id 1) — not a gate failure: read it$" "the gate's line reaches the caller"
  assert_contains "$TMP/out" "^gate_command exit 121 — log " "and the log line"
}
# Review round 2 (9a, 9b): a delegated run with no temp file for studio-setup's
# stderr fails closed; a 0 is green only when studio-setup said `gate_command: green`.
test_test_delegate_fails_closed() {
  suite_project delclosed '{"gate_covers_tests": true, "gate_command": "echo ran >> gc.out"}'
  status=0
  ( cd "$P" && TMPDIR="$TMP/no-such-tmpdir" OMEGA_STUDIO_ROOT="$STUDIO" GODOT_PATH="$GODOT_STUB" sh "$BIN/studio-test" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq 2 "$status" "no temp file: exit 2, a stop"
  assert_contains "$TMP/out" "^studio-test: cannot create a temp file under .*no-such-tmpdir — the delegated suite did not run$" "it says why"
  assert_missing "$P/gc.out" "gate_command never ran"
  cp -R "$BIN" "$TMP/bin-quiet"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin-quiet/studio-setup"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" GODOT_PATH="$GODOT_STUB" sh "$TMP/bin-quiet/studio-test" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq 2 "$status" "a 0 with no green line (gate_command resolved empty) is exit 2, not green"
  assert_contains "$TMP/out" "^studio-test: studio-setup gate ran nothing (no \`gate_command: green\` line) — not a green suite$" "it says so"
}
test_test_delegate_no_gate_command() {
  suite_project delnogc '{"gate_covers_tests": true}'
  verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "the suite ran here"
  assert_eq 1 "$(test_logs "$P")" "through the adapter, never a silent green"
  assert_contains "$TMP/out" "^studio-test: gate_covers_tests is set but gate_command is empty — running the suite here$" "it warns"
}
test_test_delegate_no_recursion() {
  suite_project delrec "{\"gate_covers_tests\": true, \"gate_command\": \"sh $BIN/studio-test\"}"
  verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "a gate_command that runs a bare studio-test finishes green"
  assert_eq 1 "$(test_logs "$P")" "the inner studio-test ran the adapter once"
}
# #112: inside a unit, a bare studio-test whose learned median x 1.2 is past the
# run cap stops before it starts (exit 124), with the fix in its one line.
test_test_early_stop_over_cap() {
  suite_project early '{}'
  _i=0; while [ "$_i" -lt 5 ]; do printf '1000 studio-test 600 0 0 main shareable -\n' >> "$P/.studio/gate.times"; _i=$((_i + 1)); done
  STUDIO_UNIT_TAG=u-T1; STUDIO_GATE_MINUTES=10; export STUDIO_UNIT_TAG STUDIO_GATE_MINUTES
  verb "$P" studio-test
  assert_eq 124 "$(cat "$TMP/status")" "600 s x 1.2 = 720 s > 600 s: exit 124"
  assert_contains "$TMP/out" "^gate: studio-test would run past 10 min (median 10 min of the last 5 passes × 1.2) — stopped before it started: set gate_covers_tests, or run the suite in shards$" "the one actionable line"
  assert_eq 0 "$(test_logs "$P")" "nothing launched"
  assert_eq 5 "$(gt_rows "$P/.studio/gate.times" studio-test 0)" "no row written"
  assert_eq 0 "$(gt_rows "$P/.studio/gate.times" studio-test 124)" "no 124 row either"
  verb "$P" studio-test tests/unit/a.gd
  assert_eq 0 "$(cat "$TMP/status")" "a file run is never stopped early"
  printf '{"gate_covers_tests": true, "gate_command": "true"}\n' > "$P/.studio/config.json"
  verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "with delegation there is no early stop"
  printf '{}\n' > "$P/.studio/config.json"
  STUDIO_GATE_MINUTES=12; verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "720 s fits a 12-min cap: the suite runs"
  STUDIO_GATE_MINUTES=10; unset STUDIO_UNIT_TAG; verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "outside a unit: the suite runs"
  STUDIO_UNIT_TAG=u-T1; export STUDIO_UNIT_TAG; unset STUDIO_GATE_MINUTES; verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "no cap: the suite runs"
  suite_project early4 '{}'
  _i=0; while [ "$_i" -lt 4 ]; do printf '1000 studio-test 6000 0 0 main shareable -\n' >> "$P/.studio/gate.times"; _i=$((_i + 1)); done
  printf '1000 studio-test 6000 124 0 main shareable -\n1000 studio-test 6000 0 0 short short -\n' >> "$P/.studio/gate.times"
  STUDIO_GATE_MINUTES=10; export STUDIO_GATE_MINUTES; verb "$P" studio-test
  assert_eq 0 "$(cat "$TMP/status")" "4 passes (a 124 row and a short row do not count): the suite runs"
  unset STUDIO_UNIT_TAG STUDIO_GATE_MINUTES
}

test_slowest_reports_files_and_tests() {
  P="$(fresh_project slowest)"
  mkdir -p "$P/.studio/reports"
  cat > "$P/.studio/reports/test-20260101-000000.xml" <<'XML'
<testsuites name="GutTests" failures="0" tests="9" >
  <testsuite name="tests/unit/test_old.gd" tests="1" time="99.0" >
      <testcase name="test_old" status="pass" classname="tests/unit/test_old.gd" time="99.0" >
      </testcase>
  </testsuite>
</testsuites>
XML
  cat > "$P/.studio/reports/test-20260102-000000.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<testsuites name="GutTests" failures="0" tests="5" >
  <testsuite name="tests/unit/test_menu.gd" tests="2" failures="0" skipped="0" time="8.5" >
      <testcase name="test_open" assertions="1" status="pass" classname="tests/unit/test_menu.gd" time="4.25" >
      </testcase>
      <testcase name="test_close" assertions="1" status="pass" classname="tests/unit/test_menu.gd" time="4.25" >
      </testcase>
  </testsuite>
  <testsuite name="tests/unit/test_fast.gd" tests="2" failures="0" skipped="0" time="0.02" >
      <testcase name="test_a" assertions="1" status="pass" classname="tests/unit/test_fast.gd" time="0.01" >
      </testcase>
      <testcase name="test_b" assertions="1" status="pass" classname="tests/unit/test_fast.gd" time="0.01" >
      </testcase>
  </testsuite>
  <testsuite name="tests/unit/test_hoist.gd" tests="1" failures="0" skipped="0" time="6.0" >
      <testcase name="test_lift" assertions="1" status="pass" classname="tests/unit/test_hoist.gd" time="6.0" >
      </testcase>
  </testsuite>
</testsuites>
XML
  verb "$P" studio-test --slowest 2
  assert_eq "0" "$(cat "$TMP/status")" "--slowest exits 0"
  assert_contains "$TMP/out" "test-20260102-000000.xml — 5 tests in 3 files, 14.5 s" "the newest report is read and totalled"
  assert_eq "tests/unit/test_menu.gd" "$(awk '/^slowest files/ { f = 1; next } f { print $NF; exit }' "$TMP/out")" "files are ranked by total time"
  assert_contains "$TMP/out" "8.5 s *2 tests *4.25 s/test *tests/unit/test_menu.gd" "a file row has time, count and mean"
  assert_eq "test_lift" "$(awk '/^slowest tests/ { f = 1; next } f { print $NF; exit }' "$TMP/out")" "tests are ranked by time"
  assert_not_contains "$TMP/out" "test_fast.gd" "only N rows are shown"
  assert_not_contains "$TMP/out" "test_old" "an older report is ignored"
  assert_contains "$TMP/out" "^tests at 0.5 s or more: 3 of 5, 14.5 s (100% of the time)" "the slow-test share is summarised"
}

test_slowest_does_not_wait_for_the_gate() {
  gate_proj slowest-gate
  mkdir -p "$GP/.studio/reports" "$GP/.studio/gate.lock"
  printf '<testsuites tests="1">\n<testsuite name="t.gd">\n<testcase name="test_x" classname="t.gd" time="1.0">\n</testcase>\n</testsuite>\n</testsuites>\n' > "$GP/.studio/reports/test-20260101-000000.xml"
  sleep 30 & holder=$!
  echo "$holder" > "$GP/.studio/gate.lock/pid"; echo studio-test > "$GP/.studio/gate.lock/who"
  verb "$GP" studio-test --slowest
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; rm -rf "$GP/.studio/gate.lock"
  assert_eq "0" "$(cat "$TMP/status")" "--slowest reads the report while a run holds the gate"
  assert_not_contains "$TMP/out" "gate: waiting" "and never waits for the lock"
}

test_slowest_with_an_empty_report() {
  P="$(fresh_project slowest-empty)"
  mkdir -p "$P/.studio/reports"
  printf '<testsuites name="GutTests" failures="0" tests="0" >\n</testsuites>\n' > "$P/.studio/reports/test-20260101-000000.xml"
  verb "$P" studio-test --slowest
  assert_eq "0" "$(cat "$TMP/status")" "a report with no testcases exits 0"
  assert_contains "$TMP/out" "test-20260101-000000.xml — 0 tests in 0 files, 0.0 s" "and totals nothing"
  assert_not_contains "$TMP/out" "% of the time" "with no shares of a zero total"
}

test_slowest_without_a_report_or_with_bad_n() {
  P="$(fresh_project slowest-none)"
  verb "$P" studio-test --slowest
  assert_eq "1" "$(cat "$TMP/status")" "no report exits 1"
  assert_contains "$TMP/out" "no JUnit report in .studio/reports" "and says to run studio-test first"
  verb "$P" studio-test --slowest ten
  assert_eq "1" "$(cat "$TMP/status")" "a non-numeric N exits 1"
  assert_contains "$TMP/out" "usage: studio-test --slowest \[N\]" "and prints the usage"
}

test_run_clean() {
  P="$(fresh_project run-clean)"
  verb "$P" studio-run --seconds 1
  assert_eq "0" "$(cat "$TMP/status")" "a clean run exits 0"
  assert_contains "$TMP/out" "^studio-run: clean" "a clean run says so"
  log="$(ls "$P"/.studio/reports/run-*.log | head -n 1)"
  assert_file "$log" "the run log lands in .studio/reports"
  assert_contains "$log" "\-\-headless" "the default run is headless"
  assert_contains "$log" "\-\-path $P" "the run targets the project"
}

test_run_detects_script_errors() {
  P="$(fresh_project run-error)"
  mkdir -p "$P/.godot"   # already imported; the stub prints its error line on an import run too
  STUB_SCRIPT_ERROR=1 verb "$P" studio-run --seconds 1
  assert_eq "1" "$(cat "$TMP/status")" "a SCRIPT ERROR line exits 1"
  assert_eq "1" "$(head -n 1 "$TMP/out" | grep -c 'SCRIPT ERROR')" "error lines are echoed first"
  assert_contains "$TMP/out" "^studio-run: 1 error line" "the summary counts error lines"
}

test_run_passes_scene_and_windowed() {
  P="$(fresh_project run-scene)"
  mkdir -p "$P/.godot"   # already imported; an import run is always headless
  verb "$P" studio-run --scene res://levels/test_dash.tscn --seconds 1 --windowed
  log="$(ls "$P"/.studio/reports/run-*.log | head -n 1)"
  assert_contains "$log" "res://levels/test_dash.tscn" "the scene is passed to the engine"
  assert_not_contains "$log" "\-\-headless" "--windowed drops --headless"
}

test_run_terminates_a_long_process() {
  P="$(fresh_project run-long)"
  mkdir -p "$P/.godot"   # already imported; the stub sleeps on an import run too
  start="$(date +%s)"
  STUB_SLEEP=30 verb "$P" studio-run --seconds 1
  elapsed=$(( $(date +%s) - start ))
  assert_eq "0" "$(cat "$TMP/status")" "a process that outlives --seconds is not an error"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ "$elapsed" -lt 10 ]; then _pass "the engine is terminated after --seconds"; else _fail "the engine is terminated after --seconds (took ${elapsed}s)"; fi
}

test_run_rejects_bad_options() {
  P="$(fresh_project run-opts)"
  verb "$P" studio-run --frames 3
  assert_eq "1" "$(cat "$TMP/status")" "an unknown option exits 1"
  verb "$P" studio-run --seconds
  assert_eq "1" "$(cat "$TMP/status")" "a missing option value exits 1"
}

test_run_traps_signals_to_avoid_orphaning_the_child() {
  assert_contains "$STUDIO/engines/godot/run.sh" "trap 'kill -TERM \"\$pid\"" "run.sh installs a trap that terminates the backgrounded engine on interrupt"
  assert_contains "$STUDIO/engines/godot/run.sh" "INT TERM HUP" "the trap covers INT, TERM, and HUP"
  assert_contains "$STUDIO/engines/godot/run.sh" "trap - INT TERM HUP" "the trap is cleared after a normal wait"
}

test_run_imports_when_dot_godot_is_absent() {
  P="$(fresh_project run-import)"
  verb "$P" studio-run --seconds 1
  log="$(ls "$P"/.studio/reports/import-*.log | head -n 1)"
  assert_contains "$log" "^stub godot args: --headless --path $P --import$" "a project without .godot/ is imported before the run, into its own log"
  assert_eq "0" "$(cat "$TMP/status")" "the import's ERROR lines are not counted as the run's script errors"
  assert_not_contains "$(ls "$P"/.studio/reports/run-*.log | head -n 1)" "ERROR:" "the run log holds only the run"
  P="$(fresh_project run-imported)"
  mkdir -p "$P/.godot"
  verb "$P" studio-run --seconds 1
  log="$(ls "$P"/.studio/reports/run-*.log | head -n 1)"
  assert_not_contains "$log" "\-\-import" "a project with .godot/ is not imported again"
  P="$(fresh_project run-partial)"
  with_asset "$P" hero.png
  mkdir -p "$P/.godot/imported"
  verb "$P" studio-run --seconds 1
  assert_file "$P/.godot/imported/hero.png-0a1b.ctex" "studio-run re-imports a cache missing products"
  rm -f "$P/.godot/imported/hero.png-0a1b.ctex"
  STUB_IMPORT=partial verb "$P" studio-run --seconds 1
  assert_eq "0" "$(cat "$TMP/status")" "studio-run runs on after an import that exits 0 with products missing"
  assert_contains "$TMP/out" "^studio-run: WARNING: the import finished but left 1 import product(s) missing" "with a warning in studio-run's own prefix"
  STUB_IMPORT=fail verb "$P" studio-run --seconds 1
  assert_eq "1" "$(cat "$TMP/status")" "studio-run stops on an import that exits non-zero"
  assert_contains "$TMP/out" "^studio-run: the asset import did not complete (engine exit 1)" "naming the engine's exit"
}

# lint_stubs DIR — put recording stubs for gdlint and gdformat in DIR. Each
# appends its arguments to DIR/calls and exits with $STUB_LINT_STATUS.
lint_stubs() {
  mkdir -p "$1"
  for tool in gdlint gdformat; do
    cat > "$1/$tool" <<STUB
#!/bin/sh
printf '$tool %s\n' "\$*" >> "$1/calls"
exit "\${STUB_LINT_STATUS:-0}"
STUB
    chmod +x "$1/$tool"
  done
}

test_lint_needs_a_project() {
  mkdir -p "$TMP/not-a-project-for-lint"
  lint_stubs "$TMP/lintstubs0"
  status=0
  ( cd "$TMP/not-a-project-for-lint" && OMEGA_STUDIO_ROOT="$STUDIO" PATH="$TMP/lintstubs0:/usr/bin:/bin" \
      sh "$BIN/studio-lint" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "1" "$status" "a directory without project.godot exits 1, not 3"
  assert_contains "$TMP/out" "no project.godot" "the message says what is missing"
}

test_lint_exits_3_without_gdtoolkit() {
  P="$(fresh_project lint-none)"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" PATH="/usr/bin:/bin" sh "$BIN/studio-lint" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "3" "$status" "no gdlint or gdformat exits 3"
  assert_contains "$TMP/out" 'pip install "gdtoolkit==4.\*"' "the hint prints the pip install command"
}

test_lint_runs_both_tools_over_gd_files() {
  P="$(fresh_project lint-run)"
  mkdir -p "$P/src/player" "$P/addons/gut" "$P/src/my scripts"
  : > "$P/src/player/dash.gd"
  : > "$P/addons/gut/gut.gd"
  : > "$P/src/my scripts/a.gd"
  lint_stubs "$TMP/lintstubs"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" PATH="$TMP/lintstubs:/usr/bin:/bin" sh "$BIN/studio-lint" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "0" "$status" "clean stubs exit 0"
  assert_contains "$TMP/lintstubs/calls" "^gdlint .*src/player/dash.gd" "gdlint sees project scripts"
  assert_contains "$TMP/lintstubs/calls" "^gdformat --check .*src/player/dash.gd" "gdformat runs in check mode"
  assert_not_contains "$TMP/lintstubs/calls" "addons/gut" "addons are not linted"
  assert_contains "$TMP/lintstubs/calls" "src/my scripts/a.gd" "a .gd path with a space is passed whole, not word-split"
}

test_lint_reports_findings() {
  P="$(fresh_project lint-fail)"
  mkdir -p "$P/src"
  : > "$P/src/a.gd"
  lint_stubs "$TMP/lintstubs2"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" PATH="$TMP/lintstubs2:/usr/bin:/bin" STUB_LINT_STATUS=1 sh "$BIN/studio-lint" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "1" "$status" "findings exit 1"
}

test_lint_with_no_scripts_is_clean() {
  P="$(fresh_project lint-empty)"
  lint_stubs "$TMP/lintstubs3"
  status=0
  ( cd "$P" && OMEGA_STUDIO_ROOT="$STUDIO" PATH="$TMP/lintstubs3:/usr/bin:/bin" sh "$BIN/studio-lint" ) > "$TMP/out" 2>&1 || status=$?
  assert_eq "0" "$status" "a project with no .gd files is clean"
  assert_contains "$TMP/out" "no .gd files" "and says so"
}

# #71 §7 (T9): in the short slot an import is handed to the main lane: test.sh
# writes `import` to $STUDIO_GATE_DEMOTE and exits 1, but only when that path
# ends in .$STUDIO_GATE_HELD and the pid is alive (Review Focus 3).
# lane_test DIR HELD [DEMOTE] — test.sh in DIR as a slot child of HELD (DEMOTE
# unset when not given); output in $TMP/out, status in $status.
lane_test() {
  status=0
  ( cd "$1" && if [ -n "${3:-}" ]; then STUDIO_GATE_DEMOTE="$3"; export STUDIO_GATE_DEMOTE; fi
    GODOT_PATH="$GODOT_STUB" STUDIO_GATE_HELD="$2" STUDIO_GATE_LANE=short sh "$STUDIO/engines/godot/test.sh" ) \
    > "$TMP/out" 2>&1 || status=$?
}
# lane_logs DIR — every engine log of DIR, in $TMP/lane.log.
lane_logs() { : > "$TMP/lane.log"; cat "$1"/.studio/reports/test-*.log >> "$TMP/lane.log" 2>/dev/null; }

test_test_demotes_an_import_in_the_short_lane() {
  P="$(fresh_project lane-demote)"
  with_gut "$P"
  sleep 30 & _g=$!
  lane_test "$P" "$_g" "$TMP/d.$_g"
  assert_eq "1" "$status" "an import needed in the slot exits 1: a lost hand-off is red"
  assert_eq "import" "$(cat "$TMP/d.$_g" 2>/dev/null)" "the demote file holds the reason"
  assert_contains "$TMP/out" '^studio-test: the import cache needs an import — handing this run to the main lane$' "the hand-off is announced"
  lane_logs "$P"
  assert_not_contains "$TMP/lane.log" '\-\-import' "no import runs in the slot"
  assert_missing "$P/.godot" "the cache is left for the main lane"
  # A complete cache needs no import: the slot just runs.
  P="$(fresh_project lane-complete)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  lane_test "$P" "$_g" "$TMP/c.$_g"
  kill "$_g" 2>/dev/null; wait "$_g" 2>/dev/null
  assert_eq "0" "$status" "a complete cache in the slot runs the tests"
  assert_missing "$TMP/c.$_g" "and writes no demote file"
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --path .* -gexit ' "the suite ran"
}

test_test_stale_demote_env_imports() {
  sh -c 'exit 0' & _dead=$!; wait "$_dead"
  sleep 30 & _g=$!
  # a dead STUDIO_GATE_HELD, the path ending in its pid
  P="$(fresh_project lane-dead)"; with_gut "$P"
  lane_test "$P" "$_dead" "$TMP/s1.$_dead"
  assert_eq "0" "$status" "a dead gate pid: the run imports and passes"
  lane_logs "$P"
  assert_contains "$TMP/lane.log" "^stub godot args: --headless --path $P --import$" "it imports as usual"
  assert_missing "$TMP/s1.$_dead" "no demote file is written"
  # a live pid that the path does not end in
  P="$(fresh_project lane-suffix)"; with_gut "$P"
  lane_test "$P" "$_g" "$TMP/s2.$_g.x"
  assert_eq "0" "$status" "a demote path for another gate: the run imports and passes"
  lane_logs "$P"
  assert_contains "$TMP/lane.log" "^stub godot args: --headless --path $P --import$" "it imports as usual"
  assert_missing "$TMP/s2.$_g.x" "no demote file is written"
  # preflight C6: no STUDIO_GATE_DEMOTE at all (set -u)
  P="$(fresh_project lane-unset)"; with_gut "$P"
  lane_test "$P" "$_g"
  kill "$_g" 2>/dev/null; wait "$_g" 2>/dev/null
  assert_eq "0" "$status" "STUDIO_GATE_DEMOTE unset: the run imports and passes, never exit 2"
  lane_logs "$P"
  assert_contains "$TMP/lane.log" "^stub godot args: --headless --path $P --import$" "it imports as usual"
}

# ---- #71 R1: the project's engine args (test_engine_args) ----

# ea_config DIR JSON — DIR's .studio/config.json, fresh reports.
ea_config() {
  mkdir -p "$1/.studio"
  printf '%s\n' "$2" > "$1/.studio/config.json"
  rm -rf "$1/.studio/reports"
}

# ea_args_lines DIR — every "stub godot args" line the project's test logs hold.
ea_args_lines() { cat "$1"/.studio/reports/test-*.log 2>/dev/null | grep '^stub godot args:'; }

test_test_engine_args_reach_godot() {
  P="$(fresh_project ea-reach)"
  with_gut "$P"
  mkdir -p "$P/.godot" "$P/tests/unit"
  : > "$P/tests/unit/a.gd"
  want='^stub godot args: --headless --fixed-fps 60 --path [^ ]* -s addons/gut/gut_cmdln.gd '
  ea_config "$P" '{"engine": "godot4", "test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "the whole suite runs with the project's args"
  assert_contains "$(last_log "$P")" "$want" "the whole suite gets --fixed-fps 60 after --headless"
  ea_config "$P" '{"engine": "godot4", "test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test tests/unit
  assert_eq "0" "$(cat "$TMP/status")" "the directory run exits 0"
  assert_contains "$(last_log "$P")" "$want" "a directory run gets them too"
  ea_config "$P" '{"engine": "godot4", "test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test --file tests/unit/a.gd
  assert_eq "0" "$(cat "$TMP/status")" "the --file run exits 0"
  assert_contains "$(last_log "$P")" "$want" "a --file run gets them too"
}

test_test_engine_args_absent_is_golden() {
  P="$(fresh_project ea-golden)"
  with_gut "$P"
  mkdir -p "$P/.godot" "$P/tests/unit"
  with_gutconfig "$P" tests/.gutconfig.json '["res://tests/unit"]'
  golden='^stub godot args: --headless --path [^ ]* -s addons/gut/gut_cmdln.gd -gconfig=res://tests/.gutconfig.json -gexit -gjunit_xml_file=res://\.studio/reports/test-[0-9-]*\.xml$'
  verb "$P" studio-test
  assert_contains "$(last_log "$P")" "$golden" "no key: the argv is today's, byte for byte"
  ea_config "$P" '{"engine": "godot4", "test_engine_args": ""}'
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "an empty key runs"
  assert_contains "$(last_log "$P")" "$golden" "an empty key: the argv is today's, byte for byte"
}

test_test_engine_args_refuses_bad_chars() {
  P="$(fresh_project ea-chars)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  for _ea_json in '{"test_engine_args": "--fixed-fps 60;x"}' \
                  '{"test_engine_args": "--fixed-fps \"60\""}' \
                  "$(printf '{"test_engine_args": "--fixed-fps\t60"}')"; do
    ea_config "$P" "$_ea_json"
    verb "$P" studio-test
    assert_eq "1" "$(cat "$TMP/status")" "a bad character exits 1: $_ea_json"
    assert_contains "$TMP/out" '^studio-test: test_engine_args in \.studio/config\.json: .* — got ' "the refusal names the key and the value"
    assert_eq "" "$(ea_args_lines "$P")" "Godot never started: $_ea_json"
  done
}

test_test_engine_args_allowlist() {
  P="$(fresh_project ea-allow)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  for _ea_v in '--fixed-fps 60' '--fixed-fps 1000'; do
    ea_config "$P" "{\"test_engine_args\": \"$_ea_v\"}"
    verb "$P" studio-test
    assert_eq "0" "$(cat "$TMP/status")" "allowed: $_ea_v"
    assert_contains "$(last_log "$P")" "^stub godot args: --headless $_ea_v --path " "passed through: $_ea_v"
  done
  for _ea_v in '--fixed-fps' '--fixed-fps 0' '--fixed-fps 1001' '--fixed-fps abc' '--fixed-fps=60' '-s x' \
               '--path /tmp' '--main-pack x' '--scene x' '--quit-after 1' '--write-movie x' '--log-file x' 'res://x.tscn'; do
    ea_config "$P" "{\"test_engine_args\": \"$_ea_v\"}"
    verb "$P" studio-test
    assert_eq "1" "$(cat "$TMP/status")" "refused with exit 1: $_ea_v"
    assert_contains "$TMP/out" '^studio-test: test_engine_args in \.studio/config\.json: ' "names the key: $_ea_v"
    assert_eq "" "$(ea_args_lines "$P")" "Godot never started: $_ea_v"
  done
}

test_test_engine_args_odd_spacing() {
  P="$(fresh_project ea-spacing)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  ea_config "$P" '{"test_engine_args" : "  --fixed-fps   60 "}'
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "odd spacing around the key and inside the value runs"
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --fixed-fps 60 --path ' "the words are single-spaced in the argv"
}

test_test_engine_args_run_fallback() {
  P="$(fresh_project ea-fallback)"
  with_gut "$P"
  mkdir -p "$P/.godot" "$TMP/run/.studio"
  printf '{"test_engine_args": "--fixed-fps 30"}\n' > "$TMP/run/.studio/config.json"
  export STUDIO_START_DIR="$TMP/run"
  ea_config "$P" '{"engine": "godot4"}'
  verb "$P" studio-test
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --fixed-fps 30 --path ' "a project without the key takes the run's"
  ea_config "$P" '{"test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --fixed-fps 60 --path ' "the project's own key wins over the run's"
  unset STUDIO_START_DIR
}

test_test_engine_args_not_for_import() {
  P="$(fresh_project ea-import)"
  with_gut "$P"
  ea_config "$P" '{"test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "an import then a suite runs"
  assert_contains "$(last_log "$P")" "^stub godot args: --headless --path $P --import$" "the import argv carries no engine args"
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --fixed-fps 60 --path .* -gexit ' "the suite still does"
}

test_test_config_keys_still_read() {
  P="$(fresh_project ea-keys)"
  with_gut "$P"
  mkdir -p "$P/.godot"
  ea_config "$P" '{"engine": "godot4", "tests": "gut", "test_engine_args": "--fixed-fps 60"}'
  verb "$P" studio-test
  assert_eq "0" "$(cat "$TMP/status")" "the run passes with the engine and tests keys beside it"
  assert_contains "$(last_log "$P")" '^stub godot args: --headless --fixed-fps 60 --path ' "the engine args arrive"
  rm -rf "$P/.studio/reports"
  verb "$P" studio-dispatch test
  assert_eq "0" "$(cat "$TMP/status")" "studio-dispatch still finds the godot adapter from the engine key"
}

# ---- studio-gate: one test or gate run at a time per project ----
GATE="$BIN/studio-gate"
gate_proj() { GP="$TMP/gate-$1"; mkdir -p "$GP"; ( cd "$GP" && git init -q -b main && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && sh "$BIN/studio-state" init ) >/dev/null 2>&1; }

test_gate_no_overlap() {
  gate_proj overlap
  rm -f "$TMP/iv"
  for i in 1 2 3; do
    ( cd "$GP" && sh "$GATE" t$i -- sh -c "echo s \$(date +%s) >> '$TMP/iv'; sleep 2; echo e \$(date +%s) >> '$TMP/iv'" ) 2>/dev/null &
  done
  wait
  # Intervals in order s e s e s e: no s follows an s.
  assert_eq "s e s e s e" "$(awk '{printf "%s%s", sep, $1; sep=" "}' "$TMP/iv")" "three holders never overlap"
  assert_missing "$GP/.studio/gate.lock" "the lock is released after the last holder"
}
test_gate_status_and_held() {
  gate_proj held
  st=0; ( cd "$GP" && sh "$GATE" x -- sh -c 'exit 7' ) 2>/dev/null || st=$?
  assert_eq 7 "$st" "the child's exit status is passed through"
  ( cd "$GP" && sh "$GATE" outer -- sh -c "sh '$GATE' inner -- sh -c 'echo \$STUDIO_GATE_HELD'" ) > "$TMP/nest" 2>&1
  assert_eq 1 "$(grep -c '^[0-9][0-9]*$' "$TMP/nest")" "a holder's child runs without re-taking the lock"
  assert_not_contains "$TMP/nest" "gate: waiting" "the nested call never waits"
  assert_status 2 "no -- is usage" -- sh "$GATE" who
  assert_status 2 "no command is usage" -- sh "$GATE" who --
}
test_gate_stale_reclaim_race() {
  gate_proj stale
  rm -f "$TMP/sr"
  mkdir -p "$GP/.studio/gate.lock"; echo 999999 > "$GP/.studio/gate.lock/pid"; echo dead > "$GP/.studio/gate.lock/who"
  ( cd "$GP" && sh "$GATE" a -- sh -c "echo s >> '$TMP/sr'; sleep 1; echo e >> '$TMP/sr'" ) 2>/dev/null &
  ( cd "$GP" && sh "$GATE" b -- sh -c "echo s >> '$TMP/sr'; sleep 1; echo e >> '$TMP/sr'" ) 2>/dev/null &
  wait
  assert_eq "s e s e" "$(tr '\n' ' ' < "$TMP/sr" | sed 's/ $//')" "a dead holder is reclaimed once; the two do not overlap"
}
test_gate_waiting_message() {
  gate_proj msg
  ( cd "$GP" && sh "$GATE" first -- sleep 3 ) 2>/dev/null &
  _i=0; while [ ! -s "$GP/.studio/gate.lock/pid" ] && [ "$_i" -lt 600 ]; do sleep 0.1; _i=$((_i + 1)); done
  [ -s "$GP/.studio/gate.lock/pid" ] || { echo "FAIL: the first gate never took the lock inside 60 s"; wait; return 1; }
  ( cd "$GP" && sh "$GATE" second -- true ) 2> "$TMP/gm"
  wait
  assert_contains "$TMP/gm" "^gate: waiting for first" "a waiter names the holder"
}
test_gate_poll_keeps_budget() {
  gate_proj pollb
  ( cd "$GP" && sh "$GATE" holder -- sleep 13 ) >/dev/null 2>&1 &
  _i=0; while [ ! -s "$GP/.studio/gate.lock/pid" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  _rc=0
  ( cd "$GP" && STUDIO_GATE_POLL_SECONDS=0.1 sh "$GATE" waiter -- true ) 2> "$TMP/gw.err" || _rc=$?
  wait
  assert_eq 0 "$_rc" "the waiter exits 0 once the holder is done"
  assert_eq 1 "$(grep -c '^gate: waiting for' "$TMP/gw.err")" "one waiting line in 13 s: the 60 s cadence is not scaled"
}
test_gate_poll_rejects_bad_value() {
  gate_proj pollx
  _rc=0
  ( cd "$GP" && STUDIO_GATE_POLL_SECONDS=2 sh "$GATE" x -- true ) 2> "$TMP/gx.err" || _rc=$?
  assert_eq 2 "$_rc" "a bad poll value exits 2"
  assert_contains "$TMP/gx.err" '^studio-gate: STUDIO_GATE_POLL_SECONDS must be 1, 0.5, 0.2 or 0.1, got 2$' "naming the knob and the value"
}
test_gate_records_pid_and_who() {
  gate_proj files
  ( cd "$GP" && sh "$GATE" me -- sh -c "cp .studio/gate.lock/who '$TMP/gwho'; cp .studio/gate.lock/pid '$TMP/gpid'; echo \$STUDIO_GATE_HELD > '$TMP/ghold'" ) 2>/dev/null
  assert_eq me "$(cat "$TMP/gwho")" "the lock names its holder"
  assert_eq "$(cat "$TMP/gpid")" "$(cat "$TMP/ghold")" "STUDIO_GATE_HELD is the lock's pid"
  assert_eq "" "${STUDIO_GATE_HELD:-}" "the hold is not exported to the caller"
}
test_gate_without_a_project_just_runs() {
  mkdir -p "$TMP/gate-bare"
  st=0; ( cd "$TMP/gate-bare" && sh "$GATE" w -- sh -c 'exit 5' ) 2>/dev/null || st=$?
  assert_eq 5 "$st" "outside a .studio project the command just runs"
}
test_gate_signal_waits_for_child_then_releases() {
  gate_proj sig
  rm -f "$TMP/gsigpid"
  ( cd "$GP" && sh "$GATE" sig -- sh -c "echo \$\$ > '$TMP/gsigpid'; exec sleep 30" ) >/dev/null 2>&1 &
  _i=0; while [ ! -s "$TMP/gsigpid" ] && [ "$_i" -lt 50 ]; do sleep 0.2; _i=$((_i + 1)); done
  _gp="$(cat "$GP/.studio/gate.lock/pid")"
  _cp="$(cat "$TMP/gsigpid")"
  kill -TERM "$_gp"
  wait
  _alive=no; kill -0 "$_cp" 2>/dev/null && _alive=yes
  [ "$_alive" = yes ] && kill -KILL "$_cp" 2>/dev/null
  assert_eq no "$_alive" "TERM to studio-gate reaches the child"
  assert_missing "$GP/.studio/gate.lock" "the lock is gone once the child is"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" sig 143)" "a signalled run is logged too, with 128+n"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* sig [0-9][0-9]* 143 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
}
# Three contenders on a dead holder's lock. Each cmd marks "s <pid>" and
# "e <pid>"; an s while another cmd is open means two ran at once. A slow `mv`
# on PATH (1 s before it acts) and staggered starts open the old race window:
# a reads the dead pid and reclaims; b reads the same dead pid before a's mv
# lands, so b's mv moves a's live lock aside; c then finds no lock and runs.
test_gate_three_reclaimers_never_overlap() {
  gate_proj three
  rm -f "$TMP/g3"
  mkdir -p "$TMP/slowmv"
  printf '#!/bin/sh\nsleep 1\nexec /bin/mv "$@"\n' > "$TMP/slowmv/mv"; chmod +x "$TMP/slowmv/mv"
  mkdir -p "$GP/.studio/gate.lock"; echo 999999 > "$GP/.studio/gate.lock/pid"
  for _w in a b c; do
    case "$_w" in b) sleep 0.6 ;; c) sleep 1.3 ;; esac
    ( cd "$GP" && PATH="$TMP/slowmv:$PATH" sh "$GATE" $_w -- sh -c "echo \"s \$\$\" >> '$TMP/g3'; sleep 2; echo \"e \$\$\" >> '$TMP/g3'" ) 2>/dev/null &
  done
  wait
  _bad="$(awk '$1=="s"{if(open!="")bad=bad" "NR; open=$2} $1=="e"{if(open!=$2)bad=bad" "NR; open=""} END{print bad}' "$TMP/g3")"
  assert_eq "" "$_bad" "no two commands run at once (overlapping lines of the marks file)"
  assert_eq 3 "$(grep -c '^s ' "$TMP/g3")" "all three contenders run"
  assert_missing "$GP/.studio/gate.lock" "no lock is left behind"
}
# The cmd starts a grandchild; TERM to studio-gate must reach it too, and the
# lock must outlive it.
test_gate_signal_reaches_the_grandchild() {
  gate_proj group
  rm -f "$TMP/ggc"
  ( cd "$GP" && sh "$GATE" grp -- sh -c "sleep 30 & echo \$! > '$TMP/ggc'; wait" ) >/dev/null 2>&1 &
  _i=0; while [ ! -s "$TMP/ggc" ] && [ "$_i" -lt 50 ]; do sleep 0.2; _i=$((_i + 1)); done
  _gc="$(cat "$TMP/ggc")"
  _gp="$(cat "$GP/.studio/gate.lock/pid")"
  kill -TERM "$_gp"
  # Watch while studio-gate lives: the lock must not vanish before the grandchild.
  _early=no; _i=0
  while kill -0 "$_gp" 2>/dev/null && [ "$_i" -lt 200 ]; do
    if [ ! -e "$GP/.studio/gate.lock" ] && kill -0 "$_gc" 2>/dev/null; then _early=yes; fi
    sleep 0.05; _i=$((_i + 1))
  done
  wait
  _alive=no; kill -0 "$_gc" 2>/dev/null && _alive=yes
  if [ "$_alive" = yes ]; then _early=yes; kill -KILL "$_gc" 2>/dev/null; fi
  assert_eq no "$_alive" "TERM to studio-gate reaches the cmd's grandchild"
  assert_eq no "$_early" "the lock is not released while the grandchild lives"
  assert_missing "$GP/.studio/gate.lock" "the lock is released afterwards"
}
# Under an overnight unit (STUDIO_UNIT_TAG), the gate registers itself and
# its command's pid for the runner's reaper, records the unit and start time
# in the lock, and logs the run's seconds to gate.times; the registration is
# gone once the command ends.
test_gate_unit_registration_and_times() {
  gate_proj unit
  ( cd "$GP" && STUDIO_UNIT_TAG="run-1-3-finish" sh "$GATE" studio-test -- sh -c "
      cp .studio/gate.lock/unit '$TMP/gunit'; cp .studio/gate.lock/since '$TMP/gsince'
      ls .studio/gate.units/run-1-3-finish > '$TMP/greg'
      i=0; while [ ! -s .studio/gate.units/run-1-3-finish/* ] && [ \$i -lt 50 ]; do sleep 0.1; i=\$((i + 1)); done
      cat .studio/gate.units/run-1-3-finish/* > '$TMP/gchild'; echo \$\$ > '$TMP/gself'" ) 2>/dev/null
  assert_eq run-1-3-finish "$(cat "$TMP/gunit")" "the lock names the unit"
  assert_contains "$TMP/gsince" '^[0-9][0-9]*$' "the lock records when it was taken"
  assert_eq 1 "$(wc -l < "$TMP/greg" | tr -d ' ')" "the gate registers one entry under the unit's tag"
  assert_eq "$(cat "$TMP/gself")" "$(cat "$TMP/gchild")" "the entry holds the command's pid"
  assert_missing "$GP/.studio/gate.units/run-1-3-finish" "the entry is removed when the gate ends"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" studio-test 0)" "gate.times gains the run's seconds and status"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* studio-test [0-9][0-9]* 0 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  assert_eq "" "$(git -C "$GP" status --porcelain --untracked-files=all | grep 'gate\.')" "the gate's files stay out of git"
  ( cd "$GP" && STUDIO_UNIT_TAG="../x" sh "$GATE" w -- true ) 2>/dev/null
  assert_missing "$GP/.studio/x" "an unsafe tag is ignored, never a path"
  for _i in $(seq 1 55); do echo "1 w 1 0"; done > "$GP/.studio/gate.times"
  ( cd "$GP" && sh "$GATE" w -- true ) 2>/dev/null
  assert_eq 51 "$(wc -l < "$GP/.studio/gate.times" | tr -d ' ')" "gate.times keeps the newest 50 old keyless lines, plus the run's keyed row (#130: 50 per who and command)"
}
test_gate_wraps_test_and_run() {
  assert_contains "$BIN/studio-test" 'studio-gate" studio-test --' "studio-test goes through studio-gate"
  assert_contains "$BIN/studio-run" 'studio-gate" studio-run --' "studio-run goes through studio-gate"
}

# #35 AC19: setup lines never push out studio-test lines.
test_gate_times_window_per_who() {
  gate_proj gtw
  { i=1; while [ "$i" -le 10 ]; do echo "$i studio-test 7 0"; i=$((i + 1)); done
    i=1; while [ "$i" -le 60 ]; do echo "$i setup 1 0"; i=$((i + 1)); done; } > "$GP/.studio/gate.times"
  ( cd "$GP" && sh "$GATE" setup -- true ) >/dev/null 2>&1
  assert_eq 10 "$(grep -c ' studio-test ' "$GP/.studio/gate.times")" "every studio-test line is kept"
  assert_eq 51 "$(grep -c ' setup ' "$GP/.studio/gate.times")" "setup keeps its newest 50 old keyless rows, plus the run's keyed row (#130)"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" setup 0)" "the new run is logged"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* setup [0-9][0-9]* 0 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  assert_not_contains "$GP/.studio/gate.times" '^10 setup ' "the oldest setup lines went"
  assert_contains "$GP/.studio/gate.times" '^11 setup ' "the newest 50 old ones stay"
}

# #59 AC2: STUDIO_GATE_MINUTES caps the run once the lock is held.
gate_capped() {   # gate_capped MIN SECS WHO CMD… — run the gate capped (an idle 4-core load); GC_ST, GC_SECS, $TMP/gc.err
  _gc_m="$1"; _gc_s="$2"; _gc_w="$3"; shift 3
  _gc_t0=$(date +%s); GC_ST=0
  ( cd "$GP" && STUDIO_GATE_MINUTES="$_gc_m" STUDIO_GATE_SECONDS="$_gc_s" STUDIO_GATE_LOADAVG=0 STUDIO_GATE_PHYS_CORES=4 sh "$GATE" "$_gc_w" -- "$@" ) > "$TMP/gc.out" 2> "$TMP/gc.err" || GC_ST=$?
  GC_SECS=$(( $(date +%s) - _gc_t0 ))
}
# cap_bin — $TMP/cap6bin, a link to bin/: a gate run through it carries $TMP in
# its argv (and so does its timer, a subshell), so process scans match only this suite.
cap_bin() { [ -L "$TMP/cap6bin" ] || ln -s "$BIN" "$TMP/cap6bin"; }
# cap_procs WHO — the live (non-zombie) gates and timers of $TMP/cap6bin's gate for WHO.
cap_procs() { ps -A -o stat=,args= | grep -F "$TMP/cap6bin/studio-gate $1" | grep -v '^Z' | grep -vc grep; }
test_gate_run_cap_stops_a_long_run() {
  gate_proj cap1
  gate_capped 1 1 t sleep 30
  assert_eq 124 "$GC_ST" "a run past the cap exits 124"
  assert_eq 1 "$([ "$GC_SECS" -lt 8 ] && echo 1 || echo 0)" "stopped at the cap, not after 30 s"
  assert_contains "$TMP/gc.err" '^gate: t ran past 1 min — stopped (load 0→0, busy at 8: not retried)$' "names who, the minutes and the load readings"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" t 124)" "gate.times records 124"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* t [0-9][0-9]* 124 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  assert_missing "$GP/.studio/gate.lock" "the lock is released"
}
test_gate_run_cap_excludes_lock_wait() {
  gate_proj cap2
  ( cd "$GP" && sh "$GATE" holder -- sleep 4 ) 2>/dev/null &
  _h=$!
  # Event wait: the holder has the lock (ceiling 60 s), then the waiter queues behind it.
  _i=0; while [ ! -s "$GP/.studio/gate.lock/pid" ] && [ "$_i" -lt 600 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq 1 "$([ -s "$GP/.studio/gate.lock/pid" ] && echo 1 || echo 0)" "the holder took the lock inside 60 s"
  gate_capped 1 3 waiter sleep 1
  wait "$_h"
  assert_eq 0 "$GC_ST" "up to 4 s of lock wait plus a 1 s run is not past a 3 s cap"
}
test_gate_run_cap_off_unset_zero_and_setup() {
  gate_proj cap3
  ( cd "$GP" && STUDIO_GATE_SECONDS=1 sh "$GATE" t -- sleep 2 ) 2>/dev/null; assert_eq 0 "$?" "unset: no cap (the seam alone does nothing)"
  gate_capped "" 1 t sleep 2; assert_eq 0 "$GC_ST" "empty: no cap"
  gate_capped 0 1 t sleep 2; assert_eq 0 "$GC_ST" "0: no cap"
  gate_capped 1 1 setup sleep 2; assert_eq 0 "$GC_ST" "who setup is exempt"
}
# Review Focus 3: TERM ignored → KILL ~10 s after the cap; still 124.
test_gate_run_cap_kills_a_term_ignorer() {
  gate_proj cap4
  gate_capped 1 1 t sh -c 'trap "" TERM; while :; do sleep 1; done'
  assert_eq 124 "$GC_ST" "killed, still reported as the cap"
  assert_eq 1 "$([ "$GC_SECS" -ge 9 ] && [ "$GC_SECS" -lt 20 ] && echo 1 || echo 0)" "KILL after the 10 s grace ($GC_SECS s)"
  assert_missing "$GP/.studio/gate.lock" "the lock is released"
}
# Review Focus 3: a run that ends first keeps its status and returns at once.
test_gate_run_cap_no_false_stop() {
  gate_proj cap5
  _o="$(cd "$GP" && STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=5 sh "$GATE" t -- sh -c 'echo hi; exit 3' 2>/dev/null)"; _st=$?
  assert_eq 3 "$_st" "the command's own status"
  assert_eq hi "$_o" "its output"
  gate_capped 1 5 t true
  assert_eq 1 "$([ "$GC_SECS" -lt 3 ] && echo 1 || echo 0)" "the timer does not hold the caller ($GC_SECS s)"
  assert_eq 0 "$(gt_rows "$GP/.studio/gate.times" t 124)" "no 124 recorded"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" t 3)" "the run's own row"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" t 0)" "the capped true run's row"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* t [0-9][0-9]* 3 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  assert_not_contains "$TMP/gc.err" 'ran past' "no stop message"
}
# Final review m2: leading zeros are decimal, not an octal arithmetic error
# (which killed the gate with rc 1 before the command ran).
test_gate_run_cap_leading_zeros() {
  gate_proj cap7
  gate_capped 090 "" t sh -c 'echo ran; exit 5'
  assert_eq 5 "$GC_ST" "090 minutes: the command's own status"
  assert_contains "$TMP/gc.out" '^ran$' "090 minutes: the command ran"
  gate_capped 090 01 t sleep 30
  assert_eq 124 "$GC_ST" "seconds 01 still caps the run"
}
# The STUDIO_GATE_SECONDS seam at its production default (unset: minutes x 60):
# a 2 s run under STUDIO_GATE_MINUTES=1 ends on its own, and its timer goes with it.
test_gate_run_cap_production_seconds() {
  gate_proj cap8; cap_bin
  _st=0
  ( cd "$GP" && STUDIO_GATE_MINUTES=1 sh "$TMP/cap6bin/studio-gate" prodcap -- sleep 2 ) 2> "$TMP/gp.err" || _st=$?
  assert_eq 0 "$_st" "a 2 s run under a 1 min cap, no seconds seam, exits 0"
  assert_not_contains "$TMP/gp.err" 'ran past' "no stop message"
  assert_eq 1 "$(gt_rows "$GP/.studio/gate.times" prodcap 0)" "gate.times records rc 0"
  assert_contains "$GP/.studio/gate.times" '^[0-9][0-9]* prodcap [0-9][0-9]* 0 [0-9][0-9]* [a-z][a-z:-]* [a-z][a-z]* [^ ][^ ]* k[0-9][0-9]*$' "the row has all 9 fields (the 9th the command's key)"
  # Absence wait: the timer polls once a second; 2 s is the ceiling.
  _i=0; while [ "$(cap_procs prodcap)" != 0 ] && [ "$_i" -lt 20 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq 0 "$(cap_procs prodcap)" "no timer outlives the gate"
}
# Final review I1: the timer cannot outlive its gate or hold it. Ten instant
# capped runs per shell, each through `$( )`: none takes ≥ 3 s (under dash
# a blocking `wait` on the timer held the gate for the whole cap), the lock
# is gone after each, and no `sleep <cap>` or gate process outlives them
# (under bash a TERM before the timer's `_sp=$!` orphaned its sleep).
# The nested gate (B1): re-entry adds no timer and logs one run.
test_gate_run_cap_fast_runs_leave_nothing() {
  gate_proj cap6
  cap_bin
  for _fsh in sh dash; do
    command -v "$_fsh" >/dev/null 2>&1 || continue
    _slow=0; _held=0; _outs=""; _i=0
    while [ "$_i" -lt 10 ]; do
      _t0=$(date +%s)
      _o="$(cd "$GP" && STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=87 "$_fsh" "$TMP/cap6bin/studio-gate" fastcap -- echo ok 2>/dev/null)"
      [ $(( $(date +%s) - _t0 )) -lt 3 ] || _slow=$((_slow + 1))
      [ ! -e "$GP/.studio/gate.lock" ] || _held=$((_held + 1))
      _outs="$_outs$_o"
      _i=$((_i + 1))
    done
    assert_eq 0 "$_slow" "$_fsh: no instant capped run takes 3 s or more"
    assert_eq 0 "$_held" "$_fsh: the lock is released after every run"
    assert_eq okokokokokokokokokok "$_outs" "$_fsh: each run's output, through \$( )"
    # Absence wait: the timers poll once a second; the old 2 s sleep is the ceiling.
    _i=0; while [ "$(cap_procs fastcap)" != 0 ] && [ "$_i" -lt 20 ]; do sleep 0.1; _i=$((_i + 1)); done
    assert_eq 0 "$(ps -A -o args= | grep -c '^sleep 87$')" "$_fsh: no orphaned sleep of the cap"  # scan-ok: 87 s is this test's own cap; a foreign match can only fail the test, never hide a leak
    assert_eq 0 "$(cap_procs fastcap)" "$_fsh: no timer outlives its gate"
  done
  # A SIGKILLed gate whose parent never reaps it stays a zombie, so
  # `kill -0` still succeeds: the timer must notice it was reparented and
  # exit, or at the cap it could KILL a reused pgid. The parent here execs
  # a sleep that never waits.
  for _fsh in sh dash; do
    command -v "$_fsh" >/dev/null 2>&1 || continue
    ( cd "$GP" && STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=89 exec sh -c "\"$_fsh\" \"$TMP/cap6bin/studio-gate\" zombiecap -- sh -c 'while :; do sleep 1; done' '$TMP/zombiecap-cmd' & echo \$! > '$TMP/zg'; exec sleep 15" ) >/dev/null 2>&1 &
    _zp=$!
    # Event wait (ceiling 60 s): the gate holds the lock and its timer runs (two processes).
    _i=0; while { [ ! -s "$GP/.studio/gate.lock/pid" ] || [ "$(cap_procs zombiecap)" -lt 2 ]; } && [ "$_i" -lt 600 ]; do sleep 0.1; _i=$((_i + 1)); done
    assert_eq 1 "$([ "$(cap_procs zombiecap)" -ge 2 ] && echo 1 || echo 0)" "$_fsh: the gate and its timer are up inside 60 s"
    _zg="$(cat "$TMP/zg")"
    kill -KILL "$_zg" 2>/dev/null
    # Absence wait: the timer polls once a second; the old 3 s sleep is the ceiling.
    _i=0; while [ "$(cap_procs zombiecap)" != 0 ] && [ "$_i" -lt 30 ]; do sleep 0.1; _i=$((_i + 1)); done
    assert_eq Z "$(ps -o stat= -p "$_zg" 2>/dev/null | cut -c1)" "$_fsh: the killed gate is an unreaped zombie"
    assert_eq 0 "$(cap_procs zombiecap)" "$_fsh: its timer exited once reparented"
    pkill -KILL -f "$TMP/cap6bin/studio-gate zombiecap" 2>/dev/null; pkill -KILL -f "$TMP/zombiecap-cmd" 2>/dev/null
    kill "$_zp" 2>/dev/null; wait "$_zp" 2>/dev/null
    rm -rf "$GP/.studio/gate.lock"
  done
  : > "$GP/.studio/gate.times"
  _t0=$(date +%s)
  _o="$(cd "$GP" && STUDIO_GATE_MINUTES=1 STUDIO_GATE_SECONDS=87 sh "$TMP/cap6bin/studio-gate" fastcap -- sh "$TMP/cap6bin/studio-gate" fastcap -- echo nested 2>/dev/null)"
  assert_eq 1 "$([ $(( $(date +%s) - _t0 )) -lt 3 ] && echo 1 || echo 0)" "a nested capped gate returns at once"
  assert_eq nested "$_o" "the nested command ran"
  assert_eq 1 "$(wc -l < "$GP/.studio/gate.times" | tr -d ' ')" "re-entry logs one run, not two"
}

TESTS_REAL_CLOCK="test_gate_no_overlap test_gate_waiting_message test_gate_poll_keeps_budget test_gate_signal_waits_for_child_then_releases test_gate_signal_reaches_the_grandchild"
# exclusive-scan: test_run_clean in (d) shares the run window the stub must beat: it must start and print inside the one second --seconds cap
# exclusive-scan: test_run_detects_script_errors in (c, d) failed under load, passed alone (I-4): the stub must print inside a one second --seconds cap
# exclusive-scan: test_run_passes_scene_and_windowed in (c, d) failed under load, passed alone (I-4): the stub must start inside a one second --seconds cap
# exclusive-scan: test_run_terminates_a_long_process in (a, d) asserts the engine is gone inside a 10 s ceiling, with a one second --seconds window
# exclusive-scan: test_run_traps_signals_to_avoid_orphaning_the_child out (b) only greps run.sh for its trap text; no signal is sent
# exclusive-scan: test_test_delegate_refusal_and_cap_line out (d) the 1 s run cap must fire before an 8 s sleep ends: load only delays the stop, so the code under test never has to beat it
# exclusive-scan: test_run_imports_when_dot_godot_is_absent in (d) shares the run window the stub must beat: each of its runs must start and print inside the one second --seconds cap
# exclusive-scan: test_gate_waiting_message out (b) the first gate's lock file is awaited as an event, so the three second hold is no window; real clock
# exclusive-scan: test_gate_no_overlap out (d) checks only the order of three 2 s holds, never an upper bound; real clock
# exclusive-scan: test_gate_stale_reclaim_race in (b) two reclaimers race on a dead lock while each holds 1 s
# exclusive-scan: test_gate_poll_rejects_bad_value out (d) the bad knob value 2 is refused at once; no window
# exclusive-scan: test_gate_signal_waits_for_child_then_releases out (b) TERM is sent after an event wait on the child's pid; the long sleep is no window; real clock
# exclusive-scan: test_gate_three_reclaimers_never_overlap in (d) staggered starts 0.6 s and 1.3 s must land inside a 1 s slow mv and 2 s holds
# exclusive-scan: test_gate_signal_reaches_the_grandchild out (b) TERM is sent after an event wait on the grandchild's pid; real clock
# exclusive-scan: test_gate_run_cap_stops_a_long_run in (a) asserts a 1 s cap stopped the run under 8 s
# exclusive-scan: test_gate_run_cap_excludes_lock_wait in (b, d) the holder's 4 s sleep must still hold the lock when the waiter queues, and the waiter's run must fit its 3 s cap window
# exclusive-scan: test_gate_run_cap_kills_a_term_ignorer in (a) asserts the KILL landed inside a 9-20 s window
# exclusive-scan: test_gate_run_cap_no_false_stop in (a) asserts an instant run under a 5 s cap returns in under 3 s
# exclusive-scan: test_gate_run_cap_fast_runs_leave_nothing in (a) asserts each of twenty instant capped runs returns in under 3 s
# exclusive-scan: test_gate_run_cap_off_unset_zero_and_setup out (d) absence checks: with no cap the 2 s runs end on their own, and load only lengthens them
# exclusive-scan: test_gate_run_cap_leading_zeros out (d) asserts statuses only; the 1 s cap stops a 30 s sleep however late it starts
# exclusive-scan: test_gate_run_cap_production_seconds out (d) a 2 s run under a 60 s cap; load only lengthens it, and the timer check is an absence wait
# exclusive-scan: test_test_file_runs_named_files out (static) no clock
# exclusive-scan: test_test_file_missing_exits_4 out (static) no clock
# exclusive-scan: test_test_file_path_forms out (static) no clock
# exclusive-scan: test_test_file_misuse_exits_4 out (static) no clock
# exclusive-scan: test_test_file_through_gate out (static) no clock
# exclusive-scan: test_test_file_several_positionals out (static) no clock
TESTS_EXCLUSIVE="test_run_clean test_run_imports_when_dot_godot_is_absent test_run_terminates_a_long_process test_gate_three_reclaimers_never_overlap test_gate_stale_reclaim_race test_run_detects_script_errors test_run_passes_scene_and_windowed \
  test_gate_run_cap_stops_a_long_run test_gate_run_cap_excludes_lock_wait test_gate_run_cap_kills_a_term_ignorer test_gate_run_cap_no_false_stop test_gate_run_cap_fast_runs_leave_nothing"
# nodeverb DIR — a node project at DIR with package.json and web-tools/tests files;
# the stub bin dir $TMP/nodestub has `npx` and `studio-gate` that record argv and cwd.
mkdir -p "$TMP/nodestub"
cat > "$TMP/nodestub/studio-gate" <<'STUB'
#!/bin/sh
{ pwd -P; printf '%s\n' "$*"; } > "$NODESTUB_OUT"
STUB
chmod +x "$TMP/nodestub/studio-gate"
node_project() {
  P="$TMP/node-$1"
  mkdir -p "$P/web-tools/tests" "$P/.studio"
  : > "$P/web-tools/package.json"
  for _f in a b c d e; do : > "$P/web-tools/tests/$_f.test.ts"; done
  printf '%s\n' "$P"
}
# nodeverb DIR VERB ARGS… — run bin/VERB in DIR with the stubs first on PATH; the
# recorded cwd and argv land in $TMP/node.out, the status in $TMP/node.rc.
nodeverb() {
  _nd="$1"; _nv="$2"; shift 2
  rm -f "$TMP/node.out"
  ( cd "$_nd" && PATH="$TMP/nodestub:$PATH" NODESTUB_OUT="$TMP/node.out" sh "$BIN/$_nv" "$@" ) > "$TMP/node.so" 2> "$TMP/node.err"
  echo $? > "$TMP/node.rc"
}

test_vitest_files_two_workers() {
  node_project f >/dev/null
  P="$TMP/node-f"
  printf '{"node_dir": "web-tools", "gate_short_lane": "on"}\n' > "$P/.studio/config.json"
  nodeverb "$P" studio-vitest tests/a.test.ts
  assert_eq "vitest -- npx vitest run --minWorkers=1 --maxWorkers=2 tests/a.test.ts" "$(sed -n 2p "$TMP/node.out")" "one file: 2 workers"
  nodeverb "$P" studio-vitest tests/a.test.ts tests/b.test.ts tests/c.test.ts tests/d.test.ts tests/e.test.ts
  assert_contains "$TMP/node.out" "--maxWorkers=2 tests/a.test.ts tests/b.test.ts tests/c.test.ts tests/d.test.ts tests/e.test.ts" "five files: 2 workers"
  _five="tests/a.test.ts tests/b.test.ts tests/c.test.ts tests/d.test.ts tests/e.test.ts"
  # shellcheck disable=SC2086
  _cls="$( cd "$P/web-tools" && STUDIO_START_DIR="$P" sh "$BIN/studio-gate" --classify -- npx vitest run --minWorkers=1 --maxWorkers=2 $_five )"
  assert_eq "short node" "$(printf '%s\n' "$_cls" | cut -d' ' -f1-2)" "the five-file form classifies short"
  nodeverb "$P" studio-vitest -t 'a b' tests/a.test.ts
  assert_contains "$TMP/node.out" "--maxWorkers=2 -t a b tests/a.test.ts" "-t goes before the files"
  nodeverb "$P" studio-vitest tests/a.test.ts --silent
  assert_contains "$TMP/node.out" "--maxWorkers=2 tests/a.test.ts --silent" "a file plus a flag: 2 workers"
  STUDIO_GATE_PHYS_CORES=12 nodeverb "$P" studio-vitest --silent
  assert_contains "$TMP/node.out" "--maxWorkers=6 --silent" "a flag alone: node_workers"
}

test_vitest_dir_node_workers() {
  node_project d >/dev/null
  P="$TMP/node-d"
  printf '{"node_dir": "web-tools", "gate_short_lane": "on"}\n' > "$P/.studio/config.json"
  STUDIO_GATE_PHYS_CORES=12 nodeverb "$P" studio-vitest tests
  assert_contains "$TMP/node.out" "--maxWorkers=6 tests" "a directory: node_workers"
  STUDIO_GATE_PHYS_CORES=12 nodeverb "$P" studio-vitest
  assert_contains "$TMP/node.out" "--maxWorkers=6$" "no ARG: node_workers"
  STUDIO_GATE_PHYS_CORES=12 nodeverb "$P" studio-vitest tests/a.test.ts tests
  assert_contains "$TMP/node.out" "--maxWorkers=6 tests/a.test.ts tests" "a mix with a directory: node_workers"
  _cls="$( cd "$P/web-tools" && STUDIO_START_DIR="$P" sh "$BIN/studio-gate" --classify -- npx vitest run --minWorkers=1 --maxWorkers=6 )"
  assert_eq "exclusive" "$(printf '%s\n' "$_cls" | cut -d' ' -f1)" "a whole-suite run classifies exclusive"
  printf '{"node_dir": "web-tools", "node_workers": 3}\n' > "$P/.studio/config.json"
  STUDIO_GATE_PHYS_CORES=12 nodeverb "$P" studio-vitest
  assert_contains "$TMP/node.out" "--maxWorkers=3$" "config node_workers wins"
  printf '{"node_dir": "web-tools", "node_workers": 99}\n' > "$P/.studio/config.json"
  nodeverb "$P" studio-vitest
  assert_eq "2" "$(cat "$TMP/node.rc")" "a bad node_workers exits 2"
  assert_contains "$TMP/node.err" "node_workers must be auto or 1-32, got 99" "and says so"
  assert_missing "$TMP/node.out" "and runs nothing"
}

test_vitest_no_node_dir() {
  P="$TMP/node-none"; mkdir -p "$P"
  nodeverb "$P" studio-vitest tests/a.test.ts
  assert_eq "2" "$(cat "$TMP/node.rc")" "exit 2"
  assert_contains "$TMP/node.err" "studio-vitest: no node dir — set node_dir in .studio/config.json or pass --dir" "the message"
  assert_missing "$TMP/node.out" "nothing ran"
  nodeverb "$P" studio-tsc
  assert_eq "2" "$(cat "$TMP/node.rc")" "tsc: exit 2"
  assert_contains "$TMP/node.err" "studio-tsc: no node dir — set node_dir in .studio/config.json or pass --dir" "tsc: the message"
}

test_vitest_dir_option_and_package_json() {
  node_project o >/dev/null
  P="$TMP/node-o"
  nodeverb "$P" studio-vitest --dir web-tools tests/a.test.ts
  assert_eq "$(cd "$P/web-tools" && pwd -P)" "$(sed -n 1p "$TMP/node.out")" "--dir is the cwd"
  assert_contains "$TMP/node.out" "--maxWorkers=2 tests/a.test.ts" "--dir files: 2 workers"
  nodeverb "$P/web-tools" studio-vitest tests/a.test.ts
  assert_eq "$(cd "$P/web-tools" && pwd -P)" "$(sed -n 1p "$TMP/node.out")" "./package.json is the node dir"
}

test_tsc_runs_from_node_dir() {
  node_project t >/dev/null
  P="$TMP/node-t"
  printf '{"node_dir": "web-tools"}\n' > "$P/.studio/config.json"
  nodeverb "$P" studio-tsc
  assert_eq "$(cd "$P/web-tools" && pwd -P)" "$(sed -n 1p "$TMP/node.out")" "the recorded cwd is the node dir"
  assert_eq "tsc -- npx tsc --noEmit" "$(sed -n 2p "$TMP/node.out")" "the gate form"
  nodeverb "$P" studio-tsc --dir "$P/web-tools"
  assert_eq "$(cd "$P/web-tools" && pwd -P)" "$(sed -n 1p "$TMP/node.out")" "--dir"
}

run_tests test_gate_run_cap_stops_a_long_run test_gate_run_cap_excludes_lock_wait \
  test_gate_run_cap_off_unset_zero_and_setup test_gate_run_cap_kills_a_term_ignorer test_gate_run_cap_no_false_stop \
  test_gate_run_cap_fast_runs_leave_nothing test_gate_run_cap_leading_zeros test_gate_run_cap_production_seconds \
  test_gate_times_window_per_who test_gate_no_overlap test_gate_status_and_held test_gate_stale_reclaim_race \
  test_gate_waiting_message test_gate_poll_keeps_budget test_gate_poll_rejects_bad_value test_gate_records_pid_and_who test_gate_without_a_project_just_runs \
  test_gate_signal_waits_for_child_then_releases test_gate_three_reclaimers_never_overlap \
  test_gate_signal_reaches_the_grandchild test_gate_unit_registration_and_times test_gate_wraps_test_and_run \
  test_dispatch_rejects_unknown_engine test_dispatch_needs_a_studio_root \
  test_resolve_honours_godot_path test_resolve_ignores_a_non_executable_godot_path \
  test_resolve_finds_an_app_bundle test_resolve_finds_godot_on_path test_guide_has_an_install_line \
  test_test_needs_a_project test_test_falls_back_to_studio_json test_test_exits_3_without_gut \
  test_test_exits_2_without_engine test_test_passes_and_reports test_test_reports_failures \
  test_test_targets_a_file test_test_file_runs_named_files test_test_file_missing_exits_4 test_test_file_path_forms test_test_file_misuse_exits_4 test_test_file_through_gate test_test_file_several_positionals test_test_targets_a_directory test_test_imports_when_dot_godot_is_absent \
  test_test_reimports_a_partial_cache test_test_skips_import_when_the_cache_is_complete \
  test_test_reimports_a_product_without_its_md5 test_test_names_a_crash \
  test_test_passes_the_projects_gut_config test_test_gut_config_lookup \
  test_test_imports_when_the_class_cache_is_missing test_test_warns_when_the_import_leaves_products_missing \
  test_test_import_check_reads_every_dest_files_entry test_test_import_check_skips_dirs_godot_does_not_scan \
  test_test_class_cache_counts_addons test_test_no_tests_ran_is_not_green test_test_finds_a_timestamped_report \
  test_test_delegates_to_gate_command test_test_delegate_refusal_and_cap_line test_test_delegate_runaway test_test_delegate_idle test_test_delegate_operator_message test_test_delegate_fails_closed test_test_delegate_no_gate_command test_test_delegate_no_recursion test_test_early_stop_over_cap \
  test_slowest_reports_files_and_tests test_slowest_does_not_wait_for_the_gate test_slowest_with_an_empty_report \
  test_slowest_without_a_report_or_with_bad_n \
  test_run_clean test_run_detects_script_errors test_run_passes_scene_and_windowed \
  test_run_terminates_a_long_process test_run_rejects_bad_options \
  test_run_traps_signals_to_avoid_orphaning_the_child test_run_imports_when_dot_godot_is_absent \
  test_lint_needs_a_project test_lint_exits_3_without_gdtoolkit test_lint_runs_both_tools_over_gd_files \
  test_lint_reports_findings test_lint_with_no_scripts_is_clean \
  test_test_engine_args_reach_godot test_test_engine_args_absent_is_golden test_test_engine_args_refuses_bad_chars \
  test_test_engine_args_allowlist test_test_engine_args_odd_spacing test_test_engine_args_run_fallback \
  test_test_engine_args_not_for_import test_test_config_keys_still_read \
  test_test_demotes_an_import_in_the_short_lane test_test_stale_demote_env_imports \
  test_vitest_files_two_workers test_vitest_dir_node_workers test_vitest_no_node_dir \
  test_vitest_dir_option_and_package_json test_tsc_runs_from_node_dir
