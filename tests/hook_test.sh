#!/bin/sh
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"

STUDIO_DIR="$REPO_ROOT/studios/game-dev"
HOOK="$STUDIO_DIR/hooks/session-start.sh"
GUARD="$STUDIO_DIR/hooks/guard-state.sh"
STAGE_GUARD="$STUDIO_DIR/hooks/stage-guard.sh"
INBOX="$STUDIO_DIR/hooks/operator-inbox.sh"
# ---- #27: the operator-inbox hook ----
SS_START='{"session_id":"s","hook_event_name":"SessionStart","source":"startup"}'
SS_COMPACT='{"session_id":"s","hook_event_name":"SessionStart","source":"compact"}'
SS_CLEAR='{"session_id":"s","hook_event_name":"SessionStart","source":"clear"}'
PTU='{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"ls"},"tool_response":{"stdout":""}}'
PTU_SUB='{"session_id":"s","agent_id":"a1","agent_type":"general-purpose","hook_event_name":"PostToolUse","tool_name":"Bash"}'
# ib_fresh single|manifest — a fresh run dir IR. manifest adds rows.tsv with
# story S1. IS is the story's inbox (inbox/- or inbox/S1).
ib_fresh() {
  IR="$TMP/overnight-ib-$1"; rm -rf "$IR"; mkdir -p "$IR"
  if [ "$1" = manifest ]; then printf 'S1\tS1-b\tS1\t-\t-\t\n' > "$IR/rows.tsv"; IS="$IR/inbox/S1"
  else IS="$IR/inbox/-"; fi
  mkdir -p "$IS"
}
# put_msg DIR ID SCOPE TEXT [TARGET] — a message file, as `say` writes it.
put_msg() {
  printf 'id: %s\nscope: %s\ntarget: %s\nstory: -\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\n%s\n' \
    "$2" "$3" "${5:--}" "$4" > "$1/$2.msg"
}
# inbox_run STORY|none JSON [OUT] — the hook as a unit's session runs it:
# tag ${TG:-tagA}, run dir IR, STUDIO_STORY unless none. IB_ST; output in OUT
# (default $TMP/ib.out).
inbox_run() {
  IB_ST=0
  ( unset STUDIO_STORY
    [ "$1" = none ] || { STUDIO_STORY="$1"; export STUDIO_STORY; }
    STUDIO_UNIT_TAG="${TG:-tagA}"; STUDIO_RUN_DIR="$IR"; export STUDIO_UNIT_TAG STUDIO_RUN_DIR
    printf '%s' "$2" | sh "$INBOX" ) > "${3:-$TMP/ib.out}" 2> "$TMP/ib.err" || IB_ST=$?
}
# delivered N — the count of message_delivered events in IR.
delivered() {
  [ -f "$IR/events.jsonl" ] || { echo 0; return 0; }
  grep -c '"event":"message_delivered"' "$IR/events.jsonl" || true
}
AUTOPILOT_GUARD="$STUDIO_DIR/hooks/autopilot-guard.sh"
GODOT_GUARD="$STUDIO_DIR/hooks/godot-guard.sh"
# The shared #42 fixtures (P, wt, plan_in_p) set TMP and its cleanup trap.
. "$REPO_ROOT/tests/state_fixtures.sh"

# run_hook DIR — run the hook as Claude Code would: cwd is the project, the
# plugin root is passed in the environment. Output lands in $TMP/hook.out.
run_hook() {
  ( cd "$1" && CLAUDE_PLUGIN_ROOT="$STUDIO_DIR" sh "$HOOK" ) > "$TMP/hook.out" 2>"$TMP/hook.err"
}

# context FILE — the additionalContext string, unescaped, via jq when present;
# otherwise the raw JSON (still greppable for escaped fragments).
context() {
  if command -v jq >/dev/null 2>&1; then
    jq -r '.hookSpecificOutput.additionalContext' "$1"
  else
    cat "$1"
  fi
}

# typed_line STAGE — a transcript line for a typed /game-dev:STAGE, as
# Claude Code writes the command's envelope.
typed_line() {
  printf '{"type":"user","message":{"role":"user","content":"<command-message>game-dev:%s</command-message>\\n<command-name>/game-dev:%s</command-name>"}}\n' "$1" "$1"
}

# skill_line STAGE — a transcript line for a Skill tool call of game-dev:STAGE
# (the router invoking a stage).
skill_line() {
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Skill","input":{"skill":"game-dev:%s"}}]}}\n' "$1"
}

# guard_input FILE — run the stage guard with FILE as its stdin, as Claude
# Code would. Asserts exit 0; stdout lands in $TMP/guard.out.
guard_input() {
  _gst=0
  CLAUDE_PLUGIN_ROOT="$STUDIO_DIR" sh "$STAGE_GUARD" < "$1" > "$TMP/guard.out" 2> "$TMP/guard.err" || _gst=$?
  assert_eq "0" "$_gst" "the stage guard exits 0"
}

# run_guard PROMPT TRANSCRIPT — a UserPromptSubmit input whose prompt is
# PROMPT (JSON string content, so '\n' stays an escape) and whose
# transcript_path is TRANSCRIPT, fed to the guard.
run_guard() {
  printf '{"session_id":"s-1","transcript_path":"%s","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"%s"}\n' \
    "$2" "$TMP" "$1" > "$TMP/guard.in"
  guard_input "$TMP/guard.in"
}

# warning PRIOR TYPED — the exact systemMessage text (spec §3).
warning() {
  printf 'game-dev: this session already ran /game-dev:%s — its context is carried into %s. Run /clear, then /game-dev:%s.' \
    "$1" "$2" "$2"
}

# assert_warns PRIOR TYPED MSG — stdout is one JSON object whose only key is
# systemMessage, carrying the warning text.
assert_warns() {
  assert_eq "1" "$(wc -l < "$TMP/guard.out" | tr -d ' ')" "$3 (one line)"
  if command -v jq >/dev/null 2>&1; then
    assert_eq "$(warning "$1" "$2")" "$(jq -r .systemMessage "$TMP/guard.out")" "$3"
    assert_eq "systemMessage" "$(jq -r 'keys | join(",")' "$TMP/guard.out")" "$3 (systemMessage is the only key)"
  else
    assert_eq "{\"systemMessage\":\"$(warning "$1" "$2")\"}" "$(cat "$TMP/guard.out")" "$3"
  fi
}

# assert_silent MSG — the guard printed nothing at all.
assert_silent() {
  assert_eq "" "$(cat "$TMP/guard.out")" "$1"
}

test_hook_files() {
  assert_file "$STUDIO_DIR/hooks/hooks.json" "hooks.json exists"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" '"SessionStart"' "hooks.json registers SessionStart"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'startup|clear|compact' "hooks.json matches startup, clear and compact"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/session-start.sh' \
    "hooks.json runs session-start.sh from the plugin root"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "hooks.json is valid JSON" -- jq -e . "$STUDIO_DIR/hooks/hooks.json"
    assert_eq 'startup|compact' "$(jq -r '.hooks.SessionStart[] | select(.hooks[0].command | contains("hooks/peer-runs.sh")) | .matcher' "$STUDIO_DIR/hooks/hooks.json")" \
      "the peer-runs entry matches startup and compact"
  fi
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/peer-runs.sh' "hooks.json runs peer-runs.sh from the plugin root"
  assert_eq 1 "$(grep -c 'hooks/peer-runs.sh' "$STUDIO_DIR/hooks/hooks.json")" "peer-runs.sh is registered once"
  assert_file "$STUDIO_DIR/hooks/bootstrap.md" "bootstrap.md exists"
  assert_contains "$STUDIO_DIR/hooks/bootstrap.md" "stage skills own the workflow" "bootstrap carries the precedence rule"
  assert_contains "$STUDIO_DIR/hooks/bootstrap.md" 'invoke `game-dev:brainstorm` instead' \
    "bootstrap redirects superpowers' brainstorming"
  assert_contains "$STUDIO_DIR/hooks/bootstrap.md" 'in the main session in `--inline` mode' \
    "bootstrap says where godot-prompter skills run in inline mode"
  assert_contains "$STUDIO_DIR/hooks/bootstrap.md" "/game-dev:studio" "bootstrap lists the router"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" '"PreToolUse"' "hooks.json registers PreToolUse"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'Edit|Write|MultiEdit' "the guard matches the file-writing tools"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/guard-state.sh' \
    "hooks.json runs guard-state.sh from the plugin root"
  B="$STUDIO_DIR/hooks/bootstrap.md"
  assert_contains "$B" '/game-dev:review \[scope\]' "bootstrap lists the on-demand review"
  assert_contains "$B" '/game-dev:playtest <what failed>' "bootstrap lists the on-demand playtest"
  assert_contains "$B" '/game-dev:retro' "bootstrap lists the on-demand retro"
  assert_contains "$B" 'idle → brainstorm → plan → execute → idle' "bootstrap states the three-stage chain"
  assert_contains "$B" 'Run each stage in a fresh session: `/clear`' "bootstrap says to /clear between stages"
  assert_contains "$B" 'omega modes' "bootstrap says /clear ends the session's omega modes"
  assert_not_contains "$B" 'game-dev:''ship' "bootstrap names no deleted command"
}

test_hook_output_shape() {
  mkdir -p "$TMP/plain"
  assert_status 0 "hook exits 0 in a directory with no state" -- \
    sh -c "cd '$TMP/plain' && CLAUDE_PLUGIN_ROOT='$STUDIO_DIR' sh '$HOOK' >/dev/null"
  run_hook "$TMP/plain"
  assert_contains "$TMP/hook.out" '"hookEventName":"SessionStart"' "output names the SessionStart event"
  assert_contains "$TMP/hook.out" '"additionalContext":"' "output carries additionalContext"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "output is valid JSON" -- jq -e . "$TMP/hook.out"
  fi
  assert_eq "1" "$(wc -l < "$TMP/hook.out" | tr -d ' ')" "output is a single line"
}

test_hook_defaults_from_studio_json() {
  mkdir -p "$TMP/defaults"
  run_hook "$TMP/defaults"
  context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "game-dev" "context names the studio"
  assert_contains "$TMP/ctx.txt" "Godot 4.x · 2D · GDScript · GUT" "identity line uses the studio defaults"
  assert_contains "$TMP/ctx.txt" "stage skills own the workflow" "context carries the precedence rule"
  assert_contains "$TMP/ctx.txt" "/game-dev:brainstorm" "context lists the stages"
  assert_contains "$TMP/ctx.txt" "studio-state get stage" "context carries the state instruction"
}

test_hook_reads_project_config() {
  mkdir -p "$TMP/proj/.studio"
  printf '{ "engine": "godot4", "dimension": "3d", "language": "csharp", "tests": "gdunit4" }\n' \
    > "$TMP/proj/.studio/config.json"
  run_hook "$TMP/proj"
  context "$TMP/hook.out" > "$TMP/ctx2.txt"
  assert_contains "$TMP/ctx2.txt" "Godot 4.x · 3D · C# · gdUnit4" "identity line reads .studio/config.json"
}

test_hook_partial_config_falls_back() {
  mkdir -p "$TMP/partial/.studio"
  printf '{ "dimension": "3d" }\n' > "$TMP/partial/.studio/config.json"
  run_hook "$TMP/partial"
  context "$TMP/hook.out" > "$TMP/ctx3.txt"
  assert_contains "$TMP/ctx3.txt" "Godot 4.x · 3D · GDScript · GUT" "missing keys fall back to studio defaults"
}

test_hook_escapes_json() {
  # A quote and a backslash in the bootstrap must survive as valid JSON.
  mkdir -p "$TMP/esc"
  run_hook "$TMP/esc"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "quotes in the bootstrap are escaped" -- jq -e . "$TMP/hook.out"
    context "$TMP/hook.out" > "$TMP/ctx4.txt"
    assert_contains "$TMP/ctx4.txt" 'says "invoke brainstorming"' "double quotes round-trip"
  else
    assert_contains "$TMP/hook.out" 'says \\"invoke brainstorming\\"' "double quotes are escaped"
  fi
}

# A config value is data, not a pattern: '/' and '&' are sed substitution
# metacharacters, and a value carrying them used to break the fill so the hook
# emitted an empty context with exit 0 — dropping the whole bootstrap.
test_hook_fills_config_value_with_metacharacters() {
  mkdir -p "$TMP/meta/.studio"
  printf '{ "engine": "godot4/mono&x" }\n' > "$TMP/meta/.studio/config.json"
  run_hook "$TMP/meta"
  context "$TMP/hook.out" > "$TMP/ctx5.txt"
  assert_contains "$TMP/ctx5.txt" "godot4/mono&x · 2D · GDScript · GUT" \
    "a value with sed metacharacters is filled in literally"
  assert_contains "$TMP/ctx5.txt" "stage skills own the workflow" "the rest of the bootstrap survives"
  assert_contains "$TMP/ctx5.txt" "studio-state get stage" "the state instruction survives"
  assert_not_contains "$TMP/hook.out" '"additionalContext":""' "the context is not emptied"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "output is still valid JSON" -- jq -e . "$TMP/hook.out"
  fi
}

# "STATE.md is written only through studio-state" was a sentence in a skill;
# the harness enforces it now.
test_guard_state_blocks_direct_writes() {
  status=0
  printf '{"tool_name":"Edit","tool_input":{"file_path":"/p/game/.studio/STATE.md","old_string":"a","new_string":"b"}}' \
    | sh "$GUARD" > /dev/null 2> "$TMP/guard.err" || status=$?
  assert_eq "2" "$status" "guard blocks an Edit of .studio/STATE.md"
  assert_contains "$TMP/guard.err" "use studio-state" "guard says what to use instead"
  status=0
  printf '{"tool_name":"Write","tool_input":{"file_path":"/p/game/.studio/ledger/dash.md","content":"x"}}' \
    | sh "$GUARD" > /dev/null 2>&1 || status=$?
  assert_eq "2" "$status" "guard blocks a Write of a feature ledger"
  status=0
  printf '{"tool_name":"Write","tool_input":{"file_path":".studio/STATE.md","content":"x"}}' \
    | sh "$GUARD" > /dev/null 2>&1 || status=$?
  assert_eq "2" "$status" "guard blocks a relative path too"
  status=0
  printf '{"tool_name":"Write","tool_input":{"file_path":"/p/game/.studio/config.json","content":"x"}}' \
    | sh "$GUARD" > /dev/null 2>&1 || status=$?
  assert_eq "0" "$status" "guard lets config.json through"
  status=0
  printf '{"tool_name":"Edit","tool_input":{"file_path":"/p/game/src/player.gd"}}' | sh "$GUARD" >/dev/null 2>&1 || status=$?
  assert_eq "0" "$status" "guard lets ordinary files through"
  status=0
  printf '' | sh "$GUARD" >/dev/null 2>&1 || status=$?
  assert_eq "0" "$status" "guard exits 0 on empty input"
  printf '{"tool_input":{"file_path":"/p/.studio/stories/KAN-1.md"}}' | sh "$GUARD" 2> "$TMP/err"; st=$?
  assert_eq 2 "$st" "guard-state blocks a story state file"
}

# A wrong CLAUDE_PLUGIN_ROOT used to emit an empty context with exit 0, so the
# studio was silently not loaded.
test_hook_fails_without_bootstrap() {
  mkdir -p "$TMP/noboot-root/hooks" "$TMP/noboot"
  cp "$STUDIO_DIR/studio.json" "$TMP/noboot-root/"
  status=0
  ( cd "$TMP/noboot" && CLAUDE_PLUGIN_ROOT="$TMP/noboot-root" sh "$HOOK" ) > "$TMP/noboot.out" 2> "$TMP/noboot.err" || status=$?
  assert_eq "1" "$status" "hook exits 1 when bootstrap.md is missing"
  assert_contains "$TMP/noboot.err" "bootstrap.md" "hook names the missing file"
  assert_not_contains "$TMP/noboot.out" "additionalContext" "hook emits no empty context"
}

test_hook_strips_control_characters() {
  mkdir -p "$TMP/ctl/.studio"
  printf '{ "engine": "god\fot4" }\n' > "$TMP/ctl/.studio/config.json"
  run_hook "$TMP/ctl"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "a control character in config.json still yields valid JSON" -- jq -e . "$TMP/hook.out"
  fi
  assert_not_contains "$TMP/hook.out" '"additionalContext":""' "the context is not emptied"
  context "$TMP/hook.out" > "$TMP/ctx7.txt"
  assert_contains "$TMP/ctx7.txt" "godot4 · 2D" "the control character is dropped from the value"
}

test_hook_reports_stage() {
  mkdir -p "$TMP/staged"
  ( cd "$TMP/staged" && sh "$STUDIO_DIR/bin/studio-state" init >/dev/null && sh "$STUDIO_DIR/bin/studio-state" set stage plan )
  run_hook "$TMP/staged"
  context "$TMP/hook.out" > "$TMP/ctx8.txt"
  assert_contains "$TMP/ctx8.txt" "Studio state: stage plan" "context reports the current stage"
  mkdir -p "$TMP/unstaged"
  run_hook "$TMP/unstaged"
  context "$TMP/hook.out" > "$TMP/ctx9.txt"
  assert_not_contains "$TMP/ctx9.txt" "Studio state:" "no stage line without state"
  assert_eq "" "$(cat "$TMP/hook.err")" "the hook is silent on stderr without state"
}

# A stage value the old eight-stage pipeline wrote reads as idle, the way the
# router reports it.
test_hook_reports_old_stage() {
  mkdir -p "$TMP/oldstage/.studio/ledger"
  printf '# Studio State\n\nstage: retro\nspec: -\nplan: -\ntask: -\nlast_playtest: -\nmilestone: prototype\n\n## Ledger\n\n' \
    > "$TMP/oldstage/.studio/STATE.md"
  run_hook "$TMP/oldstage"
  context "$TMP/hook.out" > "$TMP/ctx10.txt"
  assert_contains "$TMP/ctx10.txt" "Studio state: stage idle (was retro, old pipeline)" "an old stage reads as idle"
  assert_eq "" "$(cat "$TMP/hook.err")" "the hook is silent on stderr for an old stage"
}

test_stage_guard_registered() {
  assert_contains "$STUDIO_DIR/hooks/hooks.json" '"UserPromptSubmit"' "hooks.json registers UserPromptSubmit"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/stage-guard.sh' \
    "hooks.json runs stage-guard.sh from the plugin root"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "hooks.json is still valid JSON" -- jq -e . "$STUDIO_DIR/hooks/hooks.json"
  fi
  assert_file "$STAGE_GUARD" "stage-guard.sh exists"
  assert_contains "$STAGE_GUARD" "trap 'exit 0' EXIT" "the guard turns every exit into exit 0"
  assert_not_contains "$STAGE_GUARD" '^[[:space:]]*set -[a-z]*u' "the guard never sets -u"
}

