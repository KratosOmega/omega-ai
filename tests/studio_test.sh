#!/bin/sh
# Repository lint for every studio and the omega global plugin: plugin
# manifests, skill and agent frontmatter, external references, and bin/ and
# hook syntax. Runs without a config
# root; nothing here installs anything.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"
. "$REPO_ROOT/lib/common.sh"

mk_tmp studio_test
trap 'rm_tmp "$TMP"' EXIT

# first_field FILE KEY — the value of a single-line "KEY: value" frontmatter
# field; empty when absent.
first_field() {
  sed -n "s/^$2:[[:space:]]*//p" "$1" | head -n 1
}

# valid_json FILE — jq when present, otherwise a shape check: first non-blank
# character '{', last '}'.
valid_json() {
  if command -v jq >/dev/null 2>&1; then
    jq -e . "$1" >/dev/null 2>&1
  else
    _first="$(tr -d '[:space:]' < "$1" | cut -c1)"
    _last="$(tr -d '[:space:]' < "$1" | tail -c 1)"
    [ "$_first" = "{" ] && [ "$_last" = "}" ]
  fi
}

test_plugin_manifests() {
  for dir in "$REPO_ROOT"/studios/*/ "$REPO_ROOT"/shared/omega/; do
    name="$(basename "$dir")"
    manifest="$dir/.claude-plugin/plugin.json"
    assert_status 0 "$name plugin.json is valid JSON" -- valid_json "$manifest"
    assert_eq "$name" "$(json_field "$manifest" name)" "$name plugin.json name is the studio name"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [ -n "$(json_field "$manifest" description)" ]; then
      _pass "$name plugin.json has a description"
    else
      _fail "$name plugin.json has a description"
    fi
  done
}

test_skill_frontmatter() {
  for f in "$REPO_ROOT"/studios/*/skills/*/SKILL.md "$REPO_ROOT"/shared/omega/skills/*/SKILL.md; do
    [ -f "$f" ] || continue
    dir="$(basename "$(dirname "$f")")"
    studio="$(basename "$(dirname "$(dirname "$(dirname "$f")")")")"
    assert_eq "---" "$(head -n 1 "$f")" "$studio:$dir starts with frontmatter"
    assert_eq "$dir" "$(first_field "$f" name)" "$studio:$dir frontmatter name matches its directory"
    TESTS_RUN=$((TESTS_RUN + 1))
    case "$(first_field "$f" description)" in
      "Use when"*) _pass "$studio:$dir description starts with 'Use when'" ;;
      *) _fail "$studio:$dir description starts with 'Use when'" ;;
    esac
  done
}

test_agent_frontmatter() {
  for f in "$REPO_ROOT"/studios/*/agents/*.md; do
    [ -f "$f" ] || continue
    stem="$(basename "$f" .md)"
    studio="$(basename "$(dirname "$(dirname "$f")")")"
    assert_eq "$stem" "$(first_field "$f" name)" "$studio:$stem frontmatter name matches its file"
    TESTS_RUN=$((TESTS_RUN + 1))
    case "$(first_field "$f" description)" in
      "Use when"*) _pass "$studio:$stem description starts with 'Use when'" ;;
      *) _fail "$studio:$stem description starts with 'Use when'" ;;
    esac
    assert_contains "$f" "^tools: " "$studio:$stem declares tools"
    assert_eq "inherit" "$(first_field "$f" model)" "$studio:$stem uses model: inherit"
  done
}

# Every superpowers: or godot-prompter: name a studio references must be
# declared in its requires.txt, so the doctor can check it against the cache.
test_external_references_declared() {
  for dir in "$REPO_ROOT"/studios/*/; do
    name="$(basename "$dir")"
    refs="$(grep -rhoE '(superpowers|godot-prompter):[a-z0-9-]+' \
      "$dir/skills" "$dir/agents" "$dir/engines" 2>/dev/null | sort -u || true)"
    for ref in $refs; do
      TESTS_RUN=$((TESTS_RUN + 1))
      if grep -qE "^(skill|agent)[[:space:]]+$ref\$" "$dir/requires.txt"; then
        _pass "$name declares $ref in requires.txt"
      else
        _fail "$name declares $ref in requires.txt"
      fi
    done
  done
}

# Every plugin requires.txt declares must be enabled by the studio's own
# settings.json, or a fresh install fails the doctor immediately.
test_required_plugins_enabled() {
  for dir in "$REPO_ROOT"/studios/*/; do
    name="$(basename "$dir")"
    for req in $(requires_of "$dir/requires.txt" plugin); do
      assert_contains "$dir/settings.json" "\"$req\"[[:space:]]*:[[:space:]]*true" \
        "$name settings.json enables $req"
    done
  done
}

test_bin_syntax() {
  for f in "$REPO_ROOT"/studios/*/bin/* "$REPO_ROOT"/studios/*/engines/*/*.sh "$REPO_ROOT"/studios/*/hooks/*.sh \
           "$REPO_ROOT"/shared/omega/bin/* "$REPO_ROOT"/shared/omega/hooks/*.sh; do
    [ -f "$f" ] || continue
    case "$(basename "$f")" in .gitkeep|*.txt|*.awk|*.tsv) continue ;; esac
    rel="${f#"$REPO_ROOT"/}"
    assert_status 0 "$rel parses as POSIX sh" -- sh -n "$f"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [ -x "$f" ]; then _pass "$rel is executable"; else _fail "$rel is executable"; fi
  done
}

# Every Role the plan and execute tables offer must be dispatchable: a
# shipped agent file. Plan 2 ships all ten of the studio's own role agents,
# so every role the tables name is checked.
test_role_agents_exist() {
  for f in "$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md" "$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"; do
    skill="$(basename "$(dirname "$f")")"
    for role in $(sed -n 's/^| `game-dev:\([a-z0-9-]*\)`.*/\1/p' "$f" | sort -u); do
      assert_file "$REPO_ROOT/studios/game-dev/agents/$role.md" "$skill Role game-dev:$role is a shipped agent"
    done
  done
  assert_missing "$REPO_ROOT/studios/game-dev/agents/game-feel-tuner.md" "game-feel-tuner was renamed to feel-tuner"
  assert_missing "$REPO_ROOT/studios/game-dev/agents/2d-art-pipeline.md" "2d-art-pipeline was renamed to tech-artist"
  assert_contains "$REPO_ROOT/studios/game-dev/agents/feel-tuner.md" "^tools: .*Bash" "feel-tuner can run the game"
  assert_not_contains "$REPO_ROOT/studios/game-dev/agents/game-designer.md" "^Ask about" \
    "game-designer states assumptions instead of asking (a subagent cannot ask)"
}

# Behaviour the review fixed, pinned as text contracts on the stage skills.
test_stage_skill_contracts() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_not_contains "$S/execute/SKILL.md" "finishing-a-development-branch" "execute never offers a merge path"
  assert_contains "$S/execute/SKILL.md" "studio-run [-][-]seconds" "execute smoke-boots the project through the studio-run verb"
  assert_contains "$S/execute/SKILL.md" "git log -1" "execute requires a committed spec and plan"
  assert_not_contains "$S/execute/SKILL.md" "godot-prompter:godot-game-dev" "execute no longer dispatches godot-prompter's game dev"
  assert_contains "$S/execute/SKILL.md" "game-dev:feel-tuner" "execute dispatches the studio's feel tuner"
  assert_contains "$S/execute/SKILL.md" "Play before merging" "execute hands the user a play list"
  assert_not_contains "$S/execute/SKILL.md" "bypass the event bus" "execute's reviewer no longer mandates bus-for-everything"
  assert_not_contains "$S/execute/SKILL.md" "[-][-]quit-after" "execute no longer re-implements the engine's own headless flags"
  assert_contains "$S/execute/SKILL.md" "SCRIPT ERROR" "execute's smoke boot checks for SCRIPT ERROR"
  assert_not_contains "$S/execute/SKILL.md" "godot-prompter:godot-code-reviewer" "execute no longer dispatches godot-prompter's code reviewer"
  assert_not_contains "$S/execute/SKILL.md" "godot-prompter:godot-ui-designer" "execute no longer dispatches godot-prompter's UI designer"
  assert_contains "$S/execute/SKILL.md" "GODOT_PATH" "execute still names GODOT_PATH for the no-binary case"
  assert_not_contains "$S/execute/SKILL.md" "Applications/Godot" "execute no longer re-implements resolve.sh's binary search"
  assert_contains "$S/execute/SKILL.md" "do not set" "execute's smoke boot still stops the finish on failure"
}

# Behaviour Task 18 pinned as text contracts on the plan skill.
test_plan_skill_contract() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_contains "$S/plan/SKILL.md" "unit+playtest" "plan allows combined verify kinds"
  assert_contains "$S/plan/SKILL.md" "git commit" "plan commits at the approval gate"
  assert_contains "$S/plan/SKILL.md" "Milestone gate" "plan reads gate criteria from the spec when PROGRESS.md is absent"
  assert_not_contains "$S/plan/SKILL.md" "a GUT test named" "plan does not hard-code GUT"
}

# Behaviour the review fixed, pinned as a text contract on the brainstorm
# stage skill.
test_brainstorm_skill_contract() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_contains "$S/brainstorm/SKILL.md" "## Tuning knobs" "brainstorm's spec template exposes tuning knobs"
  assert_contains "$S/brainstorm/SKILL.md" "## Milestone gate" "brainstorm's spec template carries the gate"
  assert_contains "$S/brainstorm/SKILL.md" "game-dev:game-designer" "brainstorm dispatches the game designer"
  assert_not_contains "$S/brainstorm/SKILL.md" "godot-brainstorming" "brainstorm does not hand a subagent an interactive skill"
  assert_contains "$S/brainstorm/SKILL.md" "docs(specs): approve" "brainstorm commits at the approval gate"
  assert_contains "$S/brainstorm/SKILL.md" "mark the best" "brainstorm marks the best long-term approach"
  assert_contains "$S/plan/SKILL.md" "option with its Gains and Costs" "plan's sweep states each option's Gains and Costs"
  assert_contains "$S/brainstorm/SKILL.md" 'studio-state set stage brainstorm' "brainstorm's stage command sits on one line"
}

# Go/no-go spikes (phoenix m59-copy-rect): a cheap, automatable check whose
# failure blocks the story runs at plan time, before approval, and is ledgered.
test_plan_spike_contract() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  BR="$REPO_ROOT/studios/game-dev/skills/brainstorm/SKILL.md"
  AP="$REPO_ROOT/shared/omega/skills/autopilot/SKILL.md"
  for lit in 'Spike: AC<n> — <command>' '^\*\*Go/no-go spikes\.\*\*' \
    'studio-state ledger "spike T<n> pass <plan path>"' 'studio-state ledger "spike T<n> fail <plan path>"' \
    'A failed spike never reaches the approval stop' 'revise the spec with the user' \
    'A windowed run through `studio-gate godot -- …` is unattended' \
    'overnight.spike_check' 're-record each `spike` ledger line' 'track 1 included' \
    'spike again for every `Spike:` task that is new or whose number changed' \
    'is repo-relative, as a manifest' 'its `Status:` line reads `Approved`'; do
    assert_contains "$PL" "$lit" "plan says: $lit"
  done
  _g="$(grep -n -F -m1 -- '**Go/no-go spikes.**' "$PL" | cut -d: -f1)"
  _s="$(grep -n -F -m1 -- '**Stop** with:' "$PL" | cut -d: -f1)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -n "$_g" ] && [ -n "$_s" ] && [ "$_g" -lt "$_s" ]; then _pass "plan runs spikes before the approval stop"
  else _fail "plan runs spikes before the approval stop ($_g, $_s)"; fi
  assert_contains "$BR" 'go/no-go check' "brainstorm's Risks name the go/no-go check"
  assert_contains "$BR" 'the plan runs it before approval' "brainstorm hands the check to the plan"
  assert_contains "$AP" 'every `Spike:` task' "autopilot's dry-run list names the spike check"
  assert_contains "$AP" '`Decisions swept <id>` and this plan.s `spike T<n> pass|fail <plan>` lines are re-ledgered' "autopilot carries spike lines into the story ledger"
}

