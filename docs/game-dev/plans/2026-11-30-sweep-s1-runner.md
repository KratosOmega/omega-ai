# S1 runner, refreshed: the manifest's `Final base:` (#81) and the direct `--detach` note (#73) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A manifest can name its final PR's base with `Final base: <branch>` (#81). The direct-mode `start --detach` refusal after a push to the Target is documented in the help and README (#73, docs only).

**Architecture:** This refreshes `docs/game-dev/plans/2026-10-21-sweep-s1-runner.md` (on `integration/backlog-2026-10-21`, line numbers at 1cfca7f) against `fix/final-base-field` (stacked on `fix/autopilot-design-worktree`, f682655). Its Task 1 (#82, the runner exports `STUDIO_START_DIR`) is **dropped**: #98/#104 fixed it (`final_gate` and the final step's `studio-setup` export it, L:1845, L:2016). Tasks 2-5 of the old plan become Tasks 1-3 and 5 here, unchanged in substance; their test bodies and the `mf_base_check` and step-0 code in the old plan stand as written there, with the line numbers below. Task 4 is new: #107's run cleanup (`overnight-cleanup.sh`) confirms an integration run against the final PR's base, so it must read `Final base:` too.
- `MF_BASE` is parsed in `mf_load` and `lanes_load_run`, validated in `mf_check` (`mf_base_check`), and replaces `$DEFAULT_BRANCH` at the final step's sites only.
- `RECORD/final` gains a fourth field only when `MF_BASE` is not the default branch; step 0 refuses a changed base while the old PR is open.
- A final conflict repair gets `STUDIO_FINAL_BASE`, so the integration skill merges the right ref.

**Tech Stack:** POSIX sh (dash-clean), awk. Tests: `tests/assert.sh`.

**Spec:** `docs/game-dev/specs/2026-11-30-issue-sweep.md` §5 (chain D) and, for the design, `docs/game-dev/specs/2026-10-21-backlog-sweep.md` §4.2-4.3 on `origin/integration/backlog-2026-10-21` (`git show origin/integration/backlog-2026-10-21:docs/game-dev/specs/2026-10-21-backlog-sweep.md`).

Paths: `L` = `studios/game-dev/bin/overnight-lanes.sh`, `O` = `studios/game-dev/bin/studio-overnight`, `C` = `studios/game-dev/bin/overnight-cleanup.sh`, `T` = `tests/overnight_lanes_test.sh`, `CT` = `tests/overnight_cleanup_test.sh`, `OT` = `tests/overnight_test.sh`, `X` = `studios/game-dev/skills/execute/SKILL.md`, `AP` = `shared/omega/skills/autopilot/SKILL.md`, `IN` = `shared/omega/skills/integration/SKILL.md`.

## Global Constraints

- POSIX sh, dash-clean; per-function variable prefixes.
- A1: with no `Final base:` (or one equal to the default branch), every argv, report line, status line, record and ending is byte-identical to today.
- `Final base: <branch>` is an optional header read by `mf_header 'Final base'` (L:38: trailing ` #…` and blanks stripped). Integration mode only. Default: the default branch.
- Refusal texts, verbatim:
  - `manifest: Final base: is for Mode integration only (direct lands on the default branch)`
  - `manifest: Final base: origin/<b> does not exist (push it, or drop the field)`
  - `manifest: Final base: '<b>' is not a valid branch name`
  - `manifest: Final base: <b> is a run, integration or progress branch — name the branch the run lands in`
  - `final base changed since the last final step (<old> → <new>) — close PR <url> or restore the field`
- `MF_BASE="$(mf_header 'Final base')"; [ -n "$MF_BASE" ] || MF_BASE="${DEFAULT_BRANCH:-}"`.
- Unchanged: `land_once_direct` (L:702, L:739), the bundle-2 story-PR report (L:1548), `progress_direct` (L:2109, L:2130), the push check list (L:2250), `ids_default_branch`.
- No #82 work (fixed by #98/#104). No floors change (the floors are minimums until S2 lands).
- Suites: only `overnight_lanes_test overnight_cleanup_test overnight_test omega_test studio_test` (+ `docs_sync_test pointer_skills_omega_test`), `TEST_JOBS=3`.

## Review Focus

1. A final conflict repair against a non-default base: IN :91-94 hard-codes `origin/main`, and the runner's post-repair check is `merge-base --is-ancestor "$_fi_m" HEAD`. T2 `test_lanes_final_base_conflict_repair`.
2. A 4-field `RECORD/final` read by a 3-variable `read` (L:1616, L:1980) puts `green feat/x` in the color. T3 `test_lanes_final_base_resume_unchanged_is_done`. Other readers: `runs_settle` (`overnight-runs.sh:75`, reads a 4th var already) and C:190 (`read -r CL_FH CL_FURL _`): safe.
3. A changed base whose old PR is already closed proceeds. T3 `test_lanes_final_base_changed_after_close_proceeds`.
4. Bad values: `run/demo`, `integration/demo`, `progress/x`, `a..b`, `<branch>`, `@{-1}`, `-x`; and `main   # comment` under direct is no field. T1 `test_lanes_final_base_bad_names_refused`.
5. #107 cleanup of a `Final base:` run: its final PR's merge commit is in `origin/<Final base>`, never in `origin/main`, so with `CL_BASE` = the default branch the record would never close. T4 `test_integration_final_base_confirmed`.

---

### Task 1: parse and preflight `Final base:` (old Task 2)

**Files:** L:51-66 `mf_load`; L:1602-1612 `lanes_load_run` (after the `DEFAULT_BRANCH` block); L:214-218 story-branch rule; L:268-269 refusal text, then `mf_base_check` after it. T: helpers `base_branch`, `mf_set_base`, `gnorm` near `use_gate` (T:~2203); tests after `test_lanes_manifest_header_refusals` (T:986).

- [ ] Golden first: `test_lanes_final_base_absent_identical` captured at this base (gh argv and report bytes, `gnorm`ed), a 3-field record, no `STUDIO_FINAL_BASE` in any unit's `fullenv`, and no `final base:` status line.
- [ ] Failing: `test_lanes_final_base_missing_refused`, `test_lanes_final_base_direct_refused`, `test_lanes_final_base_story_branch_refused` (text: `… is the default branch or the run's Target or the run's Final base — pick another`; the no-field text keeps no suffix), `test_lanes_final_base_bad_names_refused` — bodies as in the old plan's Task 2 Step 2.
- [ ] Implement `mf_base_check` as in the old plan, called right after the L:268-269 check; L:269's text becomes `create it from origin/$MF_BASE and push it`.
- [ ] Pass, plus `test_lanes_branch_default_or_target_refused test_lanes_manifest_header_refusals`. Commit `feat(#81): the manifest's optional Final base: header, parsed and preflighted`.

### Task 2: the final step, sync, report and status use the base (old Task 3)

**Files:** L:1848-1850 `final_pr_open BRANCH [BASE]` (`--base "${2:-$DEFAULT_BRANCH}"`); L:1972 `_fi_m="origin/$MF_BASE"`; L:1982 and L:2075 `final_pr_open "$_fi_b" "$MF_BASE"`; L:2007 conflict repair env (`STUDIO_FINAL_BASE` only when non-default); L:2078 `--base "$MF_BASE"`; L:1950-1968 step comments; L:871 sync refs (`[ "$MF_TARGET" = "$MF_BASE" ] || …origin/$MF_BASE`); L:1500 report (`Final PR: <url> (<color>) into <b>` only when non-default); `lanes_status_lines` before `gate_line` (L:~1710: `final base: <b>` only when non-default). IN:80-83, 91-94. T stub: `mergemain` merges `origin/${STUDIO_FINAL_BASE:-main}` (T:399); new post action `push_ref <branch> <f>` (T:380 list, arm next to `push_target`, header lines T:62, T:154). `tests/omega_contracts/integration_contract.sh`: `STUDIO_FINAL_BASE`.

- [ ] Failing: `test_lanes_final_base_opens_pr_into_it`, `test_lanes_final_base_sync_uses_base`, `test_lanes_final_base_conflict_repair` (bodies: old plan Task 3 Step 2).
- [ ] Implement; keep `origin/main` in IN (`integration_contract.sh` pins it) and never edit IN's `## Story flow` (shasum-pinned).
- [ ] Pass, plus `test_lanes_final_conflict test_lanes_final_step_once test_lanes_sync_integration_two_refs test_lanes_report_every_ending`. Commit `feat(#81): the final PR, final merge and story sync use the run's Final base`.

### Task 3: `RECORD/final` names the base; a changed base refuses on resume (old Task 4)

**Files:** L:1978-1986 step 0 (the old plan's step-0 code); L:2085-2087 step 6 (4th field only when non-default); L:1615-1616 `lanes_load_run` reads 4 vars; L:1966 comment.

- [ ] Failing: `test_lanes_final_base_resume_unchanged_is_done`, `test_lanes_final_base_changed_on_resume_refused`, `test_lanes_final_base_changed_after_close_proceeds` (old plan Task 4 Step 1).
- [ ] Implement; pass, plus `test_lanes_final_step_once test_lanes_final_resume_edits_pr test_lanes_reap_names_final_pr`. Commit `feat(#81): RECORD/final names a non-default base; a changed base refuses while its PR is open`.

### Task 4 (new): run cleanup confirms a `Final base:` run against its base

**Files:** C:84-119 `cl_load` (`integration) CL_BASE` = `runs_mf_header "$CL_RUN/manifest.md" 'Final base'`, else `CL_DEF`; header comment); C:448 `cl_jira_body` (`Merged into $CL_BASE through the final PR …`). CT: new `test_integration_final_base_confirmed` after `test_integration_final_merged_or_open`.

**Interfaces:** `runs_mf_header FILE NAME` (overnight-runs.sh) — check that it strips a trailing comment like `mf_header`; if not, strip it in `cl_load`.

- [ ] Failing test `test_integration_final_base_confirmed`: `proj fb1`; push `feat/x` (from origin/main, one commit) and `integration/fb1` from origin/feat/x; story `C-b` merged into `integration/fb1`; `record fb1 integration integration/fb1 C:C-b:KAN-1`, then append `Final base: feat/x   # land here` to `$RUN/manifest.md`; `landed C …`; `$D/final` = `<FH> https://gh.test/pull/31 green feat/x`; the final PR is squash-merged into **feat/x** (not main) and the stub view says MERGED with that merge commit.
  - `settle fb1` → `RC` 0; out contains `final PR https://gh.test/pull/31 merged`; `$D/done` exists; `integration/fb1` and `C-b` deleted on origin; `feat/x` kept (`remote_has feat/x` → 0); the Jira comment (acli log) says `Merged into feat/x through the final PR`.
  - At today's code it fails: `final PR …'s merge commit is not in origin/main`.
- [ ] Implement; pass with the whole `overnight_cleanup_test`. Commit `fix(cleanup): an integration run with a Final base is confirmed against that base (#81)`.

### Task 5: docs and skill text — #81 field, #73 note (old Task 5)

**Files:** AP:99-106 template line `Final base: <branch>         # optional (integration only): the final PR's base; omit for the default branch` and one sentence after the block; AP:182 (push from `origin/<Final base>` when set); X:870 lane note; O:445-458 modes block; O:309-323 `start --detach` help, the #73 paragraph; README `--detach` bullet (#73) and the integration-mode bullet (`Final base:`); PROGRESS entry. Tests: autopilot contract (`^ *Final base: <branch> *# optional`, `origin/<Final base>:refs/heads/integration/<slug>`), `studio_test` `test_execute_lanes` (`A manifest.s .Final base:. is the runner.s`), OT `test_help_final_base_and_direct_detach` (help has `Final base: <branch>`, `moved since start --detach checked it`, `use integration mode`; README has both).

The #73 text (help and README):
> In direct mode the setup check is tied to origin/<Target>, the default branch. A push to it during the check (15–20 min) makes the child refuse with "origin/<Target> moved since start --detach checked it". Re-run start --detach, start in the foreground, or use integration mode, where only the run pushes its Target.

- [ ] Failing asserts; edit; pass (`omega_test studio_test overnight_test` + `docs_sync_test`). Commit `docs(#81,#73): Final base: in the autopilot template, help and README; the direct --detach refusal and its workaround`.

### Task 6: affected suites

- [ ] `TEST_JOBS=3 TEST_SUITES="overnight_lanes_test overnight_cleanup_test overnight_test omega_test studio_test docs_sync_test pointer_skills_omega_test overnight_runs_test" sh tests/run_all.sh` green.
- [ ] PR into `fix/autopilot-design-worktree`: `Fixes #81`, `Fixes #73` (its docs are the whole fix the operator chose).