test_stage_guard_first_stage_silent() {
  : > "$TMP/t-empty.jsonl"
  run_guard "/game-dev:plan" "$TMP/t-empty.jsonl"
  assert_silent "a first stage in a session prints nothing"
}

test_stage_guard_warns_after_other_stage() {
  typed_line plan > "$TMP/t-plan.jsonl"
  run_guard "/game-dev:execute" "$TMP/t-plan.jsonl"
  assert_warns plan execute "execute typed after a typed plan warns"
  skill_line plan > "$TMP/t-plan-skill.jsonl"
  run_guard "/game-dev:execute" "$TMP/t-plan-skill.jsonl"
  assert_warns plan execute "execute typed after a Skill-tool plan warns"
}

test_stage_guard_raw_prompt_shape() {
  typed_line plan > "$TMP/t-plan.jsonl"
  run_guard "/game-dev:execute --inline" "$TMP/t-plan.jsonl"
  assert_warns plan execute "a stage command with arguments warns"
  run_guard "   /game-dev:execute" "$TMP/t-plan.jsonl"
  assert_warns plan execute "leading spaces are ignored"
  run_guard "please run /game-dev:execute" "$TMP/t-plan.jsonl"
  assert_silent "a command after other text is not a typed stage"
  run_guard "/game-dev:executes" "$TMP/t-plan.jsonl"
  assert_silent "a longer name is not a stage"
}

test_stage_guard_envelope_prompt() {
  typed_line plan > "$TMP/t-plan.jsonl"
  run_guard '<command-message>game-dev:execute</command-message>\n<command-name>/game-dev:execute</command-name>' \
    "$TMP/t-plan.jsonl"
  assert_warns plan execute "the envelope shape warns the same way"
}

test_stage_guard_names_latest_prior_stage() {
  { typed_line brainstorm; typed_line plan; } > "$TMP/t-bp.jsonl"
  run_guard "/game-dev:execute" "$TMP/t-bp.jsonl"
  assert_warns plan execute "the most recent different stage is named"
}

test_stage_guard_same_stage_silent() {
  typed_line execute > "$TMP/t-exec.jsonl"
  run_guard "/game-dev:execute" "$TMP/t-exec.jsonl"
  assert_silent "the same stage again prints nothing"
}

test_stage_guard_ignores_mentions() {
  {
    printf '{"type":"user","message":{"content":"- `/game-dev:plan` — role- and verify-tagged tasks, producer scope cut, approval gate.\\n- `/game-dev:execute` — fresh role agent per task"}}\n'
    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Spec approved; the next command is `/game-dev:plan`. A pasted <command-message>game-dev:plan</command-message> is prose too."}]}}\n'
  } > "$TMP/t-prose.jsonl"
  run_guard "/game-dev:execute" "$TMP/t-prose.jsonl"
  assert_silent "prose mentions of a stage command do not count"
}

test_stage_guard_ordinary_prompt_silent() {
  typed_line execute > "$TMP/t-exec.jsonl"
  run_guard "keep going" "$TMP/t-exec.jsonl"
  assert_silent "an ordinary prompt prints nothing"
  run_guard "/game-dev:review" "$TMP/t-exec.jsonl"
  assert_silent "an on-demand command prints nothing"
  run_guard "/game-dev:studio" "$TMP/t-exec.jsonl"
  assert_silent "the router prints nothing"
}

test_stage_guard_scheduled_task_silent() {
  typed_line plan > "$TMP/t-plan.jsonl"
  printf '{"session_id":"s-1","transcript_path":"%s","hook_event_name":"UserPromptSubmit","prompt":"/game-dev:execute","source":"<scheduled-task name=\\"nightly\\">"}\n' \
    "$TMP/t-plan.jsonl" > "$TMP/guard-sched.in"
  guard_input "$TMP/guard-sched.in"
  assert_silent "a scheduled task is never warned"
}

test_stage_guard_no_transcript_silent() {
  printf '{"session_id":"s-1","hook_event_name":"UserPromptSubmit","prompt":"/game-dev:execute"}\n' > "$TMP/g-nokey.in"
  guard_input "$TMP/g-nokey.in"
  assert_silent "no transcript_path key prints nothing"
  run_guard "/game-dev:execute" "$TMP/no-such-transcript.jsonl"
  assert_silent "a missing transcript file prints nothing"
  : > "$TMP/g-empty.in"
  guard_input "$TMP/g-empty.in"
  assert_silent "an empty input prints nothing"
  printf 'not json /game-dev:execute\n' > "$TMP/g-text.in"
  guard_input "$TMP/g-text.in"
  assert_silent "a non-JSON input prints nothing"
}

# Review focus 3: a pretty-printed input (spaces after the colons, one key
# per line) whose transcript path holds a space still warns.
test_stage_guard_spaced_input() {
  mkdir -p "$TMP/a dir"
  typed_line plan > "$TMP/a dir/t.jsonl"
  printf '{\n  "session_id": "s-1",\n  "transcript_path": "%s",\n  "hook_event_name": "UserPromptSubmit",\n  "prompt": "/game-dev:execute"\n}\n' \
    "$TMP/a dir/t.jsonl" > "$TMP/g-pretty.in"
  guard_input "$TMP/g-pretty.in"
  assert_warns plan execute "a pretty-printed input with a spaced transcript path warns"
}

test_inbox_hook_registered() {
  J="$STUDIO_DIR/hooks/hooks.json"
  assert_contains "$J" '"matcher": "startup|compact"' "a SessionStart entry for startup and compact"
  assert_contains "$J" '"PostToolUse"' "a PostToolUse entry"
  assert_contains "$J" '"matcher": "\*"' "PostToolUse matches every tool"
  assert_eq 2 "$(grep -c 'hooks/operator-inbox.sh' "$J")" "operator-inbox.sh is registered twice"
  if command -v jq >/dev/null 2>&1; then
    assert_eq "startup|compact" "$(jq -r '.hooks.SessionStart[] | select(.hooks[0].command | test("operator-inbox")) | .matcher' "$J")" "SessionStart: startup|compact"
    assert_eq "*" "$(jq -r '.hooks.PostToolUse[] | select(.hooks[0].command | test("operator-inbox")) | .matcher' "$J")" "PostToolUse: *"
  fi
}
test_inbox_hook_silent_outside_units() {
  for e in none tag dir; do
    ( unset STUDIO_UNIT_TAG STUDIO_RUN_DIR
      case "$e" in tag) STUDIO_UNIT_TAG=t; export STUDIO_UNIT_TAG ;; dir) STUDIO_RUN_DIR="$TMP"; export STUDIO_RUN_DIR ;; esac
      printf '{"hook_event_name":"PostToolUse"}' | sh "$INBOX" ) > "$TMP/ib.out" 2>&1; st=$?
    assert_eq 0 "$st" "exit 0 without both variables ($e)"
    assert_eq "" "$(cat "$TMP/ib.out")" "prints nothing without both variables ($e)"
  done
  # Reads no stdin: a writer that holds the pipe open for 3 s must not delay it.
  rm -f "$TMP/ib.fifo"; mkfifo "$TMP/ib.fifo"
  ( exec 3> "$TMP/ib.fifo"; exec sleep 3 ) & _w=$!
  t0="$(date +%s)"
  ( unset STUDIO_UNIT_TAG STUDIO_RUN_DIR; sh "$INBOX" < "$TMP/ib.fifo" ) > "$TMP/ib.out" 2>&1
  t1="$(date +%s)"; kill "$_w" 2>/dev/null; wait "$_w" 2>/dev/null
  assert_eq 1 "$([ $((t1 - t0)) -le 1 ] && echo 1 || echo 0)" "exits without reading stdin"
}

# ptu_in TOOL INPUT_JSON — a PreToolUse input for TOOL whose tool_input is
# INPUT_JSON, as Claude Code sends it.
ptu_in() {
  printf '{"session_id":"s-1","transcript_path":"%s/t.jsonl","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":%s}\n' \
    "$TMP" "$TMP" "$1" "$2"
}

# autopilot VALUE TOOL INPUT_JSON — run the autopilot guard with
# OMEGA_AUTOPILOT=VALUE ("-" unsets it). Asserts exit 0; stdout lands in
# $TMP/ap.out.
autopilot() {
  ptu_in "$2" "$3" > "$TMP/ap.in"
  _ast=0
  if [ "$1" = - ]; then
    env -u OMEGA_AUTOPILOT CLAUDE_PLUGIN_ROOT="$STUDIO_DIR" sh "$AUTOPILOT_GUARD" \
      < "$TMP/ap.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _ast=$?
  else
    OMEGA_AUTOPILOT="$1" CLAUDE_PLUGIN_ROOT="$STUDIO_DIR" sh "$AUTOPILOT_GUARD" \
      < "$TMP/ap.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _ast=$?
  fi
  assert_eq "0" "$_ast" "the autopilot guard exits 0"
}

# assert_denied MSG — stdout is one PreToolUse deny decision.
assert_denied() {
  if command -v jq >/dev/null 2>&1; then
    assert_eq "deny" "$(jq -r '.hookSpecificOutput.permissionDecision' "$TMP/ap.out" 2>/dev/null)" "$1"
    assert_eq "PreToolUse" "$(jq -r '.hookSpecificOutput.hookEventName' "$TMP/ap.out" 2>/dev/null)" "$1 (event name)"
  else
    assert_contains "$TMP/ap.out" '"permissionDecision":"deny"' "$1"
  fi
}

# assert_allowed MSG — the autopilot guard printed nothing at all.
assert_allowed() {
  assert_eq "" "$(cat "$TMP/ap.out")" "$1"
}

test_autopilot_guard_registered() {
  assert_file "$AUTOPILOT_GUARD" "autopilot-guard.sh exists"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/autopilot-guard.sh' \
    "hooks.json runs autopilot-guard.sh from the plugin root"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'Agent|Task|Bash|Monitor' \
    "the autopilot guard matches Agent, Task, Bash and Monitor"
  if command -v jq >/dev/null 2>&1; then
    assert_status 0 "hooks.json is valid JSON with the autopilot guard" -- jq -e . "$STUDIO_DIR/hooks/hooks.json"
  fi
}

# A headless -p unit ends when its turn ends, and print mode kills every
# background task 600 s later (phoenix mob-composer-parity, units 4 and 6,
# 2026-10-03). Under OMEGA_AUTOPILOT=1 nothing may run in the background.
test_autopilot_guard_denies_background_agent() {
  autopilot 1 Agent '{"description":"T4","subagent_type":"game-dev:gameplay-programmer","prompt":"do T4"}'
  assert_denied "an Agent call with no run_in_background (the async default) is denied"
  assert_contains "$TMP/ap.out" 'run_in_background: false' "the Agent reason says how to re-dispatch"
  autopilot 1 Agent '{"description":"T4","prompt":"do T4","run_in_background":true}'
  assert_denied "an Agent call with run_in_background true is denied"
  autopilot 1 Task '{"description":"T4","prompt":"do T4","run_in_background":true}'
  assert_denied "the older Task name with run_in_background true is denied"
  autopilot 1 Task '{"description":"T4","prompt":"do T4"}'
  assert_allowed "the older Task name with no field (a foreground default) is allowed"
}

test_autopilot_guard_allows_foreground_agent() {
  autopilot 1 Agent '{"description":"T4","prompt":"do T4","run_in_background":false}'
  assert_allowed "an Agent call with run_in_background false is allowed"
  autopilot 1 Agent '{
    "description": "T4",
    "run_in_background" : false,
    "prompt": "do T4"
  }'
  assert_allowed "a pretty-printed run_in_background false is allowed"
}

# A brief quotes the rule; a prompt that mentions the field is not the field.
test_autopilot_guard_reads_the_field_not_the_prompt() {
  autopilot 1 Agent '{"description":"T4","prompt":"never \"run_in_background\": false here"}'
  assert_denied "an escaped mention inside the prompt does not count as the field"
  autopilot 1 Bash '{"command":"echo \"run_in_background\": true"}'
  assert_allowed "an escaped mention inside a Bash command does not count as the field"
}

test_autopilot_guard_bash_and_monitor() {
  autopilot 1 Bash '{"command":"studio-test","timeout":5400000,"run_in_background":true}'
  assert_denied "a background Bash call is denied"
  assert_contains "$TMP/ap.out" 'foreground' "the Bash reason says to run it in the foreground"
  assert_contains "$TMP/ap.out" 'only on gate-routed commands' "timeout goes only on gate-routed commands (#59 R7)"
  autopilot 1 Bash '{"command":"studio-test","timeout":5400000}'
  assert_allowed "a foreground Bash call is allowed"
  autopilot 1 Bash '{"command":"ls","run_in_background":false}'
  assert_allowed "an explicit foreground Bash call is allowed"
  autopilot 1 Monitor '{"command":"tail -f x"}'
  assert_denied "Monitor is denied: its events arrive only after the turn ends"
}

test_autopilot_guard_off_outside_autopilot() {
  autopilot - Agent '{"description":"T4","prompt":"do T4"}'
  assert_allowed "without OMEGA_AUTOPILOT a background Agent is allowed"
  autopilot 0 Bash '{"command":"x","run_in_background":true}'
  assert_allowed "OMEGA_AUTOPILOT=0 allows a background Bash"
  autopilot - Monitor '{"command":"tail -f x"}'
  assert_allowed "without OMEGA_AUTOPILOT Monitor is allowed"
  autopilot 1 Read '{"file_path":"/x"}'
  assert_allowed "another tool is never touched"
  _ast=0
  printf 'not json' | OMEGA_AUTOPILOT=1 sh "$AUTOPILOT_GUARD" > "$TMP/ap.out" 2>/dev/null || _ast=$?
  assert_eq "0" "$_ast" "a non-JSON input exits 0"
  assert_allowed "a non-JSON input prints nothing"
}

