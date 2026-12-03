# P1 Deny running the merge script, never mentioning it (#113, #105, #109) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A unit may name the merge script anywhere (git add, commit messages, ledger lines, `bash -n`) and is refused only when it runs it; a unit whose calls were denied by a permission rule ends with a reason that says so; an orphan-noted gate repair holds; the help width test ignores the deny path.

**Architecture:** The substring deny rule `Bash(*{merge_basename}*)` goes, with its `{merge_basename}` template. `hooks/godot-guard.sh` gains a shared config reader (`cfg_files`, `cfg_script KEY`, reused by S3 for `gate_command`) and, inside an overnight unit only (`STUDIO_UNIT_TAG` set), passes the merge script to `bin/godot-cmd.awk` as `-v ms=`. The awk's first-word model gains verdict `m` (json mode only). The runner reads rule denials from the unit log (`open_calls … denials`) into `UNIT_DENY_LEAD`, which leads every no-Stop ending; `holdable` strips it, so it never decides a hold.

**Tech Stack:** POSIX sh (sh and dash), awk (one-true-awk and gawk, `LC_ALL=C`), the `tests/assert.sh` harness.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §4.1, §5 row "A guard", §6.

Paths: `S` = `studios/game-dev`. `AWK` = `S/bin/godot-cmd.awk`, `HOOK` = `S/hooks/godot-guard.sh`, `O` = `S/bin/studio-overnight`, `L` = `S/bin/overnight-lanes.sh`, `DENY` = `S/bin/overnight-deny.txt`, `HT` = `tests/hook_test.sh`, `OT` = `tests/overnight_test.sh`, `LT` = `tests/overnight_lanes_test.sh`. Line numbers at 80e240a.

**Run template.** `cd $WT && TEST_JOBS=3 TEST_SUITES="<suite>" TESTS_ONLY="<names>" sh tests/run_all.sh` (TESTS_ONLY passes through), or `TESTS_ONLY=… sh tests/<suite>.sh` directly; also under `dash`.

## Global Constraints