# Behaviour this review pass added to the router: reconciling with
# `studio-state check`, treating an empty brainstorm as idle, the abandon
# route, and the bug route starting from a failing test.
test_studio_skill_contract() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_contains "$S/studio/SKILL.md" "studio-state check" "the router reconciles state with the repository"
  assert_contains "$S/studio/SKILL.md" "studio-state reset" "the router can abandon a feature"
  assert_contains "$S/studio/SKILL.md" "failing test" "the bug route starts from a failing test"
}

# The game-dev studio ships exactly these ten role agents.
test_game_dev_agent_roster() {
  for a in game-designer level-designer architect producer \
           gameplay-programmer tech-artist feel-tuner ui-designer \
           playtester reviewer; do
    assert_file "$REPO_ROOT/studios/game-dev/agents/$a.md" "game-dev has the $a agent"
  done
}

# Stage skills dispatch the studio's own agents, not stand-ins. These strings
# are the ones the skills must carry once the role agents exist.
test_stage_skills_dispatch_agents() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_contains "$S/execute/SKILL.md" 'subagent_type: "game-dev:<role>"' "execute dispatches game-dev:<role> agents"
  assert_contains "$S/execute/SKILL.md" 'game-dev:reviewer' "execute reviews with game-dev:reviewer"
  assert_contains "$S/execute/SKILL.md" 'subagent_type: "game-dev:producer"' "execute dispatches the producer at the finish"
  assert_not_contains "$S/execute/SKILL.md" 'general-purpose' "execute no longer dispatches general-purpose"
  assert_not_contains "$S/execute/SKILL.md" 'Plan 2 of the studio' "execute carries no Plan 2 note"
  assert_contains "$S/brainstorm/SKILL.md" 'dispatch `game-dev:architect`' "brainstorm dispatches the architect"
  assert_contains "$S/brainstorm/SKILL.md" 'dispatch `game-dev:game-designer`' "brainstorm dispatches the game designer"
  assert_contains "$S/brainstorm/SKILL.md" 'dispatch `game-dev:level-designer`' "brainstorm dispatches the level designer"
  assert_not_contains "$S/brainstorm/SKILL.md" 'general-purpose' "brainstorm no longer dispatches general-purpose"
  assert_contains "$S/plan/SKILL.md" 'dispatch `game-dev:producer`' "plan dispatches the producer"
  assert_contains "$S/plan/SKILL.md" 'Propose a task decomposition' "plan dispatches the architect for a task decomposition proposal"
  assert_not_contains "$S/plan/SKILL.md" 'Plan 2 of the studio' "plan carries no Plan 2 note"
  assert_not_contains "$S/studio/SKILL.md" 'until that skill is installed' "router has no playtest fallback note"
  assert_contains "$S/review/SKILL.md" 'subagent_type: "game-dev:reviewer"' "review dispatches the reviewer"
  assert_contains "$S/playtest/SKILL.md" 'subagent_type: "game-dev:playtester"' "playtest dispatches the playtester"
  assert_contains "$S/retro/SKILL.md" 'CLAUDE_CONFIG_DIR' "retro writes memory into the isolated config root"
  assert_contains "$S/retro/SKILL.md" 'sync-memory.sh game-dev' "retro reminds the user to sync memory"
}

# Cross-checks the router's stage table (studio/SKILL.md) against the stage
# chain idle → brainstorm → plan → execute → idle: the four rows and the
# old-pipeline row, the value each stage skill last sets (execute's is idle),
# and every value studio-state accepts. A future edit to either side that
# breaks the chain fails here instead of misrouting users.
test_stage_chain() {
  S="$REPO_ROOT/studios/game-dev/skills"
  router="$S/studio/SKILL.md"
  assert_contains "$router" '| `idle` | `/game-dev:brainstorm` |' "router routes idle to brainstorm"
  assert_contains "$router" '| `brainstorm` | `/game-dev:plan` |' "router routes brainstorm to plan"
  assert_contains "$router" '| `plan` | `/game-dev:execute` |' "router routes plan to execute"
  assert_contains "$router" '| `execute` | `/game-dev:execute`' "router resumes execute"
  assert_contains "$router" '^| any other value.*old pipeline' "router reads any other stage as the old pipeline"
  for skill in brainstorm plan execute; do
    last="$(grep -o 'studio-state set stage [a-z]*' "$S/$skill/SKILL.md" | tail -n 1 | awk '{print $NF}')"
    if [ -z "$last" ]; then
      TESTS_RUN=$((TESTS_RUN + 1))
      _fail "$skill sets a stage value on one line"
      continue
    fi
    assert_contains "$router" "^| \`$last\` |" "router has a row for stage $last (set last by $skill)"
  done
  assert_eq "idle" "$(grep -o 'studio-state set stage [a-z]*' "$S/execute/SKILL.md" | tail -n 1 | awk '{print $NF}')" \
    "execute's last stage value is idle"
  stages="$(sed -n 's/^STAGES="\(.*\)"$/\1/p' "$REPO_ROOT/studios/game-dev/bin/studio-state")"
  assert_eq "idle brainstorm plan execute" "$stages" "studio-state accepts exactly the four stages"
  for st in $stages; do
    assert_contains "$router" "^| \`$st\` |" "router has a row for stage $st"
  done
}

# Execute's slim-pipeline contract (spec §4): B2 fix rounds, the standalone
# final review on Opus, the finish to a ready PR, and isolation that records
# the feature branch and its base.
test_execute_contract() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  for lit in 'never resume or message an implementer' 'superpowers:subagent-driven-development' \
             '[Nn]ever a third' 'review-package' 'model: "opus"' 'never folded' 'Verify prior fixes' \
             'final|gate|stop|review' 'final fix wave' 'A task is complete' 'final review done' 'studio-lint' \
             'subagent_type: "game-dev:producer"' 'gh pr create' '[-][-]draft' 'local, default branch' \
             'Play before merging' 'studio-state set stage idle' 'new run clears' \
             'studio-state set branch "<that name>"' 'before the fast-forward' 'ledger "base' \
             "from the feature's worktree" 'set task 0/' 'N/N' 'SDD ledger — plan:' \
             'Next: play the list; merge when it passes; report failures with /game-dev:playtest <what failed>; /clear before the next feature\.'; do
    assert_contains "$E" "$lit" "execute carries: $lit"
  done
  TESTS_RUN=$((TESTS_RUN + 1))
  if grep -qE '3\+ Importants|three or more Importants' "$E"; then
    _pass "execute re-reviews after 3+ Importants"
  else
    _fail "execute re-reviews after 3+ Importants"
  fi
  assert_not_contains "$E" 'set stage ''review' "execute no longer hands off to a review stage"
  # Final-review fixes M1-M4: the producer's result has a report slot, branch
  # is cleared before stage is written, the legacy stop does not isolate, and
  # review-package runs from the worktree root.
  for lit in "producer's gate result" 'A new run first runs `studio-state set branch -`' \
             'then do not isolate' 'run from the worktree root (`sdd-run` finds the script'; do
    assert_contains "$E" "$lit" "execute carries: $lit"
  done
  assert_not_contains "$E" "run from SDD's skill directory" "execute no longer reads review-package's directory as a cwd"
  assert_not_contains "$E" 'a side effect outside the worktree' "execute drops the old side-effect rule"
}

# The agent contracts the slim pipeline changed. The producer records the
# finish with the play list, and has no Bash, so it runs no studio-state.
test_agent_contracts() {
  A="$REPO_ROOT/studios/game-dev/agents"
  assert_contains "$A/producer.md" 'Play before merging' "the producer's log entry carries the play list"
  assert_not_contains "$A/producer.md" 'playtest report it passed' "the producer reads no playtest report"
  assert_not_contains "$A/producer.md" 'sh''ip skill' "the producer names no deleted skill"
  assert_not_contains "$A/producer.md" 'studio-state show' "the producer runs no studio-state"
  assert_not_contains "$A/playtester.md" '## Script' "the playtester writes no playtest script"
  assert_not_contains "$A/playtester.md" 'docs/game-dev/playtests' "the playtester writes no report file"
  assert_eq "Read, Grep, Glob, Bash" "$(first_field "$A/playtester.md" tools)" "the playtester's tools have no Write"
}

# Every copy of a §1 feature-checkout procedure holds its key literals: skills
# cannot include one another, so each skill that runs a procedure carries its
# own copy. The three lists name the skills that carry each procedure.
test_feature_checkout_copies() {
  S="$REPO_ROOT/studios/game-dev/skills"
  enter_leave="execute review playtest"
  guard="brainstorm plan execute"
  default_branch="brainstorm plan execute review playtest"
  for sk in $enter_leave; do
    for lit in 'studio-state worktree' 'EnterWorktree' 'another live session' 'ExitWorktree' '--git-common-dir'; do
      assert_contains "$S/$sk/SKILL.md" "$lit" "$sk carries the enter/leave procedure: $lit"
    done
  done
  for sk in $guard; do
    for lit in 'studio-state get branch' 'previous, finished feature' 'start the next feature on this branch anyway'; do
      assert_contains "$S/$sk/SKILL.md" "$lit" "$sk carries the finished-checkout guard: $lit"
    done
  done
  for sk in $default_branch; do
    assert_contains "$S/$sk/SKILL.md" 'refs/remotes/origin/HEAD' "$sk carries the default-branch procedure"
  done
}

# Brainstorm and plan end by printing the next command, to run after a /clear.
test_next_lines() {
  S="$REPO_ROOT/studios/game-dev/skills"
  assert_contains "$S/brainstorm/SKILL.md" 'Next: run /clear, then /game-dev:plan' "brainstorm prints the /clear Next line"
  assert_contains "$S/plan/SKILL.md" 'Next: run /clear, then /game-dev:execute' "plan prints the /clear Next line"
}

# Review on demand (spec §5): execute's fix rules, Opus, the ledger line on
# the feature branch, and the stale-pointer and merged-branch stops.
test_review_contract() {
  R="$REPO_ROOT/studios/game-dev/skills/review/SKILL.md"
  for lit in 'model: "opus"' 'fix(review)' 'never a third' '.studio/ledger <plan path>' \
             'chore(studio): ledger' 'pointers now name' 'MERGED' 'ends at HEAD'; do
    assert_contains "$R" "$lit" "review carries: $lit"
  done
  assert_not_contains "$R" 'Three rounds' "review drops its own three-round loop"
  # Final-review fix I1: the report-only gate is the ruling made in section 0,
  # the ledger line needs the recorded branch on the branch/range path, an
  # Exit-1 answer is entered, and a run without a ledger line reports its
  # deferrals.
  for lit in 'ruled the run report-only' 'studio-state get branch' \
             'enter the chosen checkout the Exit 0 way' 'lists it in the report'; do
    assert_contains "$R" "$lit" "review carries: $lit"
  done
  assert_not_contains "$R" 'HEAD is not the' "review's gate no longer keys on the recorded branch's checkout"
}