test_inbox_hook_skips_storyless_manifest_unit() {
  ib_fresh manifest; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$PTU"
  assert_eq 0 "$IB_ST" "exit 0"
  assert_eq "" "$(cat "$TMP/ib.out")" "a manifest unit with no STUDIO_STORY (the final step) gets nothing"
  assert_file "$IS/1.msg" "the message stays pending"
  inbox_run none "$SS_START"; assert_eq "" "$(cat "$TMP/ib.out")" "nor at startup"
}
# ---- the deadline notices: WRAP-UP at STUDIO_UNIT_WRAP_AT, FINAL at DEADLINE - 180 ----
# wrap_env WRAP_OFFSET DEADLINE_OFFSET — export the unit's clock, relative to now.
wrap_env() {
  _n="$(date +%s)"
  STUDIO_UNIT_WRAP_AT=$((_n + $1)); STUDIO_UNIT_DEADLINE=$((_n + $2)); export STUDIO_UNIT_WRAP_AT STUDIO_UNIT_DEADLINE
}
wrap_unenv() { unset STUDIO_UNIT_WRAP_AT STUDIO_UNIT_DEADLINE; }
test_inbox_wrap_notice_once() {
  ib_fresh single; wrap_env -5 1200
  inbox_run none "$PTU"
  assert_eq 0 "$IB_ST" "exit 0"
  assert_contains "$TMP/ib.out" '"hookEventName":"PostToolUse"' "PostToolUse JSON"
  assert_contains "$TMP/ib.out" 'WRAP-UP (STUDIO_UNIT_WRAP_AT passed): 20 min to the hard stop at [0-9?:]*\. Start no gate and no subagent' "the main text, minutes to the stop"
  assert_contains "$TMP/ib.out" 'checkpoint ledger line (execute §8), end the turn' "its tail"
  assert_file "$IR/deadline/tagA.main.wrap" "the marker"
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "the second call: silent"
  TG=tagB inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'WRAP-UP' "another unit tag: its own notice"
  ib_fresh single; inbox_run none "$SS_START"
  assert_contains "$TMP/ib.out" '^WRAP-UP (STUDIO_UNIT_WRAP_AT passed)' "SessionStart: plain text"
  assert_not_contains "$TMP/ib.out" 'hookSpecificOutput' "not JSON"
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$PTU"
  assert_eq 1 "$(grep -c 'hookSpecificOutput' "$TMP/ib.out")" "with a message: one block"
  assert_contains "$TMP/ib.out" 'WRAP-UP.*OPERATOR MESSAGES' "the notice first, then the messages"
  wrap_unenv
}
test_inbox_wrap_notice_subagent() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"; wrap_env -5 1200
  inbox_run none "$PTU_SUB"
  assert_contains "$TMP/ib.out" 'WRAP-UP: return to the orchestrator now with what is done and what is left; start nothing new\.' "the subagent text"
  assert_not_contains "$TMP/ib.out" 'Start no gate' "not the main text"
  assert_contains "$TMP/ib.out" 'WRAP-UP: return to the orchestrator.*OPERATOR MESSAGES — from the user, for story - (overnight run), delivered to you as a subagent' "the notice first, then the subagent's delivery (#116)"
  assert_file "$IS/delivered/tagA/1.msg" "the subagent claimed the message"
  assert_file "$IR/deadline/tagA.agent-a1.wrap" "its own marker"
  assert_missing "$IR/deadline/tagA.main.wrap" "the main marker untouched"
  inbox_run none "$PTU_SUB"
  assert_eq "" "$(cat "$TMP/ib.out")" "once per agent"
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'Start no gate' "the main session still gets its own"
  wrap_unenv
}
test_inbox_wrap_notice_agent_id_top_level() {
  ib_fresh single; wrap_env -5 1200
  inbox_run none '{"session_id":"s","agent_id":"a1","hook_event_name":"PostToolUse","tool_name":"Bash","tool_response":{"agent_id":"zz"}}'
  assert_file "$IR/deadline/tagA.agent-a1.wrap" "the marker names the top-level agent_id"
  assert_missing "$IR/deadline/tagA.agent-zz.wrap" "not a nested one"
  wrap_unenv
}
test_inbox_wrap_notice_compact_reshows() {
  ib_fresh single; wrap_env -600 120
  inbox_run none "$PTU"
  inbox_run none "$SS_COMPACT"
  assert_contains "$TMP/ib.out" '^WRAP-UP (STUDIO_UNIT_WRAP_AT passed)' "compact: the wrap-up again"
  assert_contains "$TMP/ib.out" '^FINAL: 2 min left' "and the final line"
  ib_fresh single; wrap_env -5 1200
  inbox_run none "$SS_COMPACT"
  assert_contains "$TMP/ib.out" '^WRAP-UP' "compact past WRAP_AT with no notice sent yet: it is sent (and marked)"
  assert_file "$IR/deadline/tagA.main.wrap" "marked"
  wrap_env 300 1200; ib_fresh single
  inbox_run none "$SS_COMPACT"
  assert_eq "" "$(cat "$TMP/ib.out")" "compact before WRAP_AT: silent"
  wrap_unenv
}
test_inbox_wrap_notice_final_unit() {
  ib_fresh manifest; wrap_env -5 1200
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'WRAP-UP' "a storyless manifest unit still gets the notice"
  inbox_run none "$SS_START"; assert_eq "" "$(cat "$TMP/ib.out")" "and once only"
  wrap_unenv
}
test_inbox_wrap_notice_before_wrap_silent() {
  ib_fresh single; wrap_env 300 1200
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "before WRAP_AT: nothing"
  assert_missing "$IR/deadline" "and no marker dir"
  ib_fresh manifest; inbox_run none "$PTU"; assert_eq "" "$(cat "$TMP/ib.out")" "storyless: nothing"
  ib_fresh single; put_msg "$IS" 1 story "use the bus"; inbox_run none "$PTU"
  assert_not_contains "$TMP/ib.out" 'WRAP-UP' "a message alone: no notice"
  assert_contains "$TMP/ib.out" '\[1, story\] use the bus' "the message as before"
  wrap_unenv
  ib_fresh single; STUDIO_UNIT_WRAP_AT=garbage; export STUDIO_UNIT_WRAP_AT
  inbox_run none "$PTU"; assert_eq 0 "$IB_ST" "a garbled WRAP_AT: exit 0"; assert_eq "" "$(cat "$TMP/ib.out")" "and silent"
  wrap_unenv
}
test_inbox_final_notice() {
  ib_fresh single; wrap_env -600 120
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'WRAP-UP' "wrap first"
  assert_contains "$TMP/ib.out" 'FINAL: 2 min left — commit what is green and end now\.' "and the final line"
  assert_file "$IR/deadline/tagA.main.final" "its marker"
  inbox_run none "$PTU"; assert_eq "" "$(cat "$TMP/ib.out")" "both once"
  ib_fresh single; wrap_env -600 400
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'WRAP-UP' "wrap passed"
  assert_not_contains "$TMP/ib.out" 'FINAL' "final not yet due (400 s left)"
  wrap_env -700 100
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'FINAL: 2 min left' "final later, alone"
  assert_not_contains "$TMP/ib.out" 'WRAP-UP' "wrap not repeated"
  wrap_unenv
}
test_inbox_hook_skips_clear() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$SS_CLEAR"
  assert_eq "" "$(cat "$TMP/ib.out")" "SessionStart clear delivers nothing"
  assert_eq 0 "$(delivered)" "delivered() is a single 0 when there is no event log"
  : > "$IR/events.jsonl"
  assert_eq 0 "$(delivered)" "and a single 0 when the log has no match"
}
test_inbox_agent_id_top_level_only() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  _nested='{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"mcp__x","tool_input":{"agent_id":"in"},"tool_response":{"agent_id":"a9","list":[{"agent_id":"b"}]}}'
  inbox_run none "$_nested"
  assert_contains "$TMP/ib.out" '\[1, story\] use the bus' "an agent_id nested in tool_input / tool_response does not skip delivery"
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  _late='{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","tool_response":{"stdout":"x \"agent_id\": y"},"agent_id":"a1"}'
  inbox_run none "$_late"
  assert_contains "$TMP/ib.out" 'delivered to you as a subagent' "a top-level agent_id after tool_response still marks a subagent"
  assert_eq a1 "$(cat "$IS/relay/tagA/1.msg" 2>/dev/null)" "and the relay marker names it"
}
# ---- #116: an operator message reaches a subagent; the main session is shown it on return ----
test_inbox_subagent_claims_and_relays() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$PTU_SUB"
  assert_eq 0 "$IB_ST" "exit 0"
  context "$TMP/ib.out" > "$TMP/ib.ctx"
  assert_contains "$TMP/ib.ctx" '^OPERATOR MESSAGES — from the user, for story - (overnight run), delivered to you as a subagent\.$' "the subagent's header"
  assert_contains "$TMP/ib.ctx" '^\[1, story\] use the bus$' "the message"
  assert_contains "$TMP/ib.ctx" '^Apply these to the work you are doing now\. Do not record them: your orchestrator$' "apply it, do not record it"
  assert_not_contains "$TMP/ib.ctx" 'studio-state ledger' "no ledger command for a subagent"
  assert_file "$IS/delivered/tagA/1.msg" "claimed into delivered/<tag>/, as the main session claims"
  assert_missing "$IS/1.msg" "no longer pending"
  assert_eq a1 "$(cat "$IS/relay/tagA/1.msg" 2>/dev/null)" "a relay marker names the agent"
  assert_contains "$IR/events.jsonl" '"event":"message_delivered","story":"-","id":1,"scope":"story","unit":"tagA","via":"subagent","agent":"a1"}$' "message_delivered via subagent"
  assert_eq 1 "$(delivered)" "logged once"
  inbox_run none "$PTU_SUB"
  assert_eq "" "$(cat "$TMP/ib.out")" "the subagent's next call: nothing new"
  inbox_run none "$PTU"
  context "$TMP/ib.out" > "$TMP/ib.ctx"
  assert_contains "$TMP/ib.ctx" '^OPERATOR MESSAGES — already delivered to a subagent (a1) of this unit, which applied them; from the user, for story - (overnight run)\. Follow and record them as below\.$' "the main session's relay header"
  assert_contains "$TMP/ib.ctx" '^\[1, story\] use the bus$' "the message again"
  assert_contains "$TMP/ib.ctx" "^    studio-state ledger 'Directive 1: use the bus'\$" "with its record command"
  assert_missing "$IS/relay/tagA/1.msg" "the marker is taken"
  assert_eq 1 "$(delivered)" "the relay is not a second delivery"
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "shown to the main session once"
}
# Review Focus 2: a runner note stays for the orchestrator.
test_inbox_subagent_leaves_notes() {
  ib_fresh single
  printf 'id: 1\nscope: note\ntarget: -\nstory: -\ntask: T3\nfrom: runner\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\nnote one\n' > "$IS/1.msg"
  put_msg "$IS" 2 story "use the bus"
  inbox_run none "$PTU_SUB"
  assert_not_contains "$TMP/ib.out" 'RUNNER NOTE' "a subagent is not given the runner's note"
  assert_file "$IS/1.msg" "the note stays pending"
  assert_file "$IS/delivered/tagA/2.msg" "the operator's message is claimed"
  inbox_run none "$PTU"
  context "$TMP/ib.out" > "$TMP/ib.ctx"
  assert_contains "$TMP/ib.ctx" '^RUNNER NOTE (previous attempt of T3)$' "the main session gets the note"
  assert_contains "$TMP/ib.ctx" 'already delivered to a subagent (a1)' "and the relayed message"
  assert_file "$IS/delivered/tagA/1.msg" "the note is claimed by the main session"
  assert_eq "note first" "$(awk '/^RUNNER NOTE/ && !n { n = NR } /already delivered to a subagent/ && !a { a = NR } END { print (n && a && n < a) ? "note first" : n " " a }' "$TMP/ib.ctx")" "the runner note comes before the relayed directive"
  assert_eq 1 "$(grep -c '^If a message conflicts with the approved plan' "$TMP/ib.ctx")" "and the block keeps its conflict rule"
}
# Review Focus 3: relayed and newly claimed messages in one block, relayed first.
test_inbox_relay_and_claim_one_block() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$PTU_SUB"
  put_msg "$IS" 2 unit "skip the docs"
  inbox_run none "$PTU"
  assert_eq 1 "$(grep -c . "$TMP/ib.out")" "one JSON line"
  context "$TMP/ib.out" > "$TMP/ib.ctx"
  assert_eq "already from" "$(awk '/already delivered to a subagent/ && !a { a = NR } /^OPERATOR MESSAGES — from the user/ && !f { f = NR } END { print (a && f && a < f) ? "already from" : a " " f }' "$TMP/ib.ctx")" "the relayed block comes first"
  assert_contains "$TMP/ib.ctx" '^\[2, unit\] skip the docs$' "then the new message"
  assert_eq 1 "$(grep -c '^If a message conflicts with the approved plan' "$TMP/ib.ctx")" "the conflict rule once"
}
# Review Focus 1 and 5: a marker is shown once; another unit's markers are not shown.
test_inbox_relay_once_and_own_tag() {
  # Twenty rounds: the race is rare, so one round can pass by luck (a plain rm let both win).
  _rr=0; _rbad=""
  while [ "$_rr" -lt 20 ]; do
    _rr=$((_rr + 1)); ib_fresh single; put_msg "$IS" 1 story "use the bus"
    inbox_run none "$PTU_SUB"
    inbox_run none "$PTU" "$TMP/ib1.out" & _p1=$!
    inbox_run none "$PTU" "$TMP/ib2.out" & _p2=$!
    wait "$_p1"; wait "$_p2"
    _rn="$(cat "$TMP/ib1.out" "$TMP/ib2.out" | grep -c 'already delivered to a subagent')"
    [ "$_rn" = 1 ] || _rbad="$_rbad round $_rr: $_rn;"
  done
  assert_eq "" "$_rbad" "two racing main calls: shown once, in every one of 20 rounds"
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  TG=tagB inbox_run none "$PTU_SUB"
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "another unit's relay is not shown"
  assert_file "$IS/relay/tagB/1.msg" "and stays"
}
# Review fix (round 2): a compaction that re-shows a message a subagent claimed
# takes its relay marker, so the main session is not shown it twice and the
# requeue check counts it as seen.
test_inbox_compact_takes_relay_marker() {
  ib_fresh single; put_msg "$IS" 1 story "use the bus"
  inbox_run none "$PTU_SUB"
  assert_file "$IS/relay/tagA/1.msg" "the subagent claim leaves its relay marker"
  inbox_run none "$SS_COMPACT"
  assert_contains "$TMP/ib.out" '^\[1, story\] use the bus$' "the compaction re-shows the message"
  assert_missing "$IS/relay/tagA/1.msg" "and takes its relay marker"
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "so the next tool call does not show it again"
}
# A retire reaches a subagent too, with no ledger line.
test_inbox_subagent_retire() {
  ib_fresh single; put_msg "$IS" 2 retire "" 1
  inbox_run none "$PTU_SUB"
  context "$TMP/ib.out" > "$TMP/ib.ctx"
  assert_contains "$TMP/ib.ctx" '^\[retire 1\]$' "the retire line"
  assert_contains "$TMP/ib.ctx" '^  → Stop following directive 1 now\.$' "stop following it"
  assert_not_contains "$TMP/ib.ctx" 'studio-state ledger' "no ledger command"
}
test_inbox_session_start_plain() {
  ib_fresh single; put_msg "$IS" 1 story "Use the EventBus autoload."
  inbox_run S9 "$SS_START"
  assert_eq 0 "$IB_ST" "exit 0"
  assert_eq "OPERATOR MESSAGES — from the user, for story - (overnight run)." "$(sed -n 1p "$TMP/ib.out")" "the header (a single-plan run's story is -, whatever STUDIO_STORY says)"
  assert_contains "$TMP/ib.out" "^\[1, story\] Use the EventBus autoload\.$" "the message line"
  assert_contains "$TMP/ib.out" "^  → Follow this for the rest of the story\. Record it in the feature checkout's$" "the story instruction"
  assert_contains "$TMP/ib.out" "after §0 step (c), not merely after" "names the recording point"
  assert_contains "$TMP/ib.out" "^    studio-state ledger 'Directive 1: Use the EventBus autoload\.'$" "the command, single-quoted"
  assert_contains "$TMP/ib.out" "^If a message conflicts with the approved plan or spec, follow it for how you$" "the conflict rule"
  assert_contains "$TMP/ib.out" "^work; for what you build, record a \`Stop: \[scope\] …\` with the conflict instead\.$" "its second line: a scope stop (#69: never debug-repaired)"
  assert_not_contains "$TMP/ib.out" "^{" "plain text, not JSON"
  assert_file "$IS/delivered/tagA/1.msg" "claimed into delivered/<tag>/"
  assert_contains "$IR/events.jsonl" '"event":"message_delivered","story":"-","id":1,"scope":"story","unit":"tagA","via":"session_start"}$' "a message_delivered event"
  assert_not_contains "$IR/events.jsonl" "EventBus" "no message text in the log"
}
test_inbox_post_tool_use_json() {
  ib_fresh manifest; put_msg "$IS" 2 unit "Skip the polish step."
  inbox_run S1 "$PTU"
  assert_contains "$TMP/ib.out" '^{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"OPERATOR MESSAGES — from the user, for story S1 (overnight run)\.\\n\[2, unit\] Skip the polish step\.\\n  → Follow this in this unit only\. Do not record it\.\\n' "PostToolUse: additionalContext JSON, one line"
  assert_eq 1 "$(wc -l < "$TMP/ib.out" | tr -d ' ')" "one line of output"
  if command -v jq >/dev/null 2>&1; then
    assert_eq "[2, unit] Skip the polish step." "$(jq -r '.hookSpecificOutput.additionalContext' "$TMP/ib.out" | sed -n 2p)" "valid JSON; the context's second line"
  fi
  assert_contains "$IR/events.jsonl" '"scope":"unit","unit":"tagA","via":"tool_call"}$' "via tool_call"
  printf '{\n  "session_id": "s",\n  "hook_event_name": "PostToolUse"\n}\n' > "$TMP/ptu-ml.json"
  put_msg "$IS" 3 story "three"
  inbox_run S1 "$(cat "$TMP/ptu-ml.json")"
  assert_contains "$TMP/ib.out" '\[3, story\] three' "pretty-printed hook input is read too"
}
# No-jq stand-in for `jq -r .hookSpecificOutput.additionalContext`: take the string after
# "additionalContext":" up to the closing "}} and decode its JSON escapes (sh/awk only).
ctx_decode() {
  awk '{
    key = "\"additionalContext\":\""
    i = index($0, key)
    if (!i) next
    s = substr($0, i + length(key))
    sub(/"\}\}[ \t]*$/, "", s)
    out = ""; n = length(s)
    for (k = 1; k <= n; k++) {
      c = substr(s, k, 1)
      if (c == "\\" && k < n) {
        k++; c = substr(s, k, 1)
        if (c == "n") c = "\n"; else if (c == "t") c = "\t"; else if (c == "r") c = "\r"
      }
      out = out c
    }
    print out
  }' "$1"
}
test_inbox_claim_moves_to_delivered() {
  ib_fresh single
  put_msg "$IS" 10 story ten; put_msg "$IS" 2 story two; put_msg "$IS" 1 retire "retire directive 7" 7
  : > "$IS/.say.123"
  inbox_run none "$PTU"
  if command -v jq >/dev/null 2>&1; then jq -r '.hookSpecificOutput.additionalContext' "$TMP/ib.out" > "$TMP/ib.ctx"; else ctx_decode "$TMP/ib.out" > "$TMP/ib.ctx"; fi
  l1="$(grep -n '^\[retire 7\]' "$TMP/ib.ctx" | cut -d: -f1)"; l2="$(grep -n '^\[2, story\]' "$TMP/ib.ctx" | cut -d: -f1)"; l10="$(grep -n '^\[10, story\]' "$TMP/ib.ctx" | cut -d: -f1)"
  assert_eq 1 "$([ -n "$l1" ] && [ -n "$l2" ] && [ -n "$l10" ] && [ "$l1" -lt "$l2" ] && [ "$l2" -lt "$l10" ] && echo 1 || echo 0)" "oldest (lowest id) first: 1, 2, 10"
  assert_contains "$TMP/ib.ctx" "^  → Stop following directive 7\. Record, the same way:$" "the retire instruction"
  assert_contains "$TMP/ib.ctx" "^    studio-state ledger 'Directive 7 retired'$" "the retire command"
  for i in 1 2 10; do assert_file "$IS/delivered/tagA/$i.msg" "message $i claimed"; assert_missing "$IS/$i.msg" "message $i no longer pending"; done
  assert_file "$IS/.say.123" "a verb's temp file is never claimed"
  inbox_run none "$PTU"
  assert_eq "" "$(cat "$TMP/ib.out")" "nothing pending: the next tool call prints nothing"
  put_msg "$IS" 11 story eleven
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" '\[11, story\] eleven' "a new message arrives on the next tool call"
  assert_not_contains "$TMP/ib.out" '\[2, story\]' "and only it"
  assert_eq 4 "$(delivered)" "one event per claim"
}
test_inbox_one_claim_under_two_hooks() {
  ib_fresh single
  i=1; while [ "$i" -le 20 ]; do put_msg "$IS" "$i" story "m$i"; i=$((i + 1)); done
  inbox_run none "$PTU" "$TMP/ib.a" & _a=$!
  inbox_run none "$PTU" "$TMP/ib.b" & _b=$!
  wait "$_a"; wait "$_b"
  cat "$TMP/ib.a" "$TMP/ib.b" | grep -o '\[[0-9]*, story\]' | sed 's/^\[\([0-9]*\),.*/\1/' | sort -n > "$TMP/ib.ids"
  assert_eq 20 "$(wc -l < "$TMP/ib.ids" | tr -d ' ')" "20 deliveries between the two hooks"
  assert_eq 20 "$(sort -u "$TMP/ib.ids" | wc -l | tr -d ' ')" "each message delivered exactly once"
  assert_eq 20 "$(delivered)" "20 message_delivered events"
  assert_eq 20 "$(ls "$IS/delivered/tagA" | wc -l | tr -d ' ')" "every message claimed"
  assert_eq "" "$(ls "$IS" | grep '\.msg$')" "none left pending"
}
test_inbox_compact_reshows() {
  ib_fresh single; put_msg "$IS" 1 story one; put_msg "$IS" 2 unit two
  inbox_run none "$SS_START"
  put_msg "$IS" 3 story three
  inbox_run none "$SS_COMPACT"
  assert_eq "OPERATOR MESSAGES — reminder: already delivered in this unit, from the user, for story - (overnight run)." \
    "$(sed -n 1p "$TMP/ib.out")" "the reminder header"
  assert_contains "$TMP/ib.out" '^\[1, story\] one$' "the story message again"
  assert_contains "$TMP/ib.out" '^\[2, unit\] two$' "the unit message again"
  assert_not_contains "$TMP/ib.out" '\[3, story\]' "nothing new is claimed on compact"
  assert_file "$IS/3.msg" "message 3 is still pending"
  assert_eq 2 "$(delivered)" "a re-show writes no event"
  TG=tagB; inbox_run none "$SS_COMPACT"; unset TG
  assert_eq "" "$(cat "$TMP/ib.out")" "another unit's compact re-shows nothing of this unit's"
}
test_inbox_escapes_quotes_dollar_backticks_newlines() {
  ib_fresh single
  t="it's \"q\" \$HOME \`x\` a\\b$(printf '\t')c"
  put_msg "$IS" 1 story "$t
b"
  inbox_run none "$SS_START"
  cmd="$(sed -n 's/^    studio-state ledger //p' "$TMP/ib.out" | head -n 1)"
  eval "set -- $cmd"
  et="it's \"q\" \$HOME \`x\` a\\\\b$(printf '\t')c"
  assert_eq "Directive 1: $et\\nb" "$1" "the suggested command round-trips the text exactly: backslash doubled, newline as \\n"
  assert_eq "[1, story] $t|b" "$(sed -n '/^\[1, story\]/,/^b$/p' "$TMP/ib.out" | tr '\n' '|' | sed 's/|$//')" "the message is shown verbatim (backslash, tab and newline kept)"
  ib_fresh single; put_msg "$IS" 1 story "$t
b"
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" 'a\\\\b\\tc\\nb' "PostToolUse: the backslash is doubled, the tab is \\t and the newline \\n in the raw JSON"
  ib_fresh single; put_msg "$IS" 1 story "a$(printf '\001')b"
  inbox_run none "$PTU"
  assert_contains "$TMP/ib.out" '\[1, story\] ab' "PostToolUse: a control byte is dropped"
  ib_fresh single; put_msg "$IS" 1 story "$t
b"
  inbox_run none "$PTU"
  if command -v jq >/dev/null 2>&1; then
    jq -r '.hookSpecificOutput.additionalContext' "$TMP/ib.out" > "$TMP/ib.ctx"
    assert_eq 0 "$?" "the JSON parses"
    cmd="$(sed -n 's/^    studio-state ledger //p' "$TMP/ib.ctx" | head -n 1)"
    eval "set -- $cmd"
    assert_eq "Directive 1: $et\\nb" "$1" "the same through additionalContext"
  fi
}
# A task-scoped message is recorded as `Directive <id> T<n>: …`, its text escaped.
test_inbox_task_scope_recorded() {
  ib_fresh single
  printf 'id: 4\nscope: task\ntarget: -\nstory: -\ntask: T5\nfrom: operator\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\n%s\n' "use the bus
then x" > "$IS/4.msg"
  inbox_run none "$SS_START"
  assert_contains "$TMP/ib.out" "^\[4, task T5\] use the bus$" "the message line names its task"
  assert_contains "$TMP/ib.out" "^then x$" "its second line, verbatim"
  assert_contains "$TMP/ib.out" "until T5 is complete" "it is followed until T5 is done"
  assert_contains "$TMP/ib.out" "^    studio-state ledger 'Directive 4 T5: use the bus\\\\nthen x'$" "recorded with its task, the newline as \\n"
  assert_file "$IS/delivered/tagA/4.msg" "claimed"
  assert_contains "$IR/events.jsonl" '"event":"message_delivered","story":"-","id":4,"scope":"task",' "a message_delivered event, scope task"
}
# A runner note is shown under its own heading and never recorded.
test_inbox_note_shown_not_recorded() {
  ib_fresh single
  printf 'id: 6\nscope: note\ntarget: -\nstory: -\ntask: T3\nfrom: runner\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\n%s\n' "done: a; left: b
next: c" > "$IS/6.msg"
  inbox_run none "$SS_START"
  assert_contains "$TMP/ib.out" "^RUNNER NOTE (previous attempt of T3)" "the note's heading"
  assert_contains "$TMP/ib.out" "^done: a; left: b$" "its text, verbatim"
  assert_contains "$TMP/ib.out" "^next: c$" "its second line"
  assert_not_contains "$TMP/ib.out" "studio-state ledger" "no ledger command"
  assert_not_contains "$TMP/ib.out" "OPERATOR MESSAGES" "no operator heading for a runner note alone"
  assert_file "$IS/delivered/tagA/6.msg" "claimed (spent once delivered)"
  put_msg "$IS" 7 story seven
  printf 'id: 8\nscope: note\ntarget: -\nstory: -\ntask: T3\nfrom: runner\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\nnote eight\n' > "$IS/8.msg"
  inbox_run none "$SS_START"
  assert_contains "$TMP/ib.out" "^OPERATOR MESSAGES" "with an operator message: its heading too"
  assert_contains "$TMP/ib.out" "^\[7, story\] seven$" "the operator message"
  assert_contains "$TMP/ib.out" "^note eight$" "and the note"
  assert_eq 1 "$(grep -c 'studio-state ledger' "$TMP/ib.out")" "only the operator message is recorded"
}
test_inbox_lost_claim_race_not_logged() {
  # a stub mv lets a rival hook claim the message first (it moves it, then fails)
  ib_fresh single; put_msg "$IS" 1 story one
  mkdir -p "$TMP/mvbin"
  printf '#!/bin/sh\n/bin/mv "$@"; exit 1\n' > "$TMP/mvbin/mv"; chmod +x "$TMP/mvbin/mv"
  _mv_path="$PATH"; PATH="$TMP/mvbin:$PATH"; inbox_run none "$PTU"; PATH="$_mv_path"
  assert_eq 0 "$IB_ST" "a lost claim exits 0"
  assert_not_contains "$IR/hook.log" "no scope header" "a lost claim is not logged as a missing scope"
  # the file is gone before the scope is read (the hook's list saw it, the rival took it)
  ib_fresh single; put_msg "$IS" 1 story one
  printf '#!/bin/sh\ncase "$*" in *1.msg*) /bin/rm -f "%s/1.msg" ;; esac\nexec /usr/bin/sed "$@"\n' "$IS" > "$TMP/mvbin/sed"; chmod +x "$TMP/mvbin/sed"
  rm -f "$TMP/mvbin/mv"
  if [ -x /usr/bin/sed ]; then
    _mv_path="$PATH"; PATH="$TMP/mvbin:$PATH"; inbox_run none "$PTU"; PATH="$_mv_path"
    assert_not_contains "$IR/hook.log" "no scope header" "a message claimed before its scope is read is not malformed"
  fi
}
test_inbox_invalid_utf8_body_whole() {
  _loc="$(locale -a 2>/dev/null | grep -iE '^(en_US|C)\.utf-?8$' | head -n 1)"
  [ -n "$_loc" ] || return 0
  ib_fresh single; put_msg "$IS" 1 story "bad $(printf '\377\376') bytes here"
  export LC_ALL="$_loc"; inbox_run none "$SS_START"; unset LC_ALL
  assert_eq "bad $(printf '\377\376') bytes here" "$(LC_ALL=C sed -n 's/^\[1, story\] //p' "$TMP/ib.out" | LC_ALL=C head -n 1)" "an invalid UTF-8 body is delivered whole, not cut at the bad byte"
  assert_eq 1 "$(LC_ALL=C grep -c "studio-state ledger 'Directive 1: bad .* bytes here'" "$TMP/ib.out")" "and so is the suggested ledger command"
}
test_inbox_hook_never_fails() {
  ( STUDIO_UNIT_TAG=t; STUDIO_RUN_DIR="$TMP/no-such-run"; export STUDIO_UNIT_TAG STUDIO_RUN_DIR
    printf '%s' "$PTU" | sh "$INBOX" ) > "$TMP/ib.out" 2>&1; st=$?
  assert_eq 0 "$st" "a missing run dir: exit 0"
  assert_eq "" "$(cat "$TMP/ib.out")" "and nothing printed"
  ib_fresh single; put_msg "$IS" 1 story x
  inbox_run none 'not json at all'
  assert_eq 0 "$IB_ST" "garbage input: exit 0"; assert_eq "" "$(cat "$TMP/ib.out")" "nothing printed"
  printf 'garbage\n' > "$IS/2.msg"
  inbox_run none "$PTU"
  assert_eq 0 "$IB_ST" "a message with no header: exit 0"
  assert_file "$IS/2.msg" "a malformed message is left pending"
  assert_contains "$IR/hook.log" "2.msg" "and named in hook.log"
  inbox_run none "$PTU"; inbox_run none "$PTU"
  assert_eq 1 "$(grep -c '2\.msg has no scope header' "$IR/hook.log")" "a malformed message is logged once, not on every tool call"
  if [ "$(id -u)" != 0 ]; then
    ib_fresh single; put_msg "$IS" 1 story x; chmod 555 "$IS"
    inbox_run none "$PTU"
    assert_eq 0 "$IB_ST" "an unwritable inbox: exit 0"
    assert_eq "" "$(cat "$TMP/ib.out")" "nothing claimed, nothing printed"
    chmod 755 "$IS"
  fi
}