- The hook exits 0 on every path, prints nothing to allow, uses no jq/python/lib (HOOK:17-19 `trap 'exit 0' EXIT`).
- Unit marker: `STUDIO_UNIT_TAG` (exported by `start_session` for every unit session, O:1845). Unset → no config read, no `m`. The runner's own `land_once_direct` is not a Claude session; no hook runs there.
- Config lookup, first non-empty value wins: `<git top>/.studio/config.json`, `$STUDIO_START_DIR/.studio/config.json`, the main worktree's (`dirname` of `git rev-parse --path-format=absolute --git-common-dir`). One `git rev-parse` per call.
- `M` = first word of `merge_command`; when that word is `sh|bash|zsh|dash|env|exec` (or a path ending in one), the first later word that does not start with `-` and holds no `=`. One pair of surrounding single quotes removed. A value with a character outside `[A-Za-z0-9._/+-]` gives `M` empty (fail open; keeps `-v` and the JSON safe).
- Verdict `m` (json mode, `ms` non-empty): after the existing assignment/keyword/wrapper skip, the first word's basename equals basename(M); or the first word is `.`/`source` and the next word's basename does; or the first word is `sh|bash|zsh|dash` (any path), its options (words starting `-`/`+` before the first other word; `--` ends them; `-o`/`+o` clusters take a word) contain neither `c` nor `n` in a single-dash cluster, and the next word's basename does.
- Never `m`: `git add M`, `git -C wt add M`, `git commit -m "…M…"`, `bash -n M`, `cat M`, `grep x M`, `sed -n 1p M`, `studio-state ledger "…M…"`, `echo M`.
- out=hook line 1 verdict order `b c m a`; line 2 unchanged (first c segment). S3 inserts `g` before `m`.
- m sentence (exact): ``game-dev: refused running the project's merge script `<M>` (merge_command) inside an overnight unit: the runner lands the story itself once the unit ends. Commit and push the work and record the rest with studio-state ledger; naming the script in a command, a commit message or a ledger line is allowed.`` The `Run a test file …` use line follows only when b, c or a is present.
- Lead (exact shape): `stop: permission denied — <first denied command, cut 200 bytes> (×<N>); unit result: <first line of the unit's final result, cut 200 bytes, - when none>; ending: <the ending it leads>`. Counted: `permission_denied` events whose `decision_reason_type` is not `classifier` or `asyncAgent` (classifier ones keep #66's `[permission-route — …]` suffix). A hook denial (no such event) is not counted.
- The lead goes on every ending a unit gives without a new Stop line: story_units (origin, directive, timed out on, stalled on, no progress on), gate_repair, sync_repair and land_repair's no-Stop endings. `holdable` strips `"$UNIT_DENY_LEAD; ending: "` first, so the lead never decides a hold.

## Review Focus

1. A merge_command with an unsafe word (`./x$y.sh`, a quote, a backslash): `M` empty, the call allowed, any Godot deny beside it still valid JSON. Pin: HT `test_guard_merge_unsafe_value`.
2. A hook outside any unit, or with no config/no git: never `m`, never stderr. Pin: HT `test_guard_merge_scope_and_fail_open`.
3. `sh -c '… merge.sh 1'` is not `m` in P1 (S3's recursion follows `-c`); `bash -lc` likewise; `bash -o pipefail M 1` is `m`. Pin: HT `test_guard_merge_shell_forms`.
4. A lead on an origin-check stop must still hold an isolated story. Pin: OT `test_overnight_denials_lead_ending`.
5. The help's deny path is long in a deep checkout. Pin: OT `test_help_lists_new_keys` run with no change in a short path (the filter is structural).

---

### Task 1: Verdict `m` and the shared config reader (#113 items 1, 2, 4)

**Files:** HOOK (whole: header, `cfg_files`, `cfg_script`, `-v ms`, `_m`, the use-line rule); AWK header :1-49, `BEGIN`, `json_main` early return :83, `check` :224-254 (new `is_m`, `add_seg`), `emit_hook` :266-276; DENY :30-41; O `deny_rules` :174-186, `cmd_deny_rules` :210-223, preflight :797-806 (drop `MERGE_BASENAME`), help :568-569; HT (new tests after `test_godot_guard_never_blocks_on_bad_input`, `godot_guard` unsets `STUDIO_UNIT_TAG`); OT `test_overnight_deny_merge_basename` :1938, `deny_rules_basic` :1949, `deny_rules_no_origin_head` :1958, `deny_rules_merge_basename` :1975 → `test_overnight_deny_rules_no_merge_command`, `deny_rules_dir` :1985, launch argv :1129; README tree line :483.

**Interfaces:** Produces HOOK `cfg_files` (sets `CF`, newline-separated readable config paths, lookup order) and `cfg_script KEY` (prints the script word or nothing); AWK var `ms` → `MB`, `is_m(i)`, `add_seg(v, i)`; out=hook verdict `m`. S3 consumes `cfg_script gate_command` and `add_seg`.

- [ ] **Step 1: Failing tests (HT).** Helpers `mg_proj NAME VALUE` (git repo `"$TMP/mg NAME"` with `.studio/config.json` `{"merge_command": "VALUE"}`; sets `MQ`, physical) and `mg_guard DIR JSON_CMD [TAG]` (guard with cwd DIR, `STUDIO_UNIT_TAG=TAG` when given else unset, exit 0 asserted, stdout `$TMP/ap.out`, stderr `$TMP/ap.err`).
  - `test_guard_merge_denied`: `mg_proj d ".github/scripts/merge.sh <pr>"`, tag `u1`, each denied with `refused running the project's merge script`, `` `.github/scripts/merge.sh` ``, valid JSON, no `Run a test file`, empty stderr: `.github/scripts/merge.sh 2189`, `cd x && ./merge.sh 2189` (cwd `.github/scripts`), `bash .github/scripts/merge.sh 2189`, `sh -x .github/scripts/merge.sh 1`, `env A=1 .github/scripts/merge.sh 1 | tail -3`, `. .github/scripts/merge.sh`, `timeout 60 .github/scripts/merge.sh 1`.
  - `test_guard_merge_allowed` (tag `u1`, each `assert_allowed`): `git add .github/scripts/merge.sh`, `git -C /w add .github/scripts/merge.sh tools/x.py`, `git commit -m \"KAN-1961: merge.sh's tsc step\"`, `bash -n .github/scripts/merge.sh`, `cat .github/scripts/merge.sh`, `grep -n x .github/scripts/merge.sh`, `sed -n 855,872p .github/scripts/merge.sh`, `studio-state ledger \"Repair: land — merge.sh refused #2189 at tsc\"`, `studio-state ledger \"Stop: … merge.sh …\"`, `echo merge.sh`.
  - `test_guard_merge_shell_forms` (tag): `bash -o pipefail .github/scripts/merge.sh 1` denied; `sh -c '.github/scripts/merge.sh 1'`, `bash -lc 'x'`, `bash -n -x .github/scripts/merge.sh` allowed; `Godot --import . ; .github/scripts/merge.sh 1` denied with both the c and m sentences, c first.
  - `test_guard_merge_scope_and_fail_open`: in `$MQ`, no tag → `.github/scripts/merge.sh 1` allowed; START-dir source: a configless repo `"$TMP/mg plain"` with `STUDIO_START_DIR=$MQ` and tag → denied; main-worktree source: `git worktree add` from `$MQ` (config untracked, so absent there) with tag → denied; a non-repo dir with tag and no START → allowed; `chmod 000` config → allowed, empty stderr; no merge_command → allowed.
  - `test_guard_merge_unsafe_value`: values `./x$y.sh <pr>` and `'./q.sh' <pr>`: the first is unguarded (`./x$y.sh 1` allowed, `Godot --import .` beside it valid JSON), the second's quotes go (`./q.sh 1` denied).
  - OT `test_overnight_deny_merge_basename`: dry run with `merge_command` `scripts/merge.sh <pr>` passes; `RS_OUT` holds no `merge.sh` rule and no `'Bash(*` rule; then HOOK in `$P` with `STUDIO_UNIT_TAG=t` refuses `scripts/merge.sh 2189` and allows `git add scripts/merge.sh`, `git commit -m "fix merge.sh"`, `bash -n scripts/merge.sh`, `studio-state ledger "Stop: merge.sh x"`.
- [ ] **Step 2: Run, expect FAIL** (HT names; OT `test_overnight_deny_merge_basename`).
- [ ] **Step 3: Implement.** HOOK reads stdin, then the config only under `STUDIO_UNIT_TAG`; AWK as in Global Constraints (`json_main` returns early only when the text holds neither `godot` nor `MB`); DENY drops line 41 and its template paragraph; O drops `{merge_basename}` from `deny_rules`/`cmd_deny_rules` and `MERGE_BASENAME` (validation kept); help gains `  A unit may not run merge_command's script (godot-guard refuses it); naming it is fine.` after the deny line. Update the OT deny-rules tests to the template's absence (no merge note; one note for `{default_branch}`).
- [ ] **Step 4: Run, expect PASS**: HT whole, `tests/studio_brief_test.sh` (md unchanged), OT deny names; sh and dash.
- [ ] **Step 5: Commit** `fix(guard): deny running the merge script, not mentioning it (#113)`.

### Task 2: The denials lead (#113 item 3)

**Files:** O `open_calls` :1595-1655 (mode `denials`), new `deny_lead` beside `deny_note` :2027, `run_unit` :1876/:1980 (`UNIT_DENY_LEAD`), `holdable` :1432-1445, `story_units` :2317-2345, `activity --denials` test verb :3078; L gate_repair :800-806, sync_repair :910-912, land_repair :752-754; new fixture `tests/fixtures/overnight-rule-denied.jsonl`; OT tests.

**Interfaces:** `open_calls JSONL denials` prints `<n>\t<command>\t<result first line>` (n ≥ 1) or nothing; `deny_lead JSONL` prints the lead without `; ending: ` or nothing; `UNIT_DENY_LEAD`; `dl` (prints `"$UNIT_DENY_LEAD; ending: "` or nothing) used at each site.

- [ ] **Step 1: Failing tests (OT).** Fixture: a Bash `git add .github/scripts/merge.sh` call denied `subcommandResults`, a `bash -n …` call denied `rule`, a classifier denial, and a result event `"result":"I've stopped task 1.\n\nWhy…"`.
  - `test_overnight_denials_scan`: `activity --denials FIX` = `stop: permission denied — git add .github/scripts/merge.sh (×2); unit result: I've stopped task 1.`; classifier-only `PRD_FIX` → empty; no result event → `unit result: -`.
  - `test_overnight_denials_lead_ending`: holds on, `scenario "$ISO1; unpushed; emit $FIX"` → held record `^held stop: permission denied — git add .github/scripts/merge.sh (×2); unit result: I've stopped task 1\.; ending: stop: push not on origin — feat ` (it holds: the lead does not decide); holds off, `emit $FIX` twice with no progress → report `Ending: stop: permission denied — … ; ending: no progress on T1`; a Stop line unit with the fixture → ending is the Stop, no lead.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** per Global Constraints.
- [ ] **Step 4: Run, expect PASS**: OT names plus `test_overnight_denied_scan test_overnight_permission_route_ending test_overnight_origin_check_holds_unpushed`; LT `test_lanes_permission_route_note`.
- [ ] **Step 5: Commit** `fix(overnight): a unit's rule denials lead its ending (#113)`.

### Task 3: #105 orphan-noted gate repair holds; #109 help width

**Files:** O `holdable` (add `"gate repair made no progress ("*`); LT new `test_lanes_gate_repair_orphan_holds` after `test_lanes_gate_repair_noprog_holds` (scenario `printf 'noop; orphan\ngaterepair\n'` or the lanes stub's orphan action); OT :734 (`| grep -v '^Deny rules:'`).

- [ ] **Step 1: Failing test** `test_lanes_gate_repair_orphan_holds`: holds on, a gate repair that leaves an orphan → `^held gate repair made no progress (orphaned: ` in `stories/A`; resume lands.
- [ ] **Step 2: Run, expect FAIL** (the story ends `stopped`).
- [ ] **Step 3: Implement** the pattern and the grep filter.
- [ ] **Step 4: Run, expect PASS**; OT `test_help_lists_new_keys` from this (long) worktree path.
- [ ] **Step 5: Commit** `fix(overnight): an orphaned gate repair holds (#105); help width ignores the deny path (#109)`.

### Task 4: Docs and affected suites

- [ ] PROGRESS.md entry (incident, change, tests, unchanged), README tree line for `godot-cmd.awk` (`the Godot and merge-script command detector`), the direct-mode paragraph's "Sessions never merge" sentence gains "(the godot-guard hook refuses a unit's run of the merge script)".
- [ ] `TEST_JOBS=3 TEST_SUITES="hook_test overnight_test overnight_lanes_test studio_brief_test studio_test" sh tests/run_all.sh`; floors raised only for grown suites if run_all reports them.
- [ ] Commit `docs: the merge-script guard (#113, #105, #109)`; push; PR.