# Review, playtest and retro run on demand: they never change the stage, and
# retro clears no pointer.
test_on_demand_skills_keep_stage() {
  S="$REPO_ROOT/studios/game-dev/skills"
  for sk in review playtest retro; do
    assert_not_contains "$S/$sk/SKILL.md" 'studio-state set stage' "$sk writes no stage"
  done
  assert_not_contains "$S/retro/SKILL.md" 'set spec -' "retro clears no spec pointer"
  assert_not_contains "$S/retro/SKILL.md" 'set plan -' "retro clears no plan pointer"
}

# Playtest on demand (spec §5): the user's failure report in; a filed bug, a
# fresh fixer, a regression test, a push and one PR comment out. No script,
# no report file, no sign-off.
test_playtest_contract() {
  P="$REPO_ROOT/studios/game-dev/skills/playtest/SKILL.md"
  for lit in 'subagent_type: "game-dev:playtester"' 'game-dev:feel-tuner' 'fix(B<n>)' 'gh pr comment' \
             '## Backlog' 'superpowers:systematic-debugging' '.studio/ledger <plan path>' 'chore(studio): ledger' \
             'never counted' 'pointers now name' 'stage execute' 'MERGED' \
             'enter the chosen checkout the Exit 0 way' 'superpowers:test-driven-development' \
             'commit the move in' 'redone by a fresh feel-tuner'; do
    assert_contains "$P" "$lit" "playtest carries: $lit"
  done
  for lit in 'AskUserQuestion' 'docs/game-dev/playtests' 'signed off' '## Script' 'sent back'; do
    assert_not_contains "$P" "$lit" "playtest no longer carries: $lit"
  done
}

# Retro on demand (spec §5): no questions, no ledger write, no commit; it
# reads the recorded feature's ledger and writes studio memory only.
test_retro_contract() {
  T="$REPO_ROOT/studios/game-dev/skills/retro/SKILL.md"
  for lit in 'CLAUDE_CONFIG_DIR' 'sync-memory.sh game-dev' 'studio-state worktree' 'git show' \
             'read only `STATE.md`' 'for the current stage'; do
    assert_contains "$T" "$lit" "retro carries: $lit"
  done
  # Final-review fix I2: exit 1 reads the current checkout's ledger (spec
  # Data migration), not STATE.md's alone.
  assert_contains "$T" "At exit 1 with candidates, ask the user once which story" "retro asks once which story at exit 1"
  assert_contains "$T" "the only question retro asks" "retro names its one question"
  for lit in 'studio-state ledger' 'retro written' 'git commit'; do
    assert_not_contains "$T" "$lit" "retro no longer carries: $lit"
  done
}

# AC34: review and playtest ask among story candidates at Exit 1.
test_skill_review_playtest_ask_candidates() {
  for sk in review playtest; do
    T="$REPO_ROOT/studios/game-dev/skills/$sk/SKILL.md"
    for lit in "more than one story fits, a removed story's worktree is offered, or none is recorded" \
               'run its command, then enter the path it added' \
               "this checkout's pointer moved on to the next feature"; do
      assert_contains "$T" "$lit" "$sk carries: $lit"
    done
  done
}

# AC35: retro resolves its story with studio-state worktree.
test_skill_retro_resolves_story() {
  T="$REPO_ROOT/studios/game-dev/skills/retro/SKILL.md"
  for lit in '(cd <path> && studio-state show)' '`removed` candidate' 'creates no worktree' 'one-time adopt'; do
    assert_contains "$T" "$lit" "retro carries: $lit"
  done
}

# The old pipeline's last stage is deleted: no studio, omega, README or test
# line routes to it. Its name is held split in $sk (spec Testing's
# split-spelling rule), so this file's own lines never match.
test_no_ship_references() {
  sk='sh''ip'
  assert_missing "$REPO_ROOT/studios/game-dev/skills/$sk" "the $sk skill directory is gone"
  hits="$(cd "$REPO_ROOT" && grep -rnE "game-dev:$sk([^a-z-]|\$)|skills/$sk([^a-z-]|\$)|stage $sk([^a-z-]|\$)|[Ss]${sk#s} (stage|skill|method)" \
    studios/game-dev shared/omega README.md tests/*.sh || true)"
  assert_eq "" "$hits" "nothing names the deleted command, skill or stage"
}

# Every superpowers skill requires.txt declares is named by a studio skill or
# agent: the other direction of test_external_references_declared. The doctor
# never checks for a skill nothing uses.
test_superpowers_requires_referenced() {
  D="$REPO_ROOT/studios/game-dev"
  for ref in $(sed -n 's/^skill[[:space:]][[:space:]]*\(superpowers:[a-z0-9-]*\)[[:space:]]*$/\1/p' "$D/requires.txt"); do
    TESTS_RUN=$((TESTS_RUN + 1))
    if grep -rqE -- "$ref([^a-z0-9-]|\$)" "$D/skills" "$D/agents"; then
      _pass "requires.txt's $ref is named by a skill or agent"
    else
      _fail "requires.txt's $ref is named by a skill or agent"
    fi
  done
  assert_not_contains "$D/requires.txt" 'finishing-a-development-branch' "requires.txt no longer declares the branch-finishing skill"
}

# The last_playtest key is gone: no studio or omega file reads or writes it.
# Spec §1 (115-117) relies on such a test, which §Testing omits (ruling R1).
test_no_last_playtest_callers() {
  hits="$(grep -rn 'last_playtest' "$REPO_ROOT/studios/game-dev" "$REPO_ROOT/shared/omega" || true)"
  assert_eq "" "$hits" "no studio or omega file names last_playtest"
}

test_execute_one_contract() {
  S="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$S" "^## 8. One unit (--one)$" "execute has the --one section"
  assert_contains "$S" "exactly one unit" "--one runs exactly one unit"
  assert_contains "$S" "no next implementer is dispatched" "--one cuts SDD's loop after one task"
  assert_contains "$S" "overrides SDD's instruction to continue to the next task" "the cut overrides SDD"
  assert_contains "$S" "^    .git push -u origin <branch>.;$" "§8 task unit ends with the push (not §7 step 4)"
  assert_contains "$S" 'studio-state ledger "Stop: \[<category>\] <reason>"' "every stop writes a Stop: line under --one"
  assert_contains "$S" 'git commit -m "chore(studio): stop"' "the Stop: line is committed in a feature checkout"
  assert_contains "$S" "Under \`--one\`, a push that fails for any reason is a stop the first time" "a failed push under --one is a stop at once"
  assert_contains "$S" "Stop: push rejected — <git's last error line>" "the push stop names git's last error line"
  assert_contains "$S" "never writes a \`Ruling:\` about a push" "a push is never a ruling"
  assert_not_contains "$S" "A rejected push is a \`Ruling:\` line, not a stop" "the old rejected-push-is-a-ruling sentence is gone"
  assert_contains "$S" "outside \`--one\`" "§7 step 4's continue is outside --one only"
  assert_contains "$S" "\`gh auth status\` failing or a failed \`gh pr create\`, in every mode" "gh auth and pr create keep the continue under --one"
  assert_contains "$S" "a missing \`origin\`" "under --one a missing origin points to §8's push rule"
  assert_contains "$S" "a failed push$" "the Every stop list names the failed push"
  assert_eq 2 "$(sed -n '/^## 9\. /,/^## 10\. /p' "$S" | grep -c "§8's push rule")" "§9 (sync repair and land repair) points to §8's push rule"
  assert_eq 1 "$(sed -n '/^## 11\. /,/^## 12\. /p' "$S" | grep -c "§8's push rule")" "§11 points to §8's push rule"
  assert_eq 1 "$(sed -n '/^## 12\. /,$p' "$S" | grep -c "§8's push rule")" "§12 points to §8's push rule"
  assert_contains "$S" "never runs \`omega:handoff\`" "--one writes no handoff"
  assert_contains "$S" "\`--one\` with \`--inline\` is refused" "--one is subagent-driven only"
  assert_contains "$S" "Under \`--one\`, see §8" "the sections that stop or continue point at §8"
  assert_eq 6 "$(grep -c 'Under `--one`, see §8' "$S")" "six pointers: §0, §1, §5 opening, §5 step 6, §7 step 6, §7 step 7"
  assert_eq 1 "$(sed -n '/^## 1\. Mode$/,/^\*\*`--inline`\.\*\*/p' "$S" | grep -c 'Under `--one`, see §8')" "§1's pointer sits on the SDD-loop paragraph"
  assert_eq 1 "$(sed -n '/^## 5\. Final review$/,/^1\. Run/p' "$S" | grep -c 'Under `--one`, see §8')" "§5 opens with a pointer, so a task unit cannot slide into §5"
  assert_contains "$S" "through step 6; §7 is not started" "the final-review unit does not start §7"
  assert_contains "$S" "writes its \`Stop:\` line in the checkout this session was launched in" "a stop before (c) is written in the launch checkout the runner reads"
  assert_contains "$S" "That line is never committed, whatever branch is checked out" "a stop before (c) is never committed (D9)"
  assert_not_contains "$S" "the main checkout, where the runner reads it" "a stop before (c) is not routed to the main checkout"
  assert_not_contains "$S" "before isolation leaves" "no 'before isolation' wording for the uncommitted stop"
}

# #94: a check that disagrees with a pinned reference is a Block (§6a): it goes
# pending, is written down, and the unit ends as progress. A missing tool stays a
# Stop. The #93 pins above are not repeated here.
test_skill_execute_block_outcome() {
  S="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$S" '^## 6a\. Blocks$' "execute has §6a Blocks"
  assert_eq 1 "$(sed -n '/^## 6\. State/,/^## 7\. Finish$/p' "$S" | grep -c '^## 6a\. Blocks$')" "§6a sits between §6 and §7"
  assert_contains "$S" 'a check whose result disagrees with a \*\*pinned reference\*\*' "§6a defines a Block by a pinned reference"
  assert_contains "$S" 'T<n> Block: <check> — <key>: <a> vs <b> — blocks <path>' "the Block ledger line"
  assert_contains "$S" 'BLOCKED <story> <check>:' "the pending marker's reason"
  assert_contains "$S" 'Never regenerate, re-capture, loosen, re-approve or edit the pinned reference' "a Block never touches the reference"
  assert_eq 1 "$(sed -n '/^## 6a\. Blocks$/,/^## 7\. /p' "$S" | grep -c 'A missing tool')" "§6a's Stop list keeps a missing tool a Stop"
  assert_eq 1 "$(sed -n '/^## 6a\. Blocks$/,/^## 7\. /p' "$S" | grep -c 'No `Stop:` line is written')" "§6a: a Block writes no Stop: line"
  assert_contains "$S" "§6a's Block procedure, not a fix and not a stop" "§2: every implementer and fixer brief carries the Block rule"
  assert_contains "$S" "a Block's pending marker covers only the failing assertions" "§4: the reviewer checks the marker's scope"
  assert_contains "$S" "the pinned reference is unchanged in the commit range" "§4: the reviewer checks the reference is unchanged"
  assert_contains "$S" "report each open Block in the verdict; never a fix-wave item; a change to a pinned reference is Critical" "§5 step 3: the final reviewer reports Blocks"
  assert_contains "$S" "The wave never takes a Block" "§5 step 5: the fix wave never takes a Block"
  assert_eq 1 "$(sed -n '/^4\. \*\*Push and PR\.\*\*/,/^5\. \*\*State\.\*\*/p' "$S" | grep -c '`## Blocks`')" "§7 step 4's body has ## Blocks"
  _r="$(sed -n '/^4\. \*\*Push and PR\.\*\*/,/^5\. \*\*State\.\*\*/p' "$S" | grep -n '`## Rulings`' | head -n 1 | cut -d: -f1)"
  _b="$(sed -n '/^4\. \*\*Push and PR\.\*\*/,/^5\. \*\*State\.\*\*/p' "$S" | grep -n '`## Blocks`' | head -n 1 | cut -d: -f1)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -n "$_r" ] && [ -n "$_b" ] && [ "$_r" -le "$_b" ]; then _pass "§7 step 4: ## Blocks follows ## Rulings"
  else _fail "§7 step 4: ## Blocks follows ## Rulings ($_r <= $_b)"; fi
  assert_contains "$S" "^   if wrong, and the Blocks; the producer's gate result" "§7 step 7: the report lists the Blocks"
  assert_eq 1 "$(sed -n '/^## 8\. One unit/,/^## 9\. /p' "$S" | grep -c '`blocks: <path>`')" "§8 Inputs: the blocks: line names the file"
  assert_eq 1 "$(sed -n '/^- \*\*Inputs:\*\*$/,/^- \*\*Which unit:\*\*/p' "$S" | grep -c '`blocks:` line of `studio-brief task 1`, only when a Block occurs (§6a)')" "§8 Inputs: check, final and gate units read task 1's blocks: line only on a Block"
  assert_eq 1 "$(sed -n '/^## 8\. One unit/,/^### Operator messages/p' "$S" | grep -c '`check Block:')" "§8: the check unit's Block has prefix check"
  assert_contains "$S" 'A Block is not a stop (§6a)' "§8 says a Block is not a stop"
  assert_contains "$S" 'a conflict in a blocks file' "§9 keeps both sides of a blocks file"
  assert_eq 1 "$(sed -n '/^## 9\. /,/^## 10\. /p' "$S" | grep -c 'a conflict in a blocks file')" "the blocks-file conflict rule is in §9"
  # A fake Block (a pending check whose reference is not pinned) is caught and fixed.
  assert_eq 1 "$(sed -n '/^## 4\. /,/^## 4a\. /p' "$S" | grep -c '^- For a Block (§6a): its blocks-file entry.s \*\*Why it is pinned\*\* cites a plan,$')" \
    "§4: the reviewer checks that Why it is pinned cites a line that freezes the reference"
  assert_eq 1 "$(sed -n '/^## 4\. /,/^## 4a\. /p' "$S" | grep -c 'reference\. Without one it is a fake Block, a Critical finding')" "§4: a Block without one is a fake Block, Critical"
  assert_eq 1 "$(sed -n '/^## 5\. /,/^## 6\. /p' "$S" | grep -c '"check each Block.s \*\*Why it is pinned\*\*')" "§5 step 3: the final reviewer checks Why it is pinned"
  assert_eq 1 "$(sed -n '/^## 5\. /,/^## 6\. /p' "$S" | grep -c 'reference; a Block without one is a fake Block, a Critical finding";$')" "§5 step 3: a fake Block is Critical"
  assert_eq 1 "$(sed -n '/^## 5\. /,/^## 6\. /p' "$S" | grep -c '^   the reference) is a fix-wave item: un-pend the test and fix the code\. A$')" "§5 step 5: a fake Block is a fix-wave item"
  assert_eq 1 "$(sed -n '/^## 5\. /,/^## 6\. /p' "$S" | grep -c '^   genuine Block never is\.$')" "§5 step 5: a genuine Block never is"
  assert_eq 1 "$(sed -n '/^## 6a\. Blocks$/,/^## 7\. /p' "$S" | grep -c 'Marking pending a check whose reference is not pinned is a Critical finding (a fake Block)\.')" "§6a step 5: a fake Block is Critical"
  assert_eq 1 "$(sed -n '/^## 6a\. Blocks$/,/^## 7\. /p' "$S" | grep -c 'cannot import (the environment, not the code under$')" "§6a: an interpreter that cannot import is the environment's fault, not the code's"
  assert_eq 1 "$(sed -n '/^## 11\. /,$p' "$S" | grep -c '`gate Block:')" "§11: a pinned-reference mismatch is a Block with prefix gate"
}

test_router_overnight_lock() {
  S="$REPO_ROOT/studios/game-dev/skills/studio/SKILL.md"
  assert_contains "$S" '`studio-overnight status`' "the router lists live runs with status"
  assert_not_contains "$S" ".studio/overnight.lock" "the router does not read the runner's lock file"
  assert_contains "$S" "A live run does not make the project busy" "a live run does not block routing"
}

test_execute_sync_repair_form() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" 'STUDIO_REPAIR=sync:<ref>' "§9 names the sync repair form"
  assert_contains "$E" '`--land`.*sync:' "§1 lists --land with sync:"
  assert_contains "$E" 'stage execute' "§9 sync: precondition is stage execute"
  assert_contains "$E" 'fix(sync): <summary>' "the sync repair commit subject"
  assert_contains "$E" 'Synced: <summary>' "the sync repair ledger line"
  assert_contains "$E" 'Stop: sync repair red — <failing line>' "a red sync repair stops"
  assert_contains "$E" 'Gate with `studio-test --file <path>\[,<path>…\]`' "the sync gate is one file run of the touched paths"
  assert_not_contains "$E" 'studio-test <paths\?>' "no positional file runs (several run only the first)"
}