PROBE="$REPO_ROOT/tests/probes/hook_delivery_probe.sh"

# AC31: the probe parses, refuses bad usage with 2, records nothing without a
# pass, and is never part of the gate.
test_inbox_probe_usage() {
  assert_file "$PROBE" "the probe exists"
  assert_eq 1 "$([ -x "$PROBE" ] && echo 1 || echo 0)" "the probe is executable"
  assert_status 0 "the probe parses" -- sh -n "$PROBE"
  mkdir -p "$TMP/ph"
  st=0; HOME="$TMP/ph" sh "$PROBE" a b >/dev/null 2>&1 || st=$?
  assert_eq 2 "$st" "two arguments: usage, exit 2"
  st=0; HOME="$TMP/ph" sh "$PROBE" --help >/dev/null 2>&1 || st=$?
  assert_eq 2 "$st" "an option for a launcher: usage, exit 2"
  st=0; HOME="$TMP/ph" sh "$PROBE" "$TMP/no-such-claude" >/dev/null 2>"$TMP/ph.err" || st=$?
  assert_eq 2 "$st" "a missing launcher: exit 2"
  assert_contains "$TMP/ph.err" "not on PATH" "it names the missing launcher"
  assert_missing "$TMP/ph/.claude-gamedev" "nothing is recorded without a pass"
  assert_not_contains "$REPO_ROOT/tests/run_all.sh" "probes" "run_all.sh never runs a probe (it spends model calls)"
}

# fake_claude FILE — a launcher that runs the --settings hooks the way the
# spike saw Claude Code run them, and answers with stream-json. FAKE_MODE:
# ok | no_ss (the model never saw the SessionStart marker) | no_agent_id
# (the subagent's hook input lacks agent_id).
fake_claude() {
  cat > "$1" <<'EOF'
#!/bin/sh
[ "${1:-}" = --version ] && { echo "9.9.9 (Fake Code)"; exit 0; }
P=""; S=""
while [ "$#" -gt 0 ]; do
  case "$1" in -p) P="$2"; shift 2 ;; --settings) S="$2"; shift 2 ;; *) shift ;; esac
done
hook() { sed -n "s/.*\"$1\".*\"command\": \"\\([^\"]*\\)\".*/\\1/p" "$S" | head -n 1; }
SS="$(hook SessionStart)"; PT="$(hook PostToolUse)"
ssm="$(echo '{"hook_event_name":"SessionStart","source":"startup"}' | eval "$SS" | sed 's/.*: //')"
case "$P" in
  *probe-main*)
    echo '{"tool_name":"Bash","tool_input":{"command":"echo probe-main"}}' | eval "$PT" >/dev/null
    if [ "${FAKE_MODE:-ok}" = no_agent_id ]; then a=''; else a='"agent_id":"a3cc","agent_type":"general-purpose",'; fi
    echo "{${a}\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo probe-sub\"}}" | eval "$PT" >/dev/null
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo probe-main"}}]}}'
    echo '{"type":"result","subtype":"success","result":"OK"}' ;;
  *)
    ptm="$(echo '{"tool_name":"Bash","tool_input":{"command":"echo probe-a"}}' | eval "$PT" | sed 's/.*Tool marker: \([A-Za-z0-9_]*\).*/\1/')"
    [ "${FAKE_MODE:-ok}" = no_ss ] && ssm=NONE
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo probe-a"}}]}}'
    echo "{\"type\":\"result\",\"subtype\":\"success\",\"result\":\"SS=$ssm PT=$ptm\"}" ;;
esac
EOF
  chmod 755 "$1"
}

# AC31: the probe's own logic, on a fake launcher — PASS records the version
# and the date; each failed check is exit 1 and records nothing.
test_inbox_probe_fake_launcher() {
  fake_claude "$TMP/fake-claude"
  mkdir -p "$TMP/pf-home"
  st=0; HOME="$TMP/pf-home" PROBE_DIR="$TMP/pf-ok" sh "$PROBE" "$TMP/fake-claude" > "$TMP/pf.out" 2>&1 || st=$?
  assert_eq 0 "$st" "all three checks pass: exit 0"
  assert_contains "$TMP/pf.out" "^PASS$" "it says PASS"
  R="$TMP/pf-home/.claude-gamedev/probes/hook_delivery"
  assert_eq "9.9.9 (Fake Code)" "$(sed -n 1p "$R" 2>/dev/null)" "line 1: the launcher's version"
  assert_eq "$(date -u +%Y-%m-%d)" "$(sed -n 2p "$R" 2>/dev/null)" "line 2: the UTC date"
  for mode in no_ss no_agent_id; do
    rm -f "$R"
    st=0; FAKE_MODE=$mode HOME="$TMP/pf-home" PROBE_DIR="$TMP/pf-$mode" sh "$PROBE" "$TMP/fake-claude" > "$TMP/pf.out" 2>&1 || st=$?
    assert_eq 1 "$st" "$mode: exit 1"
    assert_contains "$TMP/pf.out" "^FAIL$" "$mode: it says FAIL"
    assert_missing "$R" "$mode: nothing is recorded"
  done
}

# #42: the stage line is this checkout's own; a pointer-less worktree reads idle.
test_session_start_stage_per_checkout() {
  proj hs1; wt a feat/a; WA="$W"; wt c feat/c; WC="$W"
  for _a in "stage brainstorm" "spec docs/s.md" "stage plan"; do st "$WA" set --force $_a >/dev/null 2>&1; done
  run_hook "$P"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "Studio state: stage idle" "P idle"
  run_hook "$WA"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "Studio state: stage plan" "WA at plan"
  run_hook "$WC"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "Studio state: stage idle" "pointer-less WC reads idle"
}

test_session_start_take_hint() {
  proj hs2; plan_in_p; wt c feat/c; WC="$W"
  run_hook "$WC"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "if no session is working on it in" "WC gets the hint"
  assert_contains "$TMP/ctx.txt" "studio-state take docs/s.md continues it here" "and the take command"
  _A="$P/.claude/worktrees/agent-x"; git -C "$P" worktree add -q -b agent-x "$_A" >/dev/null 2>&1
  run_hook "$_A"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_not_contains "$TMP/ctx.txt" "the main checkout's story" "an agent worktree gets no hint"
  wt e feat/e; WE="$W"; st "$P" set branch feat/e >/dev/null
  run_hook "$WC"; context "$TMP/hook.out" > "$TMP/ctx.txt"
  assert_contains "$TMP/ctx.txt" "studio-state take docs/s.md continues it here" "a stale branch live in WE keeps the hint"
}

test_session_start_never_writes() {
  proj hs3; plan_in_p; st "$P" set stage execute >/dev/null; st "$P" set branch feat/e >/dev/null
  wt e feat/e; WE="$W"
  printf -- '- 2026-10-05 handing\tspec=docs/s.md\tplan=docs/p.md\tbranch=feat/e\tpath=%s\n' "$WE" >> "$P/.studio/STATE.md"
  _x="$(git -C "$P" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
  _before="$(sum "$P/.studio/STATE.md") $(sum "$WE/.studio/STATE.md" 2>/dev/null) $(sum "$_x")"
  run_hook "$WE"; run_hook "$P"
  assert_eq "$_before" "$(sum "$P/.studio/STATE.md") $(sum "$WE/.studio/STATE.md" 2>/dev/null) $(sum "$_x")" "pointers and info/exclude unchanged"
  assert_missing "$WE/.studio/STATE.md" "WE's pointer stays absent"
  if [ -L "$P/.studio/state.mutex" ] || [ -e "$P/.studio/state.mutex" ]; then _m=present; else _m=absent; fi
  assert_eq absent "$_m" "no mutex link"
}

test_skill_bootstrap_stage_line() {
  _b="$STUDIO_DIR/hooks/bootstrap.md"
  assert_contains "$_b" "a linked worktree with no story of its own reads idle" "bootstrap names the per-checkout stage"
  assert_not_contains "$_b" 'When `.studio/STATE.md` exists' "the file-exists wording is gone"
}