test_execute_peers_brief_rule() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" 'Other live runs' "§2 names the peer-runs block"
  assert_contains "$E" 'every implementer and fixer brief' "§2 copies the block into every brief"
}

# #56: plan and brainstorm check a manifest story's id first; the Stories
# table copies the manifest's ids.
test_plan_brainstorm_check_id() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  BR="$REPO_ROOT/studios/game-dev/skills/brainstorm/SKILL.md"
  for f in "$PL" "$BR"; do
    assert_contains "$f" 'Run `studio-overnight check-id <id>` there first' "$f checks the id after entering the run worktree"
    assert_contains "$f" 'before writing any file or ledger line' "$f stops before any write"
    assert_contains "$f" 'run the same `studio-overnight check-id <id>` first' "$f checks the <id> form under a manifest too"
    _a="$(grep -n -F -m1 -- 'Run `studio-overnight check-id <id>` there first' "$f" | cut -d: -f1)"
    _b="$(grep -n -F -m1 -- 'Run `studio-state show` after entering' "$f" | cut -d: -f1)"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [ -n "$_a" ] && [ -n "$_b" ] && [ "$_a" -lt "$_b" ]; then _pass "$f: check-id is the first step after entering"
    else _fail "$f: check-id is the first step after entering ($_a, $_b)"; fi
  done
  assert_contains "$BR" "The \`Story\` cells are the manifest's own ids" "the Stories table copies the manifest's ids"
  assert_contains "$BR" "The \`Depends on\` cells copy the" "the Stories table copies the manifest's dependencies"
  for f in "$PL" "$BR"; do
    # §0 points at the <slug>/<id> steps (check-id included), which run first.
    _p="$(grep -n -F -m1 -- 'run that form'"'"'s steps first' "$f" | cut -d: -f1)"
    _z="$(grep -n -m1 '^## 0\. ' "$f" | cut -d: -f1)"; _o="$(grep -n -m1 '^## 1\. ' "$f" | cut -d: -f1)"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [ -n "$_p" ] && [ -n "$_z" ] && [ -n "$_o" ] && [ "$_z" -lt "$_p" ] && [ "$_p" -lt "$_o" ]; then
      _pass "$f: §0 points at the <slug>/<id> steps first"
    else _fail "$f: §0 points at the <slug>/<id> steps first ($_z, $_p, $_o)"; fi
  done
}

test_plan_brainstorm_slug_form() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  BR="$REPO_ROOT/studios/game-dev/skills/brainstorm/SKILL.md"
  assert_contains "$PL" '/game-dev:plan <slug>/<id>' "plan has the slug/id form"
  assert_contains "$BR" '/game-dev:brainstorm <slug>/<id>' "brainstorm has the slug/id form"
  for f in "$PL" "$BR"; do
    assert_contains "$f" 'run/<slug>' "$f finds the run branch checkout"
    assert_contains "$f" 'studio-state show. after entering' "$f prints state after entering"
    assert_contains "$f" 'no checkout holds run/<slug>' "$f refuses when no checkout holds the run"
    assert_contains "$f" 'The bare `<id>` form' "$f keeps the bare id form"
  done
}

test_execute_lanes() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" 'Under a lane\*\* (`STUDIO_STORY` and `STUDIO_RUN` both set)' "§0 has one lane paragraph keyed on both variables"
  assert_contains "$E" 'git status --porcelain -- <spec> <plan> .studio/ledger/<id>.md .studio/config.json' "§0 under a lane checks only the story's ledger"
  assert_contains "$E" 'git worktree add --no-track -b <Branch>' "§0 creates the story branch with --no-track"
  assert_contains "$E" '`studio-docs-sync --new`' "a new branch takes docs and ledger from the docs revision"
  assert_contains "$E" 'sync the docs with `studio-docs-sync`' "an existing branch syncs spec and plan only when they differ (D3)"
  assert_contains "$E" 'and only when they differ commits' "the sync commits only on a difference"
  assert_not_contains "$E" 'git checkout $STUDIO_DOCS_REV' "no hand-written docs checkout (isolation refuses the variable)"
  assert_contains "$E" 'docs(<id>): plan at run docs' "an existing branch syncs spec and plan, never the ledger"
  assert_contains "$E" 'The ledger is never touched' "an existing branch's ledger is never touched"
  assert_contains "$E" 'studio-state ledger "base origin/<Target>"' "the base is recorded as the remote target"
  assert_contains "$E" 'retry a git write whose stderr says `could not lock` or `cannot lock ref`' "git lock retry rule"
  assert_contains "$E" 'Run `studio-test` and `studio-run`' "§0 names both gate commands under a lane"
  assert_contains "$E" '`Review: final` gets no per-task review' "§4 honours Review: final"
  assert_contains "$E" 'a per-task reviewer is dispatched with `model: "opus"`' "the per-task reviewer runs on Opus"
  assert_contains "$E" 'Under a lane, §5 step 1 is skipped' "the final review runs no tests under a lane"
  assert_contains "$E" 'Under a lane, step 5 still commits the ledger' "§7 step 5 stays under a lane"
  assert_contains "$E" 'the runner confirms a landing from the `shipped` line on origin/<Branch>' "the runner reads the shipped line"
  assert_contains "$E" 'shipped <Branch>' "integration ships by branch, no PR"
  assert_contains "$E" 'open a \*\*draft\*\* PR into the default branch' "direct opens a draft PR"
  assert_contains "$E" 'no session merges anything in any run mode' "§6 names the rule"
  assert_contains "$E" 'the runner lands the story' "§6 names the runner as the lander"
  assert_contains "$E" 'studio-brief task <n>' "§8 task inputs"
  assert_contains "$E" 'studio-brief final' "§8 final inputs"
  assert_contains "$E" 'never reads the plan or the spec whole' "§8 forbids whole reads"
  assert_contains "$E" "never runs SDD's pre-flight conflict scan" "§8 skips the conflict scan"
  # T14 fix round
  assert_contains "$E" 'Under a lane the ancestor check never runs, a resume.s included' "a lane resume skips the ancestor check (story branches lack the run docs commits)"
  assert_contains "$E" 'Never merge: no session merges into `main` (the default branch) in any run mode; the runner lands' "§7 step 4's never-merge names main and the runner (AC22)"
  assert_contains "$E" 'under integration, no PR and `shipped <Branch>`' "§8's finish unit agrees with the integration lane"
  assert_contains "$E" 'A manifest.s `Final base:` is the runner.s' "a lane unit never targets the Final base (#81)"
  assert_contains "$E" 'Under `--one`, these two reads are `studio-brief task <n>` or `studio-brief final` only' "§0's plan and spec reads give way to studio-brief under --one"
  assert_contains "$E" 'Under `--one`, SDD.s setup never reads the plan' "SDD's setup plan read gives way to studio-brief under --one"
  assert_contains "$E" 'Under a lane, every brief that has a subagent run `studio-test`' "§2 carries the foreground studio-test rule into every brief"
  assert_contains "$E" 'under a lane, §2.s foreground `studio-test` line;' "§4a's fixer brief carries the foreground rule"
  assert_contains "$E" '`studio-test` and `studio-run` each run as a foreground Bash call with `timeout` set to `$BASH_MAX_TIMEOUT_MS`' "§7's lane gate runs studio-test and studio-run in the foreground"
  assert_contains "$E" 'the gate runs once, no `fix(gate)` round follows, and a red gate never ships' "a red lane gate is not retried and never ships"
  assert_contains "$E" 'Stop: gate red — <failing command and line>' "a red lane gate ledgers a Stop: line"
  assert_contains "$E" '`studio-lint` exit 3 (gdtoolkit not installed) is noted in the gate line, not red, and the story goes on.' "a lane gate keeps lint exit 3 non-red"
  assert_contains "$E" '`studio-state ledger "Stop: \[env\] <the printed message>"` (not `gate red`)' "a lane engine stop is not gate red"
}