# godot_guard INPUT_JSON — run the Godot guard on a Bash call; asserts exit 0; stdout in $TMP/ap.out.
godot_guard() {
  ptu_in Bash "$1" > "$TMP/gg.in"; _gst=0
  ( cd "$TMP" && unset STUDIO_UNIT_TAG STUDIO_START_DIR && sh "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _gst=$?
  assert_eq 0 "$_gst" "the Godot guard exits 0"
}
# gg_c JSON_CMD SEGMENT — JSON_CMD is refused (c); its retry is SEGMENT and
# ends the sentence (a JSON \n follows). SEGMENT is a grep BRE.
gg_c() {
  godot_guard "{\"command\":\"$1\"}"
  assert_denied "refused (c): $1"
  assert_contains "$TMP/ap.out" 'refused an unwrapped Godot script/import run' "the c sentence ($1)"
  assert_contains "$TMP/ap.out" "Run it as: studio-gate godot -- $2 (keep any cd/env before it)\\\\n" "the retry is the segment ($1)"
}
# json_ok FILE — FILE's one line is valid deny JSON: jq when present; else the
# exact deny shape whose reason is a well-formed JSON string, in valid UTF-8.
json_ok() {
  if command -v jq >/dev/null 2>&1; then jq -e .hookSpecificOutput.permissionDecisionReason "$1" >/dev/null 2>&1; return; fi
  iconv -f UTF-8 -t UTF-8 "$1" >/dev/null 2>&1 || return 1
  LC_ALL=C awk 'NR == 1 {
      p = "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\""
      if (index($0, p) != 1 || substr($0, length($0) - 2) != "\"}}") exit 1
      r = substr($0, length(p) + 1, length($0) - length(p) - 3)
      ok = (r ~ /^([^"\\\001-\037]|\\["\\\/bfnrt]|\\u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])*$/) }
    END { exit !(NR == 1 && ok) }' "$1"
}
test_godot_guard_registered() {
  assert_file "$GODOT_GUARD" "godot-guard.sh exists"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/godot-guard.sh' "hooks.json runs it from the plugin root"
  if command -v jq >/dev/null 2>&1; then
    assert_eq Bash "$(jq -r '.hooks.PreToolUse[] | select(.hooks[0].command | contains("godot-guard")) | .matcher' "$STUDIO_DIR/hooks/hooks.json")" "on Bash"
  fi
}
# AC7 denied (a) + Review Focus 4.
test_godot_guard_denies_headless_boot() {
  for c in \
    'Godot --headless --import . ; Godot --headless --path . -gtest=res://tests/unit/test_vfx_span_player_creature.gd' \
    'cd x && Godot --headless --path . -gtest=res://a.gd' \
    '\"/Applications/Godot 4.app/Contents/MacOS/Godot\" --headless --path .' \
    '$GODOT --headless --path .' \
    '\"${GODOT_BIN}\" --path .' \
    'A=1 godot4 --path .' \
    'cd x\nGodot_mono --headless --path .' \
    'timeout 5 godot --headless --path .' \
    'env FOO=1 Godot_v4.3-stable_linux.x86_64 --path . 2>&1 | tail -5'; do
    godot_guard "{\"command\":\"$c\"}"
    assert_denied "denied: $c"
    assert_contains "$TMP/ap.out" 'studio-test --file' "the reason names studio-test --file ($c)"
    assert_contains "$TMP/ap.out" 'raw headless Godot' "the reason names the case ($c)"
  done
}
# AC7 denied (b).
test_godot_guard_denies_hand_built_gut() {
  godot_guard '{"command":"Godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://a.gd -gexit"}'
  assert_denied "a hand-built GUT run"
  assert_contains "$TMP/ap.out" 'gut_cmdln' "the reason names the case"
}
# #66 R1 / AC1: an unwrapped script/import run is refused (c), naming the exact retry.
test_godot_guard_refuses_script_import() {
  gg_c 'Godot --headless --path . --script res://x.gd' 'Godot --headless --path . --script res://x.gd'
  gg_c 'Godot --headless --import .' 'Godot --headless --import .'
  gg_c '/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://x.gd' \
       '/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://x.gd'
  gg_c '/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://x.gd 2>&1 | tail -5' \
       '/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://x.gd 2>&1'
  assert_not_contains "$TMP/ap.out" 'tail -5' "the incident's pipe stays outside the segment"
  gg_c 'Godot --headless --path . -s other.gd' 'Godot --headless --path . -s other.gd'
  gg_c 'Godot --headless --path . --import' 'Godot --headless --path . --import'
  gg_c 'Godot --check-only --script res://x.gd' 'Godot --check-only --script res://x.gd'
  gg_c '$GODOT --headless --path . --script res://x.gd' '$GODOT --headless --path . --script res://x.gd'
  gg_c 'cd x && A=1 timeout 60 godot4 --headless --script=res://y.gd' 'godot4 --headless --script=res://y.gd'
  # The :890 command: c first, then a, then the use line.
  godot_guard '{"command":"Godot --headless --import . ; Godot --headless --path . -gtest=res://a.gd"}'
  assert_contains "$TMP/ap.out" 'Run it as: studio-gate godot -- Godot --headless --import . (keep any cd/env before it)\\ngame-dev: refused a raw headless Godot command' "c, then a"
  assert_contains "$TMP/ap.out" 'never exits\.\\nRun a test file with studio-test --file' "then the use line"
  # b before c.
  godot_guard '{"command":"Godot -s addons/gut/gut_cmdln.gd; Godot --import ."}'
  assert_contains "$TMP/ap.out" 'runs the whole suite\.\\ngame-dev: refused an unwrapped Godot script/import run' "b, then c"
  # Two c segments: one sentence, naming the first.
  godot_guard '{"command":"Godot --headless --import . && Godot --headless -s a.gd"}'
  assert_eq 1 "$(grep -o 'Run it as:' "$TMP/ap.out" | grep -c .)" "one c sentence for two c segments"
  assert_contains "$TMP/ap.out" 'studio-gate godot -- Godot --headless --import . (keep any cd/env before it)\\n' "naming the first"
}
# #66 R1 + Review Focus 1: >& <& &> &>> are redirections; a plain & still separates.
test_godot_guard_redirections() {
  gg_c 'Godot --headless --path . --script res://x.gd 2>&1 | tail -5' 'Godot --headless --path . --script res://x.gd 2>&1'
  gg_c 'Godot --headless --script=res://y.gd &>/dev/null && echo ok' 'Godot --headless --script=res://y.gd &>/dev/null'
  gg_c 'Godot --headless --script res://y.gd &>>log.txt; ls' 'Godot --headless --script res://y.gd &>>log.txt'
  gg_c 'Godot --headless --script res://y.gd <&3 & wait' 'Godot --headless --script res://y.gd <&3'
  gg_c 'cd x && A=1 timeout 60 Godot --script res://y.gd >&2 & wait' 'Godot --script res://y.gd >&2'
  godot_guard '{"command":"Godot --headless --path . & Godot --version"}'
  assert_denied "a plain & still separates: the first command is a raw headless boot"
  godot_guard '{"command":"ls & Godot --version"}'
  assert_allowed "a plain & still separates: Godot --version alone is allowed"
}
# #66 AC2 + Review Focus 2: cut first (400 bytes, UTF-8 boundary), then escape.
test_godot_guard_message_is_valid_json() {
  godot_guard '{"command":"Godot --headless --script \"res://a b.gd\" q\\\\x\ty é"}'
  assert_denied "quote, backslash, tab and é in the segment"
  TESTS_RUN=$((TESTS_RUN + 1))
  if json_ok "$TMP/ap.out"; then _pass "valid JSON (no cut)"; else _fail "valid JSON (no cut)"; fi
  # "Godot --script res://x.gd " is 26 bytes; after the 373-byte pad the next
  # byte is the segment's 400th: a quote, a backslash, a tab, the lead byte of é.
  _pad="$(awk 'BEGIN { while (length(s) < 373) s = s "a"; printf "%s", s }')"
  for t in '\"zz' '\\zz' '\tzz' 'éz'; do
    godot_guard "{\"command\":\"Godot --script res://x.gd $_pad$t\"}"
    assert_denied "cut at byte 400 on $t"
    TESTS_RUN=$((TESTS_RUN + 1))
    if json_ok "$TMP/ap.out"; then _pass "valid JSON (cut on $t)"; else _fail "valid JSON (cut on $t)"; fi
    assert_contains "$TMP/ap.out" '… (keep any cd/env before it)\\nRun a test file' "the cut ends in … ($t)"
  done
}
# #66 R1: no detector file → allow (fail open).
test_godot_guard_missing_detector_allows() {
  mkdir -p "$TMP/nodet/hooks"; cp "$GODOT_GUARD" "$TMP/nodet/hooks/godot-guard.sh"
  ptu_in Bash '{"command":"Godot --headless --import ."}' > "$TMP/gg.in"; _gst=0
  sh "$TMP/nodet/hooks/godot-guard.sh" < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _gst=$?
  assert_eq 0 "$_gst" "exit 0 with no detector"
  assert_allowed "no detector: the call is allowed"
  assert_eq "" "$(cat "$TMP/ap.err")" "and nothing on stderr"
}
# AC7 allowed + Review Focus 4.
test_godot_guard_allows() {
  for c in \
    'Godot --version' \
    'Godot --help' \
    'Godot -h' \
    'Godot --path . -- -s' \
    'Godot --doctool docs' \
    'Godot --headless --path . --export-release Mac out.dmg' \
    'Godot --headless --path . --quit-after 5' \
    'Godot -e --path .' \
    'studio-test --file tests/unit/x.gd' \
    'studio-gate importer -- Godot --headless --path . --script res://x.gd' \
    'studio-gate godot -- Godot --headless --path . --script res://x.gd 2>&1 | tail -5' \
    'studio-gate godot -- $GODOT --headless --import .' \
    'echo \"Godot --headless --path .\"' \
    'echo \"a; Godot --headless --path .\"' \
    'grep -r godot --path' \
    'ls -la'; do
    godot_guard "{\"command\":\"$c\"}"
    assert_allowed "allowed: $c"
  done
}
# Fix round 1: heredoc bodies and comments are text; a real Godot call after them is not.
test_godot_guard_skips_heredocs_and_comments() {
  for c in \
    'cat > notes.md <<\"EOF\"\nGodot --headless --path . -gtest=res://a.gd\nEOF' \
    'cat > notes.md <<EOF\nGodot --headless --path .\nEOF\nls' \
    'cat <<-EOF\n\tGodot --headless --path .\n\tEOF' \
    'cat <<A <<B\nGodot --headless --path .\nA\nGodot --path .\nB' \
    'ls # Godot --headless --path .' \
    'ls\n# Godot --headless --path .\nls' \
    'echo a#b Godot --version'; do
    godot_guard "{\"command\":\"$c\"}"
    assert_allowed "allowed: $c"
  done
  godot_guard '{"command":"cat <<EOF\nGodot --headless --path .\nEOF\nGodot --headless --path ."}'
  assert_denied "a real Godot command after the heredoc end line"
  godot_guard '{"command":"cat <<EOF # note\nx\nEOF\nGodot --path ."}'
  assert_denied "a real Godot command after a heredoc with a trailing comment"
  godot_guard '{"command":"ls # c\nGodot --path ."}'
  assert_denied "a real Godot command on the line after a comment"
}
# Fix round 1: a single quote reaches the hook (POSIX awk escape, not \x27).
test_godot_guard_single_quotes() {
  _sq="'"
  godot_guard "{\"command\":\"${_sq}/Applications/Godot 4.app/Contents/MacOS/Godot${_sq} --headless --path .\"}"
  assert_denied "a single-quoted Godot path"
  godot_guard "{\"command\":\"echo ${_sq}Godot --headless --path .${_sq}\"}"
  assert_allowed "a single-quoted Godot text"
}
# Fix round 1: only the Godot binary variables count; wrappers; fast exit.
test_godot_guard_variables_wrappers_and_speed() {
  for c in \
    'nohup godot --headless --path .' \
    'gtimeout 5 godot --headless --path .' \
    'env -u FOO godot --headless --path .' \
    '${GODOT_PATH} --path .' \
    '$GODOT_BIN --path .'; do
    godot_guard "{\"command\":\"$c\"}"
    assert_denied "denied: $c"
  done
  for c in '$GODOT_PROJECT/x.sh --headless' '${GODOT_HOME}/x --path .'; do
    godot_guard "{\"command\":\"$c\"}"
    assert_allowed "allowed: $c"
  done
  _long="$(awk 'BEGIN { for (i = 0; i < 12000; i++) printf "echo abc; "; print "" }')"
  godot_guard "{\"command\":\"$_long\"}"
  assert_allowed "a long non-Godot command"
}
test_godot_guard_never_blocks_on_bad_input() {
  for raw in '' 'not json' '{"tool_name":"Bash"}' '{"tool_input":{"command":"Godot \"unterminated'; do
    _gst=0; printf '%s' "$raw" | sh "$GODOT_GUARD" > "$TMP/ap.out" 2>/dev/null || _gst=$?
    assert_eq 0 "$_gst" "exit 0 on bad input ($raw)"
    assert_allowed "and no decision ($raw)"
  done
}
DET_AWK="$STUDIO_DIR/bin/godot-cmd.awk"
# #67: the hook reads all of stdin before any exit (no SIGPIPE to Claude Code's writer).
test_guard_reads_stdin_without_detector() {
  mkdir -p "$TMP/nodet2/hooks"; cp "$GODOT_GUARD" "$TMP/nodet2/hooks/godot-guard.sh"
  awk 'BEGIN { printf "{\"tool_input\":{\"command\":\""; for (i = 0; i < 20000; i++) printf "echo abcdefgh; "; print "\"}}" }' > "$TMP/big.in"
  { cat "$TMP/big.in"; echo "$?" > "$TMP/big.st"; } | sh "$TMP/nodet2/hooks/godot-guard.sh" > "$TMP/ap.out" 2>&1
  assert_eq 0 "$(cat "$TMP/big.st")" "a 300 KB payload is read whole before the no-detector exit (no SIGPIPE)"
  assert_allowed "and the call is allowed"
}
_ue() { printf '%s' "$1" | LC_ALL=C awk -v mode=json -f "$DET_AWK"; }
# #67: \b \f and \u00XX (ASCII) decode; other \u stay literal.
test_guard_unesc_bf_u() {
  assert_eq "$(printf '1\tc\tgodot -s a.gd')" "$(_ue '{"command":"\u0067odot -s a.gd"}')" "\\u00XX decodes to its byte"
  assert_eq "$(printf '1\tc\tGodot -s a\010b\014c')" "$(_ue '{"command":"Godot -s a\bb\fc"}')" "\\b and \\f decode to BS and FF"
  assert_eq "$(printf '1\tc\tGodot -s \\u4e2d\\u0000')" "$(_ue '{"command":"Godot -s \u4e2d\u0000"}')" "a non-ASCII or NUL \\u stays literal"
  godot_guard '{"command":"Godot -s \u0022a b.gd\u0022"}'; assert_denied "a \\u0022 quote is a quote"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "valid JSON"; else _fail "valid JSON"; fi
}
# ---- #113: verdict m — a unit running the merge script (never naming it) ----
# mg_proj NAME VALUE — a git repo "$TMP/mg NAME" whose .studio/config.json sets
# merge_command to VALUE (JSON text); sets MQ (physical path).
mg_proj() {
  MQ="$TMP/mg $1"; mkdir -p "$MQ/.studio" "$MQ/.github/scripts"; ( cd "$MQ" && git init -q ) >/dev/null 2>&1
  printf '{\n  "engine": "godot4",\n  "merge_command": "%s"\n}\n' "$2" > "$MQ/.studio/config.json"
  MQ="$(cd "$MQ" && pwd -P)"
}
# mg_guard DIR JSON_CMD [TAG [START_DIR]] — the guard with cwd DIR, STUDIO_UNIT_TAG=TAG
# when given and not -, STUDIO_START_DIR when given; exit 0 asserted; stdout
# $TMP/ap.out, stderr $TMP/ap.err.
mg_guard() {
  # The payload's cwd is DIR, as Claude Code sends the session's cwd.
  printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$(cd "$1" && pwd -P)" "$2" > "$TMP/gg.in"; _gst=0
  ( cd "$1" || exit 9; unset STUDIO_UNIT_TAG STUDIO_START_DIR
    [ "${3:--}" = - ] || { STUDIO_UNIT_TAG="$3"; export STUDIO_UNIT_TAG; }
    [ -z "${4:-}" ] || { STUDIO_START_DIR="$4"; export STUDIO_START_DIR; }
    sh "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _gst=$?
  assert_eq 0 "$_gst" "the Godot guard exits 0"
}
# assert_m_denied MSG [SCRIPT] — an m deny naming SCRIPT (default
# .github/scripts/merge.sh), valid JSON, quiet stderr, no Godot use line.
assert_m_denied() {
  assert_denied "$1"
  assert_contains "$TMP/ap.out" "refused running the project's merge script \`${2:-.github/scripts/merge.sh}\` (merge_command) inside an overnight unit" "$1: the m sentence"
  assert_contains "$TMP/ap.out" 'naming the script in a command, a commit message or a ledger line is allowed' "$1: says naming it is fine"
  assert_not_contains "$TMP/ap.out" 'Run a test file' "$1: no Godot use line"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "$1: valid JSON"; else _fail "$1: valid JSON"; fi
  assert_eq "" "$(cat "$TMP/ap.err")" "$1: nothing on stderr"
}
MG_VAL='.github/scripts/merge.sh <pr>'
test_guard_merge_denied() {
  mg_proj d "$MG_VAL"
  for c in '.github/scripts/merge.sh 2189' 'bash .github/scripts/merge.sh 2189' 'sh -x .github/scripts/merge.sh 1' \
           'env A=1 .github/scripts/merge.sh 1 | tail -3' '. .github/scripts/merge.sh' 'timeout 60 .github/scripts/merge.sh 1' \
           'cd /x && \"$PWD/.github/scripts/merge.sh\" 7'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "denied in a unit: $c"
  done
  # Review fix 2: a relative path resolves against the call's cwd, so the script's own dir is no bypass.
  mg_guard "$MQ/.github/scripts" './merge.sh 2189' u1; assert_m_denied "cwd .github/scripts: ./merge.sh is the script"
}
test_guard_merge_allowed() {
  mg_proj a "$MG_VAL"
  for c in 'git add .github/scripts/merge.sh' 'git -C /w add .github/scripts/merge.sh tools/x.py' \
           'git commit -m \"KAN-1961: merge.sh tsc step runs at the build heap\"' 'bash -n .github/scripts/merge.sh' \
           'cat .github/scripts/merge.sh' 'grep -n x .github/scripts/merge.sh' 'sed -n 855,872p .github/scripts/merge.sh' \
           'studio-state ledger \"Repair: land — merge.sh refused #2189 at tsc\"' \
           'studio-state ledger \"Stop: T1 commit refused — git add .github/scripts/merge.sh\"' 'echo merge.sh' 'vim .github/scripts/merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "allowed in a unit: $c"
  done
}
test_guard_merge_shell_forms() {
  mg_proj s "$MG_VAL"
  mg_guard "$MQ" 'bash -o pipefail .github/scripts/merge.sh 1' u1; assert_m_denied "-o takes its word"
  mg_guard "$MQ" 'bash -- .github/scripts/merge.sh 1' u1; assert_m_denied "-- ends the options"
  for c in "bash -lc 'echo x'" 'bash -n -x .github/scripts/merge.sh' 'bash -xn .github/scripts/merge.sh' \
           'source ./other.sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "not m: $c"
  done
  mg_guard "$MQ" 'Godot --import . ; .github/scripts/merge.sh 1' u1
  assert_denied "Godot c and m in one call"
  assert_contains "$TMP/ap.out" 'Run it as: studio-gate godot -- Godot --import \. (keep any cd/env before it)\\ngame-dev: refused running the project' "c first, then m"
  assert_contains "$TMP/ap.out" 'Run a test file' "the use line follows when a Godot verdict is there"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "c+m: valid JSON"; else _fail "c+m: valid JSON"; fi
}
test_guard_merge_scope_and_fail_open() {
  mg_proj f "$MG_VAL"
  mg_guard "$MQ" '.github/scripts/merge.sh 1'; assert_allowed "outside a unit (no STUDIO_UNIT_TAG) a person may run it"
  assert_eq "" "$(cat "$TMP/ap.err")" "and nothing on stderr"
  mkdir -p "$TMP/mg plain"; ( cd "$TMP/mg plain" && git init -q ) >/dev/null 2>&1
  mg_guard "$TMP/mg plain" '.github/scripts/merge.sh 1' u1 "$MQ"; assert_m_denied "a configless tree reads STUDIO_START_DIR's"
  ( cd "$MQ" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && git worktree add -q --detach "$TMP/mg wt" ) >/dev/null 2>&1
  mg_guard "$TMP/mg wt" '.github/scripts/merge.sh 1' u1; assert_m_denied "a linked worktree without one reads the main worktree's"
  mkdir -p "$TMP/mg nogit/.studio"; cp "$MQ/.studio/config.json" "$TMP/mg nogit/.studio/"
  mg_guard "$TMP/mg nogit" '.github/scripts/merge.sh 1' u1; assert_allowed "outside git with no START: nothing read"
  mg_proj none x; printf '{"engine":"godot4"}\n' > "$MQ/.studio/config.json"
  mg_guard "$MQ" '.github/scripts/merge.sh 1' u1; assert_allowed "no merge_command: nothing guarded"
  mg_proj ro "$MG_VAL"; chmod 000 "$MQ/.studio/config.json"
  mg_guard "$MQ" '.github/scripts/merge.sh 1' u1; assert_allowed "an unreadable config: allowed"
  assert_eq "" "$(cat "$TMP/ap.err")" "quietly"
  chmod 644 "$MQ/.studio/config.json"
  mg_guard "$MQ" 'Godot --headless --path .' u1; assert_denied "the Godot verdicts still work in a unit"
}
test_guard_merge_unsafe_value() {
  mg_proj u1 './x$y.sh <pr>'
  mg_guard "$MQ" './x$y.sh 1' u1; assert_allowed "a \$ in the script: unguarded (fail open)"
  mg_guard "$MQ" 'Godot --import . ; ./x$y.sh 1' u1; assert_denied "a Godot call beside it is still refused"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "valid JSON beside an unsafe value"; else _fail "valid JSON beside an unsafe value"; fi
  mg_proj u2 "'./q.sh' <pr>"
  mg_guard "$MQ" './q.sh 1' u1; assert_m_denied "single quotes around the word are removed (and the leading ./)" q.sh
  mg_proj u3 'sh -e scripts/m.sh <pr>'
  mg_guard "$MQ" 'scripts/m.sh 1' u1; assert_m_denied "a sh-wrapped value guards its script" scripts/m.sh
}
# ---- Review fixes (#119): heredoc bodies are opaque, path-tail matching, interpreters, command -v ----
# A "$(cat <<'EOF' … EOF)" body is never read as commands, whatever quotes it holds.
test_guard_merge_heredoc_body() {
  mg_proj h "$MG_VAL"
  for c in 'git commit -m \"$(cat <<'"'"'EOF'"'"'\nfix: say \"hi\n.github/scripts/merge.sh is the runner job.\nEOF\n)\"' \
           'git commit -m \"$(cat <<EOF\nfix: it'"'"'s quick\n.github/scripts/merge.sh 2189\nEOF\n)\"' \
           'git commit -m \"$(cat <<-\"EOF\"\n\tsay \"x\n\t.github/scripts/merge.sh 1\n\tEOF\n)\"' \
           'gh pr create --title x --body \"$(cat <<'"'"'EOF'"'"'\n## Summary\n- it'"'"'s faster: `.github/scripts/merge.sh 1` no longer used\nEOF\n)\"' \
           'echo \"$(cat <<'"'"'EOF'"'"'\nsay \"x\n.github/scripts/merge.sh 1' \
           'echo \"$(unclosed \"x\n.github/scripts/merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "a heredoc body or an unclosed \$( is opaque: $c"
  done
  mg_guard "$MQ" 'x=\"$(date)\"; .github/scripts/merge.sh 1' u1; assert_m_denied "after a closed \"\$(…)\" parsing goes on"
  mg_guard "$MQ" 'git commit -m \"$(cat <<'"'"'EOF'"'"'\nbody \"x\nEOF\n)\" && .github/scripts/merge.sh 1' u1; assert_m_denied "and after a heredoc \"\$(…)\" too"
  godot_guard '{"command":"Godot --import . ; echo \"$(cat <<'"'"'EOF'"'"'\nit'"'"'s \"x\nEOF\n)\""}'; assert_denied "a Godot call beside a heredoc body is still refused"
  _many="$(awk 'BEGIN { for (i = 0; i < 3000; i++) printf "$( "; }')"
  mg_guard "$MQ" "echo \\\"$_many\\\"" u1; assert_allowed "3000 unclosed \$( fail open"
}
# Review fix 2: relative paths resolve against the call's cwd, and cd segments
# move it; an unresolvable cd fails closed for the script's basename only.
test_guard_merge_cwd_and_cd() {
  mg_proj cd "$MG_VAL"; mkdir -p "$MQ/other" "$MQ/web-tools"; : > "$MQ/other/merge.sh"
  for c in 'cd .github/scripts && ./merge.sh 1' 'cd .github/scripts; ./merge.sh 1' '(cd .github/scripts; sh merge.sh 1)' \
           '(cd .github/scripts && ./merge.sh 1)' 'cd .github && cd scripts && ./merge.sh 1' 'cd web-tools && ../.github/scripts/merge.sh 1' \
           'cd \"$D\" && ./merge.sh 1' 'cd $(git rev-parse --show-toplevel)/x && ./merge.sh 1' 'cd ~/x && sh merge.sh' 'pushd .github/scripts && ./merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "cd then the script: $c"
  done
  mg_guard "$MQ/web-tools" '../.github/scripts/merge.sh 1' u1; assert_m_denied "cwd web-tools: ../.github/scripts/merge.sh"
  for c in 'cd other && ./merge.sh 1' 'cd other && sh merge.sh' '(cd .github/scripts); ./merge.sh 1' 'cd \"$D\" && ./build.sh' \
           'cd .github/scripts && cat merge.sh' 'cd .github/scripts && git add merge.sh' 'cd .github/scripts && bash -n merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "not the script: $c"
  done
  mg_guard "$MQ/other" './merge.sh 1' u1; assert_allowed "cwd other: an unrelated merge.sh"
  mg_guard "$MQ/.github/scripts" 'git commit -m \"$(cat <<'"'"'EOF'"'"'\n./merge.sh is fixed\nEOF\n)\"' u1; assert_allowed "commit text naming it from its dir"
}
# Review 2 (#119): a cd that may not have run widens the cwd set; spelling,
# case, absolute wrappers and indirect shells never hide the merge script.
_q="'"
test_guard_merge_review2_cd() {
  mg_proj r2 'merge.sh <pr>'; mkdir -p "$MQ/docs"; : > "$MQ/merge.sh"
  for c in 'true || cd docs; ./merge.sh 1' 'cd nope; ./merge.sh 1' 'cd docs; ./merge.sh 1' 'cd docs | ./merge.sh 1' \
           'f(){ cd docs; }; ./merge.sh 1' 'cd docs & ./merge.sh 1' 'if false; then cd docs; fi; ./merge.sh 1' \
           'false && cd docs; ./merge.sh 1' 'cd docs && x || ./merge.sh 1' \
           'pushd +1 && ./merge.sh 1' 'cd -L docs; ./merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "a cd that may not have run: $c" merge.sh
  done
  # Guards: denied before review 2 too, kept so they stay denied.
  for c in 'cd docs && cd .. && ./merge.sh 1' 'cd - && ./merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "guard: $c" merge.sh
  done
  for c in 'cd docs && ./merge.sh 1' 'cd nope && ./merge.sh 1' '(cd docs; x); cd docs && ./merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "a cd that starts its list, && after it: $c"
  done
}
test_guard_merge_review2_spelling() {
  mg_proj r2s 'merge.sh <pr>'
  for c in "./mer${_q}${_q}ge.sh 1" './merge\\.sh 1' './mer\"ge\".sh 1' './mer\\\nge.sh 1' './MERGE.sh 1' './Merge.SH 1' \
           '/usr/bin/env ./merge.sh 1' '/usr/bin/nice ./merge.sh 1' '/usr/bin/time ./merge.sh 1' '/usr/bin/nohup ./merge.sh 1' \
           'eval ./merge.sh 1' 'ksh ./merge.sh 1' 'mksh ./merge.sh' 'csh ./merge.sh' 'tcsh ./merge.sh' \
           'sh < merge.sh' 'bash <merge.sh' 'exec -a x ./merge.sh 1' './merg*.sh 1' './m?rge.sh 1' \
           'bash <<< ./merge.sh' 'bash <<<./merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "spelled, cased, wrapped or indirect: $c" merge.sh
  done
  for c in 'cat merge.sh' 'git add MERGE.sh' 'echo ./merg*.sh' 'ls ./m?rge.sh' 'sh -n merge.sh' 'cat <<< ./merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "a mention, not a run: $c"
  done
}
# Review 2 (#119): invalid bytes in config.json under a UTF-8 locale do not empty the script (sed runs under LC_ALL=C).
test_guard_merge_review2_locale() {
  mg_proj r2l 'merge.sh <pr>'; printf '{\n  "engine": "g\377odot",\n  "merge_command": "merge.sh <pr>"\n}\n' > "$MQ/.studio/config.json"
  printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"./merge.sh 1"}}\n' "$MQ" > "$TMP/gg.in"
  ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 sh "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_m_denied "an invalid byte in config.json under a UTF-8 locale" merge.sh
}
# Review 3 (#119): [ and [[ run words, ! before a cd, eval and builtin cd,
# $'…' quoting, a shell fed by a pipe, sh - and 0<, options with an argument,
# an awk error, and a long chain of cds.
test_guard_merge_review3() {
  mg_proj r3 'merge.sh <pr>'; mkdir -p "$MQ/docs"; : > "$MQ/merge.sh"
  for c in 'if [[ -d docs ]]; then ./merge.sh 1; fi' '[ -x ./merge.sh ] && ./merge.sh 1' '! cd nope && ./merge.sh 1' \
           'cd docs && eval cd .. && ./merge.sh 1' 'cd docs && builtin cd .. && ./merge.sh 1' \
           "./merge.s\$${_q}h${_q} 1" './merge.s$\"h\" 1' "bash \$${_q}merge.sh${_q}" \
           'echo ./merge.sh | sh' 'cat merge.sh | bash' 'sh - < merge.sh' 'sh 0<merge.sh' \
           'bash -O extglob merge.sh' 'bash --rcfile x merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "review 3: $c" merge.sh
  done
  for c in '[ -f merge.sh ]' 'test -x ./merge.sh' '[[ -x merge.sh ]] && echo ok' 'cd docs &&\n./merge.sh 1' 'echo hi | sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "review 3, not a run: $c"
  done
  godot_guard '{"command":"[ -f x ] && godot --headless -s a.gd"}'; assert_denied "a [ test before a Godot run (the detector does not crash)"
}
# Review 3 (#119): an awk error never means allow.
test_guard_merge_review3_awk_error() {
  mkdir -p "$TMP/brk/hooks" "$TMP/brk/bin"; cp "$GODOT_GUARD" "$TMP/brk/hooks/godot-guard.sh"
  printf 'BEGIN { exit 2 }\n' > "$TMP/brk/bin/godot-cmd.awk"
  mg_proj r3e 'merge.sh <pr>'
  for c in './merge.sh 1' 'Godot --headless --import .'; do
    printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$MQ" "$c" > "$TMP/gg.in"
    ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 sh "$TMP/brk/hooks/godot-guard.sh" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
    assert_denied "the detector failed: $c is refused"
    assert_contains "$TMP/ap.out" 'could not parse' "and says the guard could not parse it ($c)"
    TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "valid JSON ($c)"; else _fail "valid JSON ($c)"; fi
  done
  printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls -la"}}\n' "$MQ" > "$TMP/gg.in"
  ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 sh "$TMP/brk/hooks/godot-guard.sh" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_allowed "the detector failed on a text naming neither script nor Godot: allowed"
}
# Review 3 (#119): the cwd set stays bounded; 40 cds finish under 1 s and fail closed by basename.
test_guard_merge_review3_many_cds() {
  mg_proj r3t 'merge.sh <pr>'
  _cds=""; _n=0; while [ "$_n" -lt 40 ]; do _cds="${_cds}cd a$_n; "; _n=$((_n + 1)); done
  _ands=""; _n=0; while [ "$_n" -lt 40 ]; do _ands="${_ands}cd d$_n \&\& make; "; _n=$((_n + 1)); done
  for c in "${_cds}./merge.sh 1" "${_ands}./merge.sh 1"; do
    printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$MQ" "$c" > "$TMP/gg.in"
    _el="$(cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 perl -MTime::HiRes=time -e '$t = time; $p = fork; if (!$p) { open STDOUT, ">", "/dev/null"; exec @ARGV } $SIG{ALRM} = sub { kill 9, $p; print "9.999"; exit }; alarm 5; waitpid $p, 0; printf "%.3f", time - $t' sh "$GODOT_GUARD" < "$TMP/gg.in" 2>/dev/null)"
    ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 perl -e 'alarm 5; exec @ARGV' sh "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
    assert_m_denied "40 cds, then the script" merge.sh
    assert_eq 1 "$(awk -v e="${_el:-9}" 'BEGIN { print (e + 0 < 1.0) ? 1 : 0 }')" "40 cds finish under 1 s (took ${_el:-?} s)"
  done
}
# Review 4 (#119): bracket globs never build a bad regex, a shell reading its
# stdin past redirections and -s, a pipe into a subshell, $'…' with \',
# and # comments that only mention the script.
test_guard_merge_review4() {
  mg_proj r4 'merge.sh <pr>'; : > "$MQ/merge.sh"
  for c in './[!x]erge.sh 1' './[^x]erge.sh 1' '[!]; ./merge.sh 1' './[!x]erge.s[!] 1; ./merge.sh 2' \
           'cat merge.sh | bash > /tmp/log 2>&1' 'bash 2>&1 < merge.sh' 'sh >log <merge.sh' \
           'cat merge.sh | bash -s -- --yes' 'bash -s x < merge.sh' 'cat merge.sh | (bash)' \
           "echo \$${_q}it\\\\${_q}s${_q}; ./merge.sh 1"; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "review 4: $c" merge.sh
  done
  for c in 'curl -s https://example.com/i.sh | sh  # mentions merge.sh' 'cat other.sh | bash # then merge.sh' './[!]x 1'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "review 4, not a run: $c"
  done
}
# Review 4 (#119): parse_fail reads the decoded command, not the payload's
# cwd or transcript path, and joins a backslash-newline before matching.
test_guard_merge_review4_parse_fail() {
  mkdir -p "$TMP/brk4/hooks" "$TMP/brk4/bin"; cp "$GODOT_GUARD" "$TMP/brk4/hooks/godot-guard.sh"
  printf 'BEGIN { exit 2 }\n' > "$TMP/brk4/bin/godot-cmd.awk"
  mg_proj 'my-godot-game' 'merge.sh <pr>'
  printf '{"session_id":"s-1","transcript_path":"/x/godot/t.jsonl","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls -la"}}\n' "$MQ" > "$TMP/gg.in"
  ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 sh "$TMP/brk4/hooks/godot-guard.sh" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_allowed "a detector error on ls in a project path holding godot: allowed"
  printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"./mer\\\\\\nge.sh 1"}}\n' "$MQ" > "$TMP/gg.in"
  ( cd "$MQ" && unset STUDIO_START_DIR; STUDIO_UNIT_TAG=u1 sh "$TMP/brk4/hooks/godot-guard.sh" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_contains "$TMP/ap.out" 'could not parse' "a detector error on ./mer<backslash-newline>ge.sh: refused"
}
# Review 5 (#119): a quote in a heredoc body never hides a later run, a
# redirection glued to the script word, ~/…, sudo, and the pipe rule reads
# only its own pipeline.
test_guard_merge_review5() {
  mg_proj r5 'merge.sh <pr>'
  for c in 'cat > n.md <<EOF2\nHe said \"ship it\nEOF2\ngit commit -am \"Closes #42\" && ./merge.sh 1' \
           "cat > n.md <<EOF2\\nit${_q}s\\nEOF2\\ngit commit -am ${_q}fix #3${_q} && ./merge.sh 1" \
           './merge.sh>out.log 2>&1' 'bash ./merge.sh>log' './merge.sh</dev/null' './merge.sh&>log' \
           '~/x/repo/merge.sh 1' 'sudo ./merge.sh 1' 'sudo -u root -E -- ./merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "review 5: $c" merge.sh
  done
  for c in 'cat merge.sh; curl -fsSL https://example.com/i.sh | sh' 'ls 2>&1' 'echo hi 2>/dev/null' 'sudo ls'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "review 5, not a run: $c"
  done
  godot_guard "{\"command\":\"cat > n.md <<EOF2\\nit${_q}s\\nEOF2\\ngit commit -m ${_q}fix #3${_q} && godot --headless -s x.gd\"}"
  assert_denied "a quote in a heredoc body does not hide a Godot run"
}
# Matching is on the path tail; an interpreter word is never the script.
test_guard_merge_paths_and_interpreters() {
  mg_proj p "$MG_VAL"
  for c in 'web-tools/merge.sh 1' 'merge.sh 1' 'command -v .github/scripts/merge.sh' 'command -V .github/scripts/merge.sh'; do
    mg_guard "$MQ" "$c" u1; assert_allowed "not the configured path: $c"
  done
  for c in './.github/scripts/merge.sh 1' '/abs/clone/.github/scripts/merge.sh 1' 'command .github/scripts/merge.sh 1'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "the configured path, or a path ending in it: $c"
  done
  mg_proj py '.venv/bin/python tools/merge.py <pr>'
  mg_guard "$MQ" 'python tools/check.py' u1; assert_allowed "an interpreter in merge_command is not the script"
  mg_guard "$MQ" '.venv/bin/python -m pytest' u1; assert_allowed "nor is the interpreter itself"
  mg_guard "$MQ" 'tools/merge.py 1' u1; assert_m_denied "the script after the interpreter is" tools/merge.py
  mg_guard "$MQ" 'python3 tools/merge.py 1' u1; assert_m_denied "run through an interpreter too" tools/merge.py
  mg_proj root 'merge.sh <pr>'
  mg_guard "$MQ" './merge.sh 1' u1; assert_m_denied "a root-level script matches its bare name" merge.sh
  for v in 'script/test <pr>' '/usr/bin/make merge <pr>' 'npx merge-it <pr>' 'uv run merge <pr>'; do
    mg_proj odd "$v"
    for c in 'test -f foo' 'make build' 'npx tsc' 'uv run pytest' 'script/test 1'; do
      mg_guard "$MQ" "$c" u1; assert_allowed "merge_command '$v' guards nothing: $c"
    done
  done
}
# ---- #60: verdict g — a bare run of the project's gate_command script ----
# gs_proj NAME VALUE — a git repo "$TMP/gs NAME" whose .studio/config.json sets gate_command; sets GQ (physical).
gs_proj() { GQ="$TMP/gs $1"; mkdir -p "$GQ/.studio" "$GQ/.github/scripts"; ( cd "$GQ" && git init -q ) >/dev/null 2>&1
  printf '{\n  "gate_command": "%s"\n}\n' "$2" > "$GQ/.studio/config.json"; GQ="$(cd "$GQ" && pwd -P)"; }