# The finish unit's gate (phoenix mob-composer-parity, 2026-10-02): a
# headless -p session that ends its turn to wait on a background studio-test
# ends the session, so the gate must run in the foreground. This fails if any
# lane rule tells a session to background-and-wait on studio-test/studio-run.
test_execute_lane_gate_foreground() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  for t in 'in the background and wait' 'wait for its notification' 'waited on by notification' \
    'never block a foreground call' 'the probe for a raised Bash timeout was' 'inconclusive'; do
    assert_not_contains "$E" "$t" "no background-and-wait gate rule ($t)"
  done
  # Every line naming studio-test or studio-run together with the background
  # forbids it (never …) or names the timeout case (moved to the background).
  _bg="$(grep -nE 'studio-(test|run).*background|background.*studio-(test|run)' "$E" \
    | grep -vE 'never|moved to the background')"
  assert_eq "" "$_bg" "no line pairs studio-test/studio-run with the background except to forbid it"
  assert_contains "$E" '\*\*The gate runs in the foreground.\*\* Run `studio-test` and `studio-run`' "§0 states the foreground rule"
  assert_contains "$E" 'as foreground Bash calls with `timeout` set to `$BASH_MAX_TIMEOUT_MS`' "the timeout is the runner's raised cap"
  assert_contains "$E" 'no `&` inside the command, no Monitor or notification' "no shell & and no notification wait"
  assert_contains "$E" '`tests/probes/bash_timeout_probe.sh` (2026-10-02)' "the probe result replaces the hedge"
  assert_contains "$E" 'Stop: gate timed out — <command> ran past <n> min' "a timed-out gate is a stated stop"
  assert_contains "$E" 'Stop: gate timed out — <command>: <the last output line that starts' "a gate exit 124 quotes the gate's own stop line"
  assert_file "$REPO_ROOT/tests/probes/bash_timeout_probe.sh" "the probe is in the repo"
  # The brief line §2 carries verbatim.
  assert_eq 1 "$(tr '\n' ' ' < "$E" | grep -c 'never in the background (no `run_in_background`, no `&`), and never end a turn to wait for one')" "§2's verbatim brief line"
}

# #112: a whole suite that does not fit the cap stops once, before it starts,
# and is never re-run; gate_covers_tests hands it to gate_command.
test_execute_suite_cap_stop() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  _e="$(tr '\n' ' ' < "$E" | tr -s ' ')"
  for lit in 'stopped before it started: set gate_covers_tests, or run the suite in shards' \
    'It is the same Stop, quoting that line' 'no subagent and no later unit runs it again to try' \
    'When the project sets `gate_covers_tests`, a bare `studio-test` runs the project'"'"'s `gate_command`' \
    'exits 124 is `Stop: gate timed out`, never run again' \
    '1. `studio-test`, then `studio-setup gate` (once: when `studio-test` printed `gate_covers_tests is set`, it already ran `gate_command`, so skip `studio-setup gate`);' \
    'When `studio-test` printed `gate_covers_tests is set`, it already ran `gate_command`: skip this line, and its green line counts for both.'; do
    assert_eq 1 "$(printf '%s' "$_e" | grep -cF -- "$lit")" "execute: $lit"
  done
  RM="$REPO_ROOT/README.md"
  assert_contains "$RM" 'gate_covers_tests' "README names gate_covers_tests"
  assert_contains "$REPO_ROOT/docs/game-dev/specs/2026-10-02-studio-test-speed-findings.md" '^## Re-measure 2026-11-30 (#112)' "the #22 findings carry the re-measure"
}

# #115: a windowed series takes the machine through the gate; nobody polls the load.
test_skill_windowed_gate() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"; PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  _e="$(tr '\n' ' ' < "$E" | tr -s ' ')"; _p="$(tr '\n' ' ' < "$PL" | tr -s ' ')"
  for lit in 'runs as `studio-gate --windowed godot -- <command>`: it waits for every machine slot' \
    'Never wait for a low load yourself' \
    'a windowed timing or pixel series as `studio-gate --windowed godot -- <command>`, never a wait for low load'; do
    assert_eq 1 "$(printf '%s' "$_e" | grep -cF -- "$lit")" "execute: $lit"
  done
  assert_eq 1 "$(printf '%s' "$_p" | grep -cF 'A windowed timing or pixel series runs as `studio-gate --windowed godot -- …`')" "plan: the windowed form"
  assert_contains "$REPO_ROOT/studios/game-dev/bin/overnight-allow.txt" '^Bash(studio-gate --windowed godot -- godot \*)$' "the windowed Godot form is allowed"
  assert_not_contains "$REPO_ROOT/studios/game-dev/bin/overnight-allow.txt" '^Bash(studio-gate --windowed \*)' "never every windowed command"
  assert_contains "$REPO_ROOT/docs/game-dev/overnight-events.md" 'gate_wait_s' "the events doc names gate_wait_s"
  assert_contains "$REPO_ROOT/README.md" 'heavy_slots' "README names machine.heavy_slots"
}

# #59 R7: one bounded command per hang; file runs and gate timeouts by rule.
# #59 final review m1, m3, m6 and the API-outage note: the docs match the code.
test_docs_59_wording() {
  RM="$REPO_ROOT/README.md"
  assert_contains "$RM" '^| `studio-test \[PATH\] \\| <test.gd>… \\| --file A.gd\[,B.gd…\]` | .* 4 missing test file · 121 an operator.s `say --unit` ended it · 123 gate idle watchdog · 124 gate run cap · 125 gate runaway guard |$' "m1: the studio-test row names --file, 4, 121, 123, 124 and 125"
  assert_contains "$RM" '^| `studio-run .* 2 no Godot · 124 gate run cap · 125 gate runaway guard |$' "m1: the studio-run row names 124 and 125"
  assert_contains "$RM" 'A unit the session-cap watchdog ends with no progress' "m3: README names which watchdog records timed out"
  assert_contains "$RM" 'API outage or retry storm longer than' "README warns that an API outage reads as a stall"
  assert_contains "$REPO_ROOT/studios/game-dev/bin/studio-overnight" 'studio-run, studio-setup gate) past min(60' "m3: help says only studio-setup gate is capped"
  EV="$REPO_ROOT/docs/game-dev/overnight-events.md"
  assert_not_contains "$EV" 'just before that unit' "m6: unit_stalled is not always just before unit_ended"
  assert_contains "$EV" '`unit_stalled` .* written before that unit.s `unit_ended`, whose outcome is `stalled` unless the unit moved the state or recorded a stop' "m6: the outcome rule"
}
test_execute_command_caps_text() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_not_contains "$E" "whole session's minutes" "the old sentence is gone"
  for lit in 'studio-test --file <test file>' 'Never build a Godot or GUT command by hand' \
    'only on gate-routed commands' 'every other command keeps the default cap' \
    'the tool that stops background tasks' 'exits 124' 'min(45, `session_minutes`/3)' \
    'min(60, `session_minutes`/2)' '`stalled`' 'godot-guard.sh' 'worktree-guard.sh'; do
    assert_contains "$E" "$lit" "execute says: $lit"
  done
  assert_eq 2 "$(grep -c 'worktree-guard.sh' "$E")" "both EnterWorktree path: places name the hook"
}
test_short_lane_unit_rule_text() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  P="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  A="$REPO_ROOT/studios/game-dev/agents/gameplay-programmer.md"
  for lit in 'runs `studio-test --file` on every test file the task created or changed' \
    'calls of up to three files are short-lane eligible' \
    "when the task's \`Verify:\` includes \`suite\`" \
    '`suite` — the implementer also runs the whole suite' \
    '`studio-vitest <file>…`' '`studio-tsc`' \
    'never `sh -c` inside the gate' "the implementers ran each task's touched tests"; do
    assert_contains "$E" "$lit" "execute says: $lit"
  done
  assert_not_contains "$E" 'runs `studio-test` and pastes its summary' "the old whole-suite unit rule is gone"
  assert_not_contains "$E" 'cd <node dir> && studio-gate' "execute: no cd chain into the gate"
  assert_not_contains "$P" 'cd <node dir> && studio-gate' "plan: no cd chain into the gate"
  assert_contains "$P" 'studio-vitest <file>' "plan: the vitest verb"
  for lit in '`suite` — the task changes a seam whose effects reach tests it does not touch' \
    "Without \`suite\`, a task's tests are the files it touches" 'targeted vitest as'; do
    assert_contains "$P" "$lit" "plan says: $lit"
  done
  for lit in 'Run `studio-test --file` on every test file the task touched' \
    "run the whole suite only when \`Verify:\` includes \`suite\`"; do
    assert_contains "$A" "$lit" "gameplay-programmer says: $lit"
  done
}
test_agent_gameplay_programmer_file_runs() {
  A="$REPO_ROOT/studios/game-dev/agents/gameplay-programmer.md"
  for lit in 'studio-test --file <test file>' 'Never build a Godot or GUT command by hand' \
    'only on gate-routed commands' 'the tool that stops background tasks' 'exits 124'; do
    assert_contains "$A" "$lit" "gameplay-programmer says: $lit"
  done
}

test_execute_land_and_progress() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" '^## 9. Landing repair (--land)' "§9 exists"
  assert_contains "$E" 'git merge --no-edit origin/<Target>' "the repair merges the target"
  assert_contains "$E" 'never rebase' "and never rebases"
  assert_contains "$E" 'STUDIO_REPAIR=red:<log path>' "a red merge command's log is read"
  assert_contains "$E" 'fix(land): <summary>' "the repair commit"
  assert_contains "$E" 'Repair: <summary>' "the ledger line the runner reads"
  assert_contains "$E" 'never runs the merge command' "the repair never lands"
  assert_contains "$E" 'Commit the Stop line; do not push it' "a failed repair commits its Stop line and pushes nothing"
  assert_contains "$E" 'it runs up to three times' "the repair overrides the lane single-run gate"
  assert_contains "$E" '^## 10. Run progress (--progress)' "§10 exists"
  assert_contains "$E" 'docs(progress): <slug>' "one progress commit per run"
  assert_contains "$E" 'bypasses §0' "§10 bypasses §0's gate and isolation"
  assert_contains "$E" 'STUDIO_RUN names a readable manifest' "§10 states its preconditions"
  assert_contains "$E" 'is retried, as §0 and §7 do.' "§9 carries the git-lock retry rule"
  assert_contains "$E" 'no session merges into `main` (the default branch) in any' "never-merge names main"
  assert_contains "$E" '^- `--land`' "§1 lists --land"
  assert_contains "$E" '^- `--progress`' "§1 lists --progress"
}

# Gate repair: a red lane gate is repaired across sessions (§11), and the
# final review never leaves a finding the gate enforces (§5).
test_execute_gate_repair() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" '^## 11. Gate repair (--gate-repair)' "§11 exists"
  assert_contains "$E" '^- `--gate-repair`' "§1 lists --gate-repair"
  assert_contains "$E" 'STUDIO_REPAIR=gate:<log>' "the repair reads the red gate's log"
  assert_contains "$E" 'its latest `Stop:` line is a `gate red` one' "§11's preconditions name the gate red stop"
  assert_contains "$E" 'out of time` one: an earlier repair cut short at wrap-up, §8, and resumed)' "and accept a resumed out-of-time repair's stop (last_stop_gate_red)"
  assert_contains "$E" 'fix(gate): <summary>' "the repair commit"
  assert_contains "$E" '`studio-test --file <path>\[,<path>…\]` with every' "the repair re-runs only the failing test files, in one file run"
  assert_contains "$E" '`STUDIO_GATE_MINUTES`) and' "§11's env list names the gate cap"
  assert_not_contains "$E" '`studio-lint` or `studio-run --seconds 10` when that was' "studio-lint is not given the gate timeout"
  assert_contains "$E" 'Repair: gate — <summary>' "the ledger line the runner reads"
  assert_contains "$E" 'Stop: gate repair red — <failing line>' "a repair red after three runs is a hard stop"
  assert_contains "$E" 'Never ships, never lands' "the repair never ships"
  assert_contains "$E" 'overnight.gate_repairs' "§7 and §11 name the cap"
  assert_not_contains "$E" 'only its repair unit repairs it' "§7 no longer names a unit that does not exist"
  assert_contains "$E" 'Gate-enforced findings are must-fix' "§5's brief makes gate-enforced findings must-fix"
  assert_contains "$E" 'is never ruled `leave`, deferred or parked' "they are never left or deferred"
  assert_contains "$E" 'running that test file: `studio-test --file <path>`' "§5 runs the test before accepting an out-of-scope claim"
  assert_contains "$E" 'Up to three rounds, a round' "§11 counts rounds, not single runs"
  # The runner starts both repair units in the start checkout, and the Stop
  # and shipped lines they check are in the feature ledger: enter, then check.
  for _sec in '## 9\.' '## 11\.' '## 12\.'; do
    assert_eq "enter-first" "$(awk -v s="^$_sec" '
      $0 ~ s { in_s = 1; next } in_s && /^## / { in_s = 0 }
      in_s && /^- \*\*Enter the feature checkout\*\*/ && !e { e = NR }
      in_s && /^- \*\*Preconditions:\*\*/ && !p { p = NR }
      END { print (e && p && e < p) ? "enter-first" : "check-first" }' "$E")" "$_sec enters the feature checkout before its preconditions"
  done
  assert_not_contains "$E" '`/game-dev:execute --land`, in the story.s worktree' "§9 names the checkout the runner starts it in"
}

# Checkpoint suites (overnight throughput D1-D2): execute's task unit runs the suite every K tasks in lanes.
test_execute_checkpoint_rules() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" 'STUDIO_SUITE_EVERY' "the task unit reads the interval"
  assert_contains "$E" 'suite green T<n> <full sha>' "the ledger line a green suite records"
  assert_contains "$E" 'fix(suite): <summary>' "the checkpoint fixer's commit"
  assert_contains "$E" 'Stop: gate red — checkpoint after T<n> — <failing line>' "a red checkpoint's stop"
  assert_contains "$E" 'A checkpoint never re-opens it' "the task stays complete"
  assert_eq 1 "$(grep -cF 'fix\((T[0-9]+|final|gate|stop|review|suite|B[0-9]+)\)' "$E" | awk '{ print ($1 > 0) }')" "the final reviewer verifies checkpoint fixes"
  assert_contains "$E" "Exit codes keep §7's lane meaning[.]" "a checkpoint's exit codes are §7's"
  assert_contains "$E" 'a red finish gate or a red checkpoint (§8)' "§11 takes a red checkpoint too"
  assert_contains "$E" 'resumes the story: the next task, or a fresh finish' "§11: the runner resumes the story"
  assert_not_contains "$E" 'launches a fresh finish' "§11 does not always launch a fresh finish"
  assert_not_contains "$E" 'launches the fresh finish' "§11 does not always launch the fresh finish"
  RV="$REPO_ROOT/studios/game-dev/skills/review/SKILL.md"
  assert_eq 1 "$(grep -cF 'fix\((T[0-9]+|final|gate|stop|review|suite|B[0-9]+)\)' "$RV" | awk '{ print ($1 > 0) }')" "review's verify-prior-fixes pattern agrees with execute §5 step 2"
}

# section_count FILE HEADING_RE PATTERN — matches of PATTERN between the
# `## ` heading matching HEADING_RE and the next `## ` heading.
# #69 S5: every Stop names a human-owned category; the list in the execute
# skill equals the runner's STOP_HUMAN_CATS; the plan sweep rewrites stop-if-X.
test_stop_categories_contract() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"; L="$REPO_ROOT/studios/game-dev/bin/overnight-lanes.sh"
  _x="$(sed -n 's/^.*The categories, in this order: \(.*\)\.$/\1/p' "$E" | tr -d '`,')"
  _l="$(sed -n 's/^STOP_HUMAN_CATS="\(.*\)"$/\1/p' "$L")"
  assert_eq "taste scope perm env human" "$_x" "the execute skill lists the five categories in this order"
  assert_eq "$_l" "$_x" "its category list equals STOP_HUMAN_CATS in overnight-lanes.sh"
  assert_contains "$E" 'studio-state ledger "Stop: \[<category>\] <reason>"' "every stop names a category"
  assert_contains "$E" 'Relaxing, skipping or loosening a check is never the offered fix' "relaxing a check is never the fix"
  assert_contains "$E" '"flaky" are not stop reasons' "can't-find-the-cause is not a stop reason"
  assert_eq 4 "$(grep -c 'Stop: \[env\] <the printed message>' "$E")" "the engine hard stops (§7, §9, §11, §12) are env"
  assert_eq 0 "$(grep -c '"Stop: <the printed message>"' "$E")" "no uncategorised engine stop is left"
  assert_eq 1 "$(grep -cF 'fix\((T[0-9]+|final|gate|stop|review|suite|B[0-9]+)\)' "$E" | awk '{ print ($1 > 0) }')" "§5 verifies fix(stop) commits"
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  assert_contains "$PL" 'diagnose X; stop only if Y' "the plan sweep rewrites stop-if-X clauses"
}
# #69 S5: the debug-repair unit (§12).
test_execute_debug_repair() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" '^## 12. Debug repair (--debug-repair)$' "§12 exists"
  assert_contains "$E" '^- `--debug-repair`' "§1 lists --debug-repair"
  assert_contains "$E" 'STUDIO_REPAIR=stop:<label>' "the repair names the stopped task"
  assert_contains "$E" 'its latest `Stop:` line names no human-owned category' "§12's preconditions"
  assert_contains "$E" 'superpowers:systematic-debugging' "it diagnoses with systematic-debugging"
  assert_contains "$E" 'fix(stop): <summary>' "the repair commit"
  assert_contains "$E" 'Repair: stop — <root cause>; <fix>' "the ledger line the runner reads"
  assert_contains "$E" 'Stop: \[<category>\] debug repair — ' "no root cause: a categorised stop"
  assert_contains "$E" 'Stop: \[human\] debug repair — <precondition>' "a missed precondition"
  assert_contains "$E" 'match across processes but differ within one' "the determinism triage recipe"
  assert_eq 1 "$(section_count "$E" '^## 12[.] ' 'Never ships, never lands')" "§12 never ships"
  assert_contains "$E" '`land`, `sync`, `gate` or `debug`), committed as their red stop is' "§8 wrap-up names the debug repair's out-of-time stop"
  assert_eq 1 "$(section_count "$E" '^## 12[.] ' 'Stop: debug repair out of time — done …; left …')" "§12 says what a debug repair does at wrap-up"
}
section_count() {
  awk -v h="$2" -v p="$3" '/^## / { s = ($0 ~ h) } s && index($0, p) { n++ } END { print n + 0 }' "$1"
}

# Operator messages (#27, AC12): what a unit does with the runner's
# OPERATOR MESSAGES block, and where each unit kind records it.
test_execute_operator_messages() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" '^### Operator messages (overnight units)$' "the block exists"
  assert_contains "$E" 'Each message is an instruction from the user' "a message is the user's instruction"
  assert_contains "$E" "studio-state ledger 'Directive <id>: <text>'" "story scope: the single-quoted record"
  assert_contains "$E" "in this unit only. Do not record it." "unit scope: not recorded"
  assert_contains "$E" "studio-state ledger 'Directive <target> retired'" "retire scope: the record"
  assert_contains "$E" "the \*\*feature checkout's\*\* ledger" "recorded in the feature checkout's ledger"
  assert_contains "$E" 'never before the fast-forward' "single-plan: after (c), never before the fast-forward"
  assert_contains "$E" 'docs-sync commit (when there is one) and the `base origin/<Target>` line' "lane: after the docs sync and the base line"
  assert_contains "$E" 'after their \*\*Enter the feature checkout\*\* step' "§9 and §11: after entering"
  assert_contains "$E" 'A message that arrives earlier is remembered and recorded at that point' "an early message waits for the point"
  assert_contains "$E" "committed with the unit's next ledger commit" "commit with the next ledger commit"
  assert_contains "$E" 'a red stop pushes nothing' "push only what the unit pushes"
  assert_contains "$E" 'is committed in a `chore(studio): ledger` commit before the unit ends' "the closing ledger commit"
  assert_contains "$E" 'for what you build, record a `Stop: \[scope\] …` with the conflict instead' "the conflict rule: a scope stop"
  assert_eq 2 "$(section_count "$E" '^## 0[.] ' '(see §8, Operator messages)')" "§0 points at the block twice (lane base line, (c))"
  assert_eq 1 "$(section_count "$E" '^## 7[.] ' '(see §8, Operator messages)')" "§7 points at the block"
  assert_eq 1 "$(section_count "$E" '^## 9[.] ' '(see §8, Operator messages)')" "§9 points at the block"
  assert_eq 1 "$(section_count "$E" '^## 11[.] ' '(see §8, Operator messages)')" "§11 points at the block"
  assert_eq 1 "$(section_count "$E" '^## 12[.] ' '(see §8, Operator messages)')" "§12 points at the block"
  assert_eq 1 "$(section_count "$E" '^## 8[.] ' '### Operator messages (overnight units)')" "the block is under §8"
}