# gs_guard DIR JSON_CMD [START_DIR] — the guard with cwd DIR (and STUDIO_START_DIR), outside a unit; exit 0 asserted; stdout $TMP/ap.out.
gs_guard() { printf '{"session_id":"s-1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$(cd "$1" && pwd -P)" "$2" > "$TMP/gg.in"; _gst=0
  ( cd "$1" || exit 9; unset STUDIO_UNIT_TAG STUDIO_START_DIR; [ -z "${3:-}" ] || { STUDIO_START_DIR="$3"; export STUDIO_START_DIR; }; sh "$GODOT_GUARD" ) \
    < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _gst=$?
  assert_eq 0 "$_gst" "the Godot guard exits 0"; }
# assert_g_denied MSG [SEGMENT_BRE] — a g deny naming the alternatives (and the retry segment), valid JSON, quiet stderr.
assert_g_denied() { assert_denied "$1"
  assert_contains "$TMP/ap.out" "refused a direct run of the project's gate script" "$1: the g sentence"
  assert_contains "$TMP/ap.out" 'studio-test --file' "$1: names studio-test --file"
  assert_contains "$TMP/ap.out" 'studio-gate <who> -- ' "$1: names studio-gate"
  [ -z "${2:-}" ] || assert_contains "$TMP/ap.out" "studio-gate <who> -- $2 (keep any cd/env before it)\." "$1: the retry is the segment"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "$1: valid JSON"; else _fail "$1: valid JSON"; fi
  assert_eq "" "$(cat "$TMP/ap.err")" "$1: nothing on stderr"; }
test_guard_gate_script_denied() {
  gs_proj d .github/scripts/run-tests.sh
  gs_guard "$GQ" '.github/scripts/run-tests.sh > /tmp/g.log 2>&1; echo $?'
  assert_g_denied "redirected bare run" '\.github/scripts/run-tests\.sh > /tmp/g\.log 2>&1'
  assert_contains "$TMP/ap.out" 'gate script `.github/scripts/run-tests.sh` (gate_command)' "it names the script"
  gs_guard "$GQ" 'sh .github/scripts/run-tests.sh'; assert_g_denied "sh G" 'sh \.github/scripts/run-tests\.sh'
  # Review fix 2: a relative path resolves against the call's cwd and the command's cd segments.
  for c in './run-tests.sh' 'bash run-tests.sh' '. run-tests.sh'; do
    gs_guard "$GQ/.github/scripts" "$c"; assert_g_denied "from the script's dir (the call's cwd): $c"
  done
  for c in 'bash .github/scripts/run-tests.sh' '. .github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "from the root: $c"
  done
  gs_guard "$GQ" 'cd . && env A=1 timeout 60 .github/scripts/run-tests.sh | tail -5'
  assert_g_denied "wrappers dropped, the pipe outside" '\.github/scripts/run-tests\.sh'
  # Review fix 2: a cd moves the cwd, so after cd x the same words name x/.github/…, not the gate script.
  gs_guard "$GQ" 'cd x && env A=1 timeout 60 .github/scripts/run-tests.sh | tail -5'; assert_allowed "after cd x the path is x/.github/scripts/run-tests.sh"
  gs_guard "$GQ" 'Godot --import . ; .github/scripts/run-tests.sh'
  assert_contains "$TMP/ap.out" '(keep any cd/env before it)\\ngame-dev: refused a direct run' "c, then g"
  gs_guard "$GQ" '.github/scripts/run-tests.sh; Godot --path .'
  assert_contains "$TMP/ap.out" 'while it runs\..*\\ngame-dev: refused a raw headless' "g, then a"
}
test_guard_gate_script_allowed() {
  gs_proj a .github/scripts/run-tests.sh
  for c in 'studio-gate t -- .github/scripts/run-tests.sh' 'studio-setup gate' 'studio-test' \
           'cat .github/scripts/run-tests.sh' 'grep x .github/scripts/run-tests.sh' 'bash -n .github/scripts/run-tests.sh' \
           'vim .github/scripts/run-tests.sh' 'echo run-tests.sh' 'ls .github/scripts' 'git add .github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_allowed "allowed: $c"
  done
}
test_guard_gate_command_sources() {
  gs_proj top scripts/top.sh; _top="$GQ"; gs_proj start scripts/start.sh; _start="$GQ"
  gs_guard "$_top" 'scripts/top.sh'; assert_g_denied "(1) the tree's gate_command"
  gs_guard "$_top" 'scripts/start.sh' "$_start"; assert_allowed "the tree wins over STUDIO_START_DIR"
  mkdir -p "$TMP/gs plain"; ( cd "$TMP/gs plain" && git init -q ) >/dev/null 2>&1
  gs_guard "$TMP/gs plain" 'scripts/start.sh' "$_start"; assert_g_denied "(2) a configless tree reads STUDIO_START_DIR's"
  gs_proj main scripts/main.sh
  ( cd "$GQ" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && git worktree add -q --detach "$TMP/gs wt" ) >/dev/null 2>&1
  gs_guard "$TMP/gs wt" 'scripts/main.sh'; assert_g_denied "(3) a linked worktree without one reads the main worktree's"
  gs_proj empty ''; gs_guard "$GQ" 'scripts/start.sh' "$_start"; assert_g_denied "an empty value falls through to START"
  for v in 'npm test' 'make check' 'studio-test'; do
    gs_proj plainv "$v"
    for c in 'npm test' 'npm run x' 'make check' 'studio-test'; do gs_guard "$GQ" "$c"; assert_allowed "gate_command '$v' guards nothing: $c"; done
  done
  gs_proj mini x; printf '{"engine":"godot4","gate_command":"sh -x ./ci.sh"}\n' > "$GQ/.studio/config.json"
  gs_guard "$GQ" './ci.sh'; assert_g_denied "minified config, sh-wrapped value: the script"
  gs_guard "$GQ" 'sh -x ./ci.sh'; assert_g_denied "and its sh form"
}
test_guard_gate_fail_open() {
  gs_proj ro .github/scripts/run-tests.sh; chmod 000 "$GQ/.studio/config.json"
  gs_guard "$GQ" '.github/scripts/run-tests.sh'; assert_allowed "an unreadable config: allowed"
  assert_eq "" "$(cat "$TMP/ap.err")" "quietly"; chmod 644 "$GQ/.studio/config.json"
  mkdir -p "$TMP/gs nogit/.studio"; cp "$GQ/.studio/config.json" "$TMP/gs nogit/.studio/"
  gs_guard "$TMP/gs nogit" '.github/scripts/run-tests.sh'; assert_allowed "outside git with no START: nothing read"
  mkdir -p "$TMP/gs-path"; for t in awk sed cat dirname head; do ln -sf "$(command -v "$t")" "$TMP/gs-path/$t"; done
  ptu_in Bash '{"command":".github/scripts/run-tests.sh"}' > "$TMP/gg.in"
  ( cd "$GQ" && unset STUDIO_UNIT_TAG STUDIO_START_DIR && PATH="$TMP/gs-path" "$(command -v sh)" "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_g_denied "no git on PATH: the config is still found (the hook runs no git)"
  ptu_in Bash '{"command":"Godot --headless --import ."}' > "$TMP/gg.in"
  ( cd "$GQ" && unset STUDIO_UNIT_TAG STUDIO_START_DIR && PATH="$TMP/gs-path" "$(command -v sh)" "$GODOT_GUARD" ) < "$TMP/gg.in" > "$TMP/ap.out" 2> "$TMP/ap.err"
  assert_denied "the Godot verdicts still work without git"
  gs_proj ev ''; gs_guard "$GQ" '.github/scripts/run-tests.sh'; assert_allowed "an empty gate_command: allowed"
}
test_guard_gate_unsafe_value() {   # Review Focus 1
  gs_proj u1 './x$y.sh'; gs_guard "$GQ" './x$y.sh'; assert_allowed "a \$ in the script: unguarded"
  gs_guard "$GQ" 'Godot --import . ; ./x$y.sh'; assert_denied "a Godot call beside it is refused"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "valid JSON beside \$"; else _fail "valid JSON beside \$"; fi
  gs_proj u2 './a\\b.sh'; gs_guard "$GQ" 'Godot --import .'; assert_denied "a backslash value leaves the Godot verdicts"
  TESTS_RUN=$((TESTS_RUN + 1)); if json_ok "$TMP/ap.out"; then _pass "valid JSON beside a backslash"; else _fail "valid JSON beside a backslash"; fi
  assert_not_contains "$TMP/ap.out" 'gate script' "and is unguarded"
  gs_proj u3 "'./q.sh'"; gs_guard "$GQ" './q.sh'; assert_g_denied "quotes removed"
}
# ---- #63 item 3: sh -c, "$(…)" and backticks are followed (json only, depth 3) ----
_wrap() { printf "sh -c '%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
_jstr() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
test_guard_sh_c_recursion() {
  gg_c 'sh -c \"godot -s a.gd\"' 'godot -s a.gd'
  gg_c "bash -lc 'godot --import'" 'godot --import'
  gg_c "sh -c \\\"sh -c 'godot -s x'\\\"" 'godot -s x'
  godot_guard "{\"command\":\"studio-gate x -- sh -c 'godot -s a.gd'\"}"; assert_allowed "a shell under studio-gate is the gate's"
  _d3="$(_wrap "$(_wrap "$(_wrap 'godot -s x')")")"; _d4="$(_wrap "$_d3")"
  godot_guard "{\"command\":\"$(_jstr "$_d3")\"}"; assert_denied "depth 3 is followed"
  assert_contains "$TMP/ap.out" 'studio-gate godot -- godot -s x (keep' "the retry is the innermost segment"
  godot_guard "{\"command\":\"$(_jstr "$_d4")\"}"; assert_allowed "depth 4 is ignored (fail open)"
  gs_proj rc .github/scripts/run-tests.sh
  gs_guard "$GQ" 'sh -c \".github/scripts/run-tests.sh > /tmp/x 2>&1\"'; assert_g_denied "G inside sh -c" '\.github/scripts/run-tests\.sh > /tmp/x 2>&1'
  gs_guard "$GQ" 'echo \"$(.github/scripts/run-tests.sh)\"'; assert_g_denied "G inside \"\$(…)\""
}
test_guard_quoted_subst_and_backticks() {
  gg_c 'echo \"$(godot -s a.gd)\"' 'godot -s a.gd'
  gg_c 'echo `godot -s a.gd`' 'godot -s a.gd'
  gg_c 'x=\"`godot --import`\"' 'godot --import'
  gg_c 'x=$(godot -s a.gd)' 'godot -s a.gd'
  godot_guard '{"command":"echo \"$(cd x && (godot -s \"a b.gd\"))\"; ls"}'; assert_denied "nested parens and quotes in \"\$(…)\""
  for c in 'echo \"$(echo \")\")\"; Godot --version' 'echo \"$((godot))\"' "echo '\$(godot -s a.gd)' '\`godot -s a.gd\`'" \
           'echo \"$(godot -s a.gd' 'echo `godot -s a.gd'; do
    godot_guard "{\"command\":\"$c\"}"; assert_allowed "allowed: $c"; done
}
test_guard_shell_options() {   # Review Focus 2
  gg_c 'bash --norc -c \"godot -s a.gd\"' 'godot -s a.gd'
  gg_c 'sh -e -x -c \"godot --import\"' 'godot --import'
  gs_proj so .github/scripts/run-tests.sh
  for c in 'bash -o pipefail .github/scripts/run-tests.sh' 'sh -eo pipefail .github/scripts/run-tests.sh' 'bash --norc .github/scripts/run-tests.sh' '/bin/sh -- .github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "g: $c"; done
  gs_guard "$GQ" 'sh -n -x .github/scripts/run-tests.sh'; assert_allowed "a syntax check is not a run"
  mg_proj rc ".github/scripts/merge.sh <pr>"
  mg_guard "$MQ" "sh -c '.github/scripts/merge.sh 1'" u1; assert_m_denied "the merge script inside sh -c, in a unit"
}
test_guard_md_mode_unchanged() {
  printf '```sh\nsh -c "godot -s a.gd"\necho "$(godot -s a.gd)" `godot --import`\n.github/scripts/run-tests.sh\n```\nRun `bash -lc '"'"'godot --import'"'"'` here.\n' > "$TMP/mdu.md"
  assert_eq "" "$(LC_ALL=C awk -v mode=md -v gs=.github/scripts/run-tests.sh -f "$DET_AWK" "$TMP/mdu.md")" "md rows: no nesting, no g"
  LC_ALL=C awk -v mode=md -v out=rewrite -v gs=x.sh -f "$DET_AWK" "$TMP/mdu.md" > "$TMP/mdu.out"
  TESTS_RUN=$((TESTS_RUN + 1)); if cmp -s "$TMP/mdu.md" "$TMP/mdu.out"; then _pass "md rewrite byte-identical"; else _fail "md rewrite byte-identical"; fi
}
# ---- Review fixes (#125): heredoc bodies in "$(…)" stay opaque under the recursion; g by path tail ----
_q="'"
test_guard_gate_heredoc_bodies() {
  gs_proj hb .github/scripts/run-tests.sh
  printf '{\n  "gate_command": ".github/scripts/run-tests.sh",\n  "merge_command": ".github/scripts/merge.sh <pr>"\n}\n' > "$GQ/.studio/config.json"
  _pr="gh pr create --title x --body \\\"\$(cat <<${_q}EOF${_q}\\n## Summary\\n- it${_q}s faster: \`godot --headless --path .\` no longer used\\nEOF\\n)\\\""
  _cm="git commit -m \\\"\$(cat <<${_q}EOF${_q}\\nfix: the gate doesn${_q}t hang\\n\\n\`.github/scripts/run-tests.sh\` no longer waits.\\n\`.github/scripts/merge.sh 1\` neither.\\nEOF\\n)\\\""
  _oq="git commit -m \\\"\$(cat <<${_q}EOF${_q}\\nfix: say \\\"hi\\n.github/scripts/merge.sh is the runner job.\\n.github/scripts/run-tests.sh too\\nEOF\\n)\\\""
  for c in "$_pr" "$_cm" "$_oq" "echo \\\"\$(cat <<EOF\\n\`godot -s a.gd\`" "echo \\\"\$(cat <<-${_q}X${_q}\\n\\t\`.github/scripts/run-tests.sh\`\\n\\tX\\n)\\\""; do
    gs_guard "$GQ" "$c"; assert_allowed "a heredoc body is text, in every session: $c"
    mg_guard "$GQ" "$c" u1; assert_allowed "and in a unit: $c"
  done
  gs_guard "$GQ" "x=\\\"\$(cat <<${_q}EOF${_q}\\nit${_q}s\\nEOF\\n)\\\"; .github/scripts/run-tests.sh"; assert_g_denied "a run after the heredoc \"\$(…)\" is still g"
  gs_guard "$GQ" "echo \\\"\$(cat <<EOF\\nx\\nEOF\\ngodot -s a.gd)\\\""; assert_denied "a command after the heredoc, inside the \"\$(…)\", is followed"
}
test_guard_gate_cwd_and_cd() {
  gs_proj cd .github/scripts/run-tests.sh; mkdir -p "$GQ/other"; : > "$GQ/other/run-tests.sh"
  for c in 'cd .github/scripts && ./run-tests.sh' 'cd .github/scripts; ./run-tests.sh' '(cd .github/scripts; sh run-tests.sh)' \
           'cd \"$D\" && ./run-tests.sh' 'sh -c \"cd .github/scripts && ./run-tests.sh\"' 'echo \"$(cd .github/scripts && ./run-tests.sh)\"'; do
    gs_guard "$GQ" "$c"; assert_g_denied "cd then the gate script: $c"
  done
  for c in 'cd other && ./run-tests.sh' '(cd .github/scripts); ./run-tests.sh' 'cd \"$D\" && ./build.sh' 'cd .github/scripts && cat run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_allowed "not the gate script: $c"
  done
  gs_guard "$GQ/other" './run-tests.sh'; assert_allowed "cwd other: an unrelated run-tests.sh"
}
# Review 2 (#125): the gate script through a cd that may not have run, other
# spellings, absolute wrappers, eval text, here-strings and heredocs fed to a
# shell, a shell's stdin and globs.
test_guard_gate_review2() {
  gs_proj r2 .github/scripts/run-tests.sh
  for c in 'false && cd x; .github/scripts/run-tests.sh' 'cd x; .github/scripts/run-tests.sh' 'true || cd x; .github/scripts/run-tests.sh' \
           '.GitHub/scripts/Run-Tests.sh' ".github/scripts/run-t${_q}${_q}ests.sh" '/usr/bin/env .github/scripts/run-tests.sh' \
           'eval .github/scripts/run-tests.sh' 'eval \"cd .github/scripts && ./run-tests.sh\"' \
           'bash <<< .github/scripts/run-tests.sh' 'bash <<< \"cd .github/scripts; ./run-tests.sh\"' \
           "bash <<${_q}EOF${_q}\\n.github/scripts/run-tests.sh\\nEOF" 'sh <<EOF\ncd .github/scripts && ./run-tests.sh\nEOF' \
           'sh < .github/scripts/run-tests.sh' 'ksh .github/scripts/run-tests.sh' 'exec -a x .github/scripts/run-tests.sh' \
           '.github/scripts/run-*.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "review 2: $c"
  done
  for c in 'cd x && .github/scripts/run-tests.sh' "cat <<${_q}EOF${_q}\\n.github/scripts/run-tests.sh\\nEOF" \
           'cat <<< .github/scripts/run-tests.sh' 'eval echo .github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_allowed "review 2, text not a run: $c"
  done
  mg_proj r2m 'merge.sh <pr>'
  for c in "bash <<${_q}EOF${_q}\\n./merge.sh 1\\nEOF" 'eval \"./merge.sh 1\"'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "review 2, the merge script fed to a shell: $c" merge.sh
  done
  # Guard: denied before review 2 too, kept so it stays denied.
  mg_guard "$MQ" 'bash <<< \"cd x; ./merge.sh 1\"' u1; assert_m_denied "guard: a here-string naming the merge script" merge.sh
}
# Review 3 (#125): the gate script after [ and [[, through eval cd and
# builtin cd, $'…', a pipe into a shell, sh - and 0<, and option arguments.
test_guard_gate_review3() {
  gs_proj r3 .github/scripts/run-tests.sh; mkdir -p "$GQ/docs"
  for c in '[ -x .github/scripts/run-tests.sh ] && .github/scripts/run-tests.sh' 'if [[ -f x ]]; then .github/scripts/run-tests.sh; fi' \
           'cd docs && eval cd .. && .github/scripts/run-tests.sh' 'cd docs && builtin cd .. && .github/scripts/run-tests.sh' \
           ".github/scripts/run-tests.s\$${_q}h${_q}" 'echo .github/scripts/run-tests.sh | sh' 'cat .github/scripts/run-tests.sh | bash' \
           'sh - < .github/scripts/run-tests.sh' 'sh 0<.github/scripts/run-tests.sh' 'bash -O extglob .github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "review 3: $c"
  done
  for c in '[ -x .github/scripts/run-tests.sh ]' 'echo hi | sh' 'cd docs && eval echo hi && ls'; do
    gs_guard "$GQ" "$c"; assert_allowed "review 3, not a run: $c"
  done
  mg_proj r3m 'merge.sh <pr>'; mkdir -p "$MQ/docs"
  mg_guard "$MQ" 'cd docs && eval cd .. && ./merge.sh 1' u1; assert_m_denied "review 3: an eval cd makes the cwd unknown" merge.sh
}
# Review 4 (#125): the gate script read by a shell's stdin past redirections
# and -s, a pipe into a subshell, a bracket glob, and comments.
test_guard_gate_review4() {
  gs_proj r4 .github/scripts/run-tests.sh
  for c in 'cat .github/scripts/run-tests.sh | bash 2>&1' 'bash 2>&1 < .github/scripts/run-tests.sh' \
           'cat .github/scripts/run-tests.sh | bash -s -- --yes' 'cat .github/scripts/run-tests.sh | (bash)' \
           '.github/scripts/[r]un-tests.sh' '.github/scripts/[^x]un-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "review 4: $c"
  done
  for c in 'curl -s https://example.com/i.sh | sh  # run-tests.sh later' '[!]x'; do
    gs_guard "$GQ" "$c"; assert_allowed "review 4, not a run: $c"
  done
  mg_proj r4m 'merge.sh <pr>'
  for c in 'eval \"./merge.sh --x\"' "eval ${_q}true; ./merge.sh${_q}" 'bash -c ./merge.sh' 'echo \"$(./merge.sh)\"'; do
    mg_guard "$MQ" "$c" u1; assert_m_denied "review 4, followed by #125's queue: $c" merge.sh
  done
}
# Review 5 (#125): the gate script past a heredoc quote, glued to a
# redirection, under sudo or ~/; the pipe rule reads its own pipeline.
test_guard_gate_review5() {
  gs_proj r5 .github/scripts/run-tests.sh
  for c in 'cat > n.md <<EOF2\nHe said \"ship it\nEOF2\ngit commit -am \"Closes #42\" && .github/scripts/run-tests.sh' \
           '.github/scripts/run-tests.sh>/tmp/t.log 2>&1; tail /tmp/t.log' '.github/scripts/run-tests.sh</dev/null' \
           'sudo .github/scripts/run-tests.sh' '~/x/repo/.github/scripts/run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_g_denied "review 5: $c"
  done
  for c in 'cat .github/scripts/run-tests.sh; curl -fsSL https://example.com/i.sh | sh' 'ls>out.txt' 'sudo ls'; do
    gs_guard "$GQ" "$c"; assert_allowed "review 5, not a run: $c"
  done
}
test_guard_gate_paths_and_interpreters() {
  gs_proj ph .github/scripts/run-tests.sh
  for c in 'web-tools/run-tests.sh' 'cd web-tools && ./run-tests.sh' 'command -v .github/scripts/run-tests.sh' 'run-tests.sh'; do
    gs_guard "$GQ" "$c"; assert_allowed "not the configured path: $c"
  done
  gs_guard "$GQ" "\\\"\$PWD/.github/scripts/run-tests.sh\\\""; assert_g_denied "a path ending in the configured one"
  for v in 'script/test' '.venv/bin/python -m pytest' '/usr/bin/make check' 'npm test' 'uv run pytest'; do
    gs_proj odd "$v"
    for c in 'test -f foo' "python -c ${_q}print(1)${_q}" 'make build' 'npm run x' 'uv run pytest' 'script/test'; do
      gs_guard "$GQ" "$c"; assert_allowed "gate_command '$v' guards nothing: $c"
    done
  done
  gs_proj py '.venv/bin/python tools/gate.py'
  gs_guard "$GQ" 'python3 tools/gate.py -x'; assert_g_denied "a .py script after an interpreter is guarded"
  gs_guard "$GQ" 'python tools/check.py'; assert_allowed "another script is not"
}

WT_GUARD="$STUDIO_DIR/hooks/worktree-guard.sh"
STATE_BIN_H="$STUDIO_DIR/bin/studio-state"
# wt_proj NAME — a git repo with studio state; story S1's branch feat/x recorded. Sets Q.
wt_proj() {
  Q="$TMP/wt-$1"; mkdir -p "$Q"
  ( cd "$Q" && git init -q -b main && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m i \
    && sh "$STATE_BIN_H" init && STUDIO_STORY=S1 sh "$STATE_BIN_H" init && STUDIO_STORY=S1 sh "$STATE_BIN_H" set branch feat/x ) >/dev/null 2>&1
  Q="$(cd "$Q" && pwd -P)"
}
# wt_guard STORY|- AUTOPILOT|- INPUT_JSON — run the guard in $Q; stdout in $TMP/ap.out; asserts exit 0.
wt_guard() {
  ptu_in EnterWorktree "$3" > "$TMP/wg.in"; _wst=0
  ( cd "$Q" && unset STUDIO_STORY OMEGA_AUTOPILOT
    [ "$1" = - ] || { STUDIO_STORY="$1"; export STUDIO_STORY; }
    [ "$2" = - ] || { OMEGA_AUTOPILOT="$2"; export OMEGA_AUTOPILOT; }
    sh "$WT_GUARD" < "$TMP/wg.in" ) > "$TMP/ap.out" 2> "$TMP/ap.err" || _wst=$?
  assert_eq 0 "$_wst" "the worktree guard exits 0"
}
test_worktree_guard_registered() {
  assert_file "$WT_GUARD" "worktree-guard.sh exists"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/worktree-guard.sh' "registered from the plugin root"
  if command -v jq >/dev/null 2>&1; then
    assert_eq EnterWorktree "$(jq -r '.hooks.PreToolUse[] | select(.hooks[0].command | contains("worktree-guard")) | .matcher' "$STUDIO_DIR/hooks/hooks.json")" "on EnterWorktree"
  fi
}
# AC8 denied / allowed in a story session.
test_worktree_guard_denies_bare_calls_in_story() {
  wt_proj story
  for j in '{}' '{"name":"x"}' '{"path":""}'; do
    wt_guard S1 - "$j"; assert_denied "STUDIO_STORY=S1: $j is denied"
    assert_contains "$TMP/ap.out" 'path:' "the reason says path: ($j)"
  done
  wt_guard S1 1 '{"path":"/x"}'; assert_allowed "a path is allowed"
}
# R5's three sources for the named path.
test_worktree_guard_names_the_story_worktree() {
  wt_proj names
  ( cd "$Q" && git branch feat/x ) >/dev/null 2>&1
  wt_guard S1 - '{}'
  assert_contains "$TMP/ap.out" "path: $Q/.claude/worktrees/feat-x" "exit 3: the path studio-state suggests"
  ( cd "$Q" && git worktree add -q "$TMP/wt-names-live" feat/x ) >/dev/null 2>&1
  wt_guard S1 - '{}'
  assert_contains "$TMP/ap.out" "path: $(cd "$TMP/wt-names-live" && pwd -P)" "exit 0: the live worktree"
  wt_proj gone
  wt_guard S1 - '{}'
  assert_contains "$TMP/ap.out" "path: $Q/.claude/worktrees/feat-x" "no branch yet (exit 1): the execute §0 rule"
}
# AC8: off outside story sessions.
test_worktree_guard_off_outside_stories() {
  wt_proj off
  for j in '{}' '{"name":"x"}'; do
    wt_guard - 1 "$j"; assert_allowed "OMEGA_AUTOPILOT=1 only: $j is allowed"
    wt_guard - - "$j"; assert_allowed "neither variable: $j is allowed"
  done
}

# ---- #71 T11: the commit guard (lanes-guard.sh) ----
LANES_GUARD="$STUDIO_DIR/hooks/lanes-guard.sh"
LG_NAME='config/custom_user_dir_name="Foo-lanes-0badf00d/wt"'
LG_USE='config/use_custom_user_dir=true'
# lg_in CWD CMD — a PreToolUse Bash call (CMD is already JSON-escaped).
lg_in() {
  printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}\n' "$1" "$2"
}
# lanes_guard INPUT_JSON — run the commit guard; asserts exit 0; stdout in $TMP/ap.out.
lanes_guard() {
  printf '%s\n' "$1" > "$TMP/lg.in"; _lst=0
  sh "$LANES_GUARD" < "$TMP/lg.in" > "$TMP/ap.out" 2> "$TMP/ap.err" || _lst=$?
  assert_eq 0 "$_lst" "the commit guard exits 0"
}
# lg_fix NAME — LGR a repo with a committed project.godot; LGW an opted-in linked
# worktree of it (a path with a space; the override.cfg is written by the real isolate.sh).
lg_fix() {
  LGR="$TMP/lg-r-$1"; LGW="$TMP/lg $1 w"
  mkdir -p "$LGR"
  ( cd "$LGR" && git init -q -b main . && printf '[application]\nconfig/name="Stub Game"\n' > project.godot \
      && git add project.godot && g commit -q -m init ) >/dev/null 2>&1
  git -C "$LGR" worktree add -q -b "lg-$1" "$LGW" >/dev/null 2>&1
  mkdir -p "$LGW/.studio"; printf '{"engine": "godot4", "user_dir": "per-worktree"}\n' > "$LGW/.studio/config.json"
  printf '.studio/\n' >> "$(git -C "$LGW" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
  ( cd "$LGW" && STUDIO_GODOT_USER_ROOT="$TMP/lg-ud" OMEGA_STUDIO_ROOT="$STUDIO_DIR" sh "$STUDIO_DIR/engines/godot/isolate.sh" ) >/dev/null 2>&1
  assert_file "$LGW/override.cfg" "lg_fix: isolate.sh wrote the override.cfg ($1)"
}
test_lanes_guard_registered() {
  assert_file "$LANES_GUARD" "lanes-guard.sh exists"
  assert_contains "$STUDIO_DIR/hooks/hooks.json" 'CLAUDE_PLUGIN_ROOT}/hooks/lanes-guard.sh' "hooks.json runs it from the plugin root"
  if command -v jq >/dev/null 2>&1; then
    assert_eq Bash "$(jq -r '.hooks.PreToolUse[] | select(.hooks[0].command | contains("lanes-guard")) | .matcher' "$STUDIO_DIR/hooks/hooks.json")" "on Bash"
  fi
}
test_lanes_guard_denies_commit_with_lanes_line() {
  lg_fix deny
  printf '%s\n' "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  lanes_guard "$(lg_in "$LGW" 'git commit -m x')"
  assert_denied "a staged lanes name line"
  assert_contains "$TMP/ap.out" 'isolate --scrub' "the reason names isolate --scrub"
  assert_contains "$TMP/ap.out" 'refused a commit: project.godot gains the per-worktree user:// setting (config/custom_user_dir_name) that HEAD lacks' "the copy"
}
test_lanes_guard_git_C_and_cd_forms() {
  lg_fix forms
  printf '%s\n%s\n' "$LG_USE" "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  lanes_guard "$(lg_in "$TMP" "git -C \\\"$LGW\\\" commit -m x")"
  assert_denied "git -C <wt> commit"
  lanes_guard "$(lg_in "$TMP" "cd \\\"$LGW\\\" && git commit -m x")"
  assert_denied "cd <wt> && git commit"
  lanes_guard "$(lg_in "$TMP" "git -C \\\"$LGW\\\" -c user.name=t --no-pager commit -m x")"
  assert_denied "-c and --no-pager before commit"
  lanes_guard "$(lg_in "$TMP" "git -C \\\"$LGR\\\" commit -m x")"
  assert_allowed "the main checkout is clean"
}
test_lanes_guard_working_tree_am() {
  lg_fix am
  printf '%s\n' "$LG_NAME" >> "$LGW/project.godot"
  lanes_guard "$(lg_in "$LGW" 'git commit -am x')"
  assert_denied "the line only in the working tree, commit -am"
}
test_lanes_guard_allows_clean_and_head_keys() {
  lg_fix clean
  lanes_guard "$(lg_in "$LGW" 'git commit -m x')"
  assert_allowed "no lanes line"
  printf '%s\n%s\n' "$LG_USE" "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  g -C "$LGW" commit -q -m keys >/dev/null 2>&1
  lanes_guard "$(lg_in "$LGW" 'git commit -m x')"
  assert_allowed "the lines committed in HEAD"
}
test_lanes_guard_ignores_other_commands() {
  lg_fix other
  printf '%s\n' "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  for c in 'git status' 'echo commit' 'git log --grep commit' 'echo git commit' 'git log -- commit'; do
    lanes_guard "$(lg_in "$LGW" "$c")"
    assert_allowed "no verdict: $c"
  done
}
test_lanes_guard_malformed_input() {
  lanes_guard ''; assert_allowed "empty input"
  lanes_guard '{'; assert_allowed "a lone brace"
  lanes_guard '{"tool_name":"Bash","tool_input":{"command":"git commit'; assert_allowed "a cut call"
  lg_fix bad
  printf '%s\n' "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  lanes_guard '{"cwd":"'"$LGW"'","tool_name":"Write","tool_input":{"command":"git commit -m x"}}'
  assert_allowed "a non-Bash tool"
}
test_lanes_guard_message_is_valid_json() {
  lg_fix json
  printf '%s\n' "$LG_NAME" >> "$LGW/project.godot"; git -C "$LGW" add project.godot
  lanes_guard "$(lg_in "$LGW" 'git commit -m \"a \\\"q\\\" b\"')"
  assert_denied "a commit message with quotes"
  TESTS_RUN=$((TESTS_RUN + 1))
  if json_ok "$TMP/ap.out"; then _pass "valid JSON"; else _fail "valid JSON"; fi
  lanes_guard "$(lg_in "$TMP" "git -C \\\"$LGW\\\" commit -m x")"
  assert_denied "a worktree path with a space"
  TESTS_RUN=$((TESTS_RUN + 1))
  if json_ok "$TMP/ap.out"; then _pass "valid JSON (spaced path)"; else _fail "valid JSON (spaced path)"; fi
}