test_plan_brainstorm_lanes() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  BR="$REPO_ROOT/studios/game-dev/skills/brainstorm/SKILL.md"
  assert_contains "$PL" '^Story: <id>' "plan writes the Story: header for an id"
  assert_contains "$PL" 'Spec: <spec>:L<a>-<b>' "every task cites spec line ranges"
  assert_contains "$PL" '§<heading>' "a Spec: item may cite a heading as written, with its #s"
  assert_contains "$PL" 'Review: task|final' "every task carries a Review: tag"
  assert_contains "$PL" 'new seam, cross-system, gameplay feel, data or schema, or importer' "the risk rule for Review: task"
  assert_contains "$PL" '`<spec>:L<a>` — one line' "one-line items"
  assert_contains "$PL" 'run `studio-brief validate <plan path>`' "self-review validates the Spec: items"
  _v="$(grep -n -F -m1 -- 'studio-brief validate <plan path>' "$PL" | cut -d: -f1)"
  _s="$(grep -n -F -m1 -- 'studio-state set plan <plan path>' "$PL" | cut -d: -f1)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -n "$_v" ] && [ -n "$_s" ] && [ "$_v" -lt "$_s" ]; then _pass "validate runs before studio-state set plan"
  else _fail "validate runs before studio-state set plan ($_v, $_s)"; fi
  assert_contains "$PL" 'Decisions swept <id>' "the sweep is ledgered per story"
  assert_contains "$PL" 'Always add the section after Global Constraints when absent, writing `none` when it is empty.' "the plan always carries ## Decisions, none when empty"
  assert_contains "$PL" 'dash.md§## Feel targets' "the section example cites a real spec heading"
  assert_contains "$PL" 'pre-flight conflict scan' "the sweep runs SDD's conflict scan"
  assert_contains "$PL" 'does not print `/game-dev:execute` for a manifest story' "a manifest story never prints execute"
  assert_contains "$PL" 'studio-overnight next' "plan prints next's command"
  assert_contains "$BR" '^## Stories' "brainstorm's epic spec has a Stories section"
  assert_contains "$BR" '| Story | Acceptance criteria | Depends on |' "brainstorm writes the Stories table"
  assert_contains "$BR" 'comma-separated AC numbers or ranges' "the AC cell form (D24)"
  assert_contains "$BR" 'studio-overnight next' "brainstorm prints next's command"
}

# Final fix wave: the review skill's merge rule names main and the runner
# (AC22); deferred minors reach the story ledger studio-brief reads; a
# `Review: final` task can complete; §5's brief under a lane runs no tests.
test_final_wave_contracts() {
  R="$REPO_ROOT/studios/game-dev/skills/review/SKILL.md"
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$R" 'Never merge: no session merges anything in any run mode, nothing into `main` (the default branch); the runner lands' "review's never-merge names main and the runner (AC22)"
  assert_not_contains "$R" '^- Never merge, and never change' "review drops the bare never-merge"
  assert_contains "$E" 'studio-state ledger "T<n> minor (deferred): <one-liner>"' "§4a rule 1 ledgers each deferred minor to the story ledger"
  assert_contains "$E" '`studio-brief final` reads only the story ledger (the feature ledger' "§4a rule 1 says why: studio-brief final reads the story ledger"
  assert_contains "$E" 'A `Review: final` task is complete once its implementer.s tests pass' "§4a rule 6 completes a Review: final task"
  assert_contains "$E" 'its findings fold into the final review (§5)' "a Review: final task's findings fold into §5"
  assert_contains "$E" 'Under a lane, in place of that output, the brief says' "§5's brief replaces the step-1 output under a lane"
  assert_contains "$E" 'nothing is run to produce it' "§5's lane brief runs no tests"
}

# #35: execute's adopt rules (AC9, AC12, AC13, AC15, AC16, AC18-20, AC25).
test_execute_adopt() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$E" 'the paths a `Context:` header lists, each present in the run.s docs' "§0 docs sync takes the Context paths (AC18)"
  assert_contains "$E" 'ledger and any$' "and on the new-branch path"
  assert_contains "$E" '`Context:` paths from `\$STUDIO_DOCS_REV`' "the new-branch sync names the Context paths"
  assert_contains "$E" 'studio-state ledger "adopt-base <that sha>"' "a not-started adopted story records its base (AC9)"
  assert_contains "$E" 'run `studio-setup` from the worktree root' "setup on every entry (AC19)"
  assert_eq 1 "$([ "$(section_count "$E" '^## 0[.] ' 'run `studio-setup` from the worktree root')" -ge 2 ] && echo 1 || echo 0)" "lane and single-plan entries both run it"
  assert_contains "$E" 'Stop: worktree setup failed — exit <n> — log <path>' "a failed setup stops"
  assert_contains "$E" '`studio-adopt sync <id>`' "§0 syncs adopted stories (AC12)"
  assert_contains "$E" 'Stop: adopt sync — <its stderr line>' "a failed sync stops"
  assert_contains "$E" 'before \*Where to start\* reads `task`' "sync comes before Where to start"
  assert_contains "$E" 'T<n> complete <full sha>..<full sha>' "§6 writes full shas (AC25)"
  assert_not_contains "$E" 'short commit range' "the short form is gone"
  assert_contains "$E" '`studio-setup gate`' "gate_command at the finish (AC20)"
  assert_contains "$E" 'Stop: gate red — gate_command exit <n> — log <path>' "its red line"
  assert_contains "$E" '`check requested` without `check done`' "§8 check case (AC15)"
  _w="$(sed -n '/^## 8\. /,/^## 9\. /p' "$E")"
  _c="$(printf '%s\n' "$_w" | grep -n '`check requested` without `check done`' | head -n 1 | cut -d: -f1)"
  _t="$(printf '%s\n' "$_w" | grep -n '`task k/N` with k < N: one SDD task' | head -n 1 | cut -d: -f1)"
  assert_eq 1 "$([ -n "$_c" ] && [ -n "$_t" ] && [ "$_c" -lt "$_t" ] && echo 1 || echo 0)" "the check case comes before the task case"
  assert_contains "$E" 'studio-brief check <k>' "the check unit reads its brief (AC13)"
  assert_contains "$E" 'check Ruling: <decision> — <why> — <cost if wrong>' "check fixes are rulings"
  assert_contains "$E" 'check done <full sha>..<full sha>' "check done carries a full-sha range (pre-fix HEAD..last fix)"
  assert_contains "$E" 'check done none' "and none when no fix commit"
  assert_contains "$E" 'Stop: check — <reason>' "a check it cannot fix stops"
  assert_contains "$E" 'commits already on the branch for this task: <first>..<last> — check and finish them; do not start over' "the part-done brief line (AC16)"
  assert_contains "$E" 'range starts at `git rev-parse <first>^1`' "§6: a part-done task's range starts before its first commit (AC16)"
  assert_contains "$E" 'never an empty `X..X`' "§6: no empty range for a unit with no new commit"
  assert_eq 1 "$([ "$(sed -n '/^## 6\. /,/^## 7\. /p' "$E" | grep -c 'first>^1')" -ge 1 ] && echo 1 || echo 0)" "the rule sits in §6"
  assert_contains "$E" "the task's ledger range (§6: it starts at .<first>^1.)" "§0 points the sync report at the §6 range"
  assert_contains "$E" 'verify with the command that failed' "§11 (AC20)"
  assert_contains "$E" 'step 1 runs as under \*\*Integration\*\*' "direct mode runs the finish gate, gate_command included (AC20; unit-deadline D6)"
}

# #41: SDD scripts are found with sdd-script, never by searching or by an
# undefined "skill directory"; the no-search rule reaches execute and every agent.
test_sdd_script_references() {
  ex="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  assert_contains "$ex" 'sdd-run review-package <plan> <BASE> HEAD' "execute runs review-package with sdd-run"
  assert_contains "$ex" 'sdd-run review-package <plan> <merge-base> HEAD' "and the final review's package"
  assert_not_contains "$ex" 'bash "\$(sdd-script' "execute has no bash \$(sdd-script form (isolation refuses it)"
  assert_not_contains "$ex" "SDD's skill directory" "execute no longer says 'SDD's skill directory'"
  assert_not_contains "$ex" 'bash scripts/review-package' "execute has no bare scripts/review-package path"
  assert_contains "$ex" 'Never search for a tool or script' "execute carries the no-search rule"
  assert_contains "$ex" 'sdd-run \[--skill <skill>\] <name>' "execute maps a superpowers skill's scripts/<name> to sdd-run"
  assert_contains "$ex" '`sdd-run` not found: "reinstall omega-ai"' "execute: sdd-run not found means reinstall omega-ai"
  assert_contains "$ex" 'sdd-run task-brief <plan> <n>' "execute's task-brief call carries <plan> <n>"
  assert_contains "$ex" '`find .` or `git ls-files` inside the project' "execute: searching inside the project is fine"
  for f in "$REPO_ROOT"/studios/game-dev/agents/*.md; do
    assert_contains "$f" 'Never search for a tool or script' "$(basename "$f") carries the no-search rule"
    assert_contains "$f" '`find .` or `git ls-files` inside the project' "$(basename "$f") allows searching inside the project"
  done
}

# #66 R4 / AC6: implementer briefs get the gated task text; Godot scripts and imports go through studio-gate.
test_execute_task_brief_rewritten() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  # task-brief writes the task text to a file and prints only `wrote <file>: N lines`,
  # so the rewrite gates that file in place; a pipe would gate the status line.
  assert_contains "$E" '``sdd-run task-brief <plan> <n>``' "the task text comes from task-brief as its own call"
  assert_contains "$E" 'wrote <file>: <N> lines' "the skill names task-brief's output line"
  assert_contains "$E" '``studio-brief rewrite <file>``' "the brief file task-brief wrote is rewritten in place"
  assert_not_contains "$E" '| studio-brief rewrite' "task-brief's stdout is not piped into rewrite"
  assert_contains "$E" 'studio-gate godot -- <command>' "a Godot script or import runs through the gate"
  assert_contains "$E" 'an unwrapped script or import run' "the hook's third refusal is named"
}
# #14: a run in place on the default branch records the commit it started from.
test_execute_default_branch_records_base_commit() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  for lit in 'In place on the default branch' 'the noted branch is the default branch' \
             'capture the sha with `git rev-parse HEAD` before that commit' \
             'five separate calls, in order' \
             '`studio-state ledger "base-commit <that sha>"` with the sha written out' \
             '`- <date> base-commit <40 or 64 hex>`' 'one per run; the last one wins'; do
    assert_contains "$E" "$lit" "execute §0 (c) carries: $lit"
  done
  assert_eq 2 "$(section_count "$E" '^## 0[.] ' '`git branch --show-current` is the default branch')" \
    "the in-place condition gates both the record and the rebuild"
  assert_eq 0 "$(awk '/^\*\*Isolation\.\*\*/ { exit } /base-commit/ { n++ } END { print n + 0 }' "$E")" \
    "the lane and new-branch paths write no base-commit line"
}

test_execute_resume_rebuilds_base_commit() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  for lit in 'a run begun before the line existed' \
             '(`<a>` may be `<first>^1` or a short sha)' \
             'after `studio-adopt sync` reports' \
             '`studio-state ledger "base-commit <sha>"`, `git add .studio/ledger`, `git commit -m "chore(studio): ledger"`'; do
    assert_contains "$E" "$lit" "execute §0 (c) rebuild carries: $lit"
  done
  assert_eq ordered "$(awk -v a='`T<n> complete <a>..<b>` line: `git rev-parse "<a>"`' \
      -v b='in progress: <first>..<last>` line: `git rev-parse "<first>^1"`' -v c='else `git rev-parse HEAD`' '
    index($0, a) && !x { x = NR } index($0, b) && !y { y = NR } index($0, c) && !z { z = NR }
    END { print (x && y && z && x < y && y < z) ? "ordered" : "unordered" }' "$E")" \
    "the three rebuild fallbacks are present, in order"
}