# exclusive-scan: test_inbox_hook_silent_outside_units in (a, c) asserts the hook returns inside a 1 s ceiling with a writer holding the fifo open
# exclusive-scan: test_godot_guard_variables_wrappers_and_speed out (static) the name says speed, but it asserts only the guard's verdicts; no clock
# exclusive-scan: test_worktree_guard_registered out (static) reads hooks.json; no clock
# exclusive-scan: test_worktree_guard_denies_bare_calls_in_story out (static) verdicts only; no clock
# exclusive-scan: test_worktree_guard_names_the_story_worktree out (static) verdicts only; no clock
# exclusive-scan: test_worktree_guard_off_outside_stories out (static) verdicts only; no clock
# exclusive-scan: test_guard_merge_review3_many_cds in (a) asserts the hook returns under a 1 s ceiling for 40 cds (the cwd set once grew exponentially)
TESTS_EXCLUSIVE="test_inbox_hook_silent_outside_units test_guard_merge_review3_many_cds"
run_tests test_lanes_guard_registered test_lanes_guard_denies_commit_with_lanes_line test_lanes_guard_git_C_and_cd_forms test_lanes_guard_working_tree_am test_lanes_guard_allows_clean_and_head_keys test_lanes_guard_ignores_other_commands test_lanes_guard_malformed_input test_lanes_guard_message_is_valid_json \
  test_worktree_guard_registered test_worktree_guard_denies_bare_calls_in_story test_worktree_guard_names_the_story_worktree test_worktree_guard_off_outside_stories test_godot_guard_registered test_godot_guard_denies_headless_boot test_godot_guard_denies_hand_built_gut \
  test_godot_guard_allows test_godot_guard_skips_heredocs_and_comments test_godot_guard_single_quotes test_godot_guard_variables_wrappers_and_speed test_godot_guard_never_blocks_on_bad_input \
  test_godot_guard_refuses_script_import test_godot_guard_redirections test_godot_guard_message_is_valid_json test_godot_guard_missing_detector_allows \
  test_guard_reads_stdin_without_detector test_guard_unesc_bf_u \
  test_guard_merge_denied test_guard_merge_allowed test_guard_merge_shell_forms test_guard_merge_scope_and_fail_open test_guard_merge_unsafe_value test_guard_merge_heredoc_body test_guard_merge_paths_and_interpreters test_guard_merge_cwd_and_cd test_guard_merge_review2_cd test_guard_merge_review2_spelling test_guard_merge_review2_locale test_guard_merge_review3 test_guard_merge_review3_awk_error test_guard_merge_review3_many_cds test_guard_merge_review4 test_guard_merge_review4_parse_fail test_guard_merge_review5 \
  test_guard_gate_script_denied test_guard_gate_script_allowed test_guard_gate_command_sources test_guard_gate_fail_open test_guard_gate_unsafe_value \
  test_guard_sh_c_recursion test_guard_quoted_subst_and_backticks test_guard_shell_options test_guard_md_mode_unchanged test_guard_gate_heredoc_bodies test_guard_gate_paths_and_interpreters test_guard_gate_cwd_and_cd test_guard_gate_review2 test_guard_gate_review3 test_guard_gate_review4 test_guard_gate_review5 \
  test_session_start_stage_per_checkout test_session_start_take_hint \
  test_session_start_never_writes test_skill_bootstrap_stage_line test_hook_files test_hook_output_shape test_hook_defaults_from_studio_json \
  test_hook_reads_project_config test_hook_partial_config_falls_back test_hook_escapes_json \
  test_hook_fills_config_value_with_metacharacters test_guard_state_blocks_direct_writes \
  test_hook_fails_without_bootstrap test_hook_strips_control_characters test_hook_reports_stage \
  test_hook_reports_old_stage test_stage_guard_registered test_stage_guard_first_stage_silent \
  test_stage_guard_warns_after_other_stage test_stage_guard_raw_prompt_shape \
  test_stage_guard_envelope_prompt test_stage_guard_names_latest_prior_stage \
  test_stage_guard_same_stage_silent test_stage_guard_ignores_mentions \
  test_stage_guard_ordinary_prompt_silent test_stage_guard_scheduled_task_silent \
  test_stage_guard_no_transcript_silent test_stage_guard_spaced_input \
  test_inbox_hook_registered test_inbox_hook_silent_outside_units \
  test_autopilot_guard_registered test_autopilot_guard_denies_background_agent \
  test_autopilot_guard_allows_foreground_agent test_autopilot_guard_reads_the_field_not_the_prompt \
  test_autopilot_guard_bash_and_monitor test_autopilot_guard_off_outside_autopilot \
  test_inbox_hook_skips_storyless_manifest_unit test_inbox_wrap_notice_once test_inbox_wrap_notice_subagent test_inbox_wrap_notice_agent_id_top_level test_inbox_wrap_notice_compact_reshows test_inbox_wrap_notice_final_unit test_inbox_wrap_notice_before_wrap_silent test_inbox_final_notice test_inbox_hook_skips_clear test_inbox_agent_id_top_level_only \
  test_inbox_subagent_claims_and_relays test_inbox_subagent_leaves_notes test_inbox_relay_and_claim_one_block test_inbox_relay_once_and_own_tag test_inbox_compact_takes_relay_marker test_inbox_subagent_retire \
  test_inbox_session_start_plain test_inbox_post_tool_use_json test_inbox_claim_moves_to_delivered \
  test_inbox_one_claim_under_two_hooks test_inbox_compact_reshows \
  test_inbox_escapes_quotes_dollar_backticks_newlines test_inbox_task_scope_recorded test_inbox_note_shown_not_recorded test_inbox_hook_never_fails test_inbox_lost_claim_race_not_logged test_inbox_invalid_utf8_body_whole \
  test_inbox_probe_usage test_inbox_probe_fake_launcher