test_execute_merge_base_uses_base_commit() {
  E="$REPO_ROOT/studios/game-dev/skills/execute/SKILL.md"
  for lit in '`<merge-base>` — the start of this run' \
             'the sha of the last `base-commit` line of the feature ledger' \
             'otherwise `git merge-base <base> HEAD`' 'git merge-base --is-ancestor <sha> HEAD' \
             'base-commit <sha> is not an ancestor of HEAD — fix the ledger line or restart' \
             'never review an empty range'; do
    assert_contains "$E" "$lit" "execute defines <merge-base>: $lit"
  done
  for _sec in '^## 4a[.] ' '^## 5[.] ' '^## 7[.] '; do
    assert_eq 0 "$(section_count "$E" "$_sec" 'git merge-base <base> HEAD')" "$_sec uses <merge-base>, not a raw merge-base"
  done
  assert_eq yes "$( [ "$(section_count "$E" '^## 4a[.] ' '`<merge-base>`')" -ge 1 ] \
    && [ "$(section_count "$E" '^## 5[.] ' '`<merge-base>`')" -ge 1 ] && echo yes)" "§4a and §5 name <merge-base>"
}

test_review_scope_uses_base_commit() {
  R="$REPO_ROOT/studios/game-dev/skills/review/SKILL.md"
  for lit in 'the sha of the last `base-commit` line of the feature ledger' \
             'base-commit <sha> is not an ancestor of HEAD — fix the ledger line or restart' \
             'report-only: no fix dispatch, no ledger line and no commit'; do
    assert_contains "$R" "$lit" "review carries: $lit"
  done
  assert_eq 1 "$(section_count "$R" '^## 0[.] ' '`<merge-base>` to `HEAD`')" "the whole-branch scope runs from <merge-base>"
  assert_eq 0 "$(section_count "$R" '^## 0[.] ' 'git merge-base <base> HEAD` to')" "the scope no longer starts at a raw merge-base"
  assert_contains "$R" '`<merge-base>` the scope.s start (§0)' "verify-prior-fixes starts at the scope's start"
}

# nr_scan ROOT... — every single-quoted string or /…/ literal under ROOT that mentions "base"
# and, tried as an ERE and as a BRE, matches a base-commit ledger line: "<file>: <pattern>".
# (No double-quoted strings: they are messages and sed scripts, never ledger patterns here, and
# an unbalanced "…" span or an `s|a|b|` script false-positives.) nr_allow drops the known
# non-readers that a regex reading of them happens to match.
# nr_allow LINE — 0 for a scan line that is not a ledger reader:
# - overnight-cleanup.sh's jq filter over gh's PR list (`.baseRefName`): a jq program, not a
#   grep pattern; read as an ERE its `|` alternation matches anything.
nr_allow() {
  case "$1" in
    ('studios/game-dev/bin/overnight-cleanup.sh: .[] | [(.number|tostring), .state, .headRefOid, (.mergeCommit.oid // "-"), .baseRefName, .url] | @tsv') return 0 ;;
  esac
  return 1
}
nr_scan() {
  find "$@" -type f 2>/dev/null | while IFS= read -r _nr_f; do
    { grep -o "'[^']*base[^']*'" "$_nr_f" | sed "s/^'//; s/'\$//"
      grep -o '/[^/]*base[^/]*/' "$_nr_f" | sed 's|^/||; s|/$||'
    } 2>/dev/null | while IFS= read -r _nr_re; do
      for _nr_l in "- 2026-10-21 base-commit 0123456789abcdef0123456789abcdef01234567" \
                   "base-commit 0123456789abcdef0123456789abcdef01234567"; do
        if printf '%s\n' "$_nr_l" | grep -qE -e "$_nr_re" 2>/dev/null \
           || printf '%s\n' "$_nr_l" | grep -q -e "$_nr_re" 2>/dev/null; then
          _nr_hit="$(printf '%s: %s' "${_nr_f#"$REPO_ROOT"/}" "$_nr_re")"
          nr_allow "$_nr_hit" || printf '%s\n' "$_nr_hit"; break
        fi
      done
    done
  done
}

# #14: no code reads a base or base-commit ledger line; a future reader must not match base loosely.
test_no_reader_matches_base_commit() {
  mkdir -p "$TMP/nr/bin"
  printf '%s\n' "grep -q '^- [0-9-]* base' \"\$lf\"" > "$TMP/nr/bin/loose"
  printf '%s\n' "grep -q '^- [0-9-]* base ' \"\$lf\"" > "$TMP/nr/bin/strict"
  _nr_ctl="$(nr_scan "$TMP/nr/bin")"
  assert_eq yes "$(case "$_nr_ctl" in (*loose*) echo yes ;; esac)" "the scan flags a loose base reader"
  assert_eq no "$(case "$_nr_ctl" in (*strict*) echo yes ;; (*) echo no ;; esac)" "and not a strict 'base ' reader"
  assert_eq yes "$( [ "$(grep -o "'[^']*base[^']*'" "$REPO_ROOT/studios/game-dev/bin/studio-state" | grep -c 'adopt-base')" -ge 1 ] && echo yes)" \
    "the extractor sees the real adopt-base reader (studio-state)"
  assert_eq "" "$(nr_scan "$REPO_ROOT"/studios/*/bin "$REPO_ROOT"/studios/*/hooks "$REPO_ROOT"/shared/*/bin \
    "$REPO_ROOT"/shared/*/hooks "$REPO_ROOT"/integrations/*/bin "$REPO_ROOT"/integrations/*/bridge)" \
    "no bin/ or hooks/ pattern matches a base-commit ledger line"
}
# #66 R4 / AC6: plans write only the gated forms; validate enforces it.
test_plan_gated_godot_forms() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  assert_contains "$PL" 'studio-gate godot -- <Godot command>' "plan names the gated form"
  assert_contains "$PL" 'bare Godot script/import run' "and the refused one"
  assert_contains "$PL" 'fails the plan on it' "§2 says validate enforces it"
  assert_contains "$PL" 'also fails on a bare Godot script/import run' "§6 says so too"
}
# #86: the plan-time probes rule opens §6.
test_plan_probe_rule() {
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  assert_contains "$PL" '^\*\*Plan-time probes\.\*\* When the plan defines a measurement of engine or' "the rule opens §6"
  assert_contains "$PL" 'later task pins numbers from it or branches on its' "its trigger"
  assert_contains "$PL" 'Run it in the planning checkout, through the gated forms' "planning checkout, gated forms"
  assert_contains "$PL" 'as a measured input: the command and its output' "measured-input block"
  assert_contains "$PL" 'Restore any tracked file the probe regenerates, or commit it as an input' "regenerated files"
  assert_contains "$PL" 'mismatch is a BLOCK' "execute re-measures"
  assert_contains "$PL" "port the engine's own algorithm" "port, don't fit"
  assert_contains "$PL" 'Godot MCP) stays a run task' "the headless exception"
  assert_contains "$PL" 'every plan-time probe has a measured-input block, or is a run task with every outcome stated' "the self-review check"
  _p="$(grep -n -F -m1 -- '**Plan-time probes.**' "$PL" | cut -d: -f1)"
  _h="$(grep -n -F -m1 -- '## 6. Self-review, then gate' "$PL" | cut -d: -f1)"
  _r="$(grep -n -F -m1 -- 'Run the writing-plans self-review' "$PL" | cut -d: -f1)"
  _a="$(grep -n -F -m1 -- 'Reply **approve**' "$PL" | cut -d: -f1)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -n "$_p" ] && [ -n "$_h" ] && [ -n "$_r" ] && [ -n "$_a" ] && [ "$_h" -lt "$_p" ] && [ "$_p" -lt "$_r" ] && [ "$_r" -lt "$_a" ]; then
    _pass "the probe rule sits under §6, before the self-review and the approval stop"
  else _fail "probe rule order ($_h < $_p < $_r < $_a)"; fi
  assert_eq 1 "$(grep -c '^## 7\. Sweep, for a manifest story' "$PL")" "§7 keeps its number"
}

test_plan_split_rules() {
  _has() { TESTS_RUN=$((TESTS_RUN + 1)); if grep -q -F -- "$2" "$1"; then _pass "$3"; else _fail "$3 (missing '$2')"; fi; }
  PL="$REPO_ROOT/studios/game-dev/skills/plan/SKILL.md"
  _has "$PL" 'After: T<a>[, T<b>…]' "After: line documented"
  _has "$PL" 'studio-brief tracks <plan>' "tracks command"
  _has "$PL" 'at least two tracks with at least 3 tasks each' "split threshold"
  _has "$PL" 'Reply **approve** (split), **approve one** (keep one story), or name the task to change.' "split stop reply"
  _has "$PL" '<id>-<k>' "sibling id"
  _has "$PL" '<Branch>-<k>' "sibling branch"
  _has "$PL" '<plan stem>-<k>.md' "sibling plan file"
  _has "$PL" 'A **feature AC** that tasks in two tracks both implement ties those tracks' "feature AC ties"
  _has "$PL" 'A **cross-cutting AC**' "cross-cutting AC"
  _has "$PL" 'docs(plans): approve <topic> (split <S>)' "split commit subject"
  _has "$PL" 'becomes a manifest Depends on' "later dependency becomes Depends on"
  _has "$PL" 'now depends on the original and every sibling' "later row depends on the original and every sibling"
  _has "$PL" 'a task shown as `files: -` must get its `Files:` line before a split is proposed' "a files: - task gets its Files: line first"
  _has "$PL" 'After a split, §7 items 1-3 are done' "after a split the planner goes to §7 item 4"
  _has "$PL" 'when folding leaves one track' "no split when folding leaves one track"
  _has "$PL" 'when acceptance criterion ties fold everything into one track' "no split when AC ties fold everything"
  _c="$(grep -n -F -m1 -- '**Conflict scan first.**' "$PL" | cut -d: -f1)"
  _t2="$(grep -n -F -m1 -- 'studio-brief tracks <plan>' "$PL" | cut -d: -f1)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -n "$_c" ] && [ -n "$_t2" ] && [ "$_c" -lt "$_t2" ]; then
    _pass "the conflict scan precedes studio-brief tracks"
  else _fail "conflict scan order ($_c < $_t2)"; fi
}

run_tests test_plugin_manifests test_skill_frontmatter test_agent_frontmatter \
  test_external_references_declared test_required_plugins_enabled test_bin_syntax \
  test_role_agents_exist test_stage_skill_contracts test_plan_skill_contract \
  test_brainstorm_skill_contract test_plan_spike_contract \
  test_studio_skill_contract test_game_dev_agent_roster test_stage_skills_dispatch_agents \
  test_stage_chain test_execute_contract test_agent_contracts test_feature_checkout_copies test_next_lines \
  test_review_contract test_on_demand_skills_keep_stage test_playtest_contract test_retro_contract \
  test_skill_review_playtest_ask_candidates test_skill_retro_resolves_story \
  test_no_ship_references test_superpowers_requires_referenced test_no_last_playtest_callers \
  test_execute_one_contract test_skill_execute_block_outcome test_router_overnight_lock test_execute_lanes test_execute_lane_gate_foreground test_execute_suite_cap_stop test_skill_windowed_gate test_execute_command_caps_text test_docs_59_wording test_agent_gameplay_programmer_file_runs test_short_lane_unit_rule_text test_execute_land_and_progress test_execute_gate_repair test_execute_operator_messages test_execute_adopt test_final_wave_contracts \
  test_plan_brainstorm_lanes test_execute_sync_repair_form test_execute_peers_brief_rule test_plan_brainstorm_slug_form test_plan_brainstorm_check_id \
  test_sdd_script_references test_execute_checkpoint_rules test_stop_categories_contract test_execute_debug_repair test_execute_task_brief_rewritten test_plan_gated_godot_forms test_plan_probe_rule test_plan_split_rules \
  test_execute_default_branch_records_base_commit test_execute_resume_rebuilds_base_commit test_execute_merge_base_uses_base_commit test_review_scope_uses_base_commit test_no_reader_matches_base_commit
