#!/bin/sh
# Runner suite for studios/game-dev/bin/studio-overnight. A stub `claude`
# (first on PATH) plays each session from a scenario file: one line per
# session, actions separated by ';'. Runs offline; no real claude, gh or
# caffeinate is ever called.
# #59's test-only knobs (studio-overnight --help names them): STUDIO_OVERNIGHT_IDLE_SECONDS
# (production: unset, so idle_minutes x 60) and STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
# (production: unset, so 30 s); idle_on sets them, idle_off unsets them, and
# test_overnight_idle_default_seams runs a unit with both at their defaults.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/tests/assert.sh"

STATE_BIN="$REPO_ROOT/studios/game-dev/bin/studio-state"
mk_tmp overnight_test
trap 'rm_tmp "$TMP"' EXIT
# The runner is reached through a link under $TMP, so every runner process carries
# $TMP in its argv (a scan or a kill by pattern finds only this run's).
mkdir -p "$TMP/bin"
ln -s "$REPO_ROOT/studios/game-dev/bin/studio-overnight" "$TMP/bin/studio-overnight"
RUNNER="$TMP/bin/studio-overnight"
mk_msleep || { printf 'overnight_test: mk_msleep failed\n' >&2; exit 1; }
# The runner's user-level registry lives under $HOME: never the real one.
HOME="$TMP/home"; export HOME; mkdir -p "$HOME"
FAKE="$TMP/fakebin"
mkdir -p "$FAKE"

# The stub session. Records first STUDIO_UNIT_DEADLINE and STUDIO_UNIT_WRAP_AT
# (.deadline) and a copy of the runner's unit.now (.unow), then argv (one
# element per line), cwd, the OMEGA_AUTOPILOT value, start/end epoch seconds
# and a copy of the lock, then runs this call's scenario line.
cat > "$FAKE/claude" <<'STUB'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
  [ "${STUB_VERSION_STATUS:-0}" = 0 ] || exit "$STUB_VERSION_STATUS"
  echo "2.1.287 (Claude Code)"; exit 0
fi
n=$(( $(cat "$CALLS/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$CALLS/count"
printf '%s %s\n' "${STUDIO_UNIT_DEADLINE:-unset}" "${STUDIO_UNIT_WRAP_AT:-unset}" > "$CALLS/$n.deadline"
cp "${STUDIO_RUN_DIR:-/nonexistent}/unit.now" "$CALLS/$n.unow" 2>/dev/null
echo "$$" > "$CALLS/$n.pid"
date +%s > "$CALLS/$n.t0"
for a in "$@"; do printf '%s\n' "$a"; done > "$CALLS/$n.argv"
pwd -P > "$CALLS/$n.pwd"
printf '%s %s\n' "${STUDIO_UNIT_TAG:-unset}" "${STUDIO_RUN_DIR:-unset}" > "$CALLS/$n.chan"
printf '%s\n' "${OMEGA_AUTOPILOT:-unset}" > "$CALLS/$n.env"
printf '%s\n' "${STUDIO_SUITE_EVERY:-unset}" > "$CALLS/$n.suite"
printf '%s %s %s\n' "${BASH_DEFAULT_TIMEOUT_MS:-unset}" "${BASH_MAX_TIMEOUT_MS:-unset}" "${STUDIO_GATE_MINUTES:-unset}" > "$CALLS/$n.caps"
printf '%s\n' "${STUDIO_GATE_SECONDS:-unset}" > "$CALLS/$n.gsecs"
root="$(sh "$STUB_STATE_BIN" root)"
cp "$root/.studio/overnight.lock" "$CALLS/$n.lock" 2>/dev/null
[ -f "$CALLS/caffeinate.pid" ] && kill -0 "$(cat "$CALLS/caffeinate.pid")" 2>/dev/null && echo alive > "$CALLS/$n.caf"
line="$(sed -n "${n}p" "$OVERNIGHT_SCENARIO")"
cost=1; code=0
old_ifs="$IFS"; IFS=';'
set -f; set -- $line; set +f
IFS="$old_ifs"
for act in "$@"; do
  act="$(printf '%s' "$act" | sed 's/^ *//; s/ *$//')"
  case "$act" in
    "stage "*)    sh "$STUB_STATE_BIN" set stage "${act#stage }" ;;
    "task "*)     sh "$STUB_STATE_BIN" set task "${act#task }" ;;
    "ledger "*)   sh "$STUB_STATE_BIN" ledger "${act#ledger }" ;;
    # branch: real execute's (c) (#42) — a new worktree, the hand-off into it,
    # then `set branch` there; the line's later actions run in the worktree.
    # branch, legacybranch and inplace push the new branch, as a real unit's
    # work reaches origin (#91: the runner checks it after a unit).
    "branch "*)   b="${act#branch }"
                  git worktree add -q "$TMP_WT/wt-$b" -b "$b" >/dev/null 2>&1
                  cd "$TMP_WT/wt-$b" && sh "$STUB_STATE_BIN" handoff "$(pwd -P)" >/dev/null 2>&1
                  sh "$STUB_STATE_BIN" set branch "$b"
                  git push -q -u origin "$b" >/dev/null 2>&1 ;;
    # legacybranch: the pre-#42 (c), `set branch` in the start checkout.
    "legacybranch "*) b="${act#legacybranch }"
                  git worktree add -q "$TMP_WT/wt-$b" -b "$b" >/dev/null 2>&1
                  sh "$STUB_STATE_BIN" set branch "$b"
                  git -C "$TMP_WT/wt-$b" push -q -u origin "$b" >/dev/null 2>&1 ;;
    # inplace: (c) with consent to work in place — no worktree, no hand-off.
    inplace)      git checkout -q -b feat && sh "$STUB_STATE_BIN" set branch feat
                  git push -q -u origin feat >/dev/null 2>&1 ;;
    # unpushed: an empty commit in the story worktree, not pushed (#91).
    unpushed)     git -C "$(sh "$STUB_STATE_BIN" worktree)" -c user.name=t -c user.email=t@t commit -q --allow-empty -m unpushed ;;
    # wtcommit FILE SUBJECT: commit FILE (content: SUBJECT) in the story worktree, not pushed.
    "wtcommit "*) _wc="${act#wtcommit }"; _wcw="$(sh "$STUB_STATE_BIN" worktree)"
                  mkdir -p "$_wcw/$(dirname "${_wc%% *}")" && printf '%s\n' "${_wc#* }" > "$_wcw/${_wc%% *}" \
                    && git -C "$_wcw" add "${_wc%% *}" && git -C "$_wcw" -c user.name=t -c user.email=t@t commit -q -m "${_wc#* }" ;;
    # lastwords TEXT: an assistant text event on stdout (the unit's stream-json).
    "lastwords "*) printf '{"type":"assistant","message":{"content":[{"type":"text","text":"%s"}]},"parent_tool_use_id":null}\n' "${act#lastwords }" ;;
    # pushwt: push the story worktree's branch to origin.
    pushwt)       _pw="$(sh "$STUB_STATE_BIN" worktree)"
                  git -C "$_pw" push -q origin "$(git -C "$_pw" symbolic-ref --short HEAD)" >/dev/null 2>&1 ;;
    # onmain: in place on the default branch (execute §7 step 4) — `set branch
    # main` and an empty commit, never pushed.
    onmain)       sh "$STUB_STATE_BIN" set branch main && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m onmain ;;
    stopbeforec)  sh "$STUB_STATE_BIN" ledger "Stop: stopped before isolation" ;;
    wtcheck)      _w=0; sh "$STUB_STATE_BIN" worktree >/dev/null 2>&1 || _w=$?; echo "$_w" > "$CALLS/$n.wt" ;;
    "dupstory "*) b="${act#dupstory }"; ( git worktree add -q "$TMP_WT/wt-$b" -b "$b" >/dev/null 2>&1
                  cd "$TMP_WT/wt-$b" && for a in "stage brainstorm" "spec docs/spec.md" "stage plan"; do sh "$STUB_STATE_BIN" set $a; done ) >/dev/null 2>&1 ;;
    "rmwt "*)     ( cd / && git -C "$root" worktree remove --force "$TMP_WT/wt-${act#rmwt }" ) >/dev/null 2>&1 ;;
    "wtledger "*) ( cd "$(sh "$STUB_STATE_BIN" worktree)" && sh "$STUB_STATE_BIN" ledger "${act#wtledger }" ) ;;
    "cost "*)     cost="${act#cost }" ;;
    nocost)       cost="" ;;
    # waitexist PATH: an event wait in place of a fixed sleep — returns once PATH exists
    # (@RUN@ in PATH is this session's run dir). Ceiling 60 s; a wait that reaches it
    # records its path in $CALLS/wait.timeout, which the test asserts missing.
    "waitexist "*) _wp="${act#waitexist }"
                  case "$_wp" in *@RUN@*) _wp="${_wp%%@RUN@*}${STUDIO_RUN_DIR:-}${_wp#*@RUN@}" ;; esac
                  _wi=0; while [ ! -e "$_wp" ] && [ "$_wi" -lt 600 ]; do sleep 0.1; _wi=$((_wi + 1)); done
                  [ -e "$_wp" ] || printf '%s\n' "$_wp" >> "$CALLS/wait.timeout" ;;
    "sleep "*)    sleep "${act#sleep }" ;;
    # emit FILE: stream-json lines on stdout, i.e. into the unit's log (#59).
    "emit "*)     cat "${act#emit }" ;;
    # gatereg: a live (fake) studio-gate registered under this unit's tag,
    # as studio-gate registers itself; unit_reap ends it with the unit.
    # stalegate: an entry whose gate is dead (SIGKILLed before its cleanup).
    gatereg)      sh "$(dirname "$0")/fake-studio-gate" > /dev/null 2>&1 &
                  mkdir -p "$root/.studio/gate.units/$STUDIO_UNIT_TAG" && : > "$root/.studio/gate.units/$STUDIO_UNIT_TAG/$!" ;;
    stalegate)    ( : ) & _sg=$!; wait "$_sg"
                  mkdir -p "$root/.studio/gate.units/$STUDIO_UNIT_TAG" && : > "$root/.studio/gate.units/$STUDIO_UNIT_TAG/$_sg" ;;
    # reusedgate: an entry whose pid is live but is no studio-gate (a reused pid).
    reusedgate)   sleep 300 & echo "$!" > "$CALLS/reused.pid"
                  mkdir -p "$root/.studio/gate.units/$STUDIO_UNIT_TAG" && : > "$root/.studio/gate.units/$STUDIO_UNIT_TAG/$!" ;;
    ignoreterm)   trap '' TERM ;;
    hang)         while :; do sleep 1; done ;;
    orphan)       printf '%s\n' 'Background tasks still running after 600s; terminating. Set CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 to wait indefinitely.' >&2 ;;
    rotsv)        r="$(sed -n 's/^run=//p' "$root/.studio/overnight.lock")"
                  touch "$r/units.tsv"; chmod 444 "$r/units.tsv" ;;
    rmrundir)     r="$(sed -n 's/^run=//p' "$root/.studio/overnight.lock")"; rm -rf "$r" ;;
    "exit "*)     code="${act#exit }" ;;
    inbox)        printf '{"session_id":"s","hook_event_name":"SessionStart","source":"startup"}' \
                    | sh "$STUB_PLUGIN/hooks/operator-inbox.sh" > "$CALLS/$n.inbox" ;;
    # subinbox: the operator-inbox hook as a subagent's tool call (#116).
    subinbox)     printf '{"session_id":"s","agent_id":"a1","hook_event_name":"PostToolUse","tool_name":"Bash"}' \
                    | sh "$STUB_PLUGIN/hooks/operator-inbox.sh" > "$CALLS/$n.subinbox" ;;
    "say "*)      sh "$STUB_RUNNER" say - -- "${act#say }" > /dev/null 2>&1 ;;
    # saytask T<n> TEXT: a task-scoped directive (say --task T<n>).
    "saytask "*)  _stk="${act#saytask }"; sh "$STUB_RUNNER" say - --task "${_stk%% *}" -- "${_stk#* }" > /dev/null 2>&1 ;;
    # sayenv T<n> KEY=VALUE…: an env directive (say --task T<n> --env KEY=VALUE…, no text; #131).
    "sayenv "*)   _sev="${act#sayenv }"; _sevt="${_sev%% *}"; _seva="$(printf '%s' "${_sev#* }" | sed 's/[^ ][^ ]*/--env &/g')"
                  set -f; sh "$STUB_RUNNER" say - --task "$_sevt" $_seva > /dev/null 2>&1; set +f ;;
    # sayfile PATH: say --file PATH (the text multi-line, verbatim).
    "sayfile "*)  sh "$STUB_RUNNER" say - --file "${act#sayfile }" > /dev/null 2>&1 ;;
    # said NAME: the said listing into $CALLS/<n>.said.NAME.
    "said "*)     sh "$STUB_RUNNER" said - > "$CALLS/$n.said.${act#said }" 2>&1 ;;
    # record [ID]: run the ledger commands this session's inbox block printed
    # (only directive ID's), in the story worktree, as a unit records them.
    record|"record "*) _rid="${act#record}"; _rid="${_rid# }"
                  sed -n 's/^    studio-state ledger //p' "$CALLS/$n.inbox" | while IFS= read -r _rc; do
                    [ -z "$_rid" ] || case "$_rc" in "'Directive $_rid:"*|"'Directive $_rid "*) ;; *) continue ;; esac
                    ( cd "$(sh "$STUB_STATE_BIN" worktree)" && eval "set -- $_rc" && sh "$STUB_STATE_BIN" ledger "$1" ) > /dev/null 2>&1
                  done ;;
    # note T<n> TEXT: a runner note (scope note, from runner) pending as id 90.
    "note "*)     r="$(sed -n 's/^run=//p' "$root/.studio/overnight.lock")"; _nt="${act#note }"; mkdir -p "$r/inbox/-"
                  printf 'id: 90\nscope: note\ntarget: -\nstory: -\ntask: %s\nfrom: runner\nqueued: 2026-10-26T01:00:00Z\nrequeues: 0\n--\n%s\n' \
                    "${_nt%% *}" "${_nt#* }" > "$r/inbox/-/.n" && mv "$r/inbox/-/.n" "$r/inbox/-/90.msg" ;;
    "corruptrq "*) r="$(sed -n 's/^run=//p' "$root/.studio/overnight.lock")"
                  for f in "$r"/inbox/-/delivered/*/[0-9]*.msg; do
                    sed "s/^requeues: .*/requeues: ${act#corruptrq }/" "$f" > "$f.t" && mv "$f.t" "$f"
                  done ;;
    holdop)       sh "$STUB_RUNNER" hold - > /dev/null 2>&1 ;;
    stopop)       sh "$STUB_RUNNER" stop - > /dev/null 2>&1 ;;
    "unsay "*)    sh "$STUB_RUNNER" unsay - "${act#unsay }" > /dev/null 2>&1 ;;
  esac
done
printf '{"type":"system","subtype":"init"}\n'
[ -z "$cost" ] || printf '{"type":"result","subtype":"success","total_cost_usd":%s}\n' "$cost"
date +%s > "$CALLS/$n.t1"
exit "$code"
STUB
printf '#!/bin/sh\nexec claude "$@"\n' > "$FAKE/claude-gd"
# The fake gh: `auth status [-h H]` logs its argv to $CALLS/gh.argv, prints a "Token scopes:" line
# ($GH_SCOPES; default 'repo', 'workflow'; "-" prints none), and exits $GH_STATUS.
cat > "$FAKE/gh" <<'STUB'
#!/bin/sh
[ -z "${CALLS:-}" ] || printf '%s\n' "$*" >> "$CALLS/gh.argv"
case "$1 ${2:-}" in
  "auth status")
    if [ "${GH_SCOPES:-}" != - ]; then printf '  - Token scopes: %s\n' "${GH_SCOPES:-'repo', 'workflow'}"; fi ;;
esac
exit "${GH_STATUS:-0}"
STUB
# What gatereg runs: a process whose argv names studio-gate, as unit_reap and
# the idle watchdog require of a registered gate.
printf '#!/bin/sh\nwhile :; do sleep 1; done\n' > "$FAKE/fake-studio-gate"
# A fake caffeinate: records its argv and pid, then lives until the -w pid dies.
printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "$CALLS/caffeinate.args"\necho "$$" > "$CALLS/caffeinate.pid"\nwhile kill -0 "$3" 2>/dev/null; do sleep 1; done\n' > "$FAKE/caffeinate"
printf '#!/bin/sh\nexit 0\n' > "$FAKE/terminal-notifier"   # a detached child strips STUDIO_*: no real banner
chmod +x "$FAKE"/*
export PATH="$FAKE:$PATH" STUB_STATE_BIN="$STATE_BIN" STUB_RUNNER="$RUNNER" STUB_PLUGIN="$REPO_ROOT/studios/game-dev"
# The suites test today's endings: hold_minutes 0 (spec milestone gate 1).
STUDIO_OVERNIGHT_HOLD_MINUTES=0; export STUDIO_OVERNIGHT_HOLD_MINUTES
# A hold raises a banner (#92): the suites never show a real one.
STUDIO_OVERNIGHT_NOTIFY_CMD=': '; export STUDIO_OVERNIGHT_NOTIFY_CMD

# OVERNIGHT_FIXTURE_TEMPLATES (suite-local): 1 (default) builds each config's project once
# under $TMP/tpl/o-<key>/ and copies it per call; 0 builds fresh every call, as before.
OVERNIGHT_FIXTURE_TEMPLATES="${OVERNIGHT_FIXTURE_TEMPLATES:-1}"
# fixture_build DIR ORIGIN [CONFIG_JSON] — the fixture project at DIR, its bare origin at
# ORIGIN; status non-zero on any failed step.
fixture_build() {
  rm -rf "$1" "$2"; mkdir -p "$1/docs" && git init -q --bare "$2" || return 1
  # An && chain, not set -e: fixture_build runs as an if/|| condition, where errexit is off
  # even inside the subshell.
  ( cd "$1" &&
    git init -q -b main &&
    git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init &&
    git remote add origin "$2" &&
    git push -q origin main &&
    git remote set-head origin main &&
    sh "$STATE_BIN" init >/dev/null &&
    { [ -z "${3:-}" ] || printf '%s\n' "$3" > .studio/config.json; } &&
    printf '# Spec\n' > docs/spec.md &&
    printf '# Plan\n\n## Decisions\n\n- none\n' > docs/plan.md &&
    sh "$STATE_BIN" set spec docs/spec.md && sh "$STATE_BIN" set plan docs/plan.md &&
    sh "$STATE_BIN" set stage plan &&
    sh "$STATE_BIN" ledger "spec approved docs/spec.md" &&
    sh "$STATE_BIN" ledger "plan approved docs/plan.md" &&
    git add -A &&
    git -c user.name=t -c user.email=t@t commit -q -m fixture ) >/dev/null 2>&1
}
# fixture NAME [CONFIG_JSON] — a committed project at stage plan with an approved spec and
# plan (with ## Decisions); fresh $CALLS and scenario. A reused NAME is always a fresh project.
fixture() {
  P="$TMP/$1"; CALLS="$TMP/calls-$1"; TMP_WT="$TMP/wts-$1"
  OVERNIGHT_SCENARIO="$TMP/scenario-$1"
  export CALLS TMP_WT OVERNIGHT_SCENARIO
  rm -rf "$P" "$TMP/$1.git" "$CALLS" "$TMP_WT"
  mkdir -p "$CALLS" "$TMP_WT"; : > "$OVERNIGHT_SCENARIO"
  if [ "$OVERNIGHT_FIXTURE_TEMPLATES" = 0 ]; then
    fixture_build "$P" "$TMP/$1.git" "${2:-}" || { TESTS_RUN=$((TESTS_RUN + 1)); _fail "fixture $1: setup failed"; }
    return 0
  fi
  _fx_t="$TMP/tpl/o-$(printf '%s|%s' "${2:-}" "$(date +%Y-%m-%d)" | cksum | tr ' ' -)"
  if [ ! -f "$_fx_t/ok" ]; then
    if fixture_build "$_fx_t/p" "$_fx_t/p.git" "${2:-}"; then : > "$_fx_t/ok"; else rm -rf "$_fx_t"; fi
  fi
  if [ -f "$_fx_t/ok" ] && cp -Rp "$_fx_t/p" "$P" && cp -Rp "$_fx_t/p.git" "$TMP/$1.git" \
       && git -C "$P" remote set-url origin "$TMP/$1.git"; then
    return 0
  fi
  TESTS_RUN=$((TESTS_RUN + 1)); _fail "fixture $1: setup failed"
}
# scenario LINE... — one line per stub session.
scenario() { printf '%s\n' "$@" > "$OVERNIGHT_SCENARIO"; }
# run_start [ARGS] — `studio-overnight start ARGS` in $P, foreground.
run_start() {
  RS_STATUS=0
  ( cd "$P" && sh "$RUNNER" start "$@" ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  RS_OUT="$TMP/rs.out"; RS_ERR="$TMP/rs.err"
}
calls() { cat "$CALLS/count" 2>/dev/null || echo 0; }
last_run_dir() { ls -d "$P"/.studio/reports/overnight-* 2>/dev/null | tail -n 1; }
# A live process whose argv names studio-overnight (the trailing ':' stops sh
# from exec-ing sleep, which would drop the name from ps).
live_dummy() { sh -c 'sleep 60; :' studio-overnight >/dev/null 2>&1 & DUMMY=$!; }

# ---- #27: the operator verbs against a fake live run ----
# fake_run NAME single|manifest [ID=RECORD]… — a live run with no runner in
# the current fixture $P:
# - the lock names a live_dummy pid (FR_PID) and run dir FR_DIR
#   ($P/.studio/reports/NAME);
# - FR_DIR/channel holds FR_HOLD (default 480) and FR_CHARS (default 4000);
# - a registry entry exists (root and start $P).
# manifest also writes:
# - rows.tsv, and stories/ID = RECORD;
# - each story's studio state and ledger (`plan approved x`), committed.
fake_run() {
  _fr_n="$1"; _fr_m="$2"; shift 2
  FR_DIR="$P/.studio/reports/$_fr_n"; mkdir -p "$FR_DIR/stories"
  printf 'hold_minutes=%s\ndirective_chars=%s\n' "${FR_HOLD:-480}" "${FR_CHARS:-4000}" > "$FR_DIR/channel"
  live_dummy; FR_PID="$DUMMY"
  printf 'pid=%s\nrun=%s\nstarted=2026-10-03T21:00:00Z\n' "$FR_PID" "$FR_DIR" > "$P/.studio/overnight.lock"
  mkdir -p "$HOME/.claude-gamedev/runs"
  printf 'root=%s\nstart=%s\nrun=%s\npid=%s\nstarted=2026-10-03T21:00:00Z\n' "$P" "$P" "$FR_DIR" "$FR_PID" \
    > "$HOME/.claude-gamedev/runs/$_fr_n-$FR_PID"
  [ "$_fr_m" = manifest ] || return 0
  : > "$FR_DIR/rows.tsv"
  for _fr_r in "$@"; do
    _fr_id="${_fr_r%%=*}"
    printf '%s\t%s-b\t%s\t-\t-\t\n' "$_fr_id" "$_fr_id" "$_fr_id" >> "$FR_DIR/rows.tsv"
    printf '%s\n' "${_fr_r#*=}" > "$FR_DIR/stories/$_fr_id"
    ( cd "$P" && STUDIO_STORY="$_fr_id" && export STUDIO_STORY \
        && sh "$STATE_BIN" init && sh "$STATE_BIN" ledger "plan approved x" ) >/dev/null 2>&1
  done
  ( cd "$P" && git add -A .studio/ledger && git -c user.name=t -c user.email=t@t commit -qm stories ) >/dev/null 2>&1
}
# fake_mrun SLUG [ID=RECORD]… — a live manifest run with a per-run lock
# (#39): <root>/.studio/runs/SLUG/lock (pid, run, started, start=$P), its run
# dir FR_DIR ($P/.studio/reports/overnight-SLUG-20261004-210000) with
# manifest.md (`# Run: SLUG`), channel, rows.tsv and stories/, and a registry
# entry. FR_PID is its live_dummy; FR_LOCK the lock.
fake_mrun() {
  _fm_s="$1"; shift
  FR_DIR="$P/.studio/reports/overnight-$_fm_s-20261004-210000"; mkdir -p "$FR_DIR/stories" "$P/.studio/runs/$_fm_s"
  printf '# Run: %s\n\nMode: integration\nTarget: integration/%s\n' "$_fm_s" "$_fm_s" > "$FR_DIR/manifest.md"
  printf 'hold_minutes=%s\ndirective_chars=%s\n' "${FR_HOLD:-480}" "${FR_CHARS:-4000}" > "$FR_DIR/channel"
  live_dummy; FR_PID="$DUMMY"; FR_LOCK="$P/.studio/runs/$_fm_s/lock"
  printf 'pid=%s\nrun=%s\nstarted=2026-10-04T21:00:0%s\nstart=%s\n' "$FR_PID" "$FR_DIR" "${FR_SEQ:-0}" "$P" > "$FR_LOCK"
  mkdir -p "$HOME/.claude-gamedev/runs"
  printf 'root=%s\nstart=%s\nrun=%s\npid=%s\nstarted=2026-10-04T21:00:00Z\n' "$P" "$P" "$FR_DIR" "$FR_PID" \
    > "$HOME/.claude-gamedev/runs/overnight-$_fm_s-$FR_PID"
  : > "$FR_DIR/rows.tsv"
  for _fm_r in "$@"; do
    _fm_id="${_fm_r%%=*}"
    printf '%s\t%s-b\t%s\t-\t-\t\n' "$_fm_id" "$_fm_id" "$_fm_id" >> "$FR_DIR/rows.tsv"
    printf '%s\n' "${_fm_r#*=}" > "$FR_DIR/stories/$_fm_id"
    ( cd "$P" && STUDIO_STORY="$_fm_id" && export STUDIO_STORY && sh "$STATE_BIN" init && sh "$STATE_BIN" ledger "plan approved x" ) >/dev/null 2>&1
  done
  ( cd "$P" && git add -A .studio/ledger && git -c user.name=t -c user.email=t@t commit -qm "stories $_fm_s" ) >/dev/null 2>&1
}
# fake_run_end [PID] — end a fake run (default FR_PID): its dummy, lock (the
# project-wide one, or a per-run .studio/runs/*/lock) and registry entry.
fake_run_end() {
  _fe_p="${1:-$FR_PID}"
  kill "$_fe_p" 2>/dev/null; wait "$_fe_p" 2>/dev/null
  rm -f "$HOME"/.claude-gamedev/runs/*-"$_fe_p"
  [ "$(sed -n 's/^pid=//p' "$P/.studio/overnight.lock" 2>/dev/null)" != "$_fe_p" ] || rm -f "$P/.studio/overnight.lock"
  for _fe_l in "$P"/.studio/runs/*/lock; do
    [ -f "$_fe_l" ] && [ "$(sed -n 's/^pid=//p' "$_fe_l")" = "$_fe_p" ] && rm -f "$_fe_l"
  done
  return 0
}
# verb_in DIR ARGS… — `studio-overnight ARGS` in DIR: V_STATUS; V_OUT and
# V_ERR (file paths). verb ARGS… — the same in $P.
verb_in() {
  _vi_d="$1"; shift; V_STATUS=0
  ( cd "$_vi_d" && sh "$RUNNER" "$@" ) > "$TMP/v.out" 2> "$TMP/v.err" || V_STATUS=$?
  V_OUT="$TMP/v.out"; V_ERR="$TMP/v.err"
}
verb() { verb_in "$P" "$@"; }
# put_msg DIR ID SCOPE TEXT [TARGET] — a message file DIR/ID.msg, as say writes it.
put_msg() {
  mkdir -p "$1"
  printf 'id: %s\nscope: %s\ntarget: %s\nstory: -\nqueued: 2026-10-03T21:04:00Z\nrequeues: 0\n--\n%s\n' \
    "$2" "$3" "${5:--}" "$4" > "$1/$2.msg"
}
# ledger_add LINE… — single-plan ledger lines in $P, committed.
ledger_add() {
  ( cd "$P" && for _la in "$@"; do sh "$STATE_BIN" ledger "$_la"; done \
      && git add -A .studio/ledger && git -c user.name=t -c user.email=t@t commit -qm ledger ) >/dev/null 2>&1
}
# body FILE — a message file's body.
body() { sed '1,/^--$/d' "$1"; }

test_overnight_help() {
  out="$(sh "$RUNNER" --help 2>&1)"; st=$?
  assert_eq 0 "$st" "--help exits 0"
  printf '%s\n' "$out" > "$TMP/help.txt"
  for w in "start \[--dry-run\]" "status" "stop" "STUDIO_OVERNIGHT_SESSION_SECONDS" "overnight-deny.txt" "overnight-allow.txt" "report.md" \
           "run_usd .*0-5000" "max_lanes" "model_task" "model_final" "model_finish" "model_repair" "model_progress" "merge_command" "gate_repairs .*0-3" \
           "say <story>" "said <story>" "unsay <story> <id>" "hold <story>" "resume <story>" "stop <story>" "--run <run>" "hold_minutes .*0-1440" \
           "directive_chars .*500-16000" "spike_check .*warn|refuse" "STUDIO_OVERNIGHT_HOLD_MINUTES — test hook" "STUDIO_OVERNIGHT_HOLD_SECONDS — test hook" \
           "STUDIO_OVERNIGHT_INBOX_WAIT — test hook" "events.jsonl" "next tool call" \
           "deny-rules \[--dir" "STUDIO_RUN_ORIGIN" \
           "STUDIO_GATE_MINUTES" "min(45, session_minutes/3)" "min(60, session_minutes/2)" \
           "gate_cap_factor .*0-10" "STUDIO_GATE_CAP_FACTOR" "idle_minutes .*0-120" "STUDIO_OVERNIGHT_IDLE_SECONDS — test hook" "STUDIO_OVERNIGHT_IDLE_POLL_SECONDS — test hook" \
           "STUDIO_OVERNIGHT_WD_HOOK — test hook" "STUDIO_OVERNIGHT_WPID_HOOK — test hook" "STUDIO_OVERNIGHT_WD_POLL_SECONDS — test hook"; do
    assert_contains "$TMP/help.txt" "$w" "help names $w"
  done
  assert_contains "$REPO_ROOT/docs/game-dev/overnight-events.md" "deny-rules" "the contract doc lists deny-rules"
  assert_contains "$REPO_ROOT/docs/game-dev/overnight-events.md" "origin=" "the contract doc documents origin="
  assert_contains "$TMP/help.txt" "$RUNNER" "help names the runner by its absolute path"
  assert_contains "$TMP/help.txt" "STUDIO_OVERNIGHT_RACE_HOOK — test hook" "help documents the race test hook (D13)"
  assert_contains "$TMP/help.txt" "^The run may: commit, push the feature branch, open a draft PR\.$" "help lists what the run may do"
  assert_contains "$TMP/help.txt" "^The run may not: merge, force-push, delete a remote branch" "help lists what the run may not do"
  assert_contains "$TMP/help.txt" "secrets" "the may-not line names secrets"
}

# AC30: the contract #28 builds on. Every event the code writes is in the
# doc's table and every documented event is written; the doc names the
# envelope, the verbs and exit codes, the files and run discovery.
test_events_contract_doc() {
  DOC="${EVENTS_DOC:-$REPO_ROOT/docs/game-dev/overnight-events.md}"   # EVENTS_DOC: a scratch copy, to prove the check fails
  B="$REPO_ROOT/studios/game-dev/bin"; H="$REPO_ROOT/studios/game-dev/hooks/operator-inbox.sh"
  assert_file "$DOC" "the contract exists"
  # every call site, comment lines dropped: `run_event NAME …`, `chan_event
  # NAME …` and the hook's `"$RD" NAME …`
  cat "$B/studio-overnight" "$B/overnight-lanes.sh" "$B/overnight-channel.sh" "$H" | grep -v '^[[:space:]]*#' \
    | grep -oE '(run_event|chan_event|"\$RD") [a-z_]+ ("|[a-z_]+(=|:=|\[\]=)|'"'"')' > "$TMP/ev-calls.txt"
  cat "$B/studio-overnight" "$B/overnight-lanes.sh" "$B/overnight-channel.sh" "$H" | grep -v '^[[:space:]]*#' \
    | grep -oE '(run_event|chan_event|"\$RD") [a-z_]+ .*' > "$TMP/ev-lines.txt"
  for e in run_started story_listed story_state story_synced unit_started unit_ended unit_stalled session_wait message_queued message_delivered message_requeued control run_ended; do
    assert_contains "$DOC" "^| \`$e\` |" "the doc's table lists $e"
    assert_eq 1 "$(awk -v e="$e" '$2 == e { f = 1 } END { print f ? 1 : 0 }' "$TMP/ev-calls.txt")" "the code writes $e"
    # fields: those at the event's call sites equal those in the doc's fields column
    awk -v e="$e" '$2 == e' "$TMP/ev-lines.txt" | grep -oE "(^| |\"|')[a-z_]+(:=|\[\]=|=)" \
      | tr -d " \"'" | sed -e 's/:=$//' -e 's/\[\]=$//' -e 's/=$//' | sort -u > "$TMP/ev-code.txt"
    grep "^| \`$e\` |" "$DOC" | awk -F'|' '{ print $3 }' | grep -oE '`[a-z_]+`' | tr -d '`' | sort -u > "$TMP/ev-doc.txt"
    for k in $(cat "$TMP/ev-code.txt"); do
      assert_eq 1 "$(grep -qx "$k" "$TMP/ev-doc.txt" && echo 1 || echo 0)" "$e: emitted field $k is in the doc's row"
    done
    for k in $(cat "$TMP/ev-doc.txt"); do
      assert_eq 1 "$(grep -qx "$k" "$TMP/ev-code.txt" && echo 1 || echo 0)" "$e: documented field $k is emitted"
    done
  done
  # every event the code writes is documented
  for e in $(awk '{ print $2 }' "$TMP/ev-calls.txt" | sort -u); do
    assert_contains "$DOC" "^| \`$e\` |" "$e, written by the code, is documented"
  done
  for w in '"v":1' '^## Schema v1' 'never renamed or removed' 'run=<run dir>' 'events.jsonl' 'hook.log' 'inbox/<story>/<id>.msg' \
           'delivered/<unit tag>/<id>.msg' 'control/<story>.hold' '^requeues: 0$' '^--$' 'hold_minutes=<N>' 'directive_chars=<N>' \
           'say <story>' 'said <story>' 'unsay <story> <id>' 'hold <story>' 'resume <story>' 'stop <story>' '--run <run>' \
           '^| 0 | ' '^| 1 | ' '^| 2 | ' 'run <name> is not live'; do
    assert_contains "$DOC" "$w" "the doc names $w"
  done
  assert_contains "$REPO_ROOT/README.md" "studio-overnight say" "README teaches say"
  assert_contains "$REPO_ROOT/README.md" "hold_minutes" "README names hold_minutes"
  assert_contains "$REPO_ROOT/README.md" "overnight-events.md" "README links the contract"
  assert_contains "$REPO_ROOT/README.md" "next tool call" "README states the delivery latency"
}

test_overnight_session_seconds_refused() {
  for bad in 1.5 abc -3 "10 s"; do
    fixture secs; STUDIO_OVERNIGHT_SESSION_SECONDS="$bad"; export STUDIO_OVERNIGHT_SESSION_SECONDS
    refuse_case "STUDIO_OVERNIGHT_SESSION_SECONDS=$bad" "STUDIO_OVERNIGHT_SESSION_SECONDS"
    unset STUDIO_OVERNIGHT_SESSION_SECONDS
  done
}

# #59 AC1: single-plan units get the command caps; the default is 90.
test_overnight_unit_caps() {
  fixture caps180 '{ "overnight": { "session_minutes": 180 } }'
  scenario "cost 1" "cost 1"
  run_start
  assert_eq "2700000 10800000 60" "$(cat "$CALLS/1.caps")" "180: command cap 45 min, ceiling 180 min, gate cap 60"
  assert_eq "2700000 10800000 60" "$(cat "$CALLS/2.caps")" "the retry too"
  fixture caps90
  scenario "cost 1" "cost 1"
  run_start
  assert_eq "1800000 5400000 45" "$(cat "$CALLS/1.caps")" "90 (default): 30 / 90 / 45"
  run_start --dry-run
  assert_contains "$RS_OUT" "BASH_DEFAULT_TIMEOUT_MS='1800000' BASH_MAX_TIMEOUT_MS='5400000' STUDIO_GATE_MINUTES='45' STUDIO_GATE_CAP_FACTOR='4' OMEGA_AUTOPILOT=1 claude-gd -p '/game-dev:execute --one'" "the dry-run line carries the caps before OMEGA_AUTOPILOT"
}
test_overnight_dry_run() {
  fixture dry
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0 when every preflight check passes"
  assert_contains "$RS_OUT" "OMEGA_AUTOPILOT=1 claude-gd -p '/game-dev:execute --one'" "dry run prints the launch line, prompt first"
  assert_contains "$RS_OUT" "'Bash(git push --force:\*)'" "a deny rule with spaces is one quoted word"
  assert_contains "$RS_OUT" "'--max-budget-usd' '25'" "session_usd defaults to 25"
  assert_missing "$P/.studio/overnight.lock" "dry run takes no lock"
  assert_missing "$P/.studio/reports" "dry run makes no run directory"
  assert_eq 0 "$(calls)" "dry run launches no session"
  assert_contains "$RS_OUT" "^env: cpu " "the preflight prints the resource readout"
}
# A machine short of memory warns in the preflight and blocks nothing (#37).
test_overnight_preflight_env_warns_not_blocks() {
  fixture envw
  _fx="$TMP/envw-fx"; rm -rf "$_fx"; mkdir -p "$_fx"
  echo Linux > "$_fx/uname"; echo "0.5 0.5 0.5 1/9 1" > "$_fx/proc.loadavg"; echo 4 > "$_fx/nproc"
  printf 'MemTotal: 8388608 kB\nMemAvailable: 300000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n' > "$_fx/proc.meminfo"
  printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda1 100 1 190840000 1%% /\n' > "$_fx/df"
  printf '  PID  PPID   RSS %%CPU COMMAND\n 10 1 3000000 1.0 firefox\n' > "$_fx/ps"
  STUDIO_ENV_FIXTURE="$_fx"; export STUDIO_ENV_FIXTURE
  run_start --dry-run
  unset STUDIO_ENV_FIXTURE
  assert_eq 0 "$RS_STATUS" "a memory warning does not refuse the start"
  assert_contains "$RS_OUT" "^env: cpu 0.5/4 · memory critical (swap 0.0 GB) · disk 182 GB free$" "the summary line"
  assert_contains "$RS_OUT" "^⚠ memory critically low (3% available) — close something; top by memory:$" "the warning block"
  assert_contains "$RS_OUT" "^    firefox 2.9 GB$" "and the top list"
}

# runner_copy NAME — a scratch git checkout of the runner tree (studios/game-dev
# only) at $TMP/NAME/work, tracking a bare upstream; RC_UP is that upstream.
runner_copy() {
  _rc="$TMP/$1"; rm -rf "$_rc"; mkdir -p "$_rc/work/docs"
  RC_UP="$_rc/up.git"; RC_W="$_rc/work"
  cp -R "$REPO_ROOT/studios" "$RC_W/studios" || return 1
  ( cd "$RC_W" && git init -q -b main && : > docs/keep && git add -A \
      && git -c user.name=t -c user.email=t@t commit -qm base \
      && git init -q --bare "$RC_UP" && git remote add origin "$RC_UP" \
      && git push -q -u origin main ) >/dev/null 2>&1
}
# rc_push FILE — a commit touching FILE, pushed to the runner copy's upstream
# from a second clone (the copy itself stays behind).
rc_push() {
  rm -rf "$TMP/rc-other"
  git clone -q "$RC_UP" "$TMP/rc-other" >/dev/null 2>&1 \
    && ( cd "$TMP/rc-other" && mkdir -p "$(dirname "$1")" && echo x >> "$1" && git add -A \
         && git -c user.name=t -c user.email=t@t commit -qm "touch $1" && git push -q origin main ) >/dev/null 2>&1
}
# run_start_via RUNNER [ARGS] — start ARGS in $P through the given runner path.
run_start_via() {
  RS_STATUS=0; _rv="$1"; shift
  ( cd "$P" && sh "$_rv" start "$@" ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  RS_OUT="$TMP/rs.out"; RS_ERR="$TMP/rs.err"
}
# The preflight warns, never pulls and never refuses, when the runner's own
# checkout is behind its upstream on studios/game-dev. The runner here is a
# scratch copy (reached through a symlink, as in production), never this repo.
test_preflight_runner_behind_warns() {
  # The one test that runs the check: assert.sh turns it off for every suite.
  fixture rbw
  runner_copy rbw-rc || { TESTS_RUN=$((TESTS_RUN + 1)); _fail "runner copy: setup failed"; return 0; }
  unset STUDIO_OVERNIGHT_RUNNER_CHECK
  ln -s "$RC_W/studios/game-dev/bin/studio-overnight" "$TMP/rbw-link"
  run_start_via "$TMP/rbw-link" --dry-run
  assert_eq 0 "$RS_STATUS" "up to date: dry run exits 0"
  assert_not_contains "$RS_ERR" "runner checkout .* behind" "up to date: no warning"
  rc_push studios/game-dev/x
  head0="$(git -C "$RC_W" rev-parse HEAD)"
  run_start_via "$TMP/rbw-link" --dry-run
  assert_eq 0 "$RS_STATUS" "behind: a warning, not a refusal"
  assert_contains "$RS_ERR" "warning: runner checkout .*rbw-rc/work is 1 commit behind origin/main on studios/game-dev (touch studios/game-dev/x) — update it before starting$" "behind on studios/game-dev"
  assert_eq "$head0" "$(git -C "$RC_W" rev-parse HEAD)" "never pulls"
  # The test hook: STUDIO_OVERNIGHT_RUNNER_CHECK=0 skips the check, fetch included.
  rm -f "$RC_W/.git/FETCH_HEAD"
  STUDIO_OVERNIGHT_RUNNER_CHECK=0; export STUDIO_OVERNIGHT_RUNNER_CHECK
  run_start_via "$TMP/rbw-link" --dry-run
  unset STUDIO_OVERNIGHT_RUNNER_CHECK
  assert_eq 0 "$RS_STATUS" "hook 0: dry run exits 0"
  assert_not_contains "$RS_ERR" "runner checkout .* behind" "hook 0: no warning"
  assert_missing "$RC_W/.git/FETCH_HEAD" "hook 0: no fetch"
  # A commit touching only docs/: not behind on studios/game-dev.
  runner_copy rbw-rc2 && rc_push docs/y
  run_start_via "$RC_W/studios/game-dev/bin/studio-overnight" --dry-run
  assert_not_contains "$RS_ERR" "runner checkout .* behind" "docs-only commit: no warning"
  # Not a work tree: no warning.
  rm -rf "$TMP/rbw-nogit"; mkdir -p "$TMP/rbw-nogit"; cp -R "$REPO_ROOT/studios" "$TMP/rbw-nogit/studios"
  run_start_via "$TMP/rbw-nogit/studios/game-dev/bin/studio-overnight" --dry-run
  assert_eq 0 "$RS_STATUS" "non-git copy: dry run exits 0"
  assert_not_contains "$RS_ERR" "runner checkout .* behind" "non-git copy: no warning"
  # A fetch that cannot run: the last fetch is used and its age named.
  runner_copy rbw-rc3 && rc_push studios/game-dev/z
  git -C "$RC_W" fetch -q
  git -C "$RC_W" remote set-url origin "$TMP/rbw-gone.git"
  run_start_via "$RC_W/studios/game-dev/bin/studio-overnight" --dry-run
  assert_eq 0 "$RS_STATUS" "fetch failed: still exits 0"
  assert_contains "$RS_ERR" "1 commit behind origin/main on studios/game-dev (touch studios/game-dev/z) — update it before starting (fetch failed; last fetch [0-9]* min ago)$" "fetch failed: warns from the last fetch"
  STUDIO_OVERNIGHT_RUNNER_CHECK=0; export STUDIO_OVERNIGHT_RUNNER_CHECK
}

# refuse_case NAME MESSAGE-PATTERN — run start in the current fixture and
# assert a one-line refusal, exit 2, no lock, no session.
refuse_case() {
  run_start
  assert_eq 2 "$RS_STATUS" "$1: exit 2"
  assert_contains "$RS_ERR" "$2" "$1: names the failure"
  assert_eq 1 "$(grep -c . "$RS_ERR")" "$1: one line"
  assert_missing "$P/.studio/overnight.lock" "$1: no lock"
  assert_eq 0 "$(calls)" "$1: no session"
}

test_overnight_preflight_refusals() {
  fixture r1; sed -i.bak '/plan approved/d' "$P/.studio/ledger/spec.md"; rm -f "$P/.studio/ledger/spec.md.bak"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm x )
  refuse_case "no plan approved line" "plan approved"
  fixture r1b; sed -i.bak 's|plan approved docs/plan.md$|plan approved docs/plan.md.old|' "$P/.studio/ledger/spec.md"; rm -f "$P/.studio/ledger/spec.md.bak"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm x )
  refuse_case "only a longer path is approved" "plan approved"
  fixture r1c; ( cd "$P" && sh "$STATE_BIN" set plan - && git add -A && git -c user.name=t -c user.email=t@t commit -qm x ) >/dev/null
  refuse_case "no plan set" "no spec or plan set"
  fixture r1d; ( cd "$P" && sh "$STATE_BIN" set spec - && git add -A && git -c user.name=t -c user.email=t@t commit -qm x ) >/dev/null
  refuse_case "no spec set" "no spec or plan set"
  fixture r2; printf 'more\n' >> "$P/docs/plan.md"; refuse_case "dirty plan" "uncommitted"
  fixture r3; printf -- '- x\n' >> "$P/.studio/ledger/spec.md"; refuse_case "dirty ledger" "read the Stop: line"
  fixture r4; printf '# Plan\n' > "$P/docs/plan.md"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm x )
  refuse_case "no Decisions section" "## Decisions"
  fixture r5; ( cd "$P" && sh "$STATE_BIN" set stage idle ); refuse_case "stage idle" "stage idle"
  fixture r6; STUB_VERSION_STATUS=1; export STUB_VERSION_STATUS
  refuse_case "claude-gd --version fails" "claude-gd"; unset STUB_VERSION_STATUS
  fixture r7; GH_STATUS=1; export GH_STATUS; refuse_case "gh not authenticated" "gh auth status"; unset GH_STATUS
  push_fixture r7h; GH_STATUS=1; export GH_STATUS; refuse_case "gh not authenticated for an https origin" "gh auth status -h github.com failed — log in first"; unset GH_STATUS
}

# ---- Go/no-go spikes: a plan's `Spike:` task needs a ledgered pass before a run ----
# spike_plan — appends T1 (a spike) and a backlog spike T2 to $P's plan and commits.
spike_plan() {
  printf '\n### Task 1: camera check\nRole: game-dev:feel-tuner\nVerify: unit\nSpike: AC5 — studio-gate godot -- Godot --path . --script res://tools/scratch/cam.gd\n\n## Backlog\n\n### Task 2: later\nSpike: AC6 — studio-gate godot -- Godot --path . --script res://tools/scratch/b.gd\n' >> "$P/docs/plan.md"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm spike ) >/dev/null 2>&1
}
# spike_ledger TEXT — a committed ledger line in $P.
spike_ledger() {
  ( cd "$P" && sh "$STATE_BIN" ledger "$1" && git add -A && git -c user.name=t -c user.email=t@t commit -qm ledger ) >/dev/null 2>&1
}
test_overnight_preflight_spikes() {
  fixture sp1; spike_plan
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "an unrun spike warns by default: the dry run still exits 0"
  assert_contains "$RS_ERR" 'warning — spike T1 has no ledgered result (### Task 1: camera check)' "the warning names the task"
  assert_contains "$RS_ERR" 'studio-state ledger "spike T1 pass|fail docs/plan.md"' "and the ledger line that clears it"
  assert_not_contains "$RS_ERR" "spike T2" "a backlog spike is not checked"
  spike_ledger "spike T1 pass docs/plan.md"
  run_start --dry-run
  assert_not_contains "$RS_ERR" "spike" "a ledgered pass clears it"
  spike_ledger "spike T1 fail docs/plan.md"
  run_start --dry-run
  assert_contains "$RS_ERR" "warning — spike T1 failed (ledgered)" "the last result wins: a later fail warns"
  spike_ledger "spike T1 pass docs/plan.md"
  run_start --dry-run
  assert_not_contains "$RS_ERR" "spike" "a pass after the fail clears it"
  fixture sp2; spike_plan
  spike_ledger "spike T1 pass docs/plan.md.old"; spike_ledger "spike T11 pass docs/plan.md"
  run_start --dry-run
  assert_contains "$RS_ERR" "spike T1 has no ledgered result" "another plan's or task's pass does not count"
  fixture sp3 '{ "overnight": { "spike_check": "refuse" } }'; spike_plan
  refuse_case "spike_check refuse" "^studio-overnight: spike T1 has no ledgered result"
  fixture sp4 '{ "overnight": { "spike_check": "refuse" } }'; spike_plan
  spike_ledger "spike T1 pass docs/plan.md"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "spike_check refuse passes a ledgered spike"
  fixture sp5 '{ "overnight": { "spike_check": "block" } }'
  refuse_case "spike_check bad value" "spike_check"
  fixture sp6
  run_start --dry-run
  assert_not_contains "$RS_ERR" "spike" "a plan with no Spike: line says nothing"
  # A fenced block in a task is code, not plan structure; a note after the path still matches.
  fixture sp8 '{ "overnight": { "spike_check": "refuse" } }'
  printf '\n### Task 1: fenced\n```gdscript\n## Backlog\n### Task 9: in code\nSpike: AC9 — not a spike\n```\n\n### Task 2. dotted\nSpike: AC2 — studio-gate godot -- Godot --path . --script res://tools/scratch/c.gd\n' >> "$P/docs/plan.md"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm spike ) >/dev/null 2>&1
  refuse_case "a spike after a fenced ## Backlog" "spike T2 has no ledgered result (### Task 2. dotted)"
  assert_not_contains "$RS_ERR" "T9" "a fenced Spike: line is not a task's"
  spike_ledger "spike T2  pass docs/plan.md (3 min, both drivers)"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "a pass with extra blanks and a trailing note counts"
  fixture sp7 '{ "overnight": { "spike_check": "refuse" } }'; spike_plan
  ( cd "$P" && sh "$STATE_BIN" set stage execute ) >/dev/null 2>&1
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "a story already executing is not checked (the runner's holds own it)"
  assert_not_contains "$RS_ERR" "spike" "and says nothing"
}

# ---- #90: the preflight's push check (the gh token's workflow scope) ----
# push_fixture NAME [WORKFLOWS] — a fixture whose push URL is https://github.com/t/t.git (fetch stays
# local), gh as the credential helper; WORKFLOWS=1 pushes .github/workflows/ci.yml to origin/main.
push_fixture() {
  fixture "$1"
  ( cd "$P" && git remote set-url --push origin https://github.com/t/t.git \
      && git config credential.https://github.com.helper '!gh auth git-credential' ) >/dev/null
  [ "${2:-}" = 1 ] || return 0
  ( cd "$P" && mkdir -p .github/workflows && echo 'on: push' > .github/workflows/ci.yml \
      && git add -A && git -c user.name=t -c user.email=t@t commit -qm ci \
      && git update-ref refs/remotes/origin/main HEAD ) >/dev/null
}
PUSH_FIX="Fix: gh auth refresh -h github.com -s workflow"
test_overnight_push_check_refuses_without_workflow() {
  push_fixture pk1 1
  GH_SCOPES="'repo'"; export GH_SCOPES
  run_start
  assert_eq 2 "$RS_STATUS" "a token without the workflow scope: exit 2"
  assert_contains "$RS_ERR" "$PUSH_FIX" "names the fix"
  assert_contains "$RS_ERR" "gh token for github.com lacks the workflow scope, and this repo has .github/workflows" "names the cause"
  assert_missing "$P/.studio/reports" "no run directory"
  assert_eq 0 "$(calls)" "no session"
  run_start --dry-run
  unset GH_SCOPES
  assert_eq 2 "$RS_STATUS" "--dry-run refuses the same"
  assert_contains "$RS_ERR" "$PUSH_FIX" "and prints the same line"
}
test_single_plan_one_lane_note() {
  push_fixture ol1
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0"
  assert_contains "$RS_OUT" "^one lane: a hold idles this run until you answer; add an independent story to keep the machine busy$" "single-plan run: the one-lane line"
}
test_overnight_cfg_quoted_values_opt_in() {
  for _q in '"6"' '"auto"' '""'; do
    fixture "cq$(printf '%s' "$_q" | tr -cd 'a-z0-9')" "{ \"overnight\": { \"retries\": $_q } }"
    run_start --dry-run
    assert_eq 2 "$RS_STATUS" "retries $_q is refused (not an opt-in key)"
    assert_contains "$RS_ERR" "config overnight.retries must be a number from 0 to 3 (int), got $_q\$" "the refusal text is unchanged for $_q"
  done
  fixture cqe '{ "overnight": { "gate_cap_factor": "" } }'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "gate_cap_factor \"\" is refused"
  assert_contains "$RS_ERR" 'config overnight.gate_cap_factor must be a number from 0 to 10 (int), got ""$' "naming the empty value"
}
test_overnight_caps_readout() {
  push_fixture cr1
  _cr_i=0; while [ "$_cr_i" -lt 5 ]; do printf '1000 studio-test 290 0 0 main exclusive - k1\n' >> "$P/.studio/gate.times"; _cr_i=$((_cr_i + 1)); done
  printf '1000 vitest 5 0 0 short short - k2\n1000 vitest 5 0 0 main exclusive - k2\n' >> "$P/.studio/gate.times"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0"
  assert_contains "$RS_OUT" "^gate caps: studio-test 20 min (×4 median); default 45 min for vitest (fewer than 5 runs)$" "learned caps, then the defaults"
  assert_contains "$RS_OUT" "STUDIO_GATE_CAP_FACTOR='4' OMEGA_AUTOPILOT=1" "the launch env carries the factor"
  assert_eq 1 "$(awk '/^one lane:/ { o = NR } /^gate caps:/ { c = NR } END { print (o && c == o + 1) ? 1 : 0 }' "$RS_OUT")" "the readout follows the one-lane line"
  cap_cfg() { printf '%s\n' "$1" > "$P/.studio/config.json"; ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -qm cfg ) >/dev/null 2>&1; }
  cap_cfg '{ "overnight": { "gate_cap_factor": 0 } }'
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "factor 0 is allowed"
  assert_contains "$RS_OUT" "^gate caps: learned caps off (gate_cap_factor 0)$" "off line"
  assert_contains "$RS_OUT" "STUDIO_GATE_CAP_FACTOR='0'" "and the env word says 0"
  cap_cfg '{ "overnight": { "gate_cap_factor": "auto" } }'
  run_start --dry-run
  assert_contains "$RS_OUT" "STUDIO_GATE_CAP_FACTOR='4'" "auto reads as the default"
  cap_cfg '{ "overnight": { "gate_cap_factor": "6" } }'
  run_start --dry-run
  assert_contains "$RS_OUT" "STUDIO_GATE_CAP_FACTOR='6'" "a quoted number is accepted"
  cap_cfg '{ "overnight": { "gate_cap_factor": 11 } }'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "11 is a refusal"
  assert_contains "$RS_ERR" "gate_cap_factor" "naming the key"
}
test_overnight_caps_readout_clamped_and_short() {
  push_fixture cr2
  _cr_i=0; while [ "$_cr_i" -lt 5 ]; do printf '1000 slowwho 3000 0 0 main exclusive - k3\n' >> "$P/.studio/gate.times"; _cr_i=$((_cr_i + 1)); done
  _cr_i=0; while [ "$_cr_i" -lt 5 ]; do printf '1000 shortwho 5 0 0 short short -\n1000 failwho 5 1 0 main exclusive -\n' >> "$P/.studio/gate.times"; _cr_i=$((_cr_i + 1)); done
  printf '1000 studio-test 290 0 0 main exclusive -\n' >> "$P/.studio/gate.times"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0"
  assert_not_contains "$RS_OUT" "slowwho [0-9]* min (" "a learned value clamped to the run cap is not listed as learned"
  assert_contains "$RS_OUT" "default 45 min for slowwho (the learned cap reaches it)" "it keeps the default cap"
  assert_not_contains "$RS_OUT" "shortwho" "a who with only short rows is not listed"
  assert_not_contains "$RS_OUT" "failwho" "nor one with only rc != 0 rows"
  assert_contains "$RS_OUT" "default 45 min for .*studio-test" "a who with one good row is listed at the default"
}
# #130: the readout is per command. A who with several learned commands shows their range; old
# who-only rows (no key) teach no command, so a who with only those is at the default.
test_overnight_caps_readout_per_command() {
  push_fixture cr3
  _cr_i=0; while [ "$_cr_i" -lt 5 ]; do
    printf '1000 godot 8 0 0 main exclusive - ka\n1000 godot 290 0 0 main exclusive - kb\n1000 godot 8 0 0 main exclusive -\n' >> "$P/.studio/gate.times"
    printf '1000 oldonly 290 0 0 main exclusive -\n' >> "$P/.studio/gate.times"
    _cr_i=$((_cr_i + 1)); done
  printf '1000 godot 2100 0 0 main exclusive - kc\n' >> "$P/.studio/gate.times"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0"
  assert_contains "$RS_OUT" "^gate caps: godot 15–20 min (×4 median, 2 commands); default 45 min for oldonly (fewer than 5 runs)$" \
    "godot's two learned commands as a range; its unseen command and oldonly's old rows at the default"
}
test_overnight_node_workers_preflight() {
  for _nw in 33 '"x"' 0; do
    fixture "nw$(printf '%s' "$_nw" | tr -cd 'a-z0-9')" "{ \"node_workers\": $_nw }"
    run_start --dry-run
    assert_eq 2 "$RS_STATUS" "node_workers $_nw is refused at preflight"
    assert_contains "$RS_ERR" "^studio-overnight: gate: node_workers must be auto or 1-32, got $(printf '%s' "$_nw" | tr -d '"')\$" "the gate's own message for $_nw"
  done
  for _nw in '"auto"' '"8"' 8; do
    fixture "nwok$(printf '%s' "$_nw" | tr -cd 'a-z0-9')" "{ \"node_workers\": $_nw }"
    run_start --dry-run
    assert_eq 0 "$RS_STATUS" "node_workers $_nw is accepted"
  done
}
test_suite_every_single_plan_off() {
  push_fixture se1
  _se_i=0; while [ "$_se_i" -lt 10 ]; do printf '1000 studio-test 270 0 0 main exclusive -\n' >> "$P/.studio/gate.times"; _se_i=$((_se_i + 1)); done
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "dry run exits 0"
  assert_contains "$RS_OUT" "^suite checkpoint: off — single-plan run$" "single-plan run: off"
  assert_not_contains "$RS_OUT" "STUDIO_SUITE_EVERY" "no launch env word"
}
test_single_plan_unit_lacks_suite_every() {
  fixture sev1; done_scenario
  STUDIO_SUITE_EVERY=4; export STUDIO_SUITE_EVERY
  run_start
  unset STUDIO_SUITE_EVERY
  assert_eq 0 "$RS_STATUS" "the run ends 0"
  assert_eq "unset" "$(cat "$CALLS/1.suite" 2>/dev/null)" "an operator-shell STUDIO_SUITE_EVERY does not reach a single-plan unit"
}
test_help_lists_new_keys() {
  sh "$RUNNER" --help > "$TMP/help2.txt" 2>&1
  for w in "suite_every  *auto  *auto|0-20" "gate_cap_factor  *4  *0-10" "max_units_per_task  *6  *1-20" "task_unit_ceiling  *20  *1-100" "gate_covers_tests  *false  *true|false" "node_workers  *auto  *auto|1-32" "node_dir  *\"\""; do
    assert_contains "$TMP/help2.txt" "$w" "help lists $w"
  done
  # node_workers and node_dir are top-level keys (AC15): under the top-level note, not the overnight block.
  sed -n '/^Config: /,/^A value present but out of range/p' "$TMP/help2.txt" > "$TMP/help-ov.txt"
  # #109: the range's end line, `Deny rules: <absolute path>`, is not config help; its width is the checkout's path.
  sed -n '/^Top level of config.json/,/^Deny rules/p' "$TMP/help2.txt" | grep -v '^Deny rules:' > "$TMP/help-top.txt"
  assert_not_contains "$TMP/help-ov.txt" "node_workers" "node_workers is not in the overnight block"
  assert_not_contains "$TMP/help-ov.txt" "node_dir" "node_dir is not in the overnight block"
  assert_contains "$TMP/help-top.txt" "node_workers  *auto  *auto|1-32" "node_workers is in the top-level block"
  assert_contains "$TMP/help-top.txt" "node_dir  *\"\"" "node_dir is in the top-level block"
  assert_contains "$TMP/help2.txt" "studio-test, studio-run, studio-vitest, studio-tsc," "the allow rules line names the verbs"
  assert_contains "$TMP/help2.txt" "sdd-run, studio-docs-sync, studio-deadline and the gated Godot forms" "all of them"
  assert_not_contains "$TMP/help2.txt" "the gate verbs" "not just the gate verbs"
  assert_eq 0 "$(cat "$TMP/help-ov.txt" "$TMP/help-top.txt" | awk 'length > 110' | grep -c .)" "no config help line is wider than 110 columns"
}
test_overnight_push_check_ok_line() {
  push_fixture pk2 1
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "a token with the workflow scope passes"
  assert_contains "$RS_OUT" "^push: gh token for github.com has the workflow scope$" "the ok line"
  assert_contains "$CALLS/gh.argv" "^auth status -h github.com$" "gh is asked about the push host"
}
test_overnight_push_check_no_workflows() {
  push_fixture pk3
  GH_SCOPES="'repo'"; export GH_SCOPES
  run_start --dry-run
  unset GH_SCOPES
  assert_eq 0 "$RS_STATUS" "no workflows: the scope is not needed"
  assert_contains "$RS_OUT" "^push: no .github/workflows — workflow scope not needed$" "the not-needed line"
}
test_overnight_push_check_ssh() {
  push_fixture pk4 1
  ( cd "$P" && git remote set-url --push origin git@github.com:t/t.git )
  GH_SCOPES="'repo'"; export GH_SCOPES
  run_start --dry-run
  unset GH_SCOPES
  assert_eq 0 "$RS_STATUS" "an SSH origin passes"
  assert_contains "$RS_OUT" "^push: origin is SSH — no token scope applies$" "the SSH line"
  assert_contains "$CALLS/gh.argv" "^auth status$" "gh auth status runs with no -h"
}
test_overnight_push_check_unknown_scopes() {
  push_fixture pk5 1
  GH_SCOPES=-; export GH_SCOPES
  run_start --dry-run
  unset GH_SCOPES
  assert_eq 0 "$RS_STATUS" "unreadable scopes do not refuse"
  assert_contains "$RS_OUT" "^push: cannot read gh token scopes for github.com — make sure the token may write workflows$" "the cannot-read line"
}
test_overnight_push_check_other_helper() {
  push_fixture pk6 1
  ( cd "$P" && git config credential.https://github.com.helper osxkeychain )
  GH_SCOPES="'repo'"; export GH_SCOPES
  run_start --dry-run
  unset GH_SCOPES
  assert_eq 0 "$RS_STATUS" "another credential helper does not refuse"
  assert_contains "$RS_OUT" "^push: git does not push to github.com through gh's credential helper — cannot check the workflow scope$" "the helper line"
}

# ---- #95: required tools ----
# This Mac has a real ffmpeg, so a missing tool is named omega-test-ffmpeg. A stub tool is
# $TMP/tools-<name>/<name>, put on PATH only inside run_start_tools's subshell.
# tool_stub NAME BODY — an executable $TMP/tools-NAME/NAME running the shell text BODY.
tool_stub() {
  mkdir -p "$TMP/tools-$1" && printf '#!/bin/sh\n%s\n' "$2" > "$TMP/tools-$1/$1" && chmod +x "$TMP/tools-$1/$1"
}
# run_start_tools DIRS [ARGS] — run_start with DIRS (colon-separated) before PATH, in a subshell.
run_start_tools() {
  RS_STATUS=0; _rst_p="$1"; shift
  ( cd "$P" && PATH="$_rst_p:$PATH" && export PATH && sh "$RUNNER" start "$@" ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  RS_OUT="$TMP/rs.out"; RS_ERR="$TMP/rs.err"
}
# venv_stub BODY — $P/.venv/bin/python runs the shell text BODY; committed.
venv_stub() {
  ( cd "$P" && mkdir -p .venv/bin && printf '#!/bin/sh\n%s\n' "$1" > .venv/bin/python && chmod +x .venv/bin/python \
      && git add -f .venv && git -c user.name=t -c user.email=t@t commit -qm venv ) >/dev/null
}
TL_FF='{"required_tools": [{"cmd": "omega-test-ffmpeg", "hint": "brew install ffmpeg"}]}'
TL_MISS="required tool omega-test-ffmpeg not found on PATH — install: brew install ffmpeg"
test_overnight_tools_missing_refuses() {
  fixture tl1 "$TL_FF"
  run_start
  assert_eq 2 "$RS_STATUS" "a required tool not on PATH: start exits 2"
  assert_contains "$RS_ERR" "$TL_MISS" "the refusal names the tool and its hint"
  assert_eq 0 "$(calls)" "no session"
  assert_missing "$P/.studio/reports" "no run directory"
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "--dry-run refuses the same"
  assert_contains "$RS_ERR" "$TL_MISS" "and prints the same line"
  assert_not_contains "$RS_OUT" "^tools:" "a refused entry is left out of the summary"
}
test_overnight_tools_present_passes() {
  fixture tl2 "$TL_FF"
  tool_stub omega-test-ffmpeg 'exit 0'
  run_start_tools "$TMP/tools-omega-test-ffmpeg" --dry-run
  assert_eq 0 "$RS_STATUS" "the tool on PATH: --dry-run passes"
  assert_contains "$RS_OUT" "^tools: omega-test-ffmpeg found$" "the summary line"
  assert_eq 1 "$(grep -c '^tools:' "$RS_OUT")" "one tools line"
}
TL_PY='{"required_tools": [{"cmd": ".venv/bin/python", "min_version": "3.10", "hint": "rebuild .venv on 3.10+"}]}'
test_overnight_tools_venv_version() {
  fixture tl3 "$TL_PY"
  venv_stub 'echo "Python 3.9.6" >&2'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "a venv python older than min_version: exit 2"
  assert_contains "$RS_ERR" "required tool .venv/bin/python is 3.9.6, needs 3.10 or later — install: rebuild .venv on 3.10+" "the version refusal (stderr output read, compared by field)"
  venv_stub 'echo "Python 3.12.7"'
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "a new enough venv python passes"
  assert_contains "$RS_OUT" "^tools: .venv/bin/python 3.12.7$" "the summary names its version"
  venv_stub 'exit 1'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "a venv python that fails to run: exit 2"
  assert_contains "$RS_ERR" "required tool .venv/bin/python does not run (exit 1) — install: rebuild .venv on 3.10+" "the does-not-run refusal"
  chmod -x "$P/.venv/bin/python"
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "a venv python that is not executable: exit 2"
  assert_contains "$RS_ERR" "required tool .venv/bin/python not found in $P — install: rebuild .venv on 3.10+" "not executable is not found"
  ( cd "$P" && git rm -qf .venv/bin/python && git -c user.name=t -c user.email=t@t commit -qm novenv ) >/dev/null
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "no venv python: exit 2"
  assert_contains "$RS_ERR" "required tool .venv/bin/python not found in $P — install: rebuild .venv on 3.10+" "the not-found-in refusal names the checkout"
}
test_overnight_tools_version_unreadable_warns() {
  fixture tl4 '{"required_tools": [{"cmd": "omega-test-tool", "min_version": "1.0", "hint": "h"}]}'
  tool_stub omega-test-tool 'echo ok'
  run_start_tools "$TMP/tools-omega-test-tool" --dry-run
  assert_eq 0 "$RS_STATUS" "a version that cannot be read does not refuse"
  assert_contains "$RS_OUT" "^tools: omega-test-tool: cannot read a version from 'omega-test-tool --version' — check it by hand$" "the warning line"
  assert_contains "$RS_OUT" "^tools: omega-test-tool found$" "the summary says found"
}
test_overnight_tools_version_args() {
  fixture tl5 '{"required_tools": [{"cmd": "omega-test-tool", "min_version": "2.0.1", "version_args": "-v  --short", "hint": "h"}]}'
  tool_stub omega-test-tool '[ "$#" = 2 ] && [ "$1" = -v ] && [ "$2" = --short ] && echo "tool 2.0.1" || echo "tool 1.0 args: $*"'
  run_start_tools "$TMP/tools-omega-test-tool" --dry-run
  assert_eq 0 "$RS_STATUS" "version_args are split on blanks and passed"
  assert_contains "$RS_OUT" "^tools: omega-test-tool 2.0.1$" "an equal version passes"
}
test_overnight_tools_capped() {
  fixture tl6 '{"required_tools": [{"cmd": "omega-test-hang", "min_version": "1", "hint": "h"}]}'
  tool_stub omega-test-hang 'while :; do sleep 1; done'
  STUDIO_OVERNIGHT_TOOLS_SECONDS=1; export STUDIO_OVERNIGHT_TOOLS_SECONDS
  run_start_tools "$TMP/tools-omega-test-hang" --dry-run
  unset STUDIO_OVERNIGHT_TOOLS_SECONDS
  assert_eq 2 "$RS_STATUS" "a tool that never answers: exit 2"
  assert_contains "$RS_ERR" "required tool omega-test-hang does not run (exit 124) — install: h" "the capped run is exit 124"
  fixture tl6b
  STUDIO_OVERNIGHT_TOOLS_SECONDS=x; export STUDIO_OVERNIGHT_TOOLS_SECONDS
  refuse_case "a bad STUDIO_OVERNIGHT_TOOLS_SECONDS" "STUDIO_OVERNIGHT_TOOLS_SECONDS must be a whole number of seconds"
  unset STUDIO_OVERNIGHT_TOOLS_SECONDS
}
test_overnight_tools_malformed() {
  fixture tm1 '{"required_tools": [{"cmd": "omega-test-ffmpeg"}]}'
  refuse_case "an entry without hint" "config required_tools: entry 1 (omega-test-ffmpeg) has no hint"
  fixture tm2 '{"required_tools": [{"cmd": "omega-test-ffmpeg", "hint": "brew install \"ffmpeg\""}]}'
  refuse_case "a backslash in a hint" "config required_tools: a backslash"
  fixture tm3 '{"required_tools": [{"cmd": "a b", "hint": "h"}]}'
  refuse_case "a cmd with a space" "config required_tools: entry 1: cmd must"
  fixture tm4 '{"required_tools": [{"cmd": "x", "min_version": 3.10, "hint": "h"}]}'
  refuse_case "a number value" "config required_tools: entry 1: min_version must be a string"
  fixture tm5 '{"required_tools": ["ffmpeg"]}'
  refuse_case "a non-object element" "config required_tools: entry 1 is not an object"
  fixture tm6 '{"required_tools": [{"cmd": "x", "min_version": "3.x", "hint": "h"}]}'
  refuse_case "a bad min_version" "config required_tools: entry 1 (x): min_version must"
  fixture tm7 '{"required_tools": [{"cmd": "x", "hint": ""}]}'
  refuse_case "an empty hint" "config required_tools: entry 1 (x) has no hint"
  fixture tm8 '{"required_tools": [{"cmd": "x", "hint": "h", "min_versoin": "1"}]}'
  refuse_case "an unknown key" "config required_tools: entry 1 (x): unknown key min_versoin"
  fixture tm9 '{"required_tools": {"cmd": "x", "hint": "h"}}'
  refuse_case "not an array" "config required_tools: must be an array"
  fixture tm10 '{"required_tools": [{"cmd": "x", "hint": "h", "cmd": "y"}]}'
  refuse_case "a key given twice" "config required_tools: entry 1: cmd given twice"
  fixture tm11 '{"required_tools": [{"cmd": "/bin/ls", "hint": "h"}]}'
  refuse_case "an absolute cmd" "config required_tools: entry 1: cmd must be a name or a checkout-relative path"
  fixture tm12 '{"required_tools": [{"cmd": "x", "hint": "h", "version_args": "-v; rm x"}]}'
  refuse_case "version_args with a shell character" "config required_tools: entry 1 (x): version_args may hold only"
}
# A path cmd stays inside the worktree: a .. component is malformed; a name that only holds dots is not.
test_overnight_tools_dotdot_refused() {
  _td_n=0
  for _td_c in .. ../x x/../y x/.. a/../../b; do
    _td_n=$((_td_n + 1))
    fixture "td$_td_n" "{\"required_tools\": [{\"cmd\": \"$_td_c\", \"hint\": \"h\"}]}"
    refuse_case "cmd $_td_c" "config required_tools: cmd $_td_c must stay inside the worktree"
  done
  printf '%s\n' '{"required_tools": [{"cmd": "x/..y/z..", "hint": "h"}, {"cmd": "..a", "hint": "h"}, {"cmd": ".venv/bin/python", "hint": "h"}]}' > "$TMP/td-ok.json"
  ( say() { printf 'studio-overnight: %s\n' "$*" >&2; }
    . "$REPO_ROOT/studios/game-dev/bin/overnight-tools.sh"
    tools_entries "$TMP/td-ok.json" | cut -f1 ) > "$TMP/td-ok.out" 2> "$TMP/td-ok.err"
  assert_eq "x/..y/z.. ..a .venv/bin/python" "$(tr '\n' ' ' < "$TMP/td-ok.out" | sed 's/ $//')" "dots inside a component are not a .. component"
  assert_eq "" "$(cat "$TMP/td-ok.err")" "and nothing is refused"
}
test_overnight_tools_multiline_config() {
  fixture tl7 '{
  "overnight": { "session_usd": 25 },
  "required_tools": [
    {
      "hint": "brew install ffmpeg",
      "min_version": "6",
      "cmd": "omega-test-ffmpeg"
    },
    { "hint" : "brew install ffmpeg",
      "cmd":"omega-test-ffprobe" }
  ]
}'
  tool_stub omega-test-ffmpeg 'echo "ffmpeg version 7.1 Copyright (c) 2000-2024"'
  tool_stub omega-test-ffprobe 'exit 3'
  run_start_tools "$TMP/tools-omega-test-ffmpeg:$TMP/tools-omega-test-ffprobe" --dry-run
  assert_eq 0 "$RS_STATUS" "a pretty-printed config with reordered keys passes"
  assert_contains "$RS_OUT" "^tools: omega-test-ffmpeg 7.1, omega-test-ffprobe found$" "both entries, in order (a bare entry without min_version is not run)"
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "two entries sharing a hint, both missing: exit 2"
  assert_contains "$RS_ERR" "required tool omega-test-ffmpeg not found on PATH — install: brew install ffmpeg" "the first"
  assert_contains "$RS_ERR" "required tool omega-test-ffprobe not found on PATH — install: brew install ffmpeg" "the second"
  assert_eq 2 "$(grep -c 'required tool' "$RS_ERR")" "one line per entry"
}
# tl_norm OUT — $RS_OUT with $P as P, without env_line's machine readout (it varies run to run).
tl_norm() { sed "s|$P|P|g" "$RS_OUT" | grep -v -e '^env: ' -e '^⚠' -e '^    ' > "$1"; }
test_overnight_tools_absent_unchanged() {
  fixture tla
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "no required_tools: passes"
  assert_not_contains "$RS_OUT" "^tools:" "no tools line"
  tl_norm "$TMP/tla.out"
  fixture tlb '{"required_tools": []}'
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "an empty required_tools: passes"
  assert_not_contains "$RS_OUT" "^tools:" "no tools line"
  tl_norm "$TMP/tlb.out"
  assert_eq "" "$(cmp "$TMP/tla.out" "$TMP/tlb.out" 2>&1)" "the same preflight stdout as with no config"
}
# worktree_setup set: start leaves path entries to the scratch worktree (paths-in), --dry-run
# probes them in the start checkout and says so.
test_overnight_tools_check_modes() {
  fixture tl8 '{"worktree_setup": "true", "required_tools": [{"cmd": "omega-test-ffprobe", "hint": "h1"}, {"cmd": ".venv/bin/python", "min_version": "3.10", "hint": "h2"}]}'
  venv_stub 'echo Python 3.12.7'
  tool_stub omega-test-ffprobe 'exit 0'
  run_start_tools "$TMP/tools-omega-test-ffprobe" --dry-run
  assert_eq 0 "$RS_STATUS" "--dry-run with worktree_setup passes"
  assert_contains "$RS_OUT" "^tools: omega-test-ffprobe found, .venv/bin/python 3.12.7$" "--dry-run probes path entries in the start checkout"
  assert_contains "$RS_OUT" "^tools: path entries checked in the start checkout; start re-checks them after worktree_setup$" "and adds the note"
  mkdir -p "$TMP/tl8s/.venv/bin"; printf '#!/bin/sh\necho Python 3.9.6\n' > "$TMP/tl8s/.venv/bin/python"; chmod +x "$TMP/tl8s/.venv/bin/python"
  ( PATH="$TMP/tools-omega-test-ffprobe:$PATH"; unset LC_ALL; LC_COLLATE=C
    say() { printf 'studio-overnight: %s\n' "$*" >&2; }; refuse() { say "$*"; FAILED=1; }
    START_DIR="$P"; CONFIG="$P/.studio/config.json"; WORKTREE_SETUP=true; FAILED=0
    . "$REPO_ROOT/studios/game-dev/bin/overnight-tools.sh"
    tools_check start; echo "start rc=$? failed=$FAILED"
    tools_check "paths-in $TMP/tl8s"; echo "paths-in rc=$? failed=$FAILED"
    WORKTREE_SETUP=""; cd "$TMP" && tools_check start; echo "nosetup rc=$?"
  ) > "$TMP/tl8.out" 2> "$TMP/tl8.err"
  assert_eq "tools: omega-test-ffprobe found" "$(sed -n 1p "$TMP/tl8.out")" "start skips path entries when worktree_setup is set"
  assert_eq "start rc=0 failed=0" "$(sed -n 2p "$TMP/tl8.out")" "start: no refusal"
  assert_eq "paths-in rc=1 failed=1" "$(sed -n 3p "$TMP/tl8.out")" "paths-in DIR: a refusal returns 1 and sets FAILED"
  assert_contains "$TMP/tl8.err" "required tool .venv/bin/python is 3.9.6, needs 3.10 or later — install: h2" "paths-in probes the path entry in DIR"
  assert_eq 1 "$(grep -c . "$TMP/tl8.err")" "paths-in does not probe the bare entry"
  assert_eq "tools: omega-test-ffprobe found, .venv/bin/python 3.12.7" "$(sed -n 4p "$TMP/tl8.out")" "start without worktree_setup probes path entries in START_DIR"
  assert_eq "nosetup rc=0" "$(sed -n 5p "$TMP/tl8.out")" "start without worktree_setup: no refusal"
}
test_overnight_help_required_tools() {
  sh "$RUNNER" --help > "$TMP/help-tl.txt" 2>&1
  assert_contains "$TMP/help-tl.txt" "required_tools" "help: the config key"
  assert_contains "$TMP/help-tl.txt" "STUDIO_OVERNIGHT_TOOLS_SECONDS" "help: the test hook"
  assert_contains "$TMP/help-tl.txt" "quotes and shell metacharacters are refused" "help: version_args' character set"
  assert_contains "$TMP/help-tl.txt" "cmd must stay inside the worktree (no .. component)" "help: a path cmd has no .. component"
}

test_overnight_preflight_all_failures() {
  fixture r8; ( cd "$P" && sh "$STATE_BIN" set stage idle )
  GH_STATUS=1; export GH_STATUS; run_start; unset GH_STATUS
  assert_eq 2 "$RS_STATUS" "two failures: exit 2"
  assert_eq 2 "$(grep -c . "$RS_ERR")" "two failures: one line each"
}

test_overnight_config_refusals() {
  for bad in '"session_usd": 0' '"session_usd": 201' '"run_usd": 5001' '"session_minutes": 9' \
             '"session_minutes": 1.5' '"run_usd": 0.5' '"retries": 4' '"retries": "two"' '"kill_grace_seconds": 4' '"gate_repairs": 4' \
             '"max_units_per_task": 0' '"max_units_per_task": 21' '"task_unit_ceiling": 0' '"task_unit_ceiling": 101' \
             '"max_units_per_task": 8, "task_unit_ceiling": 7'; do
    key="$(printf '%s' "$bad" | sed 's/^"\([a-z_]*\)".*/\1/')"
    fixture cfg "{ \"overnight\": { $bad } }"
    refuse_case "config $bad" "$key"
  done
  fixture cfgok '{ "overnight": { "session_usd": 2.5, "run_usd": 10, "session_minutes": 10, "retries": 0, "kill_grace_seconds": 5 } }'
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "in-range config passes, decimals allowed for USD"
  assert_contains "$RS_OUT" "'--max-budget-usd' '2.5'" "session_usd is read from config"
}

# #69 S5: stop_repairs, default 1, range 0-3, and its help line.
test_overnight_stop_repairs_config() {
  for bad in '"stop_repairs": 4' '"stop_repairs": "x"'; do
    fixture srcfg "{ \"overnight\": { $bad } }"
    refuse_case "config $bad" "stop_repairs"
  done
  for ok in 0 3; do
    fixture srok "{ \"overnight\": { \"stop_repairs\": $ok } }"
    run_start --dry-run
    assert_eq 0 "$RS_STATUS" "stop_repairs $ok passes"
  done
  sh "$RUNNER" --help > "$TMP/help-sr.txt" 2>&1
  assert_contains "$TMP/help-sr.txt" "stop_repairs  *1  *0-3" "help lists stop_repairs"
  assert_contains "$TMP/help-sr.txt" "names no human-owned category" "and says which stops it repairs"
}

test_overnight_deny_file_required() {
  # The runner reads overnight-deny.txt beside itself: run a copy whose
  # sibling deny file holds only comments.
  fixture deny
  mkdir -p "$TMP/denybin"; cp "$RUNNER" "$STATE_BIN" "$REPO_ROOT/studios/game-dev/bin/overnight-channel.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-runs.sh" "$REPO_ROOT/studios/game-dev/bin/gate-times.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-tools.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-sessions.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-progress.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-cost.sh" "$REPO_ROOT/studios/game-dev/bin/overnight-cleanup.sh" "$REPO_ROOT/studios/game-dev/bin/studio-env" "$TMP/denybin/"
  printf '# only a comment\n\n' > "$TMP/denybin/overnight-deny.txt"
  RS_STATUS=0; ( cd "$P" && sh "$TMP/denybin/studio-overnight" start ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  assert_eq 2 "$RS_STATUS" "a deny file with no rules refuses"
  assert_contains "$TMP/rs.err" "overnight-deny.txt" "the refusal names the deny file"
  rm -f "$TMP/denybin/overnight-deny.txt"
  RS_STATUS=0; ( cd "$P" && sh "$TMP/denybin/studio-overnight" start ) > /dev/null 2>&1 || RS_STATUS=$?
  assert_eq 2 "$RS_STATUS" "a missing deny file refuses"
}

test_overnight_lock() {
  fixture lock; live_dummy
  printf 'pid=%s\nrun=x\nstarted=y\n' "$DUMMY" > "$P/.studio/overnight.lock"
  run_start
  assert_eq 2 "$RS_STATUS" "live lock: exit 2"
  assert_contains "$RS_ERR" "pid $DUMMY" "live lock: names the live pid"
  assert_eq 1 "$(grep -c . "$RS_ERR")" "live lock: one line"
  assert_eq 0 "$(calls)" "live lock: no session"
  assert_contains "$P/.studio/overnight.lock" "^pid=$DUMMY\$" "live lock: the lock still holds the live pid"
  end_dummy "$DUMMY"
  # A stale lock: the pid is dead. The run proceeds with a warning
  # (one no-progress-free session: it ships).
  scenario "stage execute; ledger shipped https://x/pull/1; stage idle; task -"
  run_start
  assert_contains "$RS_ERR" "reclaiming stale lock (pid $DUMMY)" "a dead pid is reclaimed with a warning"
  assert_contains "$CALLS/1.lock" "^pid=" "the lock names the runner's pid during the run"
  assert_missing "$P/.studio/overnight.lock" "the lock is removed when the run ends"
}

test_overnight_start_args() {
  fixture args
  run_start --dryrun
  assert_eq 2 "$RS_STATUS" "an unknown start argument exits 2"
  assert_contains "$RS_ERR" "usage:" "an unknown start argument prints usage"
  assert_missing "$P/.studio/overnight.lock" "an unknown start argument takes no lock"
  assert_eq 0 "$(calls)" "an unknown start argument launches no session"
}

test_overnight_reclaim_race() {
  fixture race; live_dummy; export DUMMY
  printf 'pid=999999\nrun=x\nstarted=y\n' > "$P/.studio/overnight.lock"
  STUDIO_OVERNIGHT_RACE_HOOK='printf "pid=%s\nrun=z\nstarted=y\n" "$DUMMY" > "$LOCK"'
  export STUDIO_OVERNIGHT_RACE_HOOK
  run_start
  unset STUDIO_OVERNIGHT_RACE_HOOK
  end_dummy "$DUMMY"
  assert_eq 2 "$RS_STATUS" "a lock retaken mid-reclaim exits 2"
  assert_contains "$RS_ERR" "lock taken by another start" "the loser says so"
  assert_contains "$P/.studio/overnight.lock" "^pid=$DUMMY$" "the other start's lock is not removed"
  assert_eq 0 "$(calls)" "the loser launches no session"
}
# A live run's lock found mid-reclaim (its holder took it after this start's
# preflight) is put back and refused by name; its stop flag is left alone.
test_overnight_reclaim_finds_live_lock() {
  fixture racelive; live_dummy; export DUMMY
  printf 'pid=999999\nrun=x\nstarted=y\n' > "$P/.studio/overnight.lock"
  STUDIO_OVERNIGHT_RACE_HOOK='printf "pid=%s\nrun=z\nstarted=y\n" "$DUMMY" > "$LOCK"; printf "operator stop\n" > "$STOP_FILE"'
  export STUDIO_OVERNIGHT_RACE_HOOK
  run_start
  unset STUDIO_OVERNIGHT_RACE_HOOK
  end_dummy "$DUMMY"
  assert_eq 2 "$RS_STATUS" "a live lock found mid-reclaim exits 2"
  assert_contains "$RS_ERR" "a run is live: single-plan (z, pid $DUMMY)" "the refusal names the live run and its pid"
  assert_contains "$P/.studio/overnight.lock" "^pid=$DUMMY$" "the live lock is put back unchanged"
  assert_contains "$P/.studio/overnight.stop" "^operator stop$" "the live run's stop flag is left alone"
  assert_eq "" "$(ls "$P"/.studio/overnight.lock.stale.* 2>/dev/null)" "no stale copy is left behind"
  assert_eq 0 "$(calls)" "the loser launches no session"
}

test_overnight_first_use_ignores() {
  fixture ign
  scenario "stage execute; ledger shipped https://x/pull/1; stage idle; task -"
  run_start
  assert_contains "$P/.studio/reports/.gitignore" "^\*$" "reports/ ignores everything in it"
  assert_contains "$P/.git/info/exclude" "^\.studio/overnight\.lock$" "the lock is excluded locally"
  assert_contains "$P/.git/info/exclude" "^\.studio/overnight\.stop$" "the stop file is excluded locally"
  assert_eq "" "$(cd "$P" && git status --porcelain -- .gitignore .studio/reports)" "no tracked file changes"
}

# done_scenario — the four units of a two-task plan.
done_scenario() {
  scenario "stage execute; task 1/2; ledger T1 complete a..b; cost 2" \
           "task 2/2; ledger T2 complete b..c; ledger T2 Ruling: kept x — y — z; cost 2.25" \
           "ledger final review done; cost 3" \
           "ledger P1 Play: jump on the box; ledger shipped https://github.com/o/r/pull/9; stage idle; task -; cost 1"
}

test_overnight_sequence_to_done() {
  fixture done; done_scenario; run_start
  d="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "a shipped run exits 0"
  assert_eq 4 "$(calls)" "four sessions: two tasks, final review, finish"
  for f in 1-T1 2-T2 3-final-review 4-finish; do assert_file "$d/$f.jsonl" "session log $f.jsonl"; assert_file "$d/$f.err" "stderr $f.err"; done
  assert_eq "8.25" "$(awk -F'\t' '{ s += $4 } END { print s }' "$d/units.tsv")" "spend sums each session's total_cost_usd"
  assert_eq "done" "$(awk -F'\t' 'END { print $7 }' "$d/units.tsv")" "the last unit's outcome is done"
  assert_eq "0 0 0 0" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $6 }' "$d/units.tsv")" "a session that ends on time is never marked timed_out"
}

test_overnight_launch_argv() {
  fixture argv; done_scenario; run_start
  a="$CALLS/1.argv"
  deny="$REPO_ROOT/studios/game-dev/bin/overnight-deny.txt"
  # claude-gd passes its argv through, so the stub sees -p, then the prompt.
  assert_eq "-p" "$(sed -n 1p "$a")" "the session runs headless (-p)"
  assert_eq "/game-dev:execute --one" "$(sed -n 2p "$a")" "the prompt is the first argument after -p (D1)"
  for f in "--output-format" "stream-json" "--verbose" "--permission-mode" "auto" "--permission-prompts" "none" "--max-budget-usd" "25"; do
    assert_contains "$a" "^$f\$" "argv has $f as its own element"
  done
  assert_contains "$a" "^Bash(git push --force:\*)\$" "a deny rule with spaces is one element"
  assert_eq "--model" "$(sed -n 3p "$a")" "--model is element 3 (D6)"
  assert_eq "sonnet" "$(sed -n 4p "$a")" "task units default to model_task"
  grep -v '^#' "$deny" | grep . | sed 's/{default_branch}/main/g' > "$TMP/rules.txt"
  R="$(grep -c . "$TMP/rules.txt")"
  assert_eq "$(printf -- '--disallowedTools\n'; cat "$TMP/rules.txt")" \
    "$(tail -n "$((R + 1))" "$a")" "--disallowedTools is the last option, followed by every rule in file order"
  # The -C and gh api forms a mid-command force-push or remote delete takes (AC16).
  for r in 'Bash(git -C * push -f*)' 'Bash(git -C * push --force*)' 'Bash(git -C * push * -f*)' \
           'Bash(gh api * -X DELETE*)' 'Bash(gh api * --method DELETE*)' 'Bash(gh api --method DELETE*)'; do
    TESTS_RUN=$((TESTS_RUN + 1))
    if grep -qxF -- "$r" "$a"; then _pass "argv denies $r"; else _fail "argv denies $r"; fi
  done
  assert_eq "1" "$(cat "$CALLS/1.env")" "OMEGA_AUTOPILOT=1 reaches the session"
  assert_eq "$P" "$(cat "$CALLS/1.pwd")" "every session starts in START_DIR"
}

# #66 R3 / AC5: --allowedTools once, then every allow-file rule in file order,
# right before --disallowedTools (still last); no allow file or no rules: no flag.
test_overnight_launch_allow_rules() {
  fixture allowargv; done_scenario; run_start
  a="$CALLS/1.argv"
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$REPO_ROOT/studios/game-dev/bin/overnight-allow.txt" | grep -v '^#' | grep . > "$TMP/allow.txt"
  N="$(grep -c . "$TMP/allow.txt")"
  assert_eq "$(grep -Evc '^[[:space:]]*(#|$)' "$REPO_ROOT/studios/game-dev/bin/overnight-allow.txt")" "$N" "the rule count is the allow file's non-comment, non-blank lines"
  assert_eq 1 "$([ "$N" -gt 0 ] && echo 1 || echo 0)" "the allow file holds rules"
  assert_eq 1 "$(grep -cx -- '--allowedTools' "$a")" "--allowedTools appears once"
  _ai="$(grep -nx -- '--allowedTools' "$a" | cut -d: -f1)"; [ -n "$_ai" ] || _ai=0
  _di="$(grep -nx -- '--disallowedTools' "$a" | cut -d: -f1)"
  assert_eq "$(cat "$TMP/allow.txt")" "$(sed -n "$((_ai + 1)),$((_ai + N))p" "$a")" "every allow rule follows it, one argument each, in file order"
  assert_eq "$((_ai + N + 1))" "$_di" "--disallowedTools comes right after the allow rules"
  for r in 'Bash(studio-test:*)' 'Bash(studio-run:*)' 'Bash(studio-vitest:*)' 'Bash(studio-tsc:*)' 'Bash(sdd-run:*)' 'Bash(studio-docs-sync:*)' 'Bash(studio-deadline:*)' 'Bash(studio-gate godot -- Godot *)' 'Bash(studio-gate godot -- godot *)' \
           'Bash(studio-gate godot -- /Applications/Godot.app/Contents/MacOS/Godot *)' \
           'Bash(studio-gate godot -- /Applications/Godot_mono.app/Contents/MacOS/Godot *)'; do
    TESTS_RUN=$((TESTS_RUN + 1))
    if grep -qxF -- "$r" "$a"; then _pass "argv allows $r (literally)"; else _fail "argv allows $r (literally)"; fi
  done
  for r in 'Bash(studio-gate:*)' 'Bash(studio-gate godot -- *)' 'Bash(studio-gate godot -- $GODOT *)'; do
    TESTS_RUN=$((TESTS_RUN + 1))
    if grep -qxF -- "$r" "$a"; then _fail "no broad or variable rule $r"; else _pass "no broad or variable rule $r"; fi
  done
  fixture allowdry   # the first run left the ledger dirty; a dry run needs a clean one
  run_start --dry-run
  assert_contains "$RS_OUT" "'--max-budget-usd' '25' '--allowedTools' 'Bash(studio-test:\*)' 'Bash(studio-run:\*)'" "the dry-run line shows the allow rules after the budget"
  assert_contains "$RS_OUT" "'Bash(studio-gate godot -- godot \*)' '--disallowedTools'" "single-quoted, then the deny rules"
  assert_not_contains "$RS_ERR" 'allow file' "#67: no allow-file warning when the file exists"
  # A copy of bin/ without the allow file, then with a comments-only one: no flag.
  cp -R "$REPO_ROOT/studios/game-dev/bin" "$TMP/allowbin"; rm -f "$TMP/allowbin/overnight-allow.txt"
  ( cd "$P" && sh "$TMP/allowbin/studio-overnight" start --dry-run ) > "$TMP/na.out" 2> "$TMP/na.err"; st=$?
  assert_eq 0 "$st" "the dry run works with no allow file $(cat "$TMP/na.err")"
  assert_contains "$TMP/na.err" '^studio-overnight: allow file .*/allowbin/overnight-allow\.txt missing — units get no allow rules$' "#67: a missing allow file is warned about on stderr"
  assert_not_contains "$TMP/na.out" "'--allowedTools'" "no allow file: no --allowedTools"
  assert_contains "$TMP/na.out" "'--disallowedTools' 'Bash(" "the deny rules are still passed"
  printf '# only a comment\n\n' > "$TMP/allowbin/overnight-allow.txt"
  ( cd "$P" && sh "$TMP/allowbin/studio-overnight" start --dry-run ) > "$TMP/na.out" 2>/dev/null
  assert_not_contains "$TMP/na.out" "'--allowedTools'" "no rules: no --allowedTools"
}


# Final fix wave (AC19): a single-plan run never uses the manifest mode's
# LAUNCH_ENV, UNIT_CWD or LDIR inherited from the user's environment.
test_overnight_ignores_inherited_lane_vars() {
  fixture hostile
  LAUNCH_ENV="OMEGA_AUTOPILOT=hostile; : > '$CALLS/pwned'"; UNIT_CWD="$TMP"; LDIR="$TMP/hostile-ldir"
  export LAUNCH_ENV UNIT_CWD LDIR
  mkdir -p "$LDIR"
  run_start --dry-run
  assert_contains "$RS_OUT" "OMEGA_AUTOPILOT=1 claude-gd -p '/game-dev:execute --one'" "the dry run's launch line ignores an inherited LAUNCH_ENV"
  done_scenario; run_start
  unset LAUNCH_ENV UNIT_CWD LDIR
  assert_eq "1" "$(cat "$CALLS/1.env")" "an inherited LAUNCH_ENV is never evaluated"
  assert_missing "$CALLS/pwned" "nothing in it runs"
  assert_eq "$P" "$(cat "$CALLS/1.pwd")" "an inherited UNIT_CWD never moves the session"
  assert_missing "$TMP/hostile-ldir/cpid" "an inherited LDIR gets no cpid"
  assert_missing "$TMP/hostile-ldir/wpid" "nor a wpid"
}

test_overnight_retry_then_no_progress() {
  fixture retry; scenario "cost 1" "cost 1"; run_start
  d="$(last_run_dir)"
  assert_eq 1 "$RS_STATUS" "no progress exits 1"
  assert_eq 2 "$(calls)" "one retry, then stop"
  assert_file "$d/2-T1-retry.jsonl" "the retry is labelled T1-retry"
  assert_contains "$d/report.md" "no progress on T1" "the ending names the unit"
  assert_eq "noprog noprog" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $7 }' "$d/units.tsv")" "each no-progress unit's row says noprog"
}

# A session that ended its turn with background work running: print mode
# kills that work 600 s later and says so on stderr (phoenix
# mob-composer-parity, 2026-10-03). The unit is named `orphaned`, not
# `noprog`; it still spends a retry, and the ending keeps its prefix.
test_overnight_orphaned_unit() {
  fixture orph; scenario "cost 1; orphan" "cost 1"; run_start
  d="$(last_run_dir)"
  assert_eq 2 "$(calls)" "an orphaned unit spends the retry like any no-progress unit"
  assert_eq "orphaned noprog" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $7 }' "$d/units.tsv")" \
    "the orphaned unit's row says orphaned, the plain one noprog"
  assert_contains "$d/report.md" "^Ending: no progress on T1$" "the last unit was plain no progress"
  fixture orph2; scenario "cost 1" "cost 1; orphan"; run_start
  assert_contains "$(last_run_dir)/report.md" \
    "^Ending: no progress on T1 (orphaned: the session ended its turn with background work running)$" \
    "an orphaned last unit names the cause in the ending"
}

# D8: stage execute with task -, or 0/N, is still the first task.
test_overnight_label_t1() {
  for t in - 0/2; do
    fixture lab; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task "$t" \
      && git add -A && git -c user.name=t -c user.email=t@t commit -qm x ) >/dev/null
    scenario "cost 1" "cost 1"; run_start
    assert_file "$(last_run_dir)/1-T1.jsonl" "stage execute, task $t: the unit is T1"
    rm -rf "$P" "$CALLS" "$TMP_WT"
  done
}

test_overnight_progress_resets_retry() {
  fixture reset; scenario "cost 1" "stage execute; task 1/2" "cost 1" "cost 1"; run_start
  assert_eq 4 "$(calls)" "progress resets the retry count"
  assert_contains "$(last_run_dir)/report.md" "no progress on T2" "the stuck unit is T2"
}

test_overnight_retries_zero() {
  fixture r0 '{ "overnight": { "retries": 0 } }'; scenario "cost 1"; run_start
  assert_eq 1 "$(calls)" "retries 0 stops after the first no-progress session"
}

test_overnight_stop_line() {
  fixture stopl; scenario "stage execute; ledger Stop: no Godot binary (studio-test exit 2)"; run_start
  assert_eq 1 "$RS_STATUS" "a Stop: line exits 1"
  assert_eq 1 "$(calls)" "a Stop: line is never retried"
  assert_eq stop "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "the stopped unit's row says stop"
  assert_contains "$(last_run_dir)/report.md" "stop: no Godot binary (studio-test exit 2)" "the reason is printed verbatim"
  assert_contains "$(last_run_dir)/events.jsonl" '"event":"story_state","story":"-","state":"stopped","why":"stop: no Godot binary (studio-test exit 2)"}$' "the not-done ending is a stopped story_state with its why (R17)"
}

test_overnight_copied_stop_not_new() {
  fixture copied
  ( cd "$P" && sh "$STATE_BIN" ledger "Stop: an old reason" && git add -A && git -c user.name=t -c user.email=t@t commit -qm old ) >/dev/null
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b" \
           "wtledger Stop: fresh reason"
  run_start
  assert_eq 2 "$(calls)" "a Stop: line the new worktree copied is not new"
  assert_contains "$(last_run_dir)/report.md" "stop: fresh reason" "a Stop: line written in the feature worktree stops the run"
}

test_overnight_run_budget() {
  fixture budget '{ "overnight": { "session_usd": 2, "run_usd": 5 } }'
  scenario "stage execute; task 1/3; cost 2" "task 2/3; cost 2" "task 3/3; cost 2"; run_start
  assert_eq 2 "$(calls)" "the run stops before a launch that could pass run_usd"
  assert_contains "$(last_run_dir)/report.md" "stop: run budget" "budget is the ending"
}

test_overnight_cost_no_result_estimated() {
  fixture nocost; scenario "stage execute; task 1/1; nocost" "ledger final review done" \
    "ledger shipped https://x/pull/2; stage idle; task -"
  run_start
  assert_eq "1 estimate" "$(awk -F'\t' 'NR == 1 { print ($4 ~ /^[0-9]+[.][0-9]+$/), $8 }' "$(last_run_dir)/units.tsv")" \
    "a session with no result event has an estimated number, never unknown"
}

# ---- A killed unit's cost (spec §6, C3, C5) ----
# The fixtures: overnight-cost-killed.jsonl has three assistant messages, msg_A
# (opus, in two events with the same usage: 8 thinking bytes, a 32-byte tool
# input; its signature and wire_tool_inputs are not output; its cache write is
# all 1-hour), msg_B (sonnet, a subagent's: 16 text bytes; a 10000 5-minute +
# 20000 1-hour cache write) and msg_D (sonnet: a 40000 cache write with no
# split, priced as 5-minute), plus a user event whose toolUseResult carries a
# decoy usage. Naive: opus 10000 x 4 + 100000 x 8 + 1000000 x 0.2 + 40 / 4 x 20
# = 1040200; sonnet 5000 x 2 + 10000 x 2.5 + 20000 x 4 + 500000 x 0.1 + 16 / 4 x 10
# = 165040, and 40000 x 2.5 = 100000; per 1M: 1.30524. Uncalibrated, an
# estimate is naive x COST_DEFAULT_FACTOR (1.3): 1.30524 x 1.3 = 1.696812.
# overnight-cost-calib.jsonl: one sonnet message of naive 1.00 (400000 x 2 +
# 2000000 x 0.1) and a result whose modelUsage says sonnet cost 2.0.
COST_FX="$REPO_ROOT/tests/fixtures"
# cost_run CMD… — CMD with overnight-cost.sh sourced: SELF_DIR the plugin's bin,
# RUN_DIR $CR_RUN, STATE_ROOT $CR_ROOT.
cost_run() {
  ( SELF_DIR="$REPO_ROOT/studios/game-dev/bin"; RUN_DIR="$CR_RUN"; STATE_ROOT="$CR_ROOT"
    . "$SELF_DIR/overnight-cost.sh"; "$@" )
}
# cost_dirs — a fresh CR_RUN (with lanes/1) and CR_ROOT (with .studio).
cost_dirs() {
  CR_RUN="$TMP/cr/run"; CR_ROOT="$TMP/cr/root"; rm -rf "$TMP/cr"
  mkdir -p "$CR_RUN/lanes/1" "$CR_ROOT/.studio"
}
test_overnight_cost_estimate_helpers() {
  cost_dirs
  grep -v '"type":"result"' "$COST_FX/overnight-cost-calib.jsonl" > "$TMP/cr/calk.jsonl"
  assert_eq 1.3 "$(cost_run eval 'printf %s "$COST_DEFAULT_FACTOR"')" "the default factor is 1.3"
  assert_eq 1.6968 "$(cost_run cost_estimate "$COST_FX/overnight-cost-killed.jsonl" 3)" \
    "naive 1.30524 x 1.3: usage once per message id, output from content bytes / 4, priced per message model"
  # Cache writes: usage.cache_creation's 5-minute and 1-hour split, else all 5-minute.
  printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-5-5","id":"s1","content":[],"usage":{"input_tokens":0,"cache_creation_input_tokens":200000,"cache_read_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":100000,"ephemeral_1h_input_tokens":100000},"output_tokens":1}}}' > "$TMP/cr/split.jsonl"
  assert_eq 1.6900 "$(cost_run cost_estimate "$TMP/cr/split.jsonl" 3)" "a split cache write: (100000 x 5 (5-minute) + 100000 x 8 (1-hour)) x 1.3"
  printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-5-5","id":"s2","content":[],"usage":{"input_tokens":0,"cache_creation_input_tokens":200000,"cache_read_input_tokens":0,"output_tokens":1}}}' > "$TMP/cr/nosplit.jsonl"
  assert_eq 1.3000 "$(cost_run cost_estimate "$TMP/cr/nosplit.jsonl" 3)" "no split: cache_creation_input_tokens at the 5-minute price (1.00 x 1.3)"
  printf '%s\n' '{"type":"assistant","message":{"model":"claude-mystery-9","id":"m1","content":[],"usage":{"input_tokens":100000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}' > "$TMP/cr/unk.jsonl"
  assert_eq 1.3000 "$(cost_run cost_estimate "$TMP/cr/unk.jsonl" 3)" "an unknown model takes the dearest row (fable input 10/M; 1.00 x 1.3)"
  # Calibration: two samples fall back to the cache, else the default; three give the median.
  assert_eq 1.3000 "$(cost_run cost_estimate "$TMP/cr/calk.jsonl" 3)" "no samples, no cache: the default factor 1.3"
  _now="$(date +%s)"
  printf 'claude-sonnet-5-5 3 100\n' > "$CR_ROOT/.studio/cost.calib"
  assert_eq 1.3000 "$(cost_run cost_estimate "$TMP/cr/calk.jsonl" 3)" "a cached factor stamped before model-prices.tsv last changed is ignored (the default)"
  printf 'claude-sonnet-5-5 3 %s\n' "$_now" > "$CR_ROOT/.studio/cost.calib"
  cost_run cost_sample "$COST_FX/overnight-cost-calib.jsonl" > "$CR_RUN/lanes/1/cost.samples"
  assert_eq "claude-sonnet-5-5	1.000000	2.0" "$(cat "$CR_RUN/lanes/1/cost.samples")" \
    "a result unit's sample: model, naive, modelUsage costUSD (a model with no messages is left out)"
  cost_run cost_sample "$COST_FX/overnight-cost-calib.jsonl" > "$CR_RUN/cost.samples"
  assert_eq 3.0000 "$(cost_run cost_estimate "$TMP/cr/calk.jsonl" 3)" "two samples: the cached factor"
  printf 'claude-sonnet-5-5\t1.000000\t4\n' >> "$CR_RUN/lanes/1/cost.samples"
  assert_eq 2.0000 "$(cost_run cost_estimate "$TMP/cr/calk.jsonl" 3)" "three samples (2, 2, 4): their median, over the run's lanes"
  # cost_calib_save: this run's medians replace those models' lines, others are kept.
  printf 'claude-opus-5-5 1.5 100\nclaude-sonnet-5-5 3 100\n' > "$CR_ROOT/.studio/cost.calib"
  cost_run cost_calib_save
  assert_eq "claude-opus-5-5 1.5 100" "$(grep '^claude-opus-5-5 ' "$CR_ROOT/.studio/cost.calib")" "save keeps a model this run did not sample"
  assert_contains "$CR_ROOT/.studio/cost.calib" '^claude-sonnet-5-5 2 [0-9][0-9]*$' "save writes the run's median with an epoch"
  assert_eq 2 "$(wc -l < "$CR_ROOT/.studio/cost.calib" | tr -d ' ')" "one line per model"
  rm -f "$CR_RUN/cost.samples"; printf 'claude-sonnet-5-5 9 100\n' > "$CR_ROOT/.studio/cost.calib"
  cost_run cost_calib_save
  assert_eq "claude-sonnet-5-5 9 100" "$(cat "$CR_ROOT/.studio/cost.calib")" "a run with fewer than 3 samples leaves the cache"
  # A save in a checkout whose exclude file does not name it yet (no run_excludes): it excludes it.
  rm -f "$CR_ROOT/.studio/cost.calib"; git init -q "$CR_ROOT"
  printf 'claude-sonnet-5-5\t1.000000\t2.0\n' > "$CR_RUN/cost.samples"
  cost_run cost_calib_save; cost_run cost_calib_save
  assert_file "$CR_ROOT/.studio/cost.calib" "saved in a git checkout"
  assert_eq "" "$(git -C "$CR_ROOT" status --porcelain --untracked-files=all)" "the save keeps it out of git status"
  assert_eq 1 "$(grep -cxF .studio/cost.calib "$CR_ROOT/.git/info/exclude")" "excluded once"
  # No usage: minutes x the median $/min of the run's result rows (old 7-column rows too).
  cost_dirs
  printf '1\tT1\t0\t3\t0.5\t0\tprogress\n' > "$CR_RUN/units.tsv"
  printf '2\tT2\t0\t2\t1.0\t0\tprogress\tresult\t0\n3\tT3\t143\t99\t1.0\t1\ttimed out\testimate\t1\n4\tT4\t0\tunknown\t1.0\t0\tnoprog\n5\tT5\t0\t7\t0.0\t0\tprogress\tresult\t0\n' > "$CR_RUN/lanes/1/units.tsv"
  : > "$TMP/cr/empty.jsonl"
  assert_eq 2.0000 "$(cost_run cost_estimate "$TMP/cr/empty.jsonl" 0.5)" \
    "an empty transcript: 0.5 min x the median of 6 and 2 \$/min (estimate, unknown and 0-minute rows left out)"
  printf '{not json\n{"type":"assistant","message":{"model":"claude-opus-5-5"\n' > "$TMP/cr/garbled.jsonl"
  assert_eq 2.0000 "$(cost_run cost_estimate "$TMP/cr/garbled.jsonl" 0.5)" "a garbled transcript: the same"
  rm -f "$CR_RUN/units.tsv" "$CR_RUN/lanes/1/units.tsv"
  assert_eq 1.0000 "$(cost_run cost_estimate "$TMP/cr/empty.jsonl" 2)" "no basis in the run: 0.50 \$/min"
  assert_eq 0.0000 "$(cost_run cost_estimate "$TMP/cr/missing.jsonl" 0)" "zero minutes, no file: 0, never empty"
}

test_overnight_cost_estimate_killed_unit() {
  fixture cek; scenario "stage execute; emit $COST_FX/overnight-cost-killed.jsonl; sleep 30" "cost 1"
  # 8 s: the cap must not land before the stub's emit (its preamble can take ~2 s under load).
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  R="$(last_run_dir)"
  assert_eq "1 1.6968 estimate" "$(awk -F'\t' 'NR == 1 { print $6, $4, $8 }' "$R/units.tsv")" \
    "a unit killed at its cap has its cost estimated from its transcript (default factor 1.3: no result units) and marked"
  assert_eq 10 "$(awk -F'\t' 'NR == 1 { print NF }' "$R/units.tsv")" "units.tsv rows have 10 columns (#146: advanced)"
  assert_contains "$R/events.jsonl" '"event":"unit_ended",.*"usd":1.6968,"usd_est":true' "unit_ended marks the estimate"
  assert_not_contains "$R/report.md" "cost unknown" "the report never says cost unknown"
  assert_contains "$R/report.md" '^| 1 | T1 | [0-9]* | ≈1.6968 | ' "the report marks the estimated cost"
}

test_overnight_cost_estimate_calibrated() {
  fixture cec; CAL="$COST_FX/overnight-cost-calib.jsonl"
  grep -v '"type":"result"' "$CAL" > "$TMP/cec-killed.jsonl"
  scenario "stage execute; task 1/4; emit $CAL; cost 2" "task 2/4; emit $CAL; cost 2" "task 3/4; emit $CAL; cost 2" \
    "emit $TMP/cec-killed.jsonl; sleep 30"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  R="$(last_run_dir)"
  assert_eq "result result result estimate" "$(awk -F'\t' 'NR <= 4 { printf "%s%s", (NR > 1 ? " " : ""), $8 }' "$R/units.tsv")" \
    "three result units, then the killed one"
  assert_eq 1 "$(awk -F'\t' 'NR == 4 { print ($4 == 2 && $6 == 1) ? 1 : 0 }' "$R/units.tsv")" \
    "the killed unit's naive 1.00 is calibrated by the run's sonnet factor (2.0 / 1.00) to 2.00"
  assert_contains "$P/.studio/cost.calib" '^claude-sonnet-5-5 2 [0-9][0-9]*$' "the run's factor is cached for later runs"
  assert_eq "" "$(git -C "$P" status --porcelain --untracked-files=all -- .studio/cost.calib)" "the cache is not in the project's git status"
}

test_overnight_cost_estimate_empty_transcript() {
  fixture cee; scenario "stage execute; task 1/2; cost 3; sleep 4" "sleep 30"
  STUDIO_OVERNIGHT_SESSION_SECONDS=12; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  R="$(last_run_dir)"
  assert_eq result "$(awk -F'\t' 'NR == 1 { print $8 }' "$R/units.tsv")" "the first unit: \$3 in about 0.1 min"
  assert_eq "1 estimate" "$(awk -F'\t' 'NR == 2 { print $6, $8 }' "$R/units.tsv")" "the killed unit with an empty transcript is estimated"
  assert_eq 1 "$(awk -F'\t' 'NR == 2 { print ($4 >= 2 ? 1 : 0) }' "$R/units.tsv")" \
    "from its minutes x the run's \$30/min, not the 0.50 \$/min default ($(awk -F'\t' 'NR == 2 { print $4 }' "$R/units.tsv"))"
}

test_overnight_cost_counts_toward_budget() {
  fixture ceb '{ "overnight": { "session_usd": 1, "run_usd": 1.5 } }'
  scenario "stage execute; emit $COST_FX/overnight-cost-killed.jsonl; sleep 30" "cost 1"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq 1 "$(calls)" "the estimate (1.70) + session_usd (1) passes run_usd (1.5): no second unit"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: run budget$" "budget is the ending"
  assert_contains "$(last_run_dir)/report.md" '^Spent: ≈\$1.70$' "the estimate is in the spend, the total marked as one"
}

test_overnight_unexpected_stage() {
  fixture stage; scenario "stage idle"; run_start
  assert_contains "$(last_run_dir)/report.md" "stop: unexpected stage idle" "idle without shipped stops"
}

test_overnight_unknown_label_stops() {
  fixture badlabel; scenario "stage execute; task 1/1"
  STUDIO_OVERNIGHT_LABEL=bogus; export STUDIO_OVERNIGHT_LABEL
  run_start
  unset STUDIO_OVERNIGHT_LABEL
  assert_eq 1 "$RS_STATUS" "an unknown unit label is a runner error"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: runner error (exit 3)$" "the report names the runner error"
  assert_missing "$CALLS/1.argv" "no claude session launches with an empty --model"
}

test_overnight_overhead() {
  fixture over; done_scenario; run_start
  g1=$(( $(cat "$CALLS/2.t0") - $(cat "$CALLS/1.t1") ))
  g2=$(( $(cat "$CALLS/3.t0") - $(cat "$CALLS/2.t1") ))
  g=$g1; [ "$g2" -lt "$g" ] && g=$g2
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ "$g" -le 5 ]; then _pass "runner overhead between units <= 5 s (min of two: ${g}s)"; else _fail "runner overhead ${g}s > 5 s"; fi
}

# start_bg [ARGS] — the runner in the background in a process group of its own
# (own_group), so it is not started with SIGINT ignored (POSIX ignores it for async
# lists in a non-interactive shell, and an ignored-on-entry signal cannot be trapped).
# `set -m` does not work under dash with no tty. RPID is the runner's pid.
start_bg() {
  ( cd "$P" && own_group sh "$RUNNER" start "$@" ) > "$TMP/bg.out" 2> "$TMP/bg.err" &
  RPID=$!
}
# wait_for FILE — up to 60 s (it returns as soon as FILE exists).
wait_for() { _i=0; while [ ! -e "$1" ] && [ "$_i" -lt 300 ]; do sleep 0.2; _i=$((_i + 1)); done; }
bg_status() { BG_STATUS=0; wait "$RPID" || BG_STATUS=$?; }
# ---- #27: single-plan holds ----
# holds_on SECS — holds on for the next run: hold_minutes 5, a deadline of
# SECS seconds, a 1 s poll. holds_off — the suite's default (holds off).
holds_on() {
  STUDIO_OVERNIGHT_HOLD_MINUTES=5; STUDIO_OVERNIGHT_HOLD_SECONDS="$1"; STUDIO_OVERNIGHT_POLL_SECONDS=1
  export STUDIO_OVERNIGHT_HOLD_MINUTES STUDIO_OVERNIGHT_HOLD_SECONDS STUDIO_OVERNIGHT_POLL_SECONDS
}
holds_off() { STUDIO_OVERNIGHT_HOLD_MINUTES=0; unset STUDIO_OVERNIGHT_HOLD_SECONDS STUDIO_OVERNIGHT_POLL_SECONDS; }
# wait_held SECS — up to SECS s for the newest run's control/-.held; R is
# the run dir.
wait_held() {
  _wh_i=0
  while [ "$_wh_i" -lt $(( $1 * 5 )) ]; do
    R="$(last_run_dir)"; [ -n "$R" ] && [ -f "$R/control/-.held" ] && return 0
    sleep 0.2; _wh_i=$((_wh_i + 1))
  done
  R="$(last_run_dir)"; return 1
}
# bg_alive — the start_bg runner runs and is not a zombie.
bg_alive() {
  kill -0 "$RPID" 2>/dev/null || return 1
  case "$(ps -o stat= -p "$RPID" 2>/dev/null)" in Z*|'') return 1 ;; esac
}
# bg_end SECS MSG — passes MSG when the start_bg run ends within SECS (else
# KILLs it and fails); then bg_status.
bg_end() {
  _be_i=0; while bg_alive && [ "$_be_i" -lt $(( $1 * 5 )) ]; do sleep 0.2; _be_i=$((_be_i + 1)); done
  TESTS_RUN=$((TESTS_RUN + 1))
  if bg_alive; then kill -KILL "$RPID" 2>/dev/null; _fail "$2 (still running after $1 s)"; else _pass "$2"; fi
  bg_status
}
# unit_col N — column N of the newest run's units.tsv, space-joined.
unit_col() { awk -F'\t' -v c="$1" '{ printf "%s%s", (NR > 1 ? " " : ""), $c }' "$(last_run_dir)/units.tsv"; }
# ISO1 — one unit's actions that isolate the run (a feature worktree) and
# finish T1 of 2.
ISO1="stage execute; branch feat; task 1/2; wtledger T1 complete a..b"

test_overnight_timeout() {
  fixture tmo; scenario "stage execute; sleep 30" "cost 1"
  STUDIO_OVERNIGHT_SESSION_SECONDS=1; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq 1 "$(awk -F'\t' 'NR == 1 { print $6 }' "$(last_run_dir)/units.tsv")" "a session past its time is marked timed_out"
  assert_missing "$CALLS/1.t1" "the watchdog cut the session short during its sleep 30"
  assert_eq short "$(awk -F'\t' 'NR == 1 { print ($5 < 0.5 ? "short" : $5) }' "$(last_run_dir)/units.tsv")" "the timed-out session took well under 30 s"
  assert_eq progress "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "a timed-out session that moved the signature counts as progress"
}

test_overnight_kill_after_grace() {
  fixture grace '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "ignoreterm; hang" "ignoreterm; hang"
  STUDIO_OVERNIGHT_SESSION_SECONDS=1; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq 2 "$(calls)" "a session that ignores TERM is killed after the grace, and counted"
  assert_contains "$(last_run_dir)/report.md" "^Ending: timed out on T1 (session_minutes [0-9]*; 2 capped units) — checkpoint: " "two killed sessions with no progress stop the run at the task_timeouts bound, named as timed out"
  assert_eq "timed out" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "a unit the watchdog ended with no progress is recorded timed out, not noprog"
}
# C1: a unit that ends on its own past its wrap-up time without finishing its
# task is capped too (not killed: Timed out 0), and feeds only the bound. A
# 20 s session wraps at 10 s; each unit ends at 12 s, far inside the cap.
test_overnight_wrap_capped_unit() {
  fixture wcu
  scenario "stage execute; branch fw; task 1/2" "sleep 12" "sleep 12" "task 2/2"
  STUDIO_OVERNIGHT_SESSION_SECONDS=20; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "progress 0 0|noprog 0 1|noprog 0 1" \
    "$(awk -F'\t' '{ printf "%s%s %s %s", (NR > 1 ? "|" : ""), $7, $6, $9 }' "$(last_run_dir)/units.tsv")" "outcome, timed out and capped per unit"
  assert_contains "$(last_run_dir)/report.md" "^Ending: timed out on T2 (session_minutes [0-9]*; 2 capped units) — checkpoint: uncommitted: none; unpushed: none; last words: none$" "the bound, not retries, ends it; no checkpoint: the fallback's head"
  assert_contains "$(last_run_dir)/report.md" "^| 2 | T2 | 0 | [^|]* | [^|]* | 0 | noprog (capped) |$" "the report marks a capped unit the cap did not end"
  assert_contains "$(last_run_dir)/report.md" "^- 1 (note, requeues 0): uncommitted: none; unpushed: none; last words: none$" "the first unit's runner note is left for a unit that never read it"
}
# Ruling 6: an idle-watchdog kill past WRAP_AT is a stall, not a cap: it
# keeps the stall ending and never feeds task_timeouts. A 20 s session wraps
# at 10 s; the 12 s idle window ends the unit at about 13 s.
test_overnight_stall_past_wrap_not_capped() {
  fixture spw '{ "overnight": { "retries": 0 } }'
  stall_log "$TMP/spw.jsonl" "sleep 999"
  scenario "emit $TMP/spw.jsonl; hang"
  idle_on 12 1 20; run_start; idle_off
  R="$(last_run_dir)"
  assert_eq "stalled 0 0" "$(awk -F'\t' 'NR == 1 { print $7, $6, $9 }' "$R/units.tsv")" "stalled, not timed out, not capped"
  assert_eq yes "$(awk -F'\t' 'NR == 1 { print ($5 * 60 >= 10 ? "yes" : $5) }' "$R/units.tsv")" "it ended past its wrap-up time"
  assert_contains "$R/report.md" '^Ending: stalled on T1 (no output for 20 min: Bash: sleep 999)$' "the stall ending, not the bound's"
}
# C4: a capped unit whose only own commit is studio-docs-sync's is not partial.
test_overnight_docs_sync_commit_not_partial() {
  fixture dsp '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; branch fd; task 1/2" \
    "wtcommit docs/plan.md docs(S1): plan at run docs abc1234; pushwt; hang" \
    "wtcommit docs/spec.md docs(S1): approved plan; pushwt; hang"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "progress|timed out|timed out" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? "|" : ""), $7 }' "$(last_run_dir)/units.tsv")" "docs-sync commits are not the unit's own"
}
# §3: commits a capped unit never pushed are no progress: it stays timed out.
test_overnight_unpushed_commit_stays_timed_out() {
  fixture upc '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; branch fu; task 1/2" "wtcommit fix.gd fix: half; hang" "wtcommit fix2.gd fix: more; hang"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  R="$(last_run_dir)"
  assert_eq "progress|timed out|timed out" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? "|" : ""), $7 }' "$R/units.tsv")" "unpushed commits are not partial"
  assert_contains "$R/report.md" "^- 1 (note, requeues 0): uncommitted: none; unpushed: [0-9a-f]* fix: half; last words: none$" "the runner note names the unpushed commit"
}
# D2: a capped unit that pushed one commit of its own and was killed with a
# second one unpushed is partial: pushed commits are progress, all or not.
test_overnight_partly_pushed_capped_is_partial() {
  fixture ppc '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; branch fq; task 1/2" "wtcommit fix.gd fix: one; pushwt; wtcommit fix2.gd fix: two; hang" "pushwt; task 2/2"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  R="$(last_run_dir)"
  assert_eq "progress 0|partial 1|progress 0" \
    "$(awk -F'\t' 'NR <= 3 { printf "%s%s %s", (NR > 1 ? "|" : ""), $7, $9 }' "$R/units.tsv")" "one pushed commit of two makes the capped unit partial"
}
# C1: partial resets noprog — noprog, partial, noprog still retries (retries 1).
test_overnight_partial_resets_noprog() {
  fixture prn '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; branch fp; task 1/2" "" "wtcommit fix.gd fix: part; pushwt; hang" "" "task 2/2"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "progress|noprog|partial|noprog|progress" \
    "$(awk -F'\t' 'NR <= 5 { printf "%s%s", (NR > 1 ? "|" : ""), $7 }' "$(last_run_dir)/units.tsv")" "the noprog after the partial is retried"
}
# #114 review fix 2: an uncapped orphaned unit that pushed a commit is never
# partial: it keeps its orphaned outcome, spends a retry and names the cause.
test_overnight_orphan_with_push_not_partial() {
  fixture opn '{ "overnight": { "retries": 0 } }'
  scenario "stage execute; branch fo; task 1/2" "wtcommit fix.gd fix: part; pushwt; orphan"
  run_start
  assert_eq orphaned "$(awk -F'\t' 'NR == 2 { print $7 }' "$(last_run_dir)/units.tsv")" "the orphaned unit is not partial"
  assert_contains "$(last_run_dir)/report.md" "^Ending: no progress on T2 (orphaned: the session ended its turn with background work running)" "and its cause ends the run"
}
# #114 review fix 3: checkpoints that differ only past byte 600 (where the
# display cut falls) are different checkpoints: progress.
test_overnight_long_checkpoint_tail_moves() {
  fixture lct '{ "overnight": { "retries": 0 } }'
  _lct="$(awk 'BEGIN { for (i = 0; i < 70; i++) printf "done step %02d, ", i }')"
  scenario "stage execute; branch fl; task 1/2" "wtledger T2 checkpoint: ${_lct}left tail one" "wtledger T2 checkpoint: ${_lct}left tail two"
  run_start
  assert_eq "partial|partial" "$(awk -F'\t' 'NR == 2 || NR == 3 { printf "%s%s", (NR > 2 ? "|" : ""), $7 }' "$(last_run_dir)/units.tsv")" "a tail past byte 600 that changed is progress"
}
# #118 round 2, fix 5: a capped unit (past its wrap time) that was orphaned
# is never partial either, even with a pushed commit. A 20 s session wraps
# at 10 s; the unit ends at 12 s.
test_overnight_capped_orphan_not_partial() {
  fixture cop
  scenario "stage execute; branch fco; task 1/2" "wtcommit fix.gd fix: part; pushwt; sleep 12; orphan" "task 2/2"
  STUDIO_OVERNIGHT_SESSION_SECONDS=20; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "orphaned 0 1" "$(awk -F'\t' 'NR == 2 { print $7, $6, $9 }' "$(last_run_dir)/units.tsv")" "the capped orphaned unit keeps its outcome"
}
# #118 round 2, fix 6a: units at stage plan (labelled T1 by label_for) never
# count toward T1's max_units_per_task (#146: its units that did not advance).
test_overnight_plan_units_not_counted() {
  fixture puc '{ "overnight": { "max_units_per_task": 2 } }'
  scenario "cost 1" "stage execute; branch fpu; task 0/2" "" "wtledger T1 checkpoint: done a, left b" ""
  run_start
  assert_eq "noprog|progress|noprog|partial|noprog" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? "|" : ""), $7 }' "$(last_run_dir)/units.tsv")" "two plan units, then three T1 units"
  assert_contains "$(last_run_dir)/report.md" "^Ending: no finish on T1 after 2 units without progress — checkpoint: done a, left b$" "only the two stuck execute-stage units count"
}
# #118 round 3, fix 1: a unit at stage plan is never partial, even when it
# pushes a commit each time: it stays under the retry limit.
test_overnight_plan_unit_push_not_partial() {
  fixture ppn
  scenario "branch fpp; wtcommit a.gd a; pushwt" "wtcommit b.gd b; pushwt" "wtcommit c.gd c; pushwt" "wtcommit d.gd d; pushwt"
  run_start
  assert_eq "noprog|noprog" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? "|" : ""), $7 }' "$(last_run_dir)/units.tsv")" "two plan-stage units, both no progress"
  assert_contains "$(last_run_dir)/report.md" "^Ending: no progress on T1" "the retry limit ends it"
}
# Spec §4, single-plan: task_timeouts (2) capped units of one task end the
# run (holds off) with the newest checkpoint in the ending.
test_overnight_bound_single_plan() {
  fixture bsp '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; branch fb; task 1/2" \
    "wtledger T2 checkpoint: done A, left B, next C; hang" \
    "wtledger T2 checkpoint: done D, left E, next F; hang" "task 2/2"
  STUDIO_OVERNIGHT_SESSION_SECONDS=8; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq 3 "$(calls)" "no third attempt of T2"
  assert_contains "$(last_run_dir)/report.md" "^Ending: timed out on T2 (session_minutes [0-9]*; 2 capped units) — checkpoint: done D, left E, next F$" "the bound's ending carries the newest checkpoint"
  assert_eq "progress 0|timed out 1|timed out 1" \
    "$(awk -F'\t' '{ printf "%s%s %s", (NR > 1 ? "|" : ""), $7, $9 }' "$(last_run_dir)/units.tsv")" "outcome and capped per unit"
}

test_overnight_reap_poll_keeps_budget() {
  fixture rpk '{ "overnight": { "kill_grace_seconds": 5 } }'
  # A closed terminal runs on_exit -> end_session: TERM, then up to GRACE s of
  # polling, then KILL. At a 0.2 s poll the budget must still be a whole GRACE.
  scenario "stage execute; ignoreterm; hang" "task 1/2"
  STUDIO_OVERNIGHT_REAP_POLL_SECONDS=0.2; export STUDIO_OVERNIGHT_REAP_POLL_SECONDS
  start_bg; unset STUDIO_OVERNIGHT_REAP_POLL_SECONDS
  wait_for "$CALLS/1.t0"
  spid="$(cat "$CALLS/1.pid")"
  # The hang loop's sleep child exists only after the TERM trap is installed, so the
  # HUP's TERM can never land before the trap.
  _i=0
  until pgrep -x -P "$spid" sleep >/dev/null 2>&1 || [ "$_i" -ge 300 ]; do sleep 0.2; _i=$((_i+1)); done  # scan-ok: pid-scoped
  assert_eq 1 "$([ "$_i" -lt 300 ] && echo 1 || echo 0)" "the session reached its hang loop (TERM is ignored by now)"
  _t0=$(date +%s)
  kill -HUP "$RPID"; bg_status
  _el=$(( $(date +%s) - _t0 ))
  assert_eq 1 "$([ "$_el" -ge 5 ] && echo 1 || echo 0)" "a TERM-ignoring session gets its whole 5 s grace at a 0.2 s poll (${_el}s)"
  assert_eq dead "$(kill -0 "$spid" 2>/dev/null && echo live || echo dead)" "the session was killed after the grace"
  assert_eq 1 "$(calls)" "no further unit starts"
}

test_overnight_reap_poll_rejects_bad_value() {
  fixture rpb
  st=0
  out="$( cd "$P" && STUDIO_OVERNIGHT_REAP_POLL_SECONDS=0.3 sh "$RUNNER" start 2>&1 )" || st=$?
  assert_eq 2 "$st" "a bad reap poll exits 2"
  printf '%s\n' "$out" > "$TMP/rpb.out"
  assert_contains "$TMP/rpb.out" "studio-overnight: STUDIO_OVERNIGHT_REAP_POLL_SECONDS must be 1, 0.5, 0.2 or 0.1, got 0.3" "the refusal names the knob and the value"
  assert_missing "$P/.studio/overnight.lock" "no lock was taken"
  assert_eq 0 "$(ls -d "$P"/.studio/reports/overnight-* 2>/dev/null | wc -l | tr -d ' ')" "no run dir was made"
  assert_eq 0 "$(calls)" "no session started"
}

test_overnight_stop_file() {
  fixture stopf; scenario "stage execute; waitexist $P/.studio/overnight.stop; task 1/3" "task 2/3" "task 3/3"
  start_bg; wait_for "$CALLS/1.t0"
  out="$(cd "$P" && sh "$RUNNER" stop)"; st=$?
  assert_eq 0 "$st" "stop exits 0 while a run is live"
  bg_status
  assert_eq 1 "$(calls)" "the running unit finishes and no other starts"
  assert_contains "$(last_run_dir)/report.md" "stopped by user" "the ending says so"
  assert_missing "$P/.studio/overnight.stop" "the stop file is removed at the end"
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
}

test_overnight_sigterm() {
  fixture term; scenario "stage execute; sleep 2; task 1/3; exit 7" "task 2/3"
  start_bg; wait_for "$CALLS/1.t0"; kill -TERM "$RPID"; bg_status
  assert_eq 1 "$(calls)" "SIGTERM to the runner: the running unit finishes, then the run stops"
  assert_eq 7 "$(awk -F'\t' 'NR == 1 { print $3 }' "$(last_run_dir)/units.tsv")" "the session's exit code survives the interrupted wait"
  assert_eq 1 "$BG_STATUS" "a user stop exits 1"
}

test_overnight_sigint() {
  fixture int; scenario "stage execute; sleep 2; task 1/3" "task 2/3"
  start_bg; wait_for "$CALLS/1.t0"; kill -INT "$RPID"; bg_status
  assert_eq 1 "$(calls)" "SIGINT to the runner: the running unit finishes, then the run stops"
  assert_contains "$(last_run_dir)/report.md" "stopped by user" "SIGINT is a user stop"
}

test_overnight_sighup() {
  fixture hup '{ "overnight": { "kill_grace_seconds": 5 } }'
  scenario "stage execute; sleep 30" "task 1/2"
  start_bg; wait_for "$CALLS/1.t0"
  spid="$(cat "$CALLS/1.pid")"
  kill -HUP "$RPID"; bg_status
  assert_eq 1 "$BG_STATUS" "a closed terminal exits 1"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: terminal closed (SIGHUP)$" "the ending names the closed terminal"
  assert_missing "$P/.studio/overnight.lock" "the lock is gone"
  assert_eq dead "$(kill -0 "$spid" 2>/dev/null && echo live || echo dead)" "the running session was ended before unlock"
  assert_eq "" "$(pgrep -g "$spid" 2>/dev/null)" "nothing in the session's process group survives"
  assert_eq 1 "$(calls)" "no further unit starts"
}

test_overnight_stop_no_run() {
  fixture norun
  assert_status 1 "stop with no run exits 1" -- sh -c "cd '$P' && sh '$RUNNER' stop"
}

test_overnight_inhibitor() {
  [ "$(uname -s)" = Darwin ] || { printf '  skip caffeinate case (not Darwin)\n'; return 0; }
  fixture caf; done_scenario; run_start
  pid="$(sed -n 's/^pid=//p' "$CALLS/1.lock")"
  assert_eq "-i -w $pid" "$(cat "$CALLS/caffeinate.args")" "caffeinate -i -w <runner pid> is held for the run"
  assert_contains "$CALLS/1.caf" "^alive$" "caffeinate is alive during the first unit"
  assert_contains "$CALLS/4.caf" "^alive$" "caffeinate is still alive during the last unit (AC13)"
  cpid="$(cat "$CALLS/caffeinate.pid")"; _i=0
  while kill -0 "$cpid" 2>/dev/null && [ "$_i" -lt 600 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq dead "$(kill -0 "$cpid" 2>/dev/null && echo live || echo dead)" "caffeinate ends with the run"
}

# A watchdog whose claim mkdir fails for a reason other than EEXIST (the run
# directory is gone) still ends the session at its deadline.
test_overnight_claim_without_run_dir() {
  fixture noclaim; scenario "stage execute; rmrundir; sleep 30"
  STUDIO_OVERNIGHT_SESSION_SECONDS=1; export STUDIO_OVERNIGHT_SESSION_SECONDS
  t0="$(date +%s)"; run_start; t1="$(date +%s)"; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_missing "$CALLS/1.t1" "the session was cut short at its deadline"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ $((t1 - t0)) -lt 20 ]; then _pass "the run did not wait out the session's sleep 30 ($((t1 - t0))s)"; else _fail "the run took $((t1 - t0))s: the watchdog did not act"; fi
}

# make_minbin — $TMP/minbin: only what the runner needs, plus the stubs.
make_minbin() {
  mkdir -p "$TMP/minbin"
  for u in sh git sed awk grep sort comm date ps pkill kill sleep cat mkdir rm touch head tail tr cut ln dirname basename readlink wc uname mktemp cp mv chmod env printf; do # scan-ok: a tool name in a PATH list
    p="$(command -v "$u" 2>/dev/null)" && case "$p" in /*) ln -sf "$p" "$TMP/minbin/$u" ;; esac
  done
  for f in claude claude-gd gh; do ln -sf "$FAKE/$f" "$TMP/minbin/$f"; done
}

test_overnight_no_inhibitor() {
  # A PATH holding only what the runner needs, and no caffeinate or
  # systemd-inhibit.
  fixture nocaf; done_scenario
  make_minbin
  RS_STATUS=0
  ( cd "$P" && PATH="$TMP/minbin" sh "$RUNNER" start ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  assert_eq 0 "$RS_STATUS" "the run continues without a sleep inhibitor"
  assert_contains "$TMP/rs.err" "no sleep inhibitor" "one warning names the missing inhibitor"
  assert_contains "$(last_run_dir)/events.jsonl" '"event":"run_ended","ending":"done"' "studio-event runs under the minimal PATH"
  assert_not_contains "$TMP/rs.err" "events.jsonl" "no event write failed"
}

test_overnight_report_done() {
  fixture rep; done_scenario; run_start
  R="$(last_run_dir)/report.md"
  assert_contains "$R" "^Ending: done$" "report: the ending"
  assert_contains "$R" "^PR: https://github.com/o/r/pull/9$" "report: the PR URL from the shipped line"
  assert_contains "$R" "^Spent: \\\$8.25$" "report: the total spend"
  assert_contains "$R" "| 3 | final-review | 0 | 3 |" "report: one row per unit with exit and cost"
  assert_contains "$R" "T2 Ruling: kept x — y — z" "report: every Ruling: line, verbatim with its cost"
  assert_contains "$R" "P1 Play: jump on the box" "report: the play list"
  assert_not_contains "$R" "^## Resume" "report: no resume command when done"
}

test_overnight_report_anchors() {
  fixture anch
  scenario "stage execute; task 1/1; ledger T1 Review: reworded the Ruling: and P1 Play: lines" \
           "ledger final review done; ledger Ruling: plain one — y — z" \
           "ledger P1 Play: jump; ledger shipped https://x/pull/5; stage idle; task -"
  run_start
  R="$(last_run_dir)/report.md"
  assert_eq 0 "$(grep -c 'reworded the Ruling:' "$R")" "report: a line that only mentions Ruling: or Play: is listed in neither section"
  assert_contains "$R" "^- [0-9-]* Ruling: plain one — y — z$" "report: a Ruling: line with no task label is listed"
  assert_contains "$R" "^- [0-9-]* P1 Play: jump$" "report: the play line is listed"
}

test_overnight_report_blocks() {
  fixture blk
  scenario "stage execute; branch fb; ledger T1 Block: golden — a: 1 vs 2 — blocks docs/b.md; ledger T1 Review: reworded the Block: x; task 1/1; ledger T1 complete" \
           "ledger final review done" "ledger shipped https://x/pull/6; stage idle; task -"
  run_start
  R="$(last_run_dir)/report.md"
  assert_contains "$R" "^- [0-9-]* T1 Block: golden — a: 1 vs 2 — blocks docs/b.md$" "report: the Block line is listed"
  assert_eq 1 "$(sed -n '/^## Blocks$/,/^## Play list$/p' "$R" | grep -c 'T1 Block: golden')" "report: the Block line sits under ## Blocks"
  assert_eq 0 "$(grep -c 'reworded the Block:' "$R")" "report: a line that only mentions Block: mid-text is not listed"
  assert_eq "## Rulings" "$(grep -B4 '^## Blocks$' "$R" | grep '^## Rulings$')" "report: Blocks follows Rulings"
  fixture blk0; done_scenario; run_start
  R="$(last_run_dir)/report.md"
  assert_eq "(none)" "$(sed -n '/^## Blocks$/{n;n;p;}' "$R")" "report: no Block lines reads (none)"
}

# #94: a Block line written by the gate repair (`gate Block:`) is listed like a task's.
test_overnight_report_gate_block() {
  fixture gblk
  scenario "stage execute; branch fb; ledger gate Block: golden — a: 1 vs 2 — blocks docs/b.md; task 1/1; ledger T1 complete" \
           "ledger final review done" "ledger shipped https://x/pull/6; stage idle; task -"
  run_start
  R="$(last_run_dir)/report.md"
  assert_eq 1 "$(sed -n '/^## Blocks$/,/^## Play list$/p' "$R" | grep -c '^- [0-9-]* gate Block: golden — a: 1 vs 2 — blocks docs/b.md$')" \
    "report: a gate Block line is listed under ## Blocks"
}

test_overnight_resume_quote() {
  fixture "q'uote"; scenario "cost 1" "cost 1"; run_start
  R="$(last_run_dir)/report.md"
  q="$(printf '%s' "$P" | sed "s/'/'\\\\''/g")"
  assert_eq "cd '$q' && '$RUNNER' start" "$(tail -n 1 "$R")" "report: a ' in the path is escaped in the resume command"
  assert_eq "$P" "$(sh -c "$(tail -n 1 "$R" | sed 's/ && .*//'); pwd -P")" "report: the escaped cd reaches the checkout"
}

test_overnight_report_not_done() {
  fixture repn; scenario "cost 1" "nocost"; run_start
  R="$(last_run_dir)/report.md"
  assert_contains "$R" "^Ending: no progress on T1$" "report: the stop reason"
  assert_not_contains "$R" "cost unknown" "report: no cost is unknown"
  assert_contains "$R" '^| 2 | T1-retry | 0 | ≈[0-9.]* | ' "report: the result-less unit's cost is marked as an estimate"
  assert_contains "$R" "^## Resume" "report: a resume section when not done"
  assert_contains "$R" "cd '$P' && '$RUNNER' start" "report: the absolute resume command (D16)"
  assert_contains "$R" "^PR: none$" "report: no PR yet"
}

test_overnight_report_runner_error() {
  fixture err; scenario "stage execute; task 1/2; rotsv"; run_start
  R="$(last_run_dir)/report.md"
  assert_eq 1 "$RS_STATUS" "a runner error exits 1"
  assert_contains "$R" "^Ending: stop: runner error (exit 3)$" "the EXIT trap writes the report"
  assert_missing "$P/.studio/overnight.lock" "the EXIT trap unlocks"
}

test_overnight_crash_resume() {
  fixture crash; scenario "stage execute; task 1/2; sleep 30" "task 2/2" "ledger final review done" \
    "ledger shipped https://x/pull/3; stage idle; task -"
  start_bg; wait_for "$CALLS/1.t0"
  # Crash mid-session: wait for the stub's own sleep, so the kill lands in it.
  spid="$(cat "$CALLS/1.pid")"; _i=0
  while [ -z "$(pgrep -P "$spid" 2>/dev/null)" ] && [ "$_i" -lt 300 ]; do sleep 0.2; _i=$((_i + 1)); done
  # Record the runner's children (the session and the watchdog) while it lives.
  kids="$(pgrep -P "$RPID" 2>/dev/null | tr '\n' ' ')"
  kill -KILL "$RPID"; wait "$RPID" 2>/dev/null
  # The killed runner's orphans, by recorded pid only — never a machine-wide
  # pkill, which would hit a real overnight run's watchdog. The session's
  # group is the stub's pid (D6); the watchdog and its sleep share the
  # runner's group, which start_bg made $RPID.
  kill -KILL -"$spid" 2>/dev/null; kill -KILL -"$RPID" 2>/dev/null
  for k in $kids; do pkill -KILL -P "$k" 2>/dev/null; kill -KILL "$k" 2>/dev/null; done
  _i=0  # killed orphans are reaped by init, not by us: give it a moment
  while [ -n "$(for k in $spid $kids; do kill -0 "$k" 2>/dev/null && echo "$k"; done)" ] && [ "$_i" -lt 600 ]; do sleep 0.1; _i=$((_i + 1)); done
  assert_eq "" "$(for k in $spid $kids; do kill -0 "$k" 2>/dev/null && echo "$k"; done)" "no recorded orphan survives the cleanup"
  assert_file "$P/.studio/overnight.lock" "a killed runner leaves its lock"
  run_start
  assert_eq 0 "$RS_STATUS" "the next start reclaims the stale lock and resumes from state"
  assert_contains "$RS_ERR" "reclaiming stale lock" "with a warning"
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "and writes the morning report"
}

test_overnight_status() {
  fixture stat; scenario "stage execute; task 1/2; cost 1.5" "waitexist $P/.studio/overnight.stop; task 2/2"
  start_bg; wait_for "$CALLS/2.t0"
  ( cd "$P" && sh "$RUNNER" status ) > "$TMP/st.out"; st=$?
  assert_eq 0 "$st" "status exits 0 while a run is live"
  assert_contains "$TMP/st.out" "^run: $P/.studio/reports/overnight-" "status: run dir"
  assert_contains "$TMP/st.out" "^unit: T2$" "status: the running unit"
  assert_contains "$TMP/st.out" "^task: 1/2$" "status: task k/N"
  assert_contains "$TMP/st.out" "^spent: \\\$1.50$" "status: spend so far"
  assert_contains "$TMP/st.out" "^pid: $RPID$" "status: the lock pid"
  assert_contains "$TMP/st.out" "^now: 2-T2 · [0-9]*[sm] · " "status: the running unit's elapsed time and activity"
  assert_contains "$TMP/st.out" "^gate: free$" "status: the gate lock"
  assert_contains "$TMP/st.out" "^env: cpu " "status: the resource readout"
  assert_eq 1 "$(awk '/^gate:/ { g = NR } /^env:/ { e = NR } END { print (g && e > g) ? 1 : 0 }' "$TMP/st.out")" "status: the readout comes after the existing lines"
  ( cd "$P" && sh "$RUNNER" stop ) >/dev/null; bg_status
  assert_status 1 "status with no run exits 1" -- sh -c "cd '$P' && sh '$RUNNER' status"
  ( cd "$P" && sh "$RUNNER" status ) > "$TMP/st.out" 2>&1
  assert_contains "$TMP/st.out" "^no run — the last run: $P/.studio/reports/overnight-" "status with no run names the last run"
  assert_contains "$TMP/st.out" "^ended (stopped by user) — report: $P/.studio/reports/overnight-.*/report.md — resume: " "and how it ended, its report and how to resume"
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
}

# #71: a live short-lane slot holder (gate.short/pid) gets its own status line
# after the main gate's; a dead one shows nothing (display only, kill -0).
test_overnight_status_short_lane() {
  fixture stsl; scenario "stage execute; task 1/2; cost 1.5" "waitexist $P/.studio/overnight.stop; task 2/2"
  start_bg; wait_for "$CALLS/2.t0"
  sleep 60 & _sp=$!
  mkdir -p "$P/.studio/gate.short"
  printf '%s\n' "$_sp" > "$P/.studio/gate.short/pid"; printf 'vitest\n' > "$P/.studio/gate.short/who"
  date +%s > "$P/.studio/gate.short/since"; printf 'u1\n' > "$P/.studio/gate.short/unit"
  ( cd "$P" && sh "$RUNNER" status ) > "$TMP/st.out"
  assert_contains "$TMP/st.out" "^gate: free$" "status: the main gate line is unchanged"
  assert_contains "$TMP/st.out" "^gate short lane: vitest (pid $_sp) for " "status: the live slot holder, after it"
  assert_eq 1 "$(awk '/^gate: free$/ { g = NR } /^gate short lane:/ { s = NR } END { print (g && s == g + 1) ? 1 : 0 }' "$TMP/st.out")" "status: the slot line follows the gate line"
  # Main lock held too: `, unit` suffix, the RUN_DIR prefix stripped from either tag.
  sleep 60 & _mp=$!; _rd="$(basename "$(last_run_dir)")"
  mkdir -p "$P/.studio/gate.lock"
  printf '%s\n' "$_mp" > "$P/.studio/gate.lock/pid"; printf 'studio-test\n' > "$P/.studio/gate.lock/who"
  date +%s > "$P/.studio/gate.lock/since"; printf '%s-T2\n' "$_rd" > "$P/.studio/gate.lock/unit"
  printf '%s-T3\n' "$_rd" > "$P/.studio/gate.short/unit"
  ( cd "$P" && sh "$RUNNER" status ) > "$TMP/st.out"
  assert_contains "$TMP/st.out" "^gate: studio-test (pid $_mp) for [0-9]*[sm], unit T2$" "status: the main holder, its tag stripped of the run dir"
  assert_contains "$TMP/st.out" "^gate short lane: vitest (pid $_sp) for [0-9]*[sm], unit T3$" "status: the slot holder, its tag stripped too"
  assert_eq 1 "$(awk '/^gate: studio-test/ { g = NR } /^gate short lane:/ { s = NR } END { print (g && s == g + 1) ? 1 : 0 }' "$TMP/st.out")" "status: both held, the slot line follows the main line"
  kill "$_mp" 2>/dev/null; wait "$_mp" 2>/dev/null; rm -rf "$P/.studio/gate.lock"
  kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
  ( cd "$P" && sh "$RUNNER" status ) > "$TMP/st.out"
  assert_contains "$TMP/st.out" "^gate: free$" "status: the gate line with a dead slot pid"
  assert_not_contains "$TMP/st.out" "gate short lane" "status: no slot line when its pid is dead"
  ( cd "$P" && sh "$RUNNER" stop ) >/dev/null; bg_status
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
}

test_overnight_check_unit() {
  fixture chk
  ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 1/2 \
      && sh "$STATE_BIN" ledger "check requested" \
      && git add -A && git -c user.name=t -c user.email=t@t commit -qm chk ) >/dev/null 2>&1
  scenario "ledger check done none" "task 2/2" "ledger final review done" "stage idle; task -; ledger shipped x"
  run_start
  assert_eq "check T2 final-review finish" "$(unit_col 2)" "a requested, undone check runs first, then T2"
  assert_eq opus "$(sed -n '/^--model$/{n;p;}' "$CALLS/1.argv")" "the check unit gets model_final"
  assert_eq "progress progress progress done" "$(unit_col 7)" "a check unit that ledgers check done is progress"
  fixture chk2
  ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 1/2 \
      && sh "$STATE_BIN" ledger "check requested" && sh "$STATE_BIN" ledger "check done none" \
      && git add -A && git -c user.name=t -c user.email=t@t commit -qm chk ) >/dev/null 2>&1
  scenario "task 2/2" "ledger final review done" "stage idle; task -; ledger shipped x"
  run_start
  assert_eq "T2 final-review finish" "$(unit_col 2)" "a done check is not run again"
  fixture chk3
  ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 1/2 \
      && sh "$STATE_BIN" ledger "check requested" && sh "$STATE_BIN" ledger "check done none" \
      && sh "$STATE_BIN" ledger "adopt reset 2026-10-04" && sh "$STATE_BIN" ledger "check requested" \
      && git add -A && git -c user.name=t -c user.email=t@t commit -qm chk ) >/dev/null 2>&1
  scenario "ledger check done none" "task 2/2" "ledger final review done" "stage idle; task -; ledger shipped x"
  run_start
  assert_eq "check T2 final-review finish" "$(unit_col 2)" "a check done before an adopt reset does not suppress the re-requested check"
}

test_overnight_adopt_config_refusals() {
  fixture adc '{"worktree_setup_minutes": 0}'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "worktree_setup_minutes 0: exit 2"
  assert_contains "$RS_ERR" "config overnight.worktree_setup_minutes must be from 1 to 120, got 0" "names the key and range"
  fixture adc2 '{"gate_command": "a\\b"}'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "a backslash in gate_command: exit 2"
  assert_contains "$RS_ERR" "gate_command" "names gate_command"
  assert_contains "$RS_ERR" "gate_command must not contain a backslash.*script" "the refusal names the reason and the way out"
  fixture adc3 '{"gate_command": "make test", "worktree_setup": "make setup", "worktree_setup_minutes": 5}'
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "valid adopt keys pass"
}

test_overnight_models_by_unit() {
  fixture models '{"overnight": {"model_final": "opus-x", "model_finish": "son.1"}}'
  scenario "stage execute; task 1/1; ledger T1 complete" "ledger final review done" "ledger shipped https://x/pr/1; stage idle"
  run_start
  assert_eq 0 "$RS_STATUS" "the run ends done"
  assert_eq sonnet "$(sed -n 4p "$CALLS/1.argv")" "a task unit gets model_task (default sonnet)"
  assert_eq opus-x "$(sed -n 4p "$CALLS/2.argv")" "the final review gets model_final"
  assert_eq son.1 "$(sed -n 4p "$CALLS/3.argv")" "the finish gets model_finish"
}
test_overnight_config_refusals_v2() {
  fixture cfgv2 '{"overnight": {"max_lanes": 9, "run_usd": 0.5, "model_task": "Sonnet 4"}, "merge_command": "missing.sh"}'
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "refused"
  assert_contains "$RS_ERR" "overnight.max_lanes" "max_lanes out of range"
  assert_contains "$RS_ERR" "run_usd" "run_usd between 0 and 1"
  assert_contains "$RS_ERR" "model_task" "a model with a space"
  assert_contains "$RS_ERR" "merge_command" "merge_command without <pr> and not an executable under the checkout"
}
test_overnight_default_branch_required() {
  fixture nohead
  git -C "$P" remote set-head origin -d >/dev/null 2>&1
  run_start --dry-run
  assert_eq 2 "$RS_STATUS" "no origin/HEAD is a refusal"
  assert_contains "$RS_ERR" "origin/HEAD is not set" "the refusal says how to fix it"
}
# #113: running the merge script is refused (the godot-guard hook's verdict m,
# in a unit); naming it never is: no deny rule matches a mention.
test_overnight_deny_merge_basename() {
  fixture denymb '{"merge_command": "scripts/merge.sh <pr>"}'
  mkdir -p "$P/scripts"; printf '#!/bin/sh\n' > "$P/scripts/merge.sh"; chmod +x "$P/scripts/merge.sh"
  ( cd "$P" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m m ) >/dev/null 2>&1
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "a valid merge_command passes"
  assert_not_contains "$RS_OUT" "merge\.sh\*)'" "no deny rule names the merge script"
  assert_not_contains "$RS_OUT" "'Bash(\*" "no deny rule starts with * (a ledger line is never refused by a rule)"
  assert_contains "$RS_OUT" "'Bash(gh api \*pulls/\*/merge\*)'" "the merge endpoint is denied"
  for c in 'scripts/merge.sh 2189' 'git add scripts/merge.sh' 'git commit -m \"fix merge.sh\"' 'bash -n scripts/merge.sh' \
           'studio-state ledger \"Stop: merge.sh x\"'; do
    printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$c" > "$TMP/mb.in"
    ( cd "$P" && STUDIO_UNIT_TAG=t sh "$REPO_ROOT/studios/game-dev/hooks/godot-guard.sh" ) < "$TMP/mb.in" > "$TMP/mb.out" 2>&1
    case "$c" in
      'scripts/merge.sh 2189') assert_contains "$TMP/mb.out" '"permissionDecision":"deny"' "a unit running the merge script is refused" ;;
      *) assert_eq "" "$(cat "$TMP/mb.out")" "a unit may name it: $c" ;;
    esac
  done
}
# dr DIR [ARGS] — deny-rules from DIR; stdout dr.out, stderr dr.err, exit DR_STATUS.
dr() {
  _d="$1"; shift; DR_STATUS=0
  ( cd "$_d" && sh "$RUNNER" deny-rules "$@" ) > "$TMP/dr.out" 2> "$TMP/dr.err" || DR_STATUS=$?
}
DENY_SRC="$REPO_ROOT/studios/game-dev/bin/overnight-deny.txt"
test_overnight_deny_rules_basic() {
  fixture drb '{"merge_command": "scripts/merge.sh <pr>"}'
  dr "$P"
  assert_eq 0 "$DR_STATUS" "deny-rules exits 0 in a project"
  assert_eq "$(grep -Evc '^[[:space:]]*(#|$)' "$DENY_SRC")" "$(grep -c . "$TMP/dr.out")" "every rule printed once"
  assert_contains "$TMP/dr.out" '^Bash(git push \* main)$' "{default_branch} expanded from origin/HEAD"
  assert_not_contains "$TMP/dr.out" 'merge\.sh' "no rule names the merge script (#113: the guard hook refuses a run)"
  assert_not_contains "$TMP/dr.out" '{' "no placeholder left"
  assert_eq "" "$(cat "$TMP/dr.err")" "no notes when both values exist"
}
test_overnight_deny_rules_no_origin_head() {
  fixture drh; git -C "$P" remote set-head origin -d >/dev/null 2>&1
  dr "$P"
  assert_eq 0 "$DR_STATUS" "no origin/HEAD still exits 0"
  assert_not_contains "$TMP/dr.out" 'git push \* {default_branch}' "no raw placeholder"
  assert_not_contains "$TMP/dr.out" '^Bash(git push \* )$' "no rule with an empty branch"
  assert_eq "$(grep -v '^#' "$DENY_SRC" | grep . | grep -vc '{default_branch}')" \
    "$(grep -c . "$TMP/dr.out")" "only placeholder-free rules remain"
  assert_contains "$TMP/dr.err" 'deny-rules: no origin/HEAD in .* rules using {default_branch} dropped' "one note for {default_branch}"
  assert_eq 1 "$(grep -c . "$TMP/dr.err")" "exactly one note"
}
test_overnight_deny_rules_no_merge_command() {
  fixture drm
  dr "$P"
  assert_eq 0 "$DR_STATUS" "no merge_command still exits 0"
  assert_eq "$(grep -Evc '^[[:space:]]*(#|$)' "$DENY_SRC")" "$(grep -c . "$TMP/dr.out")" "every rule printed: none depends on merge_command"
  assert_eq "" "$(cat "$TMP/dr.err")" "no note"
}
test_overnight_deny_rules_dir() {
  fixture drd '{"merge_command": "scripts/merge.sh <pr>"}'; mkdir -p "$TMP/elsewhere"
  dr "$TMP/elsewhere" --dir "$P"
  assert_eq 0 "$DR_STATUS" "--dir works from another directory"
  assert_contains "$TMP/dr.out" '^Bash(git push \* main)$' "values come from --dir, not the cwd"
  dr "$TMP/elsewhere" --dir="$P/docs"
  assert_contains "$TMP/dr.out" '^Bash(git push \* main)$' "--dir=PATH form, a subdirectory resolves to the work root"
}
test_overnight_deny_rules_outside_git() {
  mkdir -p "$TMP/plain"
  dr "$TMP/plain"
  assert_eq 0 "$DR_STATUS" "outside git and outside a studio project: exit 0"
  assert_eq 1 "$(grep -c . "$TMP/dr.err")" "one note ({default_branch}; no rule depends on merge_command since #113)"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ -e "$TMP/plain/.studio" ]; then _fail "deny-rules writes nothing"; else _pass "deny-rules writes nothing"; fi
}
test_overnight_deny_rules_empty_file() {
  mkdir -p "$TMP/drcopy"; cp -R "$REPO_ROOT/studios/game-dev/bin/." "$TMP/drcopy/"
  printf '# only a comment\n\n' > "$TMP/drcopy/overnight-deny.txt"
  st=0; ( cd "$TMP" && sh "$TMP/drcopy/studio-overnight" deny-rules ) >/dev/null 2>"$TMP/dr.err" || st=$?
  assert_eq 1 "$st" "a deny file with no rules exits 1"
  rm -f "$TMP/drcopy/overnight-deny.txt"
  st=0; ( cd "$TMP" && sh "$TMP/drcopy/studio-overnight" deny-rules ) >/dev/null 2>&1 || st=$?
  assert_eq 1 "$st" "a missing deny file exits 1"
}
test_overnight_deny_rules_usage() {
  fixture dru
  dr "$P" --bogus;            assert_eq 2 "$DR_STATUS" "an unknown argument exits 2"
  dr "$P" --dir;              assert_eq 2 "$DR_STATUS" "--dir without a value exits 2"
  dr "$P" --dir "$TMP/nope";  assert_eq 2 "$DR_STATUS" "--dir that is not a directory exits 2"
}
test_overnight_deny_rules_match_launch() {
  fixture drl; done_scenario; run_start
  sed '1,/^--disallowedTools$/d' "$CALLS/1.argv" > "$TMP/launch-rules.txt"
  dr "$P"
  assert_eq "$(cat "$TMP/launch-rules.txt")" "$(cat "$TMP/dr.out")" "deny-rules prints exactly the unit's rules"
}
REGL="$HOME/.claude-gamedev/runs/last"
# reg_keys FILE — the entry's keys in order, space-separated.
reg_keys() { sed 's/=.*//' "$1" | tr '\n' ' ' | sed 's/ $//'; }
test_overnight_origin_written() {
  fixture org; done_scenario; rm -f "$REGL"
  STUDIO_RUN_ORIGIN="multica:0b5f-12ab"; export STUDIO_RUN_ORIGIN
  run_start; unset STUDIO_RUN_ORIGIN
  assert_eq 0 "$RS_STATUS" "the run ends normally"
  assert_contains "$REGL" '^origin=multica:0b5f-12ab$' "origin= written and kept in runs/last"
  assert_eq "root start run pid started origin spec session_minutes lanes ended" "$(reg_keys "$REGL")" "origin= follows started=, then a single-plan run's spec= (#42), then #115's session_minutes= and lanes=; ended= is last"
  assert_not_contains "$RS_ERR" 'STUDIO_RUN_ORIGIN ignored' "a valid value draws no warning"
}
test_overnight_origin_absent_without_variable() {
  fixture orn; done_scenario; rm -f "$REGL"; unset STUDIO_RUN_ORIGIN
  run_start
  assert_eq "root start run pid started spec session_minutes lanes ended" "$(reg_keys "$REGL")" "without the variable there is no origin= line"
  STUDIO_RUN_ORIGIN=""; export STUDIO_RUN_ORIGIN
  fixture ore; done_scenario; rm -f "$REGL"; run_start; unset STUDIO_RUN_ORIGIN
  assert_not_contains "$REGL" '^origin=' "an empty variable writes no line"
  assert_not_contains "$RS_ERR" 'STUDIO_RUN_ORIGIN' "and no warning"
}
test_overnight_origin_refused() {
  long="$(printf '%0201d' 0 | tr 0 a)"; i=0
  for v in "has space" "a/b" "a=b" "a
b" "$long" "héllo"; do
    i=$((i + 1)); fixture "orr$i"; done_scenario; rm -f "$REGL"
    STUDIO_RUN_ORIGIN="$v"; export STUDIO_RUN_ORIGIN; run_start; unset STUDIO_RUN_ORIGIN
    assert_eq 0 "$RS_STATUS" "a refused origin still runs ($i)"
    assert_not_contains "$REGL" '^origin=' "no origin= line ($i)"
    assert_eq 1 "$(grep -c 'STUDIO_RUN_ORIGIN ignored' "$RS_ERR")" "exactly one warning ($i)"
  done
  fixture or200; done_scenario; rm -f "$REGL"
  STUDIO_RUN_ORIGIN="${long%a}"; export STUDIO_RUN_ORIGIN; run_start; unset STUDIO_RUN_ORIGIN
  assert_contains "$REGL" "^origin=${long%a}$" "200 bytes is accepted"
}
test_overnight_run_usd_default_uncapped() {
  fixture uncapped
  scenario "stage execute; task 1/1; ledger T1 complete; cost 400" "ledger final review done; cost 400" "ledger shipped u; stage idle; cost 1"
  run_start
  assert_eq 0 "$RS_STATUS" "run_usd 0 caps nothing: an \$801 run ends done"
}

test_overnight_hold_config_refused() {
  fixture hcf '{"overnight": {"hold_minutes": 1441}}'; refuse_case "hold_minutes 1441" "hold_minutes"
  fixture hcf '{"overnight": {"directive_chars": 499}}'; refuse_case "directive_chars 499" "directive_chars"
  for bad in abc 1441 -1 1.5; do
    fixture "hcm$bad"; STUDIO_OVERNIGHT_HOLD_MINUTES="$bad"
    refuse_case "STUDIO_OVERNIGHT_HOLD_MINUTES=$bad" "STUDIO_OVERNIGHT_HOLD_MINUTES"
  done
  STUDIO_OVERNIGHT_HOLD_MINUTES=0
  fixture hcs; STUDIO_OVERNIGHT_HOLD_SECONDS=1.5; export STUDIO_OVERNIGHT_HOLD_SECONDS
  refuse_case "STUDIO_OVERNIGHT_HOLD_SECONDS=1.5" "STUDIO_OVERNIGHT_HOLD_SECONDS"
  unset STUDIO_OVERNIGHT_HOLD_SECONDS
}
# run_start_hold VALUE — run_start with STUDIO_OVERNIGHT_HOLD_MINUTES=VALUE, then back to 0.
run_start_hold() { STUDIO_OVERNIGHT_HOLD_MINUTES="$1"; export STUDIO_OVERNIGHT_HOLD_MINUTES; run_start; STUDIO_OVERNIGHT_HOLD_MINUTES=0; }
test_overnight_channel_file() {
  fixture chf; done_scenario; run_start
  assert_eq "hold_minutes=0|directive_chars=4000" "$(tr '\n' '|' < "$(last_run_dir)/channel" | sed 's/|$//')" "channel: the effective hold_minutes and the default cap"
  fixture chf2 '{"overnight": {"directive_chars": 800, "hold_minutes": 30}}'; done_scenario; run_start
  assert_contains "$(last_run_dir)/channel" "^directive_chars=800$" "the configured cap"
  assert_contains "$(last_run_dir)/channel" "^hold_minutes=0$" "the test override wins over config"
  fixture chf3; done_scenario; run_start_hold 010
  assert_contains "$(last_run_dir)/channel" "^hold_minutes=10$" "010 is normalised to 10 (R26)"
  fixture chf4; done_scenario; run_start_hold 1440
  assert_contains "$(last_run_dir)/channel" "^hold_minutes=1440$" "1440 is the upper bound and is accepted"
  fixture chf5; done_scenario; unset STUDIO_OVERNIGHT_HOLD_MINUTES; run_start
  assert_contains "$(last_run_dir)/channel" "^hold_minutes=480$" "with no override and no config, hold_minutes defaults to 480"
  STUDIO_OVERNIGHT_HOLD_MINUTES=0; export STUDIO_OVERNIGHT_HOLD_MINUTES
}
test_overnight_unit_env() {
  fixture uenv; done_scenario; run_start
  _r="$(last_run_dir)"
  assert_eq "$(basename "$_r")-0-1-T1 $_r" "$(cat "$CALLS/1.chan")" "a unit gets STUDIO_UNIT_TAG and STUDIO_RUN_DIR"
  fixture uenv2; run_start --dry-run
  assert_not_contains "$RS_OUT" "STUDIO_RUN_DIR" "the dry-run launch line is unchanged"
}
# deadline_offsets — per call "<DEADLINE - the unit's start> <DEADLINE - WRAP_AT>",
# each followed by a comma; the start is the runner's own (unit.now). `unset`
# for a call whose session had no deadline.
deadline_offsets() {
  _dlo_i=1
  while [ "$_dlo_i" -le "$(calls)" ]; do
    cat "$CALLS/$_dlo_i.deadline" "$CALLS/$_dlo_i.unow" 2>/dev/null | tr '\n' ' ' \
      | awk '{ if ($1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/) printf "%d %d,", $1 - $3, $1 - $2; else printf "unset," }'
    _dlo_i=$((_dlo_i + 1))
  done
}
test_overnight_deadline_exported() {
  fixture dlx; scenario "$ISO1" "wtledger Stop: need art"
  STUDIO_OVERNIGHT_SESSION_SECONDS=120; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq 2 "$(calls)" "two units ran"
  assert_eq "120 60,120 60," "$(deadline_offsets)" \
    "each unit: DEADLINE = its start + 120, WRAP_AT = DEADLINE - 60 (120/2 caps max(600, 120/6))"
  _dlx_t0="$(cat "$CALLS/1.t0" 2>/dev/null)"; _dlx_d="$(cut -d' ' -f1 "$CALLS/1.deadline" 2>/dev/null)"
  assert_eq ok "$(awk -v d="$_dlx_d" -v t="$_dlx_t0" 'BEGIN { print (d - t <= 120 && d - t >= 110) ? "ok" : d - t }')" \
    "the session's own clock: its deadline is 120 s past the unit's start, less the launch"
}
# exclusive-scan: test_overnight_deadline_small_session in (d) the stub's first action records its environment, which must still beat the 2-second watchdog
test_overnight_deadline_small_session() {
  fixture dls; scenario "stage execute; task 1/2; ledger T1 complete a..b"
  STUDIO_OVERNIGHT_SESSION_SECONDS=2; export STUDIO_OVERNIGHT_SESSION_SECONDS
  run_start; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "2 1" "$(deadline_offsets | cut -d, -f1)" "session 2 s: DEADLINE = start + 2, WRAP_AT = DEADLINE - 1 (2/2 caps max(600, 0))"
}
test_help_exits_clean() {
  _hx=0; sh "$RUNNER" --help > "$TMP/helpx.out" 2> "$TMP/helpx.err" || _hx=$?
  assert_eq 0 "$_hx" "--help exits 0"
  assert_eq "" "$(cat "$TMP/helpx.err")" "--help writes nothing on stderr"
  for w in STUDIO_UNIT_DEADLINE STUDIO_UNIT_WRAP_AT studio-deadline 'sh -c "\$CMD" notify TEXT' 'tests set it to `: `'; do
    assert_contains "$TMP/helpx.out" "$w" "help names $w"
  done
}
test_overnight_events_two_units() {
  fixture ev2
  scenario "stage execute; task 1/1; ledger T1 complete; cost 2" \
           "ledger final review done; ledger shipped https://github.com/o/r/pull/9; stage idle; task -; cost 1"
  run_start
  E="$(last_run_dir)/events.jsonl"; B="$(basename "$(last_run_dir)")"
  assert_eq "run_started story_listed story_state unit_started unit_ended unit_started unit_ended run_ended" \
    "$(sed -n 's/.*"event":"\([a-z_]*\)".*/\1/p' "$E" | tr '\n' ' ' | sed 's/ $//')" "the events, in order"
  assert_eq 8 "$(grep -c "^{\"v\":1,\"ts\":\"[0-9-]*T[0-9:]*Z\",\"run\":\"$B\",\"event\":" "$E")" "every line: v, ts, run"
  assert_contains "$E" '"event":"run_started","mode":"single","max_lanes":1,"hold_minutes":0}$' "run_started"
  assert_contains "$E" '"event":"story_listed","story":"-","chain":1,"depends":\[\]}$' "one story_listed: -"
  assert_contains "$E" '"event":"story_state","story":"-","state":"running"}$' "running"
  assert_contains "$E" "\"event\":\"unit_started\",\"story\":\"-\",\"unit\":\"$B-0-1-T1\",\"label\":\"T1\",\"model\":\"sonnet\"}\$" "unit_started"
  assert_contains "$E" "\"event\":\"unit_ended\",\"story\":\"-\",\"unit\":\"$B-0-1-T1\",\"label\":\"T1\",\"outcome\":\"progress\",\"usd\":2}\$" "unit_ended: progress, usd"
  assert_contains "$E" '"label":"final-review","outcome":"done","usd":1}$' "the second unit ends done"
  assert_contains "$E" "\"event\":\"run_ended\",\"ending\":\"done\",\"report\":\"$(last_run_dir)/report.md\"}\$" "run_ended names the report"
}

test_say_writes_message() {
  fixture sw; fake_run overnight-sw-1 single
  verb say - 'Use the EventBus, not "signals" — it'\''s $HOME'
  assert_eq 0 "$V_STATUS" "say exits 0"
  assert_eq 1 "$(cat "$V_OUT")" "say prints the id"
  M="$FR_DIR/inbox/-/1.msg"
  assert_file "$M" "the message is in the story's inbox"
  assert_eq "id: 1|scope: story|target: -|story: -|from: operator|requeues: 0|--" \
    "$(sed '/^--$/q' "$M" | grep -v '^queued: ' | tr '\n' '|' | sed 's/|$//')" "the header, in order"
  assert_contains "$M" '^queued: 20[0-9-]*T[0-9:]*Z$' "queued is ISO-8601 UTC"
  assert_eq 'Use the EventBus, not "signals" — it'\''s $HOME' "$(body "$M")" "the body is the text, verbatim"
  assert_eq "1.msg" "$(ls -A "$FR_DIR/inbox/-")" "no temp file and no lock left"
  assert_contains "$FR_DIR/events.jsonl" '"event":"message_queued","story":"-","id":1,"scope":"story"}$' "message_queued"
  assert_not_contains "$FR_DIR/events.jsonl" "EventBus" "message text never reaches the log"
  fake_run_end
}
test_say_dash_text_and_unit() {
  fixture sd; fake_run overnight-sd-1 single
  verb say - --unit -- use --force, not '$(x)' "it's"
  assert_eq 0 "$V_STATUS" "say -- exits 0"
  assert_eq "use --force, not \$(x) it's" "$(body "$FR_DIR/inbox/-/1.msg")" "every word after -- is text, joined by spaces"
  assert_contains "$FR_DIR/inbox/-/1.msg" "^scope: unit$" "--unit gives scope unit"
  verb say - --run overnight-sd-1 -- --run x
  assert_eq 0 "$V_STATUS" "--run before --, and an option-like word after it"
  assert_eq "--run x" "$(body "$FR_DIR/inbox/-/2.msg")" "after --, --run is text"
  verb say - --bogus x;  assert_eq 2 "$V_STATUS" "an unknown option is usage"
  verb say - a b;        assert_eq 2 "$V_STATUS" "two text words without -- is usage"
  verb said --unit -;    assert_eq 2 "$V_STATUS" "--unit belongs to say only"
  verb said - -- x;      assert_eq 2 "$V_STATUS" "-- belongs to say only"
  verb say --run;        assert_eq 2 "$V_STATUS" "--run needs a value"
  fake_run_end
}
test_say_empty_text_exit_2() {
  fixture se; fake_run overnight-se-1 single
  nl='
'
  verb say - '';                   assert_eq 2 "$V_STATUS" "say - '': exit 2"
  assert_contains "$V_ERR" "say: empty text" "it names the reason"
  verb say - --;                   assert_eq 2 "$V_STATUS" "say - -- with nothing after it: exit 2"
  verb say - -- '' ' ';            assert_eq 2 "$V_STATUS" "say - -- '' ' ': exit 2"
  verb say - '   ';                assert_eq 2 "$V_STATUS" "spaces only: exit 2"
  verb say - " 	$nl ";           assert_eq 2 "$V_STATUS" "blanks, a tab and a newline: exit 2"
  verb say - --unit --;            assert_eq 2 "$V_STATUS" "--unit with no text: exit 2"
  verb say -;                      assert_eq 2 "$V_STATUS" "no text at all: exit 2"
  assert_missing "$FR_DIR/inbox/-/1.msg" "nothing is written"
  assert_missing "$FR_DIR/events.jsonl" "no event"
  fake_run_end
  verb say - '';                   assert_eq 2 "$V_STATUS" "empty text is usage even with no live run"
}
test_say_ids_ledger_and_inbox() {
  fixture si; ledger_add "Directive 7: older run" "Directive 9 retired"
  fake_run overnight-si-1 single
  verb say - first;  assert_eq 10 "$(cat "$V_OUT")" "the next id passes the ledger's highest (a retired line counts)"
  mkdir -p "$FR_DIR/inbox/-/delivered/tagx"; mv "$FR_DIR/inbox/-/10.msg" "$FR_DIR/inbox/-/delivered/tagx/"
  verb say - second; assert_eq 11 "$(cat "$V_OUT")" "a delivered message's id counts"
  verb say - third;  assert_eq 12 "$(cat "$V_OUT")" "a pending message's id counts"
  assert_missing "$FR_DIR/inbox/-/.lock" "the inbox lock is released"
  fake_run_end
}
test_say_cap() {
  fixture sc; ledger_add "Directive 1: $(printf '%200s' '' | tr ' ' a)"
  FR_CHARS=500; fake_run overnight-sc-1 single; unset FR_CHARS
  verb say - "$(printf '%200s' '' | tr ' ' b)";              assert_eq 0 "$V_STATUS" "400 of 500"
  verb say - --unit -- "$(printf '%400s' '' | tr ' ' u)";    assert_eq 0 "$V_STATUS" "a unit message is not capped"
  verb say - "$(printf '%101s' '' | tr ' ' c)"
  assert_eq 1 "$V_STATUS" "501 characters exceed directive_chars 500"
  assert_contains "$V_ERR" "directive_chars 500" "the refusal names the cap"
  assert_contains "$V_ERR" "^  1  active  aaaa" "it lists the active directive with its id"
  assert_contains "$V_ERR" "^  2  pending  bbbb" "and the pending one"
  assert_not_contains "$V_ERR" "uuuu" "and not the unit message"
  assert_missing "$FR_DIR/inbox/-/4.msg" "nothing is written"
  verb say - "$(printf '%100s' '' | tr ' ' c)";              assert_eq 0 "$V_STATUS" "exactly 500 fits"
  fake_run_end
}
test_say_cap_counts_characters() {
  fixture scc; FR_CHARS=500; fake_run overnight-scc-1 single; unset FR_CHARS
  verb say - "$(printf '%300s' '' | sed 's/ /é/g')"; assert_eq 0 "$V_STATUS" "300 two-byte characters"
  verb say - "$(printf '%200s' '' | sed 's/ /é/g')"; assert_eq 0 "$V_STATUS" "500 characters (1000 bytes) fit a 500-character cap"
  verb say - "é";                                     assert_eq 1 "$V_STATUS" "the 501st character does not"
  fake_run_end
}
# Gate-retry spec Part B: a retiring directive no longer counts toward
# directive_chars, so a held story (no unit runs to record the retirement)
# can swap a stale directive for a new one; the next unit gets the retires
# before the new note, in one block.
test_say_cap_retiring_not_counted() {
  fixture scr; FR_CHARS=500
  fake_run overnight-scr-1 manifest S="held stop: need art until 2026-10-04T05:00:00Z"; unset FR_CHARS
  ( cd "$P" && STUDIO_STORY=S && export STUDIO_STORY \
      && sh "$STATE_BIN" ledger "Directive 1: $(printf '%200s' '' | tr ' ' a)" \
      && sh "$STATE_BIN" ledger "Directive 2: $(printf '%200s' '' | tr ' ' b)" \
      && git add -A .studio/ledger && git -c user.name=t -c user.email=t@t commit -qm ledger ) >/dev/null 2>&1
  IB="$FR_DIR/inbox/S"
  verb say S "$(printf '%300s' '' | tr ' ' c)"
  assert_eq 1 "$V_STATUS" "held at the cap: 700 of 500 is refused"
  verb unsay S 1; assert_eq "retire queued: message 3 retires directive 1" "$(cat "$V_OUT")" "unsay 1 queues a retire"
  verb unsay S 2; assert_eq "retire queued: message 4 retires directive 2" "$(cat "$V_OUT")" "unsay 2 queues a retire"
  verb say S "$(printf '%300s' '' | tr ' ' c)"
  assert_eq 0 "$V_STATUS" "with both retiring, 300 of 500 fits while the story is held"
  assert_eq 5 "$(cat "$V_OUT")" "the new directive's id follows the retires"
  verb said S
  assert_eq "1  retiring  $(printf '%200s' '' | tr ' ' a)|2  retiring  $(printf '%200s' '' | tr ' ' b)|5  pending  $(printf '%300s' '' | tr ' ' c)" \
    "$(tr '\n' '|' < "$V_OUT" | sed 's/|$//')" "said: two retiring, one pending"
  # still over without the retiring rows: refused, and the refusal lists them
  verb say S "$(printf '%201s' '' | tr ' ' d)"
  assert_eq 1 "$V_STATUS" "300 + 201 is over 500 even with the retiring ones left out"
  assert_contains "$V_ERR" "would carry 501 directive characters (retiring ones not counted), over directive_chars 500" "the count leaves the retiring text out"
  assert_contains "$V_ERR" "^  1  retiring  aaaa" "the refusal lists retiring directive 1"
  assert_contains "$V_ERR" "^  2  retiring  bbbb" "and retiring directive 2"
  assert_contains "$V_ERR" "^  5  pending  cccc" "and the pending one"
  assert_missing "$IB/6.msg" "nothing is written"
  # the next unit's delivery block: the retires (lower ids) before the new note
  printf '{"session_id":"s","hook_event_name":"SessionStart","source":"startup"}' \
    | STUDIO_UNIT_TAG=tag-scr STUDIO_RUN_DIR="$FR_DIR" STUDIO_STORY=S \
      sh "$REPO_ROOT/studios/game-dev/hooks/operator-inbox.sh" > "$TMP/scr.inbox"
  assert_eq "[retire 1]|[retire 2]|[5, story]" \
    "$(grep -E '^\[(retire [0-9]+|[0-9]+, story)\]' "$TMP/scr.inbox" | sed 's/^\(\[[^]]*\]\).*/\1/' | tr '\n' '|' | sed 's/|$//')" \
    "one block: retire 1, retire 2, then the new directive 5"
  assert_eq "3.msg 4.msg 5.msg" "$(ls "$IB/delivered/tag-scr" | sort -n | tr '\n' ' ' | sed 's/ $//')" "all three are claimed by the unit"
  fake_run_end
}
test_say_bad_directive_chars_defaults() {
  fixture sbc; FR_CHARS=abc; fake_run overnight-sbc-1 single; unset FR_CHARS
  verb say - short; assert_eq 0 "$V_STATUS" "a malformed directive_chars does not break say"
  verb say - "$(printf '%4000s' '' | tr ' ' x)"
  assert_eq 1 "$V_STATUS" "the cap falls back to the default 4000"
  assert_contains "$V_ERR" "directive_chars 4000" "and the refusal names it"
  fake_run_end
  fixture sbc2; FR_CHARS=100; fake_run overnight-sbc2-1 single; unset FR_CHARS
  verb say - "$(printf '%200s' '' | tr ' ' x)"; assert_eq 0 "$V_STATUS" "a value below the 500 range also falls back to 4000"
  fake_run_end
}
test_inbox_lock_failures() {
  [ "$(id -u)" != 0 ] || return 0
  fixture il; fake_run overnight-il-1 single
  chmod 555 "$FR_DIR"
  verb say - x; _il_st="$V_STATUS"
  chmod 755 "$FR_DIR"
  assert_eq 1 "$_il_st" "an inbox that cannot be created refuses"
  assert_contains "$V_ERR" "^studio-overnight: cannot create .*/inbox/-$" "it names the real failure, not a busy inbox"
  assert_eq 1 "$(grep -c . "$V_ERR")" "one stderr line"
  mkdir -p "$FR_DIR/inbox/-/.lock"; touch -t 200001010000 "$FR_DIR/inbox/-/.lock"
  chmod 555 "$FR_DIR/inbox/-"
  STUDIO_OVERNIGHT_INBOX_WAIT=2; export STUDIO_OVERNIGHT_INBOX_WAIT
  verb say - x; _il_st="$V_STATUS"
  unset STUDIO_OVERNIGHT_INBOX_WAIT
  chmod 755 "$FR_DIR/inbox/-"
  assert_eq 1 "$_il_st" "a stale lock that cannot be broken gives up after WAIT instead of spinning"
  assert_contains "$V_ERR" "inbox busy" "and says busy"
  fake_run_end
}
test_said_lists_states() {
  fixture sl; ledger_add "Directive 1: one" "Directive 2: two" "Directive 2 retired"
  fake_run overnight-sl-1 single
  verb said -; assert_eq "1  active  one" "$(cat "$V_OUT")" "an active directive; a retired one is not listed"
  verb say - three; verb say - --unit four; verb say - five
  mkdir -p "$FR_DIR/inbox/-/delivered/tg"; mv "$FR_DIR/inbox/-/5.msg" "$FR_DIR/inbox/-/delivered/tg/"
  verb unsay - 1; assert_eq "retire queued: message 6 retires directive 1" "$(cat "$V_OUT")" "unsay of an active directive"
  verb said -
  assert_eq 0 "$V_STATUS" "said exits 0"
  assert_eq "1  retiring  one|3  pending  three|4  pending (unit)  four|5  delivered  five" \
    "$(tr '\n' '|' < "$V_OUT" | sed 's/|$//')" "every state, in id order; the retire message is not listed"
  fake_run_end
  fixture sl2; fake_run overnight-sl2-1 single
  verb said -; assert_eq "(no directives)" "$(cat "$V_OUT")" "none"
  fake_run_end
}
test_unsay_pending_active_delivered() {
  fixture us; ledger_add "Directive 1: one" "Directive 2: two" "Directive 2 retired"
  fake_run overnight-us-1 single; IB="$FR_DIR/inbox/-"
  verb say - three; verb unsay - 3
  assert_eq "removed message 3 (it was not delivered)" "$(cat "$V_OUT")" "a pending story message is removed"
  assert_missing "$IB/3.msg" "its file is gone"
  # a removed highest id is free again, so each id is read from say's output
  verb say - --unit four; U4="$(cat "$V_OUT")"
  assert_eq 3 "$U4" "unsay of the newest pending id frees it: the next say reuses 3 (R11 gap ruling)"
  verb unsay - "$U4"; assert_eq 0 "$V_STATUS" "a pending unit message is removed"
  verb say - five; F5="$(cat "$V_OUT")"; mkdir -p "$IB/delivered/tg"; mv "$IB/$F5.msg" "$IB/delivered/tg/"
  verb unsay - "$F5"; R6=$((F5 + 1))
  assert_eq "retire queued: message $R6 retires directive $F5" "$(cat "$V_OUT")" "delivered, not recorded: a retire"
  assert_contains "$IB/$R6.msg" "^scope: retire$" "the retire's scope"
  assert_contains "$IB/$R6.msg" "^target: $F5$" "and target"
  verb unsay - "$F5"; assert_eq 1 "$V_STATUS" "a retiring directive: exit 1"
  assert_contains "$V_ERR" "already retiring" "named"
  verb unsay - "$R6"; assert_eq 1 "$V_STATUS" "a retire message: exit 1"
  verb unsay - 2; assert_eq 1 "$V_STATUS" "a retired id: exit 1"
  assert_contains "$V_ERR" "already retired" "named"
  verb unsay - 99; assert_eq 1 "$V_STATUS" "an unknown id: exit 1"
  assert_eq 1 "$(grep -c . "$V_ERR")" "a refusal is one stderr line"
  verb say - --unit seven; U7="$(cat "$V_OUT")"; mv "$IB/$U7.msg" "$IB/delivered/tg/"
  verb unsay - "$U7"; assert_eq 1 "$V_STATUS" "a delivered unit message is spent: exit 1"
  for bad in 01 x '' 1x; do verb unsay - "$bad"; assert_eq 2 "$V_STATUS" "id '$bad' is usage"; done
  fake_run_end
}
test_unsay_loses_race_to_hook() {
  fixture ur; fake_run overnight-ur-1 single; IB="$FR_DIR/inbox/-"
  put_msg "$IB" 1 story one
  # a stub rm claims the message into delivered/ (as the hook's mv does), then fails as rm of a gone file does
  mkdir -p "$TMP/urbin"
  printf '#!/bin/sh\ncase "$*" in *1.msg*) mkdir -p "%s/delivered/tagx"; mv "%s/1.msg" "%s/delivered/tagx/"; exit 1 ;; esac\nexec /bin/rm "$@"\n' "$IB" "$IB" "$IB" > "$TMP/urbin/rm"
  chmod +x "$TMP/urbin/rm"
  _ur_path="$PATH"; PATH="$TMP/urbin:$PATH"; verb unsay - 1; PATH="$_ur_path"
  assert_eq 1 "$V_STATUS" "unsay loses the race: exit 1"
  assert_eq "studio-overnight: unsay: message 1 was just delivered; run unsay 1 again to retire it" "$(cat "$V_ERR")" "one stderr line names the cause"
  assert_not_contains "$V_OUT" "removed message" "it does not claim a withdrawal"
  assert_missing "$IB/.lock" "the inbox lock is released"
  fake_run_end
}
test_unsay_id_prefix() {
  fixture up; ledger_add "Directive 10: ten"
  fake_run overnight-up-1 single; IB="$FR_DIR/inbox/-"
  put_msg "$IB" 1 story one
  verb unsay - 1
  assert_eq "removed message 1 (it was not delivered)" "$(cat "$V_OUT")" "unsay 1 removes message 1"
  assert_missing "$IB/1.msg" "1.msg is gone"
  assert_eq "" "$(ls "$IB" | grep -v '^delivered$')" "no retire was queued for directive 10"
  verb said -; assert_eq "10  active  ten" "$(cat "$V_OUT")" "directive 10 is still active"
  verb unsay - 1; assert_eq 1 "$V_STATUS" "a second unsay 1 is unknown"
  fake_run_end
}
# ---- say --task, --file and - (spec §5, D5) ----
# a task directive is active while the task pointer k < n, then retired (T<n>
# done): said shows it so, and directive_chars stops counting it.
test_channel_say_task_scope_retires() {
  fixture cts '{"overnight": {"directive_chars": 500}}'
  a="$(printf '%300s' '' | tr ' ' a)"; b="$(printf '%300s' '' | tr ' ' b)"; c="$(printf '%300s' '' | tr ' ' c)"
  scenario "stage execute; branch feat; task 0/3; saytask T2 $a; inbox; record; task 1/3; wtledger T1 complete a..b; say $b; said 1" \
           "task 2/3; wtledger T2 complete b..c; said 2; say $c" \
           "task 3/3; wtledger T3 complete c..d" \
           "wtledger final review done" "wtledger shipped https://x/pull/4; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  M="$(ls "$R"/inbox/-/delivered/*/1.msg 2>/dev/null | head -n 1)"
  assert_contains "$M" "^scope: task$" "the message's scope is task"
  assert_contains "$M" "^task: T2$" "and its task T2"
  assert_contains "$CALLS/1.inbox" "^    studio-state ledger 'Directive 1 T2: $a'$" "the unit is told to record Directive 1 T2:"
  assert_eq "1  active (T2)  $a" "$(cat "$CALLS/1.said.1")" "said after unit 1 (task 1/3): active"
  assert_eq "" "$(grep -rl bbb "$R/inbox" 2>/dev/null)" "while T2 is open its 300 characters count: 600 of 500 is refused"
  assert_eq "1  retired (T2 done)  $a" "$(cat "$CALLS/2.said.2")" "said after task 2/3: retired (T2 done)"
  assert_contains "$R/inbox/-/2.msg" "^$c$" "once T2 is done it no longer counts: 300 of 500 fits"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "the recorded task directive is not requeued"
}
test_channel_say_task_bare_resolves_current() {
  fixture stb; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 4/12 ) >/dev/null 2>&1
  fake_run overnight-stb-1 single
  verb say - --task -- x
  assert_eq 0 "$V_STATUS" "say --task exits 0"
  assert_eq 1 "$(cat "$V_OUT")" "it prints the id"
  M="$FR_DIR/inbox/-/1.msg"
  assert_contains "$M" "^scope: task$" "scope task"
  assert_contains "$M" "^task: T5$" "a bare --task at task 4/12 is T5"
  assert_contains "$M" "^from: operator$" "from the operator"
  assert_contains "$FR_DIR/events.jsonl" '"event":"message_queued","story":"-","id":1,"scope":"task","task":"T5"}$' "message_queued, scope task, its task"
  verb say - --task T7 'later'
  assert_contains "$FR_DIR/inbox/-/2.msg" "^task: T7$" "an explicit T7"
  verb said -
  assert_eq "1  pending (T5)  x|2  pending (T7)  later" "$(tr '\n' '|' < "$V_OUT" | sed 's/|$//')" "said names each one's task"
  verb say - --task t6 -- y
  assert_eq 0 "$V_STATUS" "--task t6 is accepted"
  assert_contains "$FR_DIR/inbox/-/3.msg" "^task: T6$" "t6 is normalised to T6"
  fake_run_end
}
test_channel_say_task_refusals() {
  fixture str; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 4/12 ) >/dev/null 2>&1
  fake_run overnight-str-1 single
  verb say - --unit --task T5 -- x;  assert_eq 2 "$V_STATUS" "--unit with --task is usage"
  verb say - --task --unit -- x;     assert_eq 2 "$V_STATUS" "--task with --unit is usage"
  verb said - --task;                assert_eq 2 "$V_STATUS" "--task belongs to say only"
  verb say - --task T4 -- x
  assert_eq 1 "$V_STATUS" "T4 at task 4/12: exit 1"
  assert_eq "studio-overnight: say: T4 is already complete" "$(cat "$V_ERR")" "one line names it"
  verb say - --task T1 x;            assert_eq 1 "$V_STATUS" "T1 too"
  verb say - --task T0 -- x;         assert_eq 2 "$V_STATUS" "T0 is usage"
  verb say - --task T05 -- x;        assert_eq 2 "$V_STATUS" "a leading zero is usage"
  verb say - --task t05 -- x;        assert_eq 2 "$V_STATUS" "lower case too"
  verb say - --task T13 -- x
  assert_eq 1 "$V_STATUS" "T13 at task 4/12: exit 1"
  assert_eq "studio-overnight: say: T13 is past the plan's last task T12" "$(cat "$V_ERR")" "one line names the last task"
  assert_missing "$FR_DIR/inbox/-/1.msg" "no refusal wrote a message"
  ( cd "$P" && sh "$STATE_BIN" set task 12/12 ) >/dev/null 2>&1
  verb say - --task -- x
  assert_eq 1 "$V_STATUS" "a bare --task at task 12/12: exit 1"
  assert_eq "studio-overnight: say: story - is not at a task — use --task T<n>" "$(cat "$V_ERR")" "the refusal"
  ( cd "$P" && sh "$STATE_BIN" set stage plan && sh "$STATE_BIN" set task - ) >/dev/null 2>&1
  verb say - --task -- x;            assert_eq 1 "$V_STATUS" "a bare --task before execute: exit 1"
  assert_contains "$V_ERR" "is not at a task — use --task T<n>" "the same refusal"
  verb say - --task T2 -- x;         assert_eq 0 "$V_STATUS" "an explicit T2 before execute is accepted"
  assert_eq 1 "$(cat "$V_OUT")" "as message 1 (no refusal wrote one)"
  fake_run_end
}
# say --file: the text verbatim through the .msg, the delivery block, and the
# ledger record (escaped) back out of studio-brief.
test_channel_say_file_verbatim() {
  fixture sfv
  printf '\n## Tasks\n\n### Task 1: one\nMARK-T1\n' >> "$P/docs/plan.md"
  F="$TMP/sfv.txt"; printf 'line one\nit'\''s $HOME \\n literal\n\t\n\nlast\n' > "$F"
  fake_run overnight-sfv-1 single
  verb say - --file "$F"
  assert_eq 0 "$V_STATUS" "say --file exits 0"
  M="$FR_DIR/inbox/-/1.msg"
  body "$M" > "$TMP/sfv.body"
  assert_eq 0 "$(cmp -s "$F" "$TMP/sfv.body"; echo $?)" "the .msg body is the file, byte for byte"
  printf '{"session_id":"s","hook_event_name":"SessionStart","source":"startup"}' \
    | STUDIO_UNIT_TAG=tag-sfv STUDIO_RUN_DIR="$FR_DIR" sh "$REPO_ROOT/studios/game-dev/hooks/operator-inbox.sh" > "$TMP/sfv.inbox"
  sed -n '/^\[1, story\] /,/^  → Follow/p' "$TMP/sfv.inbox" | sed '$d' | sed '1s/^\[1, story\] //' > "$TMP/sfv.shown"
  assert_eq 0 "$(cmp -s "$F" "$TMP/sfv.shown"; echo $?)" "the delivery block shows it verbatim"
  cmd="$(sed -n 's/^    studio-state ledger //p' "$TMP/sfv.inbox")"
  assert_eq 1 "$(printf '%s\n' "$cmd" | grep -c .)" "the record command is one line"
  ( cd "$P" && eval "set -- $cmd" && sh "$STATE_BIN" ledger "$1" ) >/dev/null 2>&1
  ( cd "$P" && sh "$REPO_ROOT/studios/game-dev/bin/studio-brief" task 1 ) > "$TMP/sfv.brief" 2>&1
  sed -n '/Directive 1: /,/^(task 1 has no Spec: line)$/p' "$TMP/sfv.brief" | sed '$d' | sed '1s/^- [0-9-]* Directive 1: //' > "$TMP/sfv.round"
  assert_eq 0 "$(cmp -s "$F" "$TMP/sfv.round"; echo $?)" "the ledger text round-trips through studio-brief task to the same bytes"
  verb said -
  assert_eq "1  active  line one it's \$HOME \\n literal    last" "$(cat "$V_OUT")" "said shows the recorded text on one line (newlines and the tab as spaces)"
  verb say - --file "$TMP/no-such-file"
  assert_eq 1 "$V_STATUS" "an unreadable file: exit 1"
  assert_contains "$V_ERR" "say: cannot read $TMP/no-such-file" "named"
  : > "$TMP/sfv.empty"; verb say - --file "$TMP/sfv.empty"
  assert_eq 2 "$V_STATUS" "an empty file is empty text"
  verb say - --file "$F" -- x;       assert_eq 2 "$V_STATUS" "--file with -- text is usage"
  verb say - --file "$F" x;          assert_eq 2 "$V_STATUS" "--file with text is usage"
  verb say - --file;                 assert_eq 2 "$V_STATUS" "--file needs a value"
  fake_run_end
}
test_channel_say_stdin() {
  fixture ssi; fake_run overnight-ssi-1 single
  V_STATUS=0; ( cd "$P" && printf 'a\nb\n' | sh "$RUNNER" say - - ) > "$TMP/v.out" 2> "$TMP/v.err" || V_STATUS=$?
  assert_eq 0 "$V_STATUS" "say - - reads stdin"
  assert_eq "$(printf 'a\nb')" "$(body "$FR_DIR/inbox/-/1.msg")" "the body is stdin, its lines kept"
  V_STATUS=0; ( cd "$P" && printf 'c\n' | sh "$RUNNER" say - --task T3 - ) > "$TMP/v.out" 2> "$TMP/v.err" || V_STATUS=$?
  assert_eq 0 "$V_STATUS" "with --task too"
  assert_eq c "$(body "$FR_DIR/inbox/-/2.msg")" "its body"
  V_STATUS=0; ( cd "$P" && printf '  \n' | sh "$RUNNER" say - - ) > "$TMP/v.out" 2> "$TMP/v.err" || V_STATUS=$?
  assert_eq 2 "$V_STATUS" "blank stdin is empty text"
  V_STATUS=0; ( cd "$P" && printf 'x\n' | sh "$RUNNER" say - - -- y ) > "$TMP/v.out" 2> "$TMP/v.err" || V_STATUS=$?
  assert_eq 2 "$V_STATUS" "- with -- text is usage"
  fake_run_end
}
# ---- say --env (#131): an env set the runner exports into every unit of the task ----
test_say_env_writes_set() {
  fixture sev; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 8/12 ) >/dev/null 2>&1
  fake_run overnight-sev-1 single
  verb say - --task T9 --env STUDIO_GATE_SECONDS=3600
  assert_eq 0 "$V_STATUS" "say --task T9 --env with no text exits 0"
  assert_eq 1 "$(cat "$V_OUT")" "it prints the directive's id"
  assert_eq "task: T9|STUDIO_GATE_SECONDS=3600" "$(tr '\n' '|' < "$FR_DIR/inbox/-/env/1.env" | sed 's/|$//')" "the env set: its task, then KEY=VALUE"
  M="$FR_DIR/inbox/-/1.msg"
  assert_contains "$M" "^scope: task$" "the directive is a task message"
  assert_contains "$M" "^task: T9$" "for T9"
  assert_eq "[runner] From the next unit of T9 on, retries included, until T9 is done, the runner starts every unit with STUDIO_GATE_SECONDS=3600 in its environment. A unit already running when this arrives prefixes its gated commands with STUDIO_GATE_SECONDS=3600." \
    "$(body "$M")" "with no text, the runner writes it: from the next unit on, and a unit already running prefixes"
  assert_eq "" "$(cat "$V_ERR")" "STUDIO_GATE_SECONDS: no note"
  assert_contains "$FR_DIR/events.jsonl" '"event":"message_queued","story":"-","id":1,"scope":"task","task":"T9"}$' "message_queued, as any task message"
  verb say - --task --env STUDIO_GATE_MINUTES=90 --env STUDIO_GATE_SECONDS=5400 -- run the R9 boards
  assert_eq 0 "$V_STATUS" "a bare --task, two --env and text"
  assert_eq "task: T9|STUDIO_GATE_MINUTES=90|STUDIO_GATE_SECONDS=5400" "$(tr '\n' '|' < "$FR_DIR/inbox/-/env/2.env" | sed 's/|$//')" "both, in order, for the current task"
  assert_eq "run the R9 boards
[runner] From the next unit of T9 on, retries included, until T9 is done, the runner starts every unit with STUDIO_GATE_MINUTES=90 STUDIO_GATE_SECONDS=5400 in its environment. A unit already running when this arrives prefixes its gated commands with STUDIO_GATE_MINUTES=90 STUDIO_GATE_SECONDS=5400." \
    "$(body "$FR_DIR/inbox/-/2.msg")" "the text, then the runner's line"
  assert_eq "" "$(cat "$V_ERR")" "STUDIO_GATE_MINUTES beside STUDIO_GATE_SECONDS: no note"
  # #134 review: STUDIO_GATE_MINUTES alone sets the flat cap; a learned cap still applies.
  verb say - --task T9 --env STUDIO_GATE_MINUTES=90
  assert_eq 0 "$V_STATUS" "STUDIO_GATE_MINUTES alone still succeeds"
  assert_eq "studio-overnight: say: STUDIO_GATE_MINUTES sets the flat cap only; a learned cap still applies — use STUDIO_GATE_SECONDS=<n> to override it" \
    "$(cat "$V_ERR")" "with one stderr note"
  assert_eq "[runner] From the next unit of T9 on, retries included, until T9 is done, the runner starts every unit with STUDIO_GATE_MINUTES=90 in its environment. A unit already running when this arrives prefixes its gated commands with STUDIO_GATE_MINUTES=90. STUDIO_GATE_MINUTES sets the flat cap only: a learned cap still applies; STUDIO_GATE_SECONDS overrides it." \
    "$(body "$FR_DIR/inbox/-/3.msg")" "and the runner's line says so"
  verb said -
  assert_contains "$V_OUT" '^1  pending (T9)  \[runner\] From the next unit of T9 on' "said lists it as a task directive"
  assert_eq "1.env 2.env 3.env" "$(ls -A "$FR_DIR/inbox/-/env" | tr '\n' ' ' | sed 's/ $//')" "no temp file left"
  fake_run_end
}
test_say_env_refusals() {
  fixture ser; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 8/12 ) >/dev/null 2>&1
  fake_run overnight-ser-1 single
  verb say - --task T9 --env PATH=/tmp
  assert_eq 2 "$V_STATUS" "a key outside the allowlist: exit 2"
  assert_eq "studio-overnight: say: --env takes STUDIO_GATE_SECONDS=<n> or STUDIO_GATE_MINUTES=<n> (n 1-999999), got PATH=/tmp" "$(cat "$V_ERR")" "one line names the allowlist"
  for _w in STUDIO_GATE_SECONDS=abc STUDIO_GATE_SECONDS=0 STUDIO_GATE_SECONDS=0360 STUDIO_GATE_SECONDS=1234567 STUDIO_GATE_SECONDS \
            'STUDIO_GATE_SECONDS=36 0' 'STUDIO_GATE_SECONDS=$(id)' STUDIO_GATE_CAP_FACTOR=4 LD_PRELOAD=x; do
    verb say - --task T9 --env "$_w"
    assert_eq 2 "$V_STATUS" "--env $_w: exit 2"
    assert_eq 1 "$(grep -c . "$V_ERR")" "--env $_w: one stderr line"
  done
  verb say - --task T9 --env STUDIO_GATE_SECONDS=3600 --env HOME=/x -- y
  assert_eq 2 "$V_STATUS" "one bad --env among good ones refuses the whole say"
  verb say - --env STUDIO_GATE_SECONDS=3600 -- x
  assert_eq 2 "$V_STATUS" "--env without --task: exit 2"
  assert_eq "studio-overnight: say: --env needs --task [T<n>]" "$(cat "$V_ERR")" "one line says so"
  verb say - --unit --env STUDIO_GATE_SECONDS=3600 -- x
  assert_eq 2 "$V_STATUS" "--env with --unit: exit 2"
  verb say - --task T9 --env;        assert_eq 2 "$V_STATUS" "--env needs a value"
  verb said - --env STUDIO_GATE_SECONDS=60; assert_eq 2 "$V_STATUS" "--env belongs to say only"
  assert_missing "$FR_DIR/inbox/-/1.msg" "no refusal wrote a message"
  assert_missing "$FR_DIR/inbox/-/env" "nor an env set"
  fake_run_end
  verb say - --task T9 --env PATH=/tmp
  assert_eq 2 "$V_STATUS" "a bad key is refused even with no live run"
}
test_say_env_unsay_removes() {
  fixture seu; ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 8/12 ) >/dev/null 2>&1
  fake_run overnight-seu-1 single
  verb say - --task T9 --env STUDIO_GATE_SECONDS=3600
  mkdir -p "$FR_DIR/inbox/-/delivered/tagx"; mv "$FR_DIR/inbox/-/1.msg" "$FR_DIR/inbox/-/delivered/tagx/"
  verb unsay - 1
  assert_eq 0 "$V_STATUS" "unsay of a delivered env directive queues its retire"
  assert_missing "$FR_DIR/inbox/-/env/1.env" "and drops its env set at once"
  verb say - --task T9 --env STUDIO_GATE_SECONDS=3600
  assert_eq 3 "$(cat "$V_OUT")" "the next id passes the retire's"
  assert_file "$FR_DIR/inbox/-/env/3.env" "a new env set"
  verb unsay - 3
  assert_contains "$V_OUT" "removed message 3" "a pending one is removed"
  assert_missing "$FR_DIR/inbox/-/env/3.env" "with its env set"
  verb say - --task T9 --env STUDIO_GATE_SECONDS=60
  assert_eq 3 "$(cat "$V_OUT")" "an env set counts toward the next id like its message"
  rm -f "$FR_DIR/inbox/-/3.msg"
  verb say - --task T9 -- plain
  assert_eq 4 "$(cat "$V_OUT")" "an env set left without its message still holds its id"
  fake_run_end
}
# #131's acceptance: after `say --task T1 --env STUDIO_GATE_SECONDS=3600`, every later unit of T1
# — the retry included — runs with it, with nothing copied onto a command; T2 does not.
test_overnight_env_directive_reaches_retry() {
  fixture edr
  scenario "stage execute; branch feat; task 0/2; sayenv T1 STUDIO_GATE_SECONDS=3600" \
           "inbox; record" \
           "inbox; task 1/2; wtledger T1 complete a..b" \
           "task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/8; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  assert_eq "T1 T1 T1-retry T2 final-review finish" \
    "$(sed -n 's/.*"event":"unit_started",.*"label":"\([^"]*\)".*/\1/p' "$R/events.jsonl" | tr '\n' ' ' | sed 's/ $//')" "the units"
  assert_eq "unset 3600 3600 unset unset unset" \
    "$(for _i in 1 2 3 4 5 6; do cat "$CALLS/$_i.gsecs"; done | tr '\n' ' ' | sed 's/ $//')" \
    "STUDIO_GATE_SECONDS reaches T1's later units, the retry included, and not T2's or later"
  assert_eq "45 45 45 45 45 45" "$(for _i in 1 2 3 4 5 6; do awk '{ print $3 }' "$CALLS/$_i.caps"; done | tr '\n' ' ' | sed 's/ $//')" "the run cap stays the runner's"
  assert_contains "$RS_ERR" "^studio-overnight: T1-retry · env: STUDIO_GATE_SECONDS=3600 (directive 1)$" "the runner says it applied it"
  assert_contains "$CALLS/2.inbox" "A unit already running when this arrives prefixes its gated commands with STUDIO_GATE_SECONDS=3600" "the unit is told"
}
# #131 option 2: a retry of a task (a later unit of a task an earlier unit of the run was for) with
# a recorded, unfinished task directive gets its full text at session start (the delivered
# message's body, not the ledger's shorter line); a retired one and another task's are not
# shown, and a task's first unit gets none (its directives arrive as messages).
test_overnight_task_directive_reshown() {
  fixture tdr
  scenario "stage execute; branch feat; task 0/2; saytask T1 cap the boards, every R9 board runs as STUDIO_GATE_SECONDS=3600 studio-gate godot; saytask T1 drop me; saytask T2 later; saytask T1 retire me soon" \
           "inbox; wtledger Directive 1 T1: cap the boards; wtledger Directive 2 T1: drop me; wtledger Directive 2 retired; wtledger Directive 3 T2: later; wtledger Directive 4 T1: retire me soon; wtledger Directive 5 T2: as Directive 7 T1: said, not a directive line; wtledger Directive 7 T1: from an older run; unsay 4" \
           "inbox; record; task 1/2; wtledger T1 complete a..b" \
           "inbox; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/9; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  assert_not_contains "$CALLS/2.inbox" "Operator directives in force" "nothing recorded yet: no re-show"
  assert_contains "$CALLS/3.inbox" "^RUNNER NOTE (previous attempt of T1)$" "the retry's session start has a runner note"
  assert_eq 1 "$(grep -c '^Operator directives in force for T1' "$CALLS/3.inbox")" "one re-show"
  assert_contains "$CALLS/3.inbox" "^\[1\] cap the boards, every R9 board runs as STUDIO_GATE_SECONDS=3600 studio-gate godot$" "directive 1's full text, from its message"
  assert_contains "$CALLS/3.inbox" "^\[7\] from an older run$" "a directive with no message here: its ledger text"
  assert_not_contains "$CALLS/3.inbox" "drop me" "a retired directive is not shown"
  assert_not_contains "$CALLS/3.inbox" '^\[4\] retire me soon' "nor one whose retire is queued but not yet recorded (#134 review)"
  assert_contains "$CALLS/3.inbox" '^\[retire 4\]$' "the retire itself is delivered"
  assert_not_contains "$CALLS/3.inbox" "not a directive line" "directive 7's ledger text is its own line's, not a line that quotes it (#134 review)"
  assert_not_contains "$CALLS/3.inbox" '^\[3\] later' "nor another task's"
  assert_not_contains "$CALLS/4.inbox" "Operator directives in force" "T2's first unit: no re-show (and T1's is done)"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "every directive was recorded"
}

# requeue_check: a task directive is recorded as `Directive <id> T<n>:`; one
# whose task completed in the unit is retired, not requeued; an open one is.
test_requeue_task_directive_recorded() {
  fixture rtd
  scenario "stage execute; branch feat; task 1/3; wtledger T1 complete a..b; saytask T3 one; saytask T2 two; saytask T3 three" \
           "inbox; record 1; task 2/3; wtledger T2 complete b..c" \
           "inbox; record 3; task 3/3; wtledger T3 complete c..d" \
           "wtledger final review done" "wtledger shipped https://x/pull/6; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  assert_contains "$(ls -d "$TMP_WT"/wt-feat)/.studio/ledger/spec.md" "^- [0-9-]* Directive 1 T3: one$" "recorded with its task"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued","story":"-","id":1,' "a recorded task directive is not requeued"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued","story":"-","id":2,' "one whose task is done is retired, not requeued"
  assert_eq 1 "$(grep -c '"event":"message_requeued","story":"-","id":3,' "$R/events.jsonl")" "an unrecorded open one is requeued once"
  assert_contains "$CALLS/3.inbox" "^\[3, task T3\] three$" "and delivered again"
  assert_not_contains "$R/report.md" "Operator messages left" "nothing left"
}
test_requeue_note_never_requeued() {
  fixture rnn
  scenario "stage execute; branch feat; task 1/3; wtledger T1 complete a..b; note T2 done: a; next: b" \
           "inbox; task 2/3; wtledger T2 complete b..c" \
           "task 3/3; wtledger T3 complete c..d" \
           "wtledger final review done" "wtledger shipped https://x/pull/7; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  assert_contains "$CALLS/2.inbox" "^RUNNER NOTE (previous attempt of T2)$" "the note is shown at the next unit's start"
  assert_contains "$CALLS/2.inbox" "^done: a$" "with its text"
  assert_not_contains "$CALLS/2.inbox" "studio-state ledger" "and never recorded"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "a note is never requeued"
  assert_eq 1 "$(ls "$R"/inbox/-/delivered/*/90.msg 2>/dev/null | wc -l | tr -d ' ')" "it is spent once delivered"
  assert_not_contains "$R/report.md" "Operator messages left" "nothing left"
}
# a requeued multi-line message is still one line in the report's list
test_requeue_multiline_left_one_line() {
  fixture rml; printf 'first\nsecond\n' > "$TMP/rml.txt"
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; sayfile $TMP/rml.txt" \
           "inbox; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/9; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_contains "$R/report.md" "^- 1 (story, requeues 1): first second$" "listed on one line"
}
# queue_note STORY T<n> TEXT — the runner's note, under the inbox lock.
test_queue_note_writes_runner_note() {
  D="$TMP/qn"; rm -rf "$D"; mkdir -p "$D/inbox/S1/delivered/u1"
  put_msg "$D/inbox/S1" 4 story four; put_msg "$D/inbox/S1/delivered/u1" 6 unit six
  QN="$(sed -n '/^queue_note() {/,/^}/p' "$REPO_ROOT/studios/game-dev/bin/studio-overnight")"
  assert_eq 1 "$([ -n "$QN" ] && echo 1 || echo 0)" "studio-overnight defines queue_note"
  ( SELF_DIR="$REPO_ROOT/studios/game-dev/bin"; . "$SELF_DIR/overnight-channel.sh"
    RUN_DIR="$D"; CUR_ID=OTHER
    say() { printf '%s\n' "$*" >> "$D/say"; }
    run_event() { printf '%s\n' "$*" >> "$D/events"; }
    feature_dir() { printf '%s\n' "$D"; }
    # the given story's ledger (STUDIO_STORY), not the current story's
    ledger_of() { [ "${STUDIO_STORY:-}" = S1 ] && printf '%s\n' '- 2026-10-26 Directive 9: older' '- 2026-10-26 T1 complete'; }
    eval "$QN"
    queue_note S1 T3 "$(printf 'done: a\nleft: b$HOME')" ) > "$TMP/qn.out" 2>&1
  assert_eq 0 "$?" "queue_note returns 0"
  M="$D/inbox/S1/10.msg"
  assert_file "$M" "the next id passes STORY's ledger Directive 9 (CUR_ID is another story)"
  assert_contains "$M" "^scope: note$" "scope note"
  assert_contains "$M" "^from: runner$" "from runner"
  assert_contains "$M" "^task: T3$" "its task"
  assert_contains "$M" "^story: S1$" "its story"
  assert_eq "$(printf 'done: a\nleft: b$HOME')" "$(body "$M")" "the text verbatim"
  assert_missing "$D/inbox/S1/.lock" "the inbox lock is released"
  assert_eq "message_queued story=S1 id:=10 scope=note" "$(cat "$D/events")" "a message_queued event, scope note"
  if [ "$(id -u)" != 0 ]; then
    chmod 555 "$D/inbox"
    ( SELF_DIR="$REPO_ROOT/studios/game-dev/bin"; . "$SELF_DIR/overnight-channel.sh"
      RUN_DIR="$D"; CUR_ID=S2
      say() { printf '%s\n' "$*" >> "$D/say"; }
      run_event() { :; }; feature_dir() { printf '%s\n' "$D"; }; ledger_of() { :; }
      eval "$QN"
      queue_note S2 T1 x ) > /dev/null 2>&1; _qn_st=$?
    chmod 755 "$D/inbox"
    assert_eq 1 "$_qn_st" "an inbox that cannot be created: 1"
    assert_eq "cannot create $D/inbox/S2: the runner note for T1 was not queued" "$(tail -n 1 "$D/say")" "named as such, not busy"
  fi
}
# spec §5: a pending task message whose task is done is not delivered; the
# runner moves it aside after the unit that finished the task.
test_requeue_stale_task_not_delivered() {
  fixture rst
  scenario "stage execute; branch feat; task 1/3; wtledger T1 complete a..b; saytask T2 stale; saytask T3 keep" \
           "task 2/3; wtledger T2 complete b..c" \
           "inbox; record; said 3; task 3/3; wtledger T3 complete c..d" \
           "wtledger final review done" "wtledger shipped https://x/pull/12; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "done"
  assert_not_contains "$CALLS/3.inbox" "stale" "the T2 message, queued but not claimed before task 2/3, is not delivered"
  assert_contains "$CALLS/3.inbox" "^\[2, task T3\] keep$" "the open T3 message is"
  assert_file "$R/inbox/-/delivered/retired/1.msg" "the stale one is moved aside"
  assert_contains "$CALLS/3.said.3" "^1  retired (T2 done)  stale$" "said shows it retired"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "nothing is requeued"
  assert_not_contains "$R/report.md" "Operator messages left" "nothing left"
}

test_hold_resume_stop_table() {
  fixture tb
  fake_run overnight-tb-1 manifest Q=queued W=waiting R=running G=gate-repair \
    H="held stop: need art until 2026-10-04T05:00:00Z" L=landing P=repair
  C="$FR_DIR/control"
  for id in Q W R G H L P; do cp "$FR_DIR/stories/$id" "$TMP/rec-$id"; done
  for id in Q W; do verb hold "$id"; assert_eq "hold requested: $id holds when it would start" "$(cat "$V_OUT")" "hold $id"; done
  for id in R G; do verb hold "$id"; assert_eq "hold requested: $id holds at its next unit boundary" "$(cat "$V_OUT")" "hold $id"; done
  for id in Q W R G; do assert_file "$C/$id.hold" "hold $id writes control/$id.hold"; done
  verb hold H; assert_eq 1 "$V_STATUS" "hold on a held story"; assert_contains "$V_ERR" "already held" "named"
  for id in L P; do
    verb hold "$id"; assert_eq 1 "$V_STATUS" "hold $id (landing)"; assert_contains "$V_ERR" "land lock" "named"
    verb resume "$id"; assert_eq 1 "$V_STATUS" "resume $id (landing)"
    verb stop "$id"; assert_eq 1 "$V_STATUS" "stop $id (landing)"; assert_contains "$V_ERR" "land lock" "named"
    verb say "$id" note; assert_eq 0 "$V_STATUS" "say $id still queues"
  done
  for id in Q W R G; do verb resume "$id"; assert_eq 1 "$V_STATUS" "resume $id: not held"; assert_contains "$V_ERR" "is not held" "named"; done
  verb resume H; assert_eq "resume requested: H resumes within one poll" "$(cat "$V_OUT")" "resume H"
  assert_file "$C/H.resume" "control/H.resume"
  for id in Q W; do verb stop "$id"; assert_eq "stop requested: $id stops when its lane reaches it" "$(cat "$V_OUT")" "stop $id"; done
  for id in R G; do verb stop "$id"; assert_eq "stop requested: $id stops after its running unit" "$(cat "$V_OUT")" "stop $id"; done
  verb stop H; assert_eq "stop requested: H stops within one poll" "$(cat "$V_OUT")" "stop H"
  for id in Q W R G H; do assert_file "$C/$id.stop" "control/$id.stop"; done
  for id in L P; do assert_missing "$C/$id.hold" "no control file for $id"; assert_missing "$C/$id.stop" "nor a stop"; done
  for id in Q W R G H L P; do assert_eq "$(cat "$TMP/rec-$id")" "$(cat "$FR_DIR/stories/$id")" "the verbs never write $id's record"; done
  verb hold Q; assert_eq "hold requested: Q holds when it would start" "$(cat "$V_OUT")" "hold again: the same line (R22)"
  assert_contains "$FR_DIR/events.jsonl" '"event":"control","story":"Q","action":"hold"}$' "a control event for hold"
  assert_contains "$FR_DIR/events.jsonl" '"event":"control","story":"H","action":"resume"}$' "for resume"
  assert_contains "$FR_DIR/events.jsonl" '"event":"control","story":"R","action":"stop"}$' "for stop"
  assert_eq "" "$(ls -A "$C" | grep '^\.')" "no temp control file left"
  fake_run_end
}
test_hold_resume_stop_usage_and_unwritable() {
  fixture hu
  for bad in "hold" "hold a b" "hold --unit a" "resume" "resume a b" "stop a b" "stop --unit a" "hold a --"; do
    verb $bad; assert_eq 2 "$V_STATUS" "'$bad' is usage, even with no live run"
  done
  fake_run overnight-hu-1 manifest S=running
  verb stop S; assert_eq "stop requested: S stops after its running unit" "$(cat "$V_OUT")" "stop"
  verb stop S; assert_eq 0 "$V_STATUS" "a repeat stop exits 0 (R22)"
  assert_eq "stop requested: S stops after its running unit" "$(cat "$V_OUT")" "and prints the same line"
  if [ "$(id -u)" != 0 ]; then
    rm -rf "$FR_DIR/control"; mkdir "$FR_DIR/control"; chmod 555 "$FR_DIR/control"
    verb hold S; _hu_st="$V_STATUS"; chmod 755 "$FR_DIR/control"
    assert_eq 1 "$_hu_st" "an unwritable control dir refuses hold"
    assert_eq 1 "$(grep -c . "$V_ERR")" "the refusal is one stderr line (R27)"
    assert_contains "$V_ERR" "^studio-overnight: cannot write .*/control/S.hold$" "and names the file"
  fi
  fake_run_end
}
test_hold_minutes_zero() {
  fixture hz; FR_HOLD=0; fake_run overnight-hz-1 manifest S1=running S2="held stop: x until 2026-10-04T05:00:00Z"; unset FR_HOLD
  verb hold S1;   assert_eq 1 "$V_STATUS" "hold with hold_minutes 0"
  assert_eq "studio-overnight: holds are off: hold_minutes 0" "$(cat "$V_ERR")" "the exact line"
  verb resume S2; assert_eq 1 "$V_STATUS" "resume with hold_minutes 0"
  assert_contains "$V_ERR" "holds are off: hold_minutes 0" "named"
  verb say S1 x;  assert_eq 0 "$V_STATUS" "say works"
  verb said S1;   assert_eq 0 "$V_STATUS" "said works"
  verb unsay S1 1; assert_eq 0 "$V_STATUS" "unsay works"
  verb stop S1;   assert_eq 0 "$V_STATUS" "stop <story> works"
  fake_run_end
}
test_single_plan_verbs() {
  fixture spv; fake_run overnight-spv-1 single; C="$FR_DIR/control"
  verb hold -;   assert_eq "hold requested: - holds at its next unit boundary" "$(cat "$V_OUT")" "hold - on the running story"
  verb resume -; assert_eq 1 "$V_STATUS" "resume -: not held"
  verb hold S1;  assert_eq 1 "$V_STATUS" "a story id in a single-plan run"
  mkdir -p "$C"; printf 'held stop: x until 2026-10-04T05:00:00Z\n' > "$C/-.held"
  verb hold -;   assert_eq 1 "$V_STATUS" "control/-.held: already held"
  verb resume -; assert_eq 0 "$V_STATUS" "resume - on a held story"
  assert_file "$C/-.resume" "control/-.resume"
  verb stop -;   assert_eq "stop requested: - stops within one poll" "$(cat "$V_OUT")" "stop - on a held story"
  rm -f "$C/-.held"
  verb stop -;   assert_eq "stop requested: - stops after its running unit" "$(cat "$V_OUT")" "stop - on the running story"
  assert_missing "$P/.studio/overnight.stop" "stop - never writes the run's stop file"
  fake_run_end
}
test_resume_refused_dirty_ledger() {
  fixture rd; fake_run overnight-rd-1 manifest H="held stop: x until 2026-10-04T05:00:00Z"
  printf -- '- 2026-10-03 hand edit\n' >> "$P/.studio/ledger/H.md"
  verb resume H; assert_eq 1 "$V_STATUS" "a dirty start ledger refuses resume"
  assert_contains "$V_ERR" "\.studio/ledger/H\.md" "it names the file"
  assert_missing "$FR_DIR/control/H.resume" "no control file"
  fake_run_end
  fixture rd2; ledger_add "Directive 1: x"; fake_run overnight-rd2-1 single
  mkdir -p "$FR_DIR/control"; printf 'held stop: x until 2026-10-04T05:00:00Z\n' > "$FR_DIR/control/-.held"
  printf -- '- 2026-10-03 hand edit\n' >> "$P/.studio/ledger/spec.md"
  verb resume -; assert_eq 1 "$V_STATUS" "single-plan: a dirty .studio/ledger refuses resume"
  assert_contains "$V_ERR" "\.studio/ledger/spec\.md" "it names the file"
  fake_run_end
}
test_resume_from_feature_worktree() {
  fixture rw; fake_run overnight-rw-1 manifest H="held stop: x until 2026-10-04T05:00:00Z"
  git -C "$P" worktree add -q -b feat-h "$TMP/wt-rw" >/dev/null 2>&1
  printf -- '- 2026-10-03 feature-side edit\n' >> "$TMP/wt-rw/.studio/ledger/H.md"
  verb_in "$TMP/wt-rw" said H; assert_eq 0 "$V_STATUS" "a verb inside a feature worktree finds the run"
  verb_in "$TMP/wt-rw" resume H
  assert_eq 0 "$V_STATUS" "the dirty check reads the run's start checkout, not the cwd"
  assert_file "$FR_DIR/control/H.resume" "the control file is the run's"
  rm -f "$FR_DIR/control/H.resume"
  printf -- '- 2026-10-03 start-side edit\n' >> "$P/.studio/ledger/H.md"
  verb_in "$TMP/wt-rw" resume H; assert_eq 1 "$V_STATUS" "a dirty start ledger refuses, from the worktree too"
  fake_run_end
}
test_verbs_refusals() {
  fixture rf
  verb say - x; assert_eq 1 "$V_STATUS" "no live run: exit 1"
  assert_contains "$V_ERR" "no live run" "named"
  fake_run overnight-rf-1 manifest S1=running S2="landed abc1234" S3="stopped stop: x" S4="skipped S2"
  verb say S9 x; assert_eq 1 "$V_STATUS" "a story not in the run"; assert_contains "$V_ERR" "S9 is not in run overnight-rf-1" "named"
  verb say - x;  assert_eq 1 "$V_STATUS" "- in a manifest run"
  for id in S2 S3 S4; do
    verb said "$id"; assert_eq 1 "$V_STATUS" "$id has ended: exit 1"
    assert_contains "$V_ERR" "story $id has ended" "named"
    assert_eq 1 "$(grep -c . "$V_ERR")" "one line"
  done
  verb said;          assert_eq 2 "$V_STATUS" "said with no story"
  verb unsay S1;      assert_eq 2 "$V_STATUS" "unsay with no id"
  verb said S1 S1 S1; assert_eq 2 "$V_STATUS" "too many words"
  rm -f "$FR_DIR/channel"
  verb said S1; assert_eq 1 "$V_STATUS" "a run without a channel file"
  assert_contains "$V_ERR" "predates the operator channel" "named"
  fake_run_end
  fixture rf2; fake_run overnight-rf2-1 single
  verb say S1 x; assert_eq 1 "$V_STATUS" "a story id in a single-plan run"
  assert_contains "$V_ERR" "single-plan run: its story is -" "named"
  fake_run_end
}
test_verbs_run_pinning() {
  fixture pa; fake_run overnight-pa-1 single; PA="$P"; PA_PID="$FR_PID"
  verb say --run overnight-pa-1 - x; assert_eq 0 "$V_STATUS" "--run naming this project's run"
  verb say - --run overnight-pa-1 -- y; assert_eq 0 "$V_STATUS" "--run anywhere before --"
  verb say --run overnight-pa - x; assert_eq 1 "$V_STATUS" "a prefix is not a match"
  assert_contains "$V_ERR" "run overnight-pa is not live" "named"
  fixture pb; fake_run overnight-pb-1 manifest S1=running; PB="$P"; PB_PID="$FR_PID"
  verb_in "$PA" say --run overnight-pb-1 - x
  assert_eq 1 "$V_STATUS" "inside a project, only that project's run"
  assert_contains "$V_ERR" "run overnight-pb-1 is not live" "never a fallback to another project's run"
  assert_missing "$PB/.studio/reports/overnight-pb-1/inbox" "nothing reached the other run"
  mkdir -p "$TMP/outside"
  verb_in "$TMP/outside" said -; assert_eq 1 "$V_STATUS" "two live runs outside a project and no --run"
  assert_contains "$V_ERR" "overnight-pa-1" "names the first"; assert_contains "$V_ERR" "overnight-pb-1" "and the second"
  verb_in "$TMP/outside" said --run overnight-pb-1 S1; assert_eq 0 "$V_STATUS" "--run picks one"
  assert_eq "(no directives)" "$(cat "$V_OUT")" "from the named run"
  verb_in "$TMP/outside" say --run overnight-zz - x; assert_eq 1 "$V_STATUS" "an unknown run"
  assert_contains "$V_ERR" "run overnight-zz is not live" "named"
  # bare stop with --run
  P="$PA"; verb stop --run overnight-pb-1; assert_eq 1 "$V_STATUS" "stop --run of another project's run"
  assert_missing "$PA/.studio/overnight.stop" "no stop file here"
  assert_missing "$PB/.studio/overnight.stop" "nor there"
  verb_in "$TMP/outside" stop --run overnight-pb-1; assert_eq 0 "$V_STATUS" "stop --run from outside"
  assert_contains "$V_OUT" "^stop requested: the run ends after its running unit (pid $PB_PID)$" "today's line"
  assert_file "$PB/.studio/overnight.stop" "the named run's stop file"
  P="$PB"; fake_run_end "$PB_PID"
  # an ended run is never live
  printf 'root=%s\nstart=%s\nrun=%s\npid=1\nended=x\n' "$PB" "$PB" "$PB/.studio/reports/overnight-pb-1" > "$HOME/.claude-gamedev/runs/last"
  verb_in "$TMP/outside" said --run overnight-pb-1 S1; assert_eq 1 "$V_STATUS" "the last ended run is not live"
  rm -f "$HOME/.claude-gamedev/runs/last"
  P="$PA"; verb stop --run overnight-pa-1; assert_eq 0 "$V_STATUS" "stop --run of this project's run"
  assert_file "$PA/.studio/overnight.stop" "writes its stop file"
  fake_run_end "$PA_PID"
}
test_verbs_per_run_channel_and_stop_run() {
  fixture perrun; FR_SEQ=1; fake_mrun alpha S1=running
  verb say S1 hello
  assert_eq 0 "$V_STATUS" "say finds the per-run run $(cat "$V_ERR")"
  verb stop --run alpha
  assert_file "$P/.studio/runs/alpha/stop" "stop --run writes the run's own flag (D5)"
  assert_missing "$P/.studio/overnight.stop" "never the project-wide one"
  fake_run_end
}
# AC5: a single-plan start refuses while a manifest run holds a per-run lock
# (modelled on test_overnight_lock; the single-plan fixture passes every
# earlier preflight check).
test_overnight_lock_refuses_live_manifest() {
  fixture smani; fake_mrun alpha S1=running
  run_start
  assert_eq 2 "$RS_STATUS" "a single-plan start refuses while a manifest run is live"
  assert_contains "$RS_ERR" "alpha" "names the live run"
  assert_contains "$RS_ERR" "pid $FR_PID" "and its pid"
  assert_eq 0 "$(calls)" "no session"
  assert_missing "$P/.studio/overnight.lock" "no lock left behind"
  fake_run_end
}
test_inbox_lock_stale_broken() {
  fixture lk; fake_run overnight-lk-1 single
  mkdir -p "$FR_DIR/inbox/-/.lock"; touch -t 202001010000 "$FR_DIR/inbox/-/.lock"
  verb say - x
  assert_eq 0 "$V_STATUS" "a stale lock is broken"
  assert_eq 1 "$(cat "$V_OUT")" "and the message written"
  assert_eq "1.msg" "$(ls -A "$FR_DIR/inbox/-")" "no lock and no renamed stale lock left"
  fake_run_end
}
test_inbox_lock_busy() {
  fixture lb; fake_run overnight-lb-1 single
  mkdir -p "$FR_DIR/inbox/-/.lock"
  STUDIO_OVERNIGHT_INBOX_WAIT=2; export STUDIO_OVERNIGHT_INBOX_WAIT
  t0="$(date +%s)"; verb say - x; t1="$(date +%s)"
  unset STUDIO_OVERNIGHT_INBOX_WAIT
  assert_eq 1 "$V_STATUS" "a fresh lock held past the wait: exit 1"
  assert_contains "$V_ERR" "inbox busy" "named"
  assert_eq 1 "$([ $((t1 - t0)) -ge 2 ] && [ $((t1 - t0)) -lt 10 ] && echo 1 || echo 0)" "it waited about STUDIO_OVERNIGHT_INBOX_WAIT seconds"
  assert_missing "$FR_DIR/inbox/-/1.msg" "nothing written"
  assert_eq 1 "$([ -d "$FR_DIR/inbox/-/.lock" ] && echo 1 || echo 0)" "a fresh lock is never broken"
  fake_run_end
}
# a verb killed (INT, TERM) while it holds the inbox lock releases it
test_inbox_lock_released_on_signal() {
  for sig in TERM INT; do
    D="$TMP/lsig-$sig"; mkdir -p "$D"; rm -f "$D/held"
    ( SELF_DIR="$REPO_ROOT/studios/game-dev/bin"; . "$SELF_DIR/overnight-channel.sh"
      CH_IB="$D/inbox"; CH_STORY=-; trap - INT TERM
      chan_lock; : > "$D/held"; sleep 30 & wait ) > /dev/null 2>&1 &
    LP=$!
    wait_for "$D/held"
    assert_file "$D/held" "$sig: the verb took the lock"
    assert_eq 1 "$([ -d "$D/inbox/.lock" ] && echo 1 || echo 0)" "$sig: the lock is held"
    kill -$sig "$LP" 2>/dev/null; wait "$LP" 2>/dev/null
    assert_eq 0 "$([ -d "$D/inbox/.lock" ] && echo 1 || echo 0)" "$sig: the lock is gone after the signal"
  done
}
test_inbox_unlock_after_release_keeps_foreign_lock() {
  D="$TMP/lfor"; rm -rf "$D"; mkdir -p "$D/inbox"
  # a verb that unlocks explicitly, then a concurrent locker is mid-acquire
  # (mkdir done, owner not yet written), then the verb exits (EXIT trap)
  ( SELF_DIR="$REPO_ROOT/studios/game-dev/bin"; . "$SELF_DIR/overnight-channel.sh"
    CH_IB="$D/inbox"; CH_STORY=-
    chan_lock; inbox_unlock "$CH_IB"; mkdir "$D/inbox/.lock"; exit 0 ) > /dev/null 2>&1
  assert_eq 1 "$([ -d "$D/inbox/.lock" ] && echo 1 || echo 0)" "a foreign lock without an owner survives the verb's exit"
  for sg in "INT 130" "TERM 143" "HUP 129"; do
    set -- $sg
    sh -c 'SELF_DIR="$1"; . "$1/overnight-channel.sh"; CH_IB="$2"; CH_STORY=-; chan_lock; kill -$3 $$' x \
      "$REPO_ROOT/studios/game-dev/bin" "$D/in2" "$1" > /dev/null 2>&1
    assert_eq "$2" "$?" "$1 exits $2"
  done
}
test_channel_sourced_only() {
  assert_status 2 "overnight-channel.sh refuses to run on its own" -- sh "$REPO_ROOT/studios/game-dev/bin/overnight-channel.sh"
  assert_eq "overnight-channel.sh: sourced by studio-overnight" \
    "$(sh "$REPO_ROOT/studios/game-dev/bin/overnight-channel.sh" 2>&1)" "and says why"
}

test_overnight_hold_on_feature_stop() {
  fixture hof; holds_on 60
  scenario "$ISO1" "wtledger Stop: need art"
  start_bg
  wait_held 60; assert_file "$R/control/-.held" "a feature-ledger Stop: after isolation holds the story"
  assert_contains "$R/control/-.held" "^held stop: need art until 20[0-9-]*T[0-9:]*Z$" "the held record: why, then the deadline"
  sleep 2; assert_eq 2 "$(calls)" "no session runs while held"
  assert_contains "$R/events.jsonl" '"event":"story_state","story":"-","state":"held","why":"stop: need art","until":"20' "a held story_state event"
  verb status
  assert_contains "$V_OUT" "^held — stop: need art — until [0-9][0-9]:[0-9][0-9] — say / resume / stop -$" "status shows the held line"
  verb stop -; assert_eq "stop requested: - stops within one poll" "$(cat "$V_OUT")" "stop - on the held story"
  bg_end 20 "the run ends within a poll"
  assert_eq 1 "$BG_STATUS" "a stopped run exits 1"
  assert_contains "$R/report.md" "^Ending: stop: need art$" "stop on a held story ends it with its why (AC23)"
  assert_eq "" "$(ls -A "$R/control")" "no control file is left (R25)"
  assert_missing "$P/.studio/overnight.lock" "the lock is released"
  holds_off
}
test_overnight_start_ledger_stop_ends_at_once() {
  holds_on 60
  # R1: inplace means one ledger, before isolation; the two-ledger tie is unreachable for single-plan.
  fixture sls; scenario "stage execute; inplace; task 1/2; ledger Stop: from the start checkout"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: from the start checkout$" "a Stop: in the start ledger after isolation ends at once"
  assert_missing "$(last_run_dir)/control/-.held" "never held"
  fixture sls2; scenario "stage execute; task 1/2; ledger Stop: before isolation"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: before isolation$" "a Stop: before isolation ends at once"
  fixture sls3; scenario "stage execute; inplace; wtledger Stop: both; ledger Stop: both"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: both$" "the same Stop: in both ledgers ends at once (AC18's tie)"
  assert_not_contains "$(last_run_dir)/events.jsonl" '"state":"held"' "no held event"
  holds_off
}
test_overnight_resume_runs_next_unit() {
  fixture rnu; holds_on 60
  scenario "$ISO1" "wtledger Stop: need art" "inbox; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/3; stage idle; task -"
  start_bg; wait_held 60
  # Ruling 7: the held unit left no checkpoint, so its runner note took id 1.
  assert_contains "$(last_run_dir)/inbox/-/1.msg" "^scope: note$" "the held unit's runner note is id 1"
  verb say - "use the bus"; assert_eq 2 "$(cat "$V_OUT")" "say on the held story: id 2"
  verb say - --unit "skip polish"
  verb resume -; assert_eq "resume requested: - resumes within one poll" "$(cat "$V_OUT")" "resume -"
  bg_end 60 "the resumed run finishes"
  assert_eq 0 "$BG_STATUS" "it ends done"
  assert_eq "1 2 3 4 5" "$(unit_col 1)" "unit numbers run on after the hold"
  assert_contains "$CALLS/3.inbox" '^RUNNER NOTE (previous attempt of T2)$' "the next unit got the runner note"
  assert_contains "$CALLS/3.inbox" '^\[2, story\] use the bus$' "and the directive at startup"
  assert_contains "$CALLS/3.inbox" '^\[3, unit\] skip polish$' "and the unit message"
  assert_contains "$R/events.jsonl" '"event":"message_requeued","story":"-","id":2,"unit":"[^"]*-0-3-T2","requeues":1}$' "the unrecorded directive was requeued (AC13)"
  assert_contains "$R/inbox/-/2.msg" "^requeues: 1$" "back in pending with requeues 1"
  assert_missing "$R/inbox/-/1.msg" "a runner note is never requeued"
  assert_missing "$R/inbox/-/3.msg" "a unit message is never requeued"
  assert_contains "$R/report.md" "^## Operator messages left$" "the report lists the messages left (AC14)"
  assert_contains "$R/report.md" "^- 2 (story, requeues 1): use the bus$" "id, scope, requeues, text"
  assert_contains "$R/events.jsonl" '"state":"running"}$' "a running event after the resume"
  holds_off
}
test_overnight_new_stop_holds_again() {
  fixture nsh; holds_on 60
  scenario "$ISO1" "wtledger Stop: need art" "wtledger Stop: still need art"
  start_bg; wait_held 60
  verb resume -
  _i=0; while [ "$(calls)" -lt 3 ] && [ "$_i" -lt 300 ]; do sleep 0.2; _i=$((_i + 1)); done
  wait_held 60
  _j=0; until grep -q 'still need art' "$R/control/-.held" 2>/dev/null || [ "$_j" -ge 300 ]; do sleep 0.2; _j=$((_j + 1)); done
  assert_contains "$R/control/-.held" "^held stop: still need art until " "a new stop after a resume holds again (AC20)"
  verb stop -; bg_end 60 "the run ends"
  assert_contains "$R/report.md" "^Ending: stop: still need art$" "with the new why"
  holds_off
}
test_overnight_hold_deadline() {
  fixture hdl; holds_on 2
  scenario "$ISO1" "wtledger Stop: need art"
  t0="$(date +%s)"; run_start; t1="$(date +%s)"
  assert_eq 1 "$RS_STATUS" "the run ends 1"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art (held 0h0m, no reply)$" "the deadline appends the hold's length (AC24)"
  assert_eq 1 "$([ $((t1 - t0)) -ge 2 ] && echo 1 || echo 0)" "it waited out the deadline"
  assert_eq 2 "$(calls)" "no unit ran while held"
  holds_off
}
# #92: a hold raises one banner at its start and one reminder at 25% left. A logging
# notifier appends its text ($1) to $CALLS/notify.
test_overnight_hold_notifies_once() {
  fixture hnf; holds_on 8
  STUDIO_OVERNIGHT_NOTIFY_CMD='printf "%s\n" "$1" >> "$CALLS/notify"'; export STUDIO_OVERNIGHT_NOTIFY_CMD
  scenario "$ISO1" "wtledger Stop: need art" "sleep 9; inbox; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/3; stage idle; task -"
  start_bg; wait_held 60
  verb resume -; bg_end 90 "the run ends"
  assert_eq 1 "$(wc -l < "$CALLS/notify" | tr -d ' ')" "one banner: the start; a resume before the reminder cancels it"
  assert_contains "$CALLS/notify" "^run held in overnight-[0-9-]*: stop: need art — until [0-9][0-9]:[0-9][0-9]$" "the banner text"
  assert_not_contains "$R/events.jsonl" '"event":"hold_reminder"' "and no reminder event"
  STUDIO_OVERNIGHT_NOTIFY_CMD=': '; holds_off
}
test_overnight_hold_reminder_before_expiry() {
  fixture hrm; holds_on 8
  STUDIO_OVERNIGHT_NOTIFY_CMD='printf "%s\n" "$1" >> "$CALLS/notify"'; export STUDIO_OVERNIGHT_NOTIFY_CMD
  scenario "$ISO1" "wtledger Stop: need art"
  run_start
  assert_eq 2 "$(wc -l < "$CALLS/notify" | tr -d ' ')" "a banner and a reminder"
  assert_eq 1 "$(sed -n 2p "$CALLS/notify" | grep -c '^run still held in overnight-[0-9-]* — stops at [0-9][0-9]:[0-9][0-9] unless resumed: stop: need art$')" "the reminder text"
  E="$(last_run_dir)/events.jsonl"
  assert_eq 1 "$(grep -c '"event":"hold_reminder","story":"-"' "$E")" "one hold_reminder event"
  assert_contains "$E" '"event":"hold_reminder","story":"-","until":"20[0-9-]*T[0-9:]*Z","why":"stop: need art"' "its fields"
  _hr_a="$(grep -n '"event":"hold_reminder"' "$E" | head -n 1 | cut -d: -f1)"
  _hr_b="$(grep -n '"state":"stopped"' "$E" | head -n 1 | cut -d: -f1)"
  assert_eq 1 "$([ -n "$_hr_a" ] && [ -n "$_hr_b" ] && [ "$_hr_a" -lt "$_hr_b" ] && echo 1 || echo 0)" "the reminder comes before the stopped state"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art (held 0h0m, no reply)$" "the ending is unchanged"
  STUDIO_OVERNIGHT_NOTIFY_CMD=': '; holds_off
}
test_overnight_notify_failure_not_fatal() {
  fixture hnx; holds_on 2
  STUDIO_OVERNIGHT_NOTIFY_CMD='exit 1'; export STUDIO_OVERNIGHT_NOTIFY_CMD
  scenario "$ISO1" "wtledger Stop: need art"
  run_start
  assert_eq 1 "$RS_STATUS" "the run ends 1"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art (held 0h0m, no reply)$" "as test_overnight_hold_deadline"
  assert_contains "$TMP/rs.err" "^studio-overnight: notify failed: exit 1$" "the failure is one stderr line"
  STUDIO_OVERNIGHT_NOTIFY_CMD=': '; holds_off
}
test_overnight_notify_hang_capped() {
  fixture hnh; holds_on 2
  STUDIO_OVERNIGHT_NOTIFY_CMD='sleep 30'; STUDIO_OVERNIGHT_NOTIFY_SECONDS=1
  export STUDIO_OVERNIGHT_NOTIFY_CMD STUDIO_OVERNIGHT_NOTIFY_SECONDS
  scenario "$ISO1" "wtledger Stop: need art"
  t0="$(date +%s)"; run_start; t1="$(date +%s)"
  assert_eq 1 "$([ $((t1 - t0)) -lt 30 ] && echo 1 || echo 0)" "the run ends well before the notifier would"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art (held 0h0m, no reply)$" "the same ending"
  assert_contains "$TMP/rs.err" "notify failed: timed out" "the cap is reported"
  STUDIO_OVERNIGHT_NOTIFY_CMD=': '; unset STUDIO_OVERNIGHT_NOTIFY_SECONDS; holds_off
}
test_overnight_notify_seconds_refused() {
  fixture nsr; STUDIO_OVERNIGHT_NOTIFY_SECONDS=x; export STUDIO_OVERNIGHT_NOTIFY_SECONDS
  refuse_case "bad notify cap" "STUDIO_OVERNIGHT_NOTIFY_SECONDS must be a whole number"; unset STUDIO_OVERNIGHT_NOTIFY_SECONDS
}
# D9: the hold wait at its production 5 s poll (the knob unset). The deadline is 3 s,
# so the first poll after it is the one at 5 s; the lower bound holds under any load.
test_overnight_hold_default_poll() {
  fixture hdp; holds_on 3; unset STUDIO_OVERNIGHT_POLL_SECONDS
  scenario "$ISO1" "wtledger Stop: need art"
  t0="$(date +%s)"; run_start; t1="$(date +%s)"
  assert_eq 1 "$RS_STATUS" "the run ends 1"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art (held 0h0m, no reply)$" "the deadline ended the hold"
  assert_eq 1 "$([ $((t1 - t0)) -ge 5 ] && echo 1 || echo 0)" "the run took at least 5 s (a lower bound only: the units before the hold take longer than that)"
  assert_eq 2 "$(calls)" "no unit ran while held"
  holds_off
}
test_overnight_stop_beats_resume() {
  fixture sbr; holds_on 60; STUDIO_OVERNIGHT_POLL_SECONDS=3
  scenario "$ISO1" "wtledger Stop: need art" "wtledger final review done"
  start_bg; wait_held 60; sleep 1
  # Both files land between two polls: the runner is paused while they are written.
  kill -STOP "$RPID"; : > "$R/control/-.stop"; : > "$R/control/-.resume"; kill -CONT "$RPID"
  bg_end 60 "the run ends"
  assert_contains "$R/report.md" "^Ending: stop: need art$" ".stop beats .resume in one poll (AC22)"
  assert_eq 2 "$(calls)" "no unit ran"
  holds_off
}
test_overnight_resume_wins_at_deadline() {
  fixture rwd; holds_on 2; STUDIO_OVERNIGHT_POLL_SECONDS=4
  scenario "$ISO1" "wtledger Stop: need art" "wtledger final review done" \
           "wtledger shipped https://x/pull/7; stage idle; task -"
  start_bg; wait_held 60; sleep 1
  verb resume -
  bg_end 60 "the run ends"
  assert_eq 0 "$BG_STATUS" "a resume seen at the poll after the deadline still resumes (AC22)"
  assert_contains "$R/report.md" "^Ending: done$" "and the run finishes"
  holds_off
}
test_overnight_requeue_then_hold() {
  fixture rth; holds_on 60
  scenario "stage execute; branch feat; task 1/3; wtledger T1 complete a..b; say use the bus" \
           "inbox; task 2/3; wtledger T2 complete b..c" \
           "inbox; task 3/3; wtledger T3 complete c..d"
  start_bg; wait_held 60
  assert_contains "$R/control/-.held" "^held directive 1 not recorded until " "requeued retries + 1 times: the story holds (AC14)"
  assert_eq "progress progress progress" "$(unit_col 7)" "the unit's own outcome is kept in its row"
  verb stop -; bg_end 60 "the run ends"
  assert_contains "$R/report.md" "^Ending: directive 1 not recorded$" "stop ends it with that why"
  assert_contains "$R/report.md" "^- 1 (story, requeues 2): use the bus$" "the message is listed"
  holds_off
}
test_overnight_recorded_directive_stays_delivered() {
  fixture rds
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; say use the bus" \
           "inbox; wtledger Directive 1: use the bus; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/4; stage idle; task -"
  run_start
  assert_eq 0 "$RS_STATUS" "done"
  R="$(last_run_dir)"
  assert_eq 1 "$(ls "$R"/inbox/-/delivered/*/1.msg 2>/dev/null | wc -l | tr -d ' ')" "a recorded directive stays delivered"
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "and is not requeued"
  assert_not_contains "$R/report.md" "Operator messages left" "nothing left"
}
test_overnight_requeue_id_prefix() {
  fixture rip
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; say one" \
           "inbox; wtledger Directive 10: not one; task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/8; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_contains "$R/events.jsonl" '"event":"message_requeued","story":"-","id":1,' "Directive 10: does not record message 1"
  assert_contains "$R/report.md" "^- 1 (story, requeues 1): one$" "message 1 is left"
}
test_overnight_requeue_done_no_hold() {
  fixture rdn '{"overnight": {"retries": 0}}'; holds_on 60
  scenario "stage execute; branch feat; task 1/1; wtledger T1 complete a..b; say use the bus" \
           "inbox; wtledger final review done; wtledger shipped https://x/pull/5; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_eq 0 "$RS_STATUS" "a unit that ships is done, whatever it left unrecorded (AC14)"
  assert_contains "$R/report.md" "^Ending: done$" "done"
  assert_not_contains "$R/events.jsonl" '"state":"held"' "never held"
  assert_contains "$R/report.md" "^- 1 (story, requeues 1): use the bus$" "the message is listed"
  holds_off
}
# a hand-edited `requeues:` header ("1x", "08") counts as 0: the runner lives
test_overnight_requeue_corrupt_header() {
  for bad in 1x 08; do
    want=1; [ "$bad" != 08 ] || want=9   # 08 is decimal 8: requeued to 9
    fixture rch$bad '{"overnight": {"retries": 0}}'; holds_on 60
    scenario "stage execute; branch feat; task 1/1; wtledger T1 complete a..b; say use the bus" \
             "inbox; corruptrq $bad; wtledger final review done; wtledger shipped https://x/pull/5; stage idle; task -"
    run_start; R="$(last_run_dir)"
    assert_eq 0 "$RS_STATUS" "requeues: $bad does not kill the runner"
    assert_contains "$R/report.md" "^Ending: done$" "$bad: done"
    assert_contains "$R/events.jsonl" '"event":"message_requeued".*"requeues":'"$want" "$bad: counted as $((want - 1)), requeued to $want"
    holds_off
  done
}
test_overnight_prestop_and_limit_end_at_once() {
  holds_on 60
  fixture pli '{"overnight": {"retries": 0}}'
  scenario "stage execute; task 1/2; ledger T1 complete a..b; say x" \
           "inbox; task 2/2; ledger T2 complete b..c" "ledger final review done" \
           "ledger shipped https://x/pull/6; stage idle; task -"
  run_start
  assert_eq 0 "$RS_STATUS" "before isolation the limit never holds; the story goes on (R6)"
  assert_contains "$(last_run_dir)/events.jsonl" '"event":"message_requeued"' "the message was still requeued"
  # R1: inplace means one ledger, before isolation; the two-ledger tie is unreachable for single-plan.
  fixture pl2 '{"overnight": {"retries": 0}}'
  scenario "stage execute; inplace; task 1/2; wtledger T1 complete a..b; say x" \
           "inbox; ledger Stop: start side"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: start side$" "a start-ledger Stop: in the same unit as the limit ends at once (AC18)"
  assert_missing "$(last_run_dir)/control/-.held" "never held"
  holds_off
}
test_overnight_stop_story_running() {
  fixture ssr
  scenario "stage execute; task 1/3; stopop" "task 2/3"
  run_start
  assert_eq 1 "$(calls)" "stop - on the running story ends it after its unit"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stopped by operator$" "stopped by operator (AC23)"
  assert_eq "" "$(ls -A "$(last_run_dir)/control" 2>/dev/null)" "no control file left"
  assert_contains "$(last_run_dir)/events.jsonl" '"event":"story_state".*"state":"stopped","why":"by operator"' "the story_state why is by operator, as in lanes (R5)"
  assert_not_contains "$(last_run_dir)/events.jsonl" '"why":"stopped by operator"' "never the doubled form"
}
test_overnight_hold_story_running() {
  fixture hsr; holds_on 60
  scenario "$ISO1; holdop" "wtledger final review done" "wtledger shipped https://x/pull/9; stage idle; task -"
  start_bg; wait_held 60
  assert_contains "$R/control/-.held" "^held held by operator until " "hold - holds at the next unit boundary"
  assert_eq 1 "$(calls)" "before the next unit"
  verb resume -; bg_end 60 "the run goes on"
  assert_eq 0 "$BG_STATUS" "and finishes"
  assert_eq 3 "$(calls)" "the remaining units ran"
  holds_off
}
test_overnight_hold_last_unit_done_finishes() {
  fixture hld; holds_on 60
  scenario "stage execute; task 1/1; ledger T1 complete a..b" "ledger final review done" \
           "holdop; ledger shipped https://x/pull/6; stage idle; task -"
  run_start
  assert_eq 0 "$RS_STATUS" "a hold sent during the last unit: the run still finishes done"
  assert_not_contains "$(last_run_dir)/events.jsonl" '"state":"held"' "never held"
  assert_eq "" "$(ls -A "$(last_run_dir)/control" 2>/dev/null)" "the .hold is cleared"
  holds_off
}
test_overnight_run_stop_while_held() {
  fixture rsh; holds_on 60
  scenario "$ISO1" "wtledger Stop: need art"
  start_bg; wait_held 60
  verb stop; assert_contains "$V_OUT" "^stop requested: the run ends after its running unit" "bare stop, as today"
  bg_end 60 "the run ends"
  assert_contains "$R/report.md" "^Ending: stopped by user (was held: stop: need art)$" "the halt's reason, then the hold's (AC25)"
  holds_off
}
test_overnight_hold_minutes_zero_ends_at_once() {
  fixture hmz
  scenario "$ISO1; holdop" "wtledger Stop: need art"
  run_start
  assert_eq 2 "$(calls)" "hold_minutes 0: a hold is refused, nothing waits"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art$" "a feature Stop: ends at once, as today (AC26)"
  assert_missing "$(last_run_dir)/control/-.held" "never held"
}
test_overnight_requeue_minimal_path() {
  fixture rmp; make_minbin
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; say use the bus" \
           "inbox; task 2/2; wtledger T2 complete b..c" "wtledger final review done" \
           "wtledger shipped https://x/pull/2; stage idle; task -"
  RS_STATUS=0
  ( cd "$P" && PATH="$TMP/minbin" sh "$RUNNER" start ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  assert_eq 0 "$RS_STATUS" "the channel works under the minimal PATH"
  assert_not_contains "$TMP/rs.err" "not found" "no missing command"
  assert_contains "$CALLS/2.inbox" '^\[1, story\] use the bus$' "say, the hook and the claim ran"
  assert_contains "$(last_run_dir)/events.jsonl" '"event":"message_requeued"' "and the requeue check"
  assert_contains "$(last_run_dir)/report.md" "^- 1 (story, requeues 1): use the bus$" "and the report"
}
# #116 review fix: a message a subagent claimed but the main session never saw (the
# unit ended first) goes back to pending as it was: the relay does not count as a
# requeue, and its marker goes.
test_overnight_subagent_claim_not_a_requeue() {
  fixture sanr
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; say use the bus; subinbox" \
           "inbox; task 2/2; wtledger T2 complete b..c" "wtledger final review done" \
           "wtledger shipped https://x/pull/2; stage idle; task -"
  run_start; R="$(last_run_dir)"
  assert_contains "$CALLS/1.subinbox" 'delivered to you as a subagent' "the subagent claimed the message"
  assert_contains "$CALLS/2.inbox" '^\[1, story\] use the bus$' "it went back to pending and reached the next unit's main session"
  assert_eq '"requeues":0' "$(grep '"event":"message_requeued"' "$R/events.jsonl" | head -n 1 | grep -o '"requeues":[0-9]*')" "the first return to pending kept requeues 0"
  assert_contains "$R/report.md" "^- 1 (story, requeues 1): use the bus$" "only the main session's miss counts"
  assert_eq 0 "$(find "$R/inbox" -path '*/relay/*' -type f 2>/dev/null | wc -l | tr -d ' ')" "no relay marker is left"
}
test_overnight_orphaned_holds_after_isolation() {
  fixture oho; holds_on 2
  scenario "$ISO1" "cost 1" "cost 1; orphan"
  run_start; R="$(last_run_dir)"
  assert_eq 3 "$(calls)" "the orphaned no-progress ending comes after the retry"
  assert_contains "$R/events.jsonl" '"state":"held","why":"no progress on T2 (orphaned: ' "an orphaned no-progress ending holds after isolation, like any no-progress ending"
  assert_contains "$R/report.md" "^Ending: no progress on T2 (orphaned: .*) (held 0h0m, no reply)$" "the deadline then ends it with the cause kept"
  fixture oho2; holds_on 2
  scenario "stage execute; task 1/2" "cost 1" "cost 1; orphan"
  run_start; R="$(last_run_dir)"
  assert_contains "$R/report.md" "^Ending: no progress on T2 (orphaned: .*)$" "before isolation it ends at once"
  assert_not_contains "$R/events.jsonl" '"state":"held"' "never held"
  holds_off
}

test_overnight_stop_held_by_operator() {
  fixture sho; holds_on 60
  scenario "$ISO1; holdop" "wtledger final review done"
  start_bg; wait_held 60
  assert_contains "$R/control/-.held" "^held held by operator until " "held by the operator"
  verb stop -; bg_end 20 "the run ends within a poll"
  assert_contains "$R/report.md" "^Ending: stopped by operator$" "a stop on an operator-held story is stopped by operator (R5)"
  assert_eq 1 "$(calls)" "no unit ran"
  holds_off
}
test_overnight_stop_pending_never_holds() {
  fixture spn; holds_on 60
  scenario "$ISO1; wtledger Stop: need art; stopop" "wtledger final review done"
  run_start; R="$(last_run_dir)"
  assert_contains "$R/report.md" "^Ending: stopped by operator$" "a stop sent during the unit that ends holdable ends the story (R5)"
  assert_not_contains "$R/events.jsonl" '"state":"held"' "no held event for a hold that never waited"
  assert_missing "$R/control/-.held" "no held record"
  assert_eq 1 "$(calls)" "no unit ran"
  holds_off
}
test_overnight_sighup_while_held() {
  fixture shh; holds_on 60
  scenario "$ISO1" "wtledger Stop: need art"
  start_bg; wait_held 60
  kill -HUP "$RPID"; bg_status
  assert_eq 1 "$BG_STATUS" "a closed terminal exits 1"
  assert_contains "$R/report.md" "^Ending: stop: terminal closed (SIGHUP) (was held: stop: need art)$" "the closed terminal keeps the hold's why (AC25)"
  assert_eq "" "$(ls -A "$R/control" 2>/dev/null)" "no held record is left once a report is written (R25)"
  holds_off
}
# retire_case NAME LEDGERED — a ledgered Directive 1 is retired by `unsay 1`
# in unit 1; unit 2 gets the retire message and records it when LEDGERED=1.
retire_case() {
  fixture "$1"; ledger_add "Directive 1: use the bus"
  if [ "$2" = 1 ]; then _rc_rec="wtledger Directive 1 retired; "; else _rc_rec=""; fi
  scenario "$ISO1; unsay 1" "inbox; ${_rc_rec}task 2/2; wtledger T2 complete b..c" \
           "wtledger final review done" "wtledger shipped https://x/pull/11; stage idle; task -"
  run_start; R="$(last_run_dir)"
}
test_overnight_requeue_retire() {
  retire_case rtr1 1
  assert_not_contains "$R/events.jsonl" '"event":"message_requeued"' "a recorded retire is not requeued"
  assert_not_contains "$R/report.md" "Operator messages left" "nothing left"
  retire_case rtr2 0
  assert_contains "$R/events.jsonl" '"event":"message_requeued","story":"-","id":2,' "an unrecorded retire is requeued"
  assert_contains "$R/report.md" "^- 2 (retire, requeues 1): " "and left, as a retire message"
}


# ---- #91 Gap 2b: origin_check — work not on origin is not progress ----
# PUSH_WHY — the origin-check ending's text after `stop: ` for feat (BRE).
PUSH_WHY='push not on origin — feat [0-9a-f]\{7\} vs origin [0-9a-f]\{7\}'
test_overnight_origin_check_holds_unpushed() {
  fixture ocu; holds_on 60
  scenario "$ISO1; unpushed"
  start_bg
  wait_held 60; assert_file "$R/control/-.held" "a unit whose head is not on origin holds the isolated story"
  assert_contains "$R/control/-.held" "^held stop: $PUSH_WHY until " "the held record names the branch, the local head and origin's"
  assert_eq stop "$(unit_col 7)" "unit 1's outcome is stop"
  assert_eq 1 "$(calls)" "no other unit runs"
  assert_not_contains "$R/units.tsv" "	progress	" "the unit is not counted as progress"
  verb stop -; bg_end 20 "the run ends within a poll"
  assert_contains "$R/report.md" "^Ending: stop: $PUSH_WHY$" "the stop keeps the why"
  holds_off
}
test_overnight_origin_check_ends_without_holds() {
  fixture oce; scenario "$ISO1; unpushed"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: push not on origin — feat " "holds off: the run ends with the origin check's stop"
  assert_eq 1 "$(calls)" "one unit"
  assert_eq stop "$(unit_col 7)" "its outcome is stop"
}
test_overnight_origin_check_resume_after_push() {
  fixture ocr; holds_on 60
  scenario "$ISO1; unpushed" "task 2/2; wtledger T2 complete c..d" \
           "wtledger final review done" "wtledger shipped https://x/pull/3; stage idle; task -"
  start_bg; wait_held 60
  git -C "$TMP_WT/wt-feat" push -q origin feat
  verb resume -
  bg_end 60 "the resumed run finishes"
  assert_eq 0 "$BG_STATUS" "it ends done"
  assert_eq "stop progress progress done" "$(unit_col 7)" "once the operator pushed, the next unit runs and is progress"
  assert_eq 1 "$(grep -c '"state":"held"' "$R/events.jsonl")" "held once: the check does not hold the story again"
  holds_off
}
test_overnight_origin_check_skips_default_branch() {
  fixture ocm; scenario "stage execute; onmain; task 1/2" "task 2/2"; run_start
  assert_eq main "$(git -C "$P" symbolic-ref --short HEAD)" "the stub worked in place on main"
  assert_eq onmain "$(git -C "$P" log -1 --format=%s)" "with a commit origin does not have"
  assert_eq "progress progress" "$(unit_col 7 | cut -d' ' -f1-2)" "the default branch in place is never checked (§7 step 4)"
}
test_overnight_origin_check_single_branch_clone() {
  fixture ocsb
  ( cd "$P" && git config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main' )
  scenario "$ISO1" "task 2/2"; run_start
  assert_eq "progress progress" "$(unit_col 7 | cut -d' ' -f1-2)" "a single-branch clone: a pushed isolating unit is progress (fetch names its ref)"
  assert_not_contains "$(last_run_dir)/report.md" "push not on origin" "no false hold"
}
test_overnight_origin_check_noprog_not_checked() {
  fixture ocn; scenario "$ISO1" "unpushed" "pushwt; task 2/2"; run_start
  assert_eq "progress noprog progress" "$(unit_col 7 | cut -d' ' -f1-3)" "an unpushed commit with no progress is a retry, not a stop; the pushed unit is progress"
  assert_not_contains "$(last_run_dir)/report.md" "push not on origin" "the check never ran on the no-progress unit"
}

# ---- #39 T10: run selection for status, watch, stop and the channel ----
test_status_two_runs_blocks_oldest_first() {
  fixture s2r; FR_SEQ=2; fake_mrun beta S2=running; _pb="$FR_PID"; FR_SEQ=1; fake_mrun alpha S1=running
  verb status
  assert_eq 0 "$V_STATUS" "status with two live runs exits 0"
  _a="$(grep -n '^== alpha (manifest, pid ' "$V_OUT" | cut -d: -f1)"; _b="$(grep -n '^== beta (manifest, pid ' "$V_OUT" | cut -d: -f1)"
  if [ -n "$_a" ] && [ -n "$_b" ] && [ "$_a" -lt "$_b" ]; then _pass "alpha's block comes before beta's"; else _fail "block order: alpha=$_a beta=$_b"; fi
  fake_run_end "$FR_PID"; fake_run_end "$_pb"
}
test_status_run_not_live() {
  fixture snl; FR_SEQ=1; fake_mrun alpha S1=running
  verb status --run ghost
  assert_eq 1 "$V_STATUS" "status --run of a run that is not live exits 1"
  assert_contains "$V_OUT" "no live run ghost" "and says so"
  verb status --run alpha
  assert_contains "$V_OUT" "run:" "status --run alpha prints alpha's run line"
  if grep -q '^== ' "$V_OUT"; then _fail "a single selected run has no == header"; else _pass "a single selected run has no == header"; fi
  fake_run_end
}
test_status_registry_root_once() {
  fixture srr; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running
  mkdir -p "$TMP/outside"
  verb_in "$TMP/outside" status
  assert_eq 3 "$V_STATUS" "outside a project, live runs elsewhere exit 3"
  assert_eq 1 "$(grep -c "^== .* — $P\$" "$V_OUT")" "the root's header prints once"
  assert_contains "$V_OUT" "^== .*alpha.* — $P\$" "the header names alpha"
  assert_contains "$V_OUT" "^== .*beta.* — $P\$" "and beta"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_watch_run_selects() {
  fixture wrs; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running
  STUDIO_OVERNIGHT_WATCH_COUNT=1; export STUDIO_OVERNIGHT_WATCH_COUNT
  verb watch --run beta 1
  assert_eq 0 "$V_STATUS" "watch --run exits 0"
  assert_contains "$V_OUT" "S2" "beta's story is shown"
  if grep -q 'S1' "$V_OUT"; then _fail "alpha's story is not shown"; else _pass "alpha's story is not shown"; fi
  verb watch --run beta
  assert_eq 0 "$V_STATUS" "watch --run with the default seconds"
  unset STUDIO_OVERNIGHT_WATCH_COUNT
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_stop_two_runs_refuses() {
  fixture s2x; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running
  verb stop
  assert_eq 1 "$V_STATUS" "bare stop with two live runs exits 1"
  assert_contains "$V_OUT" "2 runs are live — nothing stopped:" "says nothing was stopped"
  assert_contains "$V_OUT" "  alpha  " "lists alpha"
  assert_contains "$V_OUT" "  beta  " "lists beta"
  assert_contains "$V_OUT" "stop --run <slug>" "names stop --run"
  assert_contains "$V_OUT" "stop --all" "names stop --all"
  assert_missing "$P/.studio/runs/alpha/stop" "no flag for alpha"
  assert_missing "$P/.studio/runs/beta/stop" "no flag for beta"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_stop_run_writes_own_flag() {
  fixture srf; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; _ad="$FR_DIR"; FR_SEQ=2; fake_mrun beta S2=running
  verb stop --run beta
  assert_eq 0 "$V_STATUS" "stop --run beta"
  assert_file "$P/.studio/runs/beta/stop" "beta's flag"
  assert_missing "$P/.studio/runs/alpha/stop" "not alpha's"
  verb stop --run "$(basename "$_ad")"
  assert_eq 0 "$V_STATUS" "stop --run <run dir basename>"
  assert_file "$P/.studio/runs/alpha/stop" "alpha's flag"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
  fixture srs; fake_run overnight-srs-1 single
  verb stop --run overnight-srs-1
  assert_eq 0 "$V_STATUS" "stop --run of a single-plan run"
  assert_file "$P/.studio/overnight.stop" "writes the project-wide flag"
  fake_run_end
}
test_stop_all_writes_each_flag() {
  fixture sal; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running; _pb="$FR_PID"
  verb stop --all
  assert_eq 0 "$V_STATUS" "stop --all"
  assert_file "$P/.studio/runs/alpha/stop" "alpha's flag"
  assert_file "$P/.studio/runs/beta/stop" "beta's flag"
  assert_contains "$V_OUT" "stop requested: alpha (pid $_pa)" "one line for alpha"
  assert_contains "$V_OUT" "stop requested: beta (pid $_pb)" "one line for beta"
  rm -f "$P"/.studio/runs/*/stop
  fake_run_end "$_pb"
  verb stop --all
  assert_file "$P/.studio/runs/alpha/stop" "alpha still stopped"
  assert_missing "$P/.studio/runs/beta/stop" "an ended run is skipped"
  fake_run_end "$_pa"
}
# #39 AC10, D15: with a manifest run live, status prints `sessions: <live>/<cap>`
# first: the live slots under <root>/.studio/sessions (an owner whose lane is
# live) and the cap from <root>/.studio/config.json. `status --run` has none.
test_status_sessions_line_first() {
  fixture ssl '{"overnight": {"max_sessions": 3}}'; fake_mrun alpha S1=running
  mkdir -p "$P/.studio/sessions/1"
  printf 'lane=%s\nsession=\nrun=%s\nunit=x\n' "$FR_PID" "$FR_DIR" > "$P/.studio/sessions/1/owner"
  verb status
  assert_eq 0 "$V_STATUS" "status with a manifest run live"
  assert_eq "sessions: 1/3" "$(sed -n 1p "$V_OUT")" "line 1 is the sessions line (#39 AC10)"
  verb status --run alpha
  assert_not_contains "$V_OUT" "^sessions: " "status --run prints no sessions line (D15)"
  fake_run_end
}
test_stop_story_unchanged() {
  fixture ssu; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running
  verb stop S1
  assert_eq 0 "$V_STATUS" "stop S1 with two runs live $(cat "$V_ERR")"
  assert_file "$P/.studio/reports/overnight-alpha-20261004-210000/control/S1.stop" "alpha's story control file"
  assert_missing "$P/.studio/runs/alpha/stop" "no run flag"
  assert_missing "$P/.studio/runs/beta/stop" "none for beta"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_verbs_channel_resolution_by_story() {
  fixture vcs; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running; _bd="$FR_DIR"
  verb say S2 hello; assert_eq 0 "$V_STATUS" "say S2 $(cat "$V_ERR")"
  assert_file "$_bd/inbox/S2/1.msg" "say S2 reaches beta"
  verb said S2; assert_eq 0 "$V_STATUS" "said S2"
  assert_contains "$V_OUT" "1" "said S2 lists beta's directive"
  verb hold S2; assert_eq 0 "$V_STATUS" "hold S2 $(cat "$V_ERR")"
  assert_file "$_bd/control/S2.hold" "hold on beta"
  printf "held\n" > "$_bd/stories/S2"
  verb resume S2; assert_eq 0 "$V_STATUS" "resume S2 $(cat "$V_ERR")"
  assert_file "$_bd/control/S2.resume" "resume on beta"
  verb unsay S2 1; assert_eq 0 "$V_STATUS" "unsay S2 1 $(cat "$V_ERR")"
  assert_missing "$_bd/inbox/S2/1.msg" "unsay on beta"
  verb stop S2; assert_eq 0 "$V_STATUS" "stop S2"
  assert_file "$_bd/control/S2.stop" "stop on beta"
  assert_missing "$P/.studio/reports/overnight-alpha-20261004-210000/inbox/S2" "nothing for alpha"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_verbs_channel_run_flag_slug_or_basename() {
  fixture vcr; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running; _bd="$FR_DIR"
  verb say --run beta S2 x; assert_eq 0 "$V_STATUS" "say --run <slug> $(cat "$V_ERR")"
  verb say --run "$(basename "$_bd")" S2 y; assert_eq 0 "$V_STATUS" "say --run <basename>"
  assert_file "$_bd/inbox/S2/2.msg" "both reached beta"
  verb say --run alpha S2 z; assert_eq 1 "$V_STATUS" "--run alpha S2 refuses"
  assert_contains "$V_ERR" "S2 is not in run" "with today's text"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_verbs_channel_no_run_lists_story() {
  fixture vcn; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S2=running
  verb say S9 x
  assert_eq 1 "$V_STATUS" "no run lists S9"
  assert_contains "$V_ERR" "no live run lists S9" "says so"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
  verb say S9 x
  assert_eq 1 "$V_STATUS" "no run at all"
  assert_contains "$V_ERR" "no live run in $P" "keeps today's text"
}
test_verbs_channel_start_dir_from_lock() {
  fixture vcd; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"
  mkdir -p "$P/wt"; sed -i.bak "s|^start=.*|start=$P/wt|" "$FR_LOCK"; rm -f "$FR_LOCK.bak"
  # resume's dirty check runs in the start dir: a held story, a ledger changed there
  printf 'held\n' > "$FR_DIR/stories/S1"
  ( cd "$P/wt" && g=g; command "${g}it" init -q && mkdir -p .studio/ledger && printf 'x\n' > .studio/ledger/S1.md ) >/dev/null 2>&1
  verb resume S1
  assert_eq 1 "$V_STATUS" "resume is refused"
  assert_contains "$V_ERR" "uncommitted changes in $P/wt" "the dirty check ran in the lock's start dir"
  fake_run_end "$_pa"
}
test_verbs_channel_ambiguous_story_refused() {
  fixture vca; FR_SEQ=1; fake_mrun alpha S1=running; _pa="$FR_PID"; FR_SEQ=2; fake_mrun beta S1=running
  verb say S1 x
  assert_eq 1 "$V_STATUS" "S1 is in two live runs"
  assert_contains "$V_ERR" "S1 is in 2 live runs (alpha, beta)" "names both runs"
  assert_contains "$V_ERR" "--run" "points at --run"
  verb say --run beta S1 y; assert_eq 0 "$V_STATUS" "--run picks one"
  fake_run_end "$FR_PID"; fake_run_end "$_pa"
}
test_help_names_concurrent_runs() {
  out="$(sh "$RUNNER" --help 2>&1)"; printf '%s\n' "$out" > "$TMP/help.txt"
  for w in "status \[--run <slug>\]" "watch \[--run <slug>\]" "stop --run" "stop --all" "max_sessions" 'install or pull omega-ai only when `studio-overnight status` shows no live run' "applies to watch only"; do
    assert_contains "$TMP/help.txt" "$w" "help names $w"
  done
}
# ---- #42: the single-plan runner follows its story (AC38, AC39) ----
# wait_task DIR TASK — up to 60 s for DIR's own pointer to read `task: TASK`.
wait_task() {
  _wt_i=0
  while ! grep -qx "task: $2" "$1/.studio/STATE.md" 2>/dev/null && [ "$_wt_i" -lt 300 ]; do sleep 0.2; _wt_i=$((_wt_i + 1)); done
}
test_single_plan_follows_story_after_unit_1() {
  fixture fol
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b" \
           "task 2/2; wtledger T2 complete b..c" "wtledger final review done" \
           "wtledger shipped https://x/pull/1; stage idle; task -"
  run_start
  WE="$(cd "$TMP_WT/wt-feat" && pwd -P)"
  assert_eq "$P" "$(cat "$CALLS/1.pwd")" "unit 1 starts in START_DIR"
  assert_eq "$WE" "$(cat "$CALLS/2.pwd")" "unit 2 starts in the story's worktree"
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "the run ends done"
  assert_eq idle "$(cd "$P" && sh "$STATE_BIN" get stage)" "P is idle after the hand-off"
  assert_contains "$CALLS/1.lock" "^spec=docs/spec.md$" "the lock persists the run's spec"
  assert_contains "$HOME/.claude-gamedev/runs/last" "^spec=docs/spec.md$" "and so does the registry entry"
}
test_single_plan_rerun_after_stop_before_handoff() {
  fixture rrs
  scenario "stage execute; stopbeforec" \
           "wtcheck; branch feat; task 1/2; wtledger T1 complete a..b" \
           "task 2/2; wtledger T2 complete b..c; wtledger final review done" \
           "wtledger shipped https://x/pull/1; stage idle; task -"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: stopped before isolation$" "unit 1 stops before (c)"
  ( cd "$P" && git add .studio/ledger && git -c user.name=t -c user.email=t@t commit -qm stop ) >/dev/null 2>&1
  run_start
  assert_eq 1 "$(cat "$CALLS/2.wt")" "the re-run's worktree exits 1 (no feature branch recorded)"
  assert_eq "$(cd "$TMP_WT/wt-feat" && pwd -P)" "$(cat "$CALLS/3.pwd")" "unit 2 of the re-run runs in the story worktree"
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "and it finishes"
}
# I1: a pre-#42 layout (P at execute, branch feat recorded, a live pointer-less
# worktree on feat): snapshot's ledger read adopts the story into the worktree,
# and the run follows it instead of stopping on P's now-idle stage. Its earlier
# units pushed feat, as a real story's do (#91: the runner checks origin).
test_single_plan_follows_adopted_legacy_story() {
  fixture ald
  ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 1/2 \
      && sh "$STATE_BIN" set branch feat && git worktree add -q "$TMP_WT/wt-feat" -b feat \
      && git push -q -u origin feat ) >/dev/null 2>&1
  scenario "task 2/2; wtledger T2 complete b..c; wtledger final review done" \
           "wtledger shipped https://x/pull/1; stage idle; task -"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "a legacy pre-run layout finishes done"
  assert_not_contains "$(last_run_dir)/report.md" "unexpected stage idle" "no stale-stage stop"
  assert_eq 2 "$(calls)" "both units ran"
}
# I1 (M2): the stub's legacybranch inside unit 1 (the pre-#42 (c)) does not stop the run.
test_single_plan_legacybranch_in_unit_follows() {
  fixture alb
  scenario "legacybranch feat; task 2/2" \
           "wtledger T2 complete b..c; wtledger final review done" \
           "wtledger shipped https://x/pull/1; stage idle; task -"
  ( cd "$P" && sh "$STATE_BIN" set stage execute && sh "$STATE_BIN" set task 1/2 ) >/dev/null 2>&1
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "legacybranch in unit 1 finishes done"
  assert_not_contains "$(last_run_dir)/report.md" "unexpected stage idle" "no stale-stage stop after unit 1"
}
test_single_plan_story_not_found_stops() {
  fixture snf
  scenario "stage execute; branch feat; task 1/2; wtledger T1 complete a..b; rmwt feat"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: story docs/spec.md not found$" "a removed story worktree stops the run"
  assert_eq 1 "$(calls)" "no unit runs once the story is gone"
}
test_single_plan_resume_line_names_story_worktree() {
  fixture rln
  scenario "$ISO1" "wtledger Stop: need art"
  run_start
  WE="$(cd "$TMP_WT/wt-feat" && pwd -P)"
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: need art$" "the story's Stop: ends the run"
  assert_eq "cd '$WE' && '$RUNNER' start" "$(tail -n 1 "$(last_run_dir)/report.md")" "the Resume line changes into the story's worktree"
}
test_single_plan_ambiguous_story_stops() {
  fixture amb
  scenario "$ISO1; dupstory dup" "task 2/2"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: ambiguous story docs/spec.md$" "two checkouts holding the spec stop the run, never a guess"
  assert_eq 1 "$(calls)" "no unit runs in either"
}
test_single_plan_preflight_names_story() {
  fixture pns
  scenario "$ISO1" "wtledger Stop: need art"
  run_start
  WE="$(cd "$TMP_WT/wt-feat" && pwd -P)"
  run_start
  assert_eq 2 "$RS_STATUS" "a start from the idle main checkout is refused"
  assert_contains "$RS_ERR" "no spec or plan set (studio-state get spec, get plan) — the story is in $WE$" "the refusal names where the story is"
  assert_eq 2 "$(calls)" "no unit ran"
}
test_single_plan_from_story_worktree() {
  fixture fsw
  ( cd "$P" && sh "$STATE_BIN" reset --keep-ledger ) >/dev/null 2>&1
  git -C "$P" worktree add -q "$TMP_WT/wa" -b wa >/dev/null 2>&1
  WA="$(cd "$TMP_WT/wa" && pwd -P)"
  ( cd "$WA" && sh "$STATE_BIN" set stage plan && sh "$STATE_BIN" set spec docs/spec.md \
      && sh "$STATE_BIN" set plan docs/plan.md ) >/dev/null 2>&1
  assert_eq plan "$(cd "$WA" && sh "$STATE_BIN" get stage)" "WA's own pointer is at plan"
  _ck="$(cksum < "$P/.studio/STATE.md")"
  scenario "stage execute; task 1/1; ledger T1 complete a..b" "ledger final review done" \
           "ledger shipped https://x/pull/1; stage idle; task -"
  RS_STATUS=0
  ( cd "$WA" && sh "$RUNNER" start ) > "$TMP/rs.out" 2> "$TMP/rs.err" || RS_STATUS=$?
  assert_eq 0 "$RS_STATUS" "a single-plan run from a story worktree runs to done (AC39)"
  assert_eq "$_ck" "$(cksum < "$P/.studio/STATE.md")" "the main pointer stays byte-identical"
  assert_eq "$WA" "$(cat "$CALLS/1.pwd")" "unit 1 runs in WA"
  assert_eq "$WA" "$(cat "$CALLS/2.pwd")" "and so does unit 2"
}
test_single_plan_in_place_keeps_main_pointer() {
  fixture ipk
  scenario "stage execute; inplace; task 1/2; ledger T1 complete a..b" "task 2/2; ledger T2 complete b..c" \
           "ledger final review done" "ledger shipped https://x/pull/1; stage idle; task -"
  run_start
  assert_eq 0 "$RS_STATUS" "an in-place story runs to done"
  assert_eq "$P" "$(cat "$CALLS/2.pwd")" "unit 2 starts in P"
  assert_eq feat "$(cd "$P" && sh "$STATE_BIN" get branch)" "the main pointer records P's branch"
  assert_not_contains "$P/.studio/STATE.md" "handed" "no hand-off ran"
}
test_channel_ledger_follows_story() {
  fixture clf; holds_on 60
  scenario "$ISO1; wtledger Directive 7: keep the bus" "wtledger Stop: need art"
  start_bg; wait_held 60
  # A second worktree story at execute: worktree's candidate list from P has two.
  ( git -C "$P" worktree add -q "$TMP_WT/wt-oth" -b oth && cd "$TMP_WT/wt-oth" \
      && sh "$STATE_BIN" set spec docs/other.md && sh "$STATE_BIN" set stage execute ) >/dev/null 2>&1
  verb said -
  assert_contains "$V_OUT" "^7  active  keep the bus$" "said reads the ledger where the story's pointer is"
  verb say - x
  assert_eq 0 "$V_STATUS" "say - succeeds during the hold"
  # 8 went to the held unit's runner note (ruling 7), which counted them too.
  assert_eq 9 "$(cat "$V_OUT")" "the next id counts the story worktree's Directive lines"
  verb stop -; bg_end 60 "the run ends"
  assert_contains "$R/report.md" "^Ending: stop: need art$" "with the story's Stop:"
  holds_off
}
test_status_reads_persisted_spec() {
  fixture srp; scenario "$ISO1; waitexist $CALLS/release-srp"
  start_bg; wait_task "$TMP_WT/wt-feat" 1/2
  verb status
  assert_contains "$V_OUT" "^task: 1/2$" "status reads the task in the story's worktree"
  : > "$CALLS/release-srp"
  bg_end 60 "the run ends"
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
  fixture srp2; scenario "$ISO1; rmwt feat; waitexist $CALLS/release-srp2"
  start_bg; wait_for "$CALLS/1.t0"
  _i=0; until { [ -n "$(git -C "$P" branch --list feat)" ] && [ ! -d "$TMP_WT/wt-feat" ]; } || [ "$_i" -ge 300 ]; do sleep 0.2; _i=$((_i + 1)); done
  verb status
  assert_contains "$V_OUT" "^task: story docs/spec.md not found$" "an unresolved story is named in place of the task"
  : > "$CALLS/release-srp2"
  bg_end 60 "the run ends"
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
}
test_single_plan_ignores_new_story_in_start() {
  fixture ins
  scenario "$ISO1; waitexist $CALLS/release-ins" "task 2/2; wtledger T2 complete b..c" "wtledger final review done" \
           "wtledger shipped https://x/pull/1; stage idle; task -"
  start_bg; wait_task "$TMP_WT/wt-feat" 1/2
  ( cd "$P" && sh "$STATE_BIN" set stage brainstorm && sh "$STATE_BIN" set spec docs/other.md \
      && sh "$STATE_BIN" ledger "Stop: unrelated" ) >/dev/null 2>&1
  assert_contains "$P/.studio/ledger/other.md" "Stop: unrelated" "a new story in P has a Stop: line"
  : > "$CALLS/release-ins"
  bg_end 60 "the run ends"
  assert_missing "$CALLS/wait.timeout" "no stub wait hit its ceiling"
  assert_eq 0 "$BG_STATUS" "the run is not stopped by an unrelated story in P"
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "it finishes"
  assert_eq 4 "$(calls)" "every unit ran"
}
test_overnight_setup_preflight_single() {
  fixture pfs1 '{"worktree_setup": "[ -d .git ]"}'
  done_scenario; run_start
  assert_eq 2 "$RS_STATUS" "single-plan: a setup that fails in a linked worktree refuses start"
  assert_contains "$RS_ERR" "off origin/main before launch" "the base is the default branch"
  assert_contains "$RS_ERR" "worktree_setup failed in a linked worktree — exit 1 — log " "the refusal"
  assert_eq 0 "$(calls)" "no unit ran"
  assert_eq "" "$(ls -d "$P"/.claude/worktrees/setup-preflight-* 2>/dev/null)" "no scratch worktree"
  fixture pfs2 '{"worktree_setup": "[ -f .git ]"}'
  done_scenario; run_start
  assert_eq 0 "$RS_STATUS" "a green check launches the single-plan run"
  assert_contains "$RS_ERR" "worktree_setup: green in a linked worktree" "the green line"
  assert_eq "" "$(ls -d "$P"/.claude/worktrees/setup-preflight-* 2>/dev/null)" "no scratch worktree"
}
# #95: with worktree_setup, a path entry is probed in the scratch worktree after the setup
# built it (the start checkout's good venv does not mask it); a miss removes the scratch tree.
test_overnight_tools_after_setup() {
  fixture tas '{"worktree_setup": "sh scripts/setup.sh", "required_tools": [{"cmd": ".venv/bin/python", "min_version": "3.10", "hint": "use python3.12 -m venv"}]}'
  # The setup (committed, pushed: the scratch worktree is off origin/main) rebuilds an old venv python.
  ( cd "$P" && mkdir -p scripts && printf '%s\n' 'mkdir -p .venv/bin' \
      "printf '#!/bin/sh\\necho Python 3.9.6\\n' > .venv/bin/python" 'chmod +x .venv/bin/python' > scripts/setup.sh \
      && git add scripts && git -c user.name=t -c user.email=t@t commit -qm setup ) >/dev/null
  venv_stub 'echo Python 3.12.7'
  ( cd "$P" && git push -q origin HEAD ) >/dev/null 2>&1
  done_scenario; run_start
  assert_eq 2 "$RS_STATUS" "setup builds a too-old venv python: start exits 2"
  assert_contains "$RS_ERR" "required tool .venv/bin/python is 3.9.6, needs 3.10 or later — install: use python3.12 -m venv" "the refusal comes from the scratch worktree"
  assert_eq 0 "$(calls)" "no session"
  assert_eq "" "$(git -C "$P" worktree list | grep setup-preflight-)" "the scratch worktree is gone"
  assert_eq "" "$(ls -d "$P"/.claude/worktrees/setup-preflight-* 2>/dev/null)" "and its directory"
  run_start --dry-run
  assert_eq 0 "$RS_STATUS" "--dry-run probes the start checkout and passes"
  assert_contains "$RS_OUT" "^tools: .venv/bin/python 3.12.7$" "the start checkout's venv"
  assert_contains "$RS_OUT" "^tools: path entries checked in the start checkout; start re-checks them after worktree_setup$" "and the note"
}
test_overnight_help_setup_preflight() {
  sh "$RUNNER" --help > "$TMP/help-pf.txt" 2>&1
  assert_contains "$TMP/help-pf.txt" "Preflighted: start runs it once in a scratch linked" "help: worktree_setup says it is preflighted"
}
# #59 R2: open (unanswered) calls, newest first; gate mode reads the full command.
test_overnight_open_calls() {
  F="$REPO_ROOT/tests/fixtures/overnight-open-calls.jsonl"
  assert_eq 1 "$(awk '/toolu_B2/ { print (index($0, "studio-test") > 160) }' "$F")" "fixture: studio-test sits past the 120-char cut"
  sh "$RUNNER" activity --open "$F" > "$TMP/oc.out"
  assert_eq 2 "$(grep -c . "$TMP/oc.out")" "two open calls: B1 was answered"
  assert_contains "$TMP/oc.out" '^Bash: cd /Users/dev/GameDev/proj/phoenix/' "newest first: the subagent's hung Bash"
  assert_eq 120 "$(head -n 1 "$TMP/oc.out" | awk '{ print (length($0) >= 120 && length($0) <= 122 ? 120 : length($0)) }')" "cut to 120 characters (… counted as one)"
  assert_contains "$TMP/oc.out" '…$' "the cut ends in …"
  assert_not_contains "$TMP/oc.out" 'studio-test' "the cut text does not reach studio-test"
  assert_eq 'gameplay-programmer · "T7 implement"' "$(sed -n 2p "$TMP/oc.out")" "then the Agent call, rendered as unit_activity does"
  assert_eq gate "$(sh "$RUNNER" activity --open-gate "$F")" "gate mode: the FULL command of the open Bash call runs studio-test"
  stall_log "$TMP/ocplain.jsonl" "sleep 999"
  assert_eq "" "$(sh "$RUNNER" activity --open-gate "$TMP/ocplain.jsonl")" "gate mode: a plain open command is not a gate"
  { cat "$F"; printf '%s\n' '{"type":"user","message":{"content":[{"tool_use_id":"toolu_B2","type":"tool_result","content":"ok"}]}}'; } > "$TMP/occlosed.jsonl"
  assert_eq "" "$(sh "$RUNNER" activity --open-gate "$TMP/occlosed.jsonl")" "gate mode: an answered gate call is not open"
  printf '%s\n' '{"type":"system","subtype":"init"}' > "$TMP/oc0.jsonl"
  assert_eq "" "$(sh "$RUNNER" activity --open "$TMP/oc0.jsonl")" "no tool call: nothing"
  # A2 minor 1: once the subagent's Agent call is answered, its unanswered
  # inner calls (a nested subagent's included) are over too, so a later
  # hung main-thread command is the only open call.
  { cat "$F"
    printf '%s\n' '{"type":"assistant","parent_tool_use_id":"toolu_A","message":{"content":[{"type":"tool_use","id":"toolu_N","name":"Agent","input":{"subagent_type":"x:helper","description":"inner"}}]}}' \
      '{"type":"assistant","parent_tool_use_id":"toolu_N","message":{"content":[{"type":"tool_use","id":"toolu_N1","name":"Bash","input":{"command":"studio-run --seconds 5"}}]}}' \
      '{"type":"user","message":{"content":[{"tool_use_id":"toolu_A","type":"tool_result","content":"done"}]}}' \
      '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_Z","name":"Bash","input":{"command":"sleep 999"}}]}}'
  } > "$TMP/ocphantom.jsonl"
  assert_eq "Bash: sleep 999" "$(sh "$RUNNER" activity --open "$TMP/ocphantom.jsonl")" "an answered subagent's inner calls are not open"
  assert_eq "" "$(sh "$RUNNER" activity --open-gate "$TMP/ocphantom.jsonl")" "nor gate calls: the hung sleep can stall"
}
# #63 item 2: the idle check spares only a command that RUNS a gate verb (an anchored
# command word), never one that only mentions it. One fixture row per verdict:
# toolu_E<n> exempt, toolu_N<n> not.
test_overnight_idle_exemption_anchored() {
  F="$REPO_ROOT/tests/fixtures/overnight-open-gate.jsonl"; _n=0
  while IFS= read -r _row; do
    _n=$((_n + 1))
    { printf '%s\n' '{"type":"system","subtype":"init"}'; printf '%s\n' "$_row"; } > "$TMP/og.jsonl"
    _want=""; case "$_row" in *'"id":"toolu_E'*) _want=gate ;; esac
    _id="$(printf '%s' "$_row" | sed 's/.*"id":"toolu_\([EN][0-9]*\)".*/\1/')"
    assert_eq "$_want" "$(sh "$RUNNER" activity --open-gate "$TMP/og.jsonl")" "row $_id: $( [ -n "$_want" ] && echo exempt || echo 'not exempt')"
  done < "$F"
  assert_eq 27 "$_n" "every fixture row ran"
  grep '"toolu_E6"' "$F" | { printf '%s\n' '{"type":"system","subtype":"init"}'; cat; } > "$TMP/og-nl.jsonl"
  assert_eq 1 "$(sh "$RUNNER" activity --open "$TMP/og-nl.jsonl" | grep -c .)" "a multi-line command still lists as one flattened line"
}
PRD_FIX="$REPO_ROOT/tests/fixtures/overnight-permission-denied.jsonl"
PRD_CMD='/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script res://tools/web_tools_importer.gd 2>&1 | tail -5'
# #66 R5 + Review Focus 5: the note activity --denied prints is the one run_unit appends.
test_overnight_denied_scan() {
  assert_eq " [permission-route — denied: $PRD_CMD (+1 more)]" "$(sh "$RUNNER" activity --denied "$PRD_FIX")" \
    "two classifier events: the first's command, +1 more (asyncAgent and the quoted event text not counted)"
  printf '%s\n' '{"type":"system","subtype":"permission_denied","tool_name":"Bash","tool_use_id":"toolu_X","decision_reason_type":"classifier"}' > "$TMP/dn1.jsonl"
  assert_eq " [permission-route — denied: -]" "$(sh "$RUNNER" activity --denied "$TMP/dn1.jsonl")" "a denied call not in the log is -"
  printf '%s\n' '{"type":"system","subtype":"init"}' > "$TMP/dn0.jsonl"
  assert_eq "" "$(sh "$RUNNER" activity --denied "$TMP/dn0.jsonl")" "no denial: no note"
  : > "$TMP/dne.jsonl"
  assert_eq "" "$(sh "$RUNNER" activity --denied "$TMP/dne.jsonl")" "an empty log: no note"
  # "echo " + 100 × é is 205 bytes; byte 200 is the lead byte of the 98th é, so the cut backs off to 199 bytes.
  _e100="$(awk 'BEGIN { for (i = 0; i < 100; i++) printf "\303\251" }')"; _e97="$(awk 'BEGIN { for (i = 0; i < 97; i++) printf "\303\251" }')"
  { printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"id\":\"toolu_L\",\"name\":\"Bash\",\"input\":{\"command\":\"echo $_e100\"}}]}}"
    printf '%s\n' '{"type":"system","subtype":"permission_denied","tool_name":"Bash","tool_use_id":"toolu_L","decision_reason_type":"classifier"}'; } > "$TMP/dnl.jsonl"
  assert_eq " [permission-route — denied: echo ${_e97}…]" "$(sh "$RUNNER" activity --denied "$TMP/dnl.jsonl")" "cut to 200 bytes on a character boundary, … appended"
  _st=0; sh "$RUNNER" activity --denied "$TMP/nope.jsonl" > /dev/null 2>&1 || _st=$?
  assert_eq 2 "$_st" "no such log: usage"
}
# #66 R5 / AC5 + Review Focus 4: the note on a held stop, a no-progress ending and never on done.
test_overnight_permission_route_ending() {
  N=" \[permission-route — denied: $PRD_CMD (+1 more)\]"
  fixture prstop; holds_on 2
  scenario "$ISO1" "emit $PRD_FIX; wtledger Stop: tests blocked"
  run_start
  R="$(last_run_dir)"
  assert_contains "$R/report.md" "^Ending: stop: tests blocked$N (held 0h0m, no reply)\$" "the stop names the denied command, and the story still held (holdable ignores the note)"
  assert_contains "$R/events.jsonl" "\"state\":\"held\",\"why\":\"stop: tests blocked$N\"" "the held story_state event carries it"
  verb status
  assert_contains "$V_OUT" "^ended (stop: tests blocked$N (held 0h0m, no reply)) — report: " "status shows it"
  assert_eq "progress stop" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $7 }' "$R/units.tsv")" "the units.tsv outcome column is unchanged"
  holds_off
  fixture prnoprog; scenario "cost 1" "emit $PRD_FIX; cost 1"; run_start
  assert_contains "$(last_run_dir)/report.md" "no progress on T1$N" "a no-progress ending names it (the last unit's denials)"
  assert_eq "noprog noprog" "$(awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $7 }' "$(last_run_dir)/units.tsv")" "outcomes unchanged"
  fixture prdone
  scenario "stage execute; task 1/2; ledger T1 complete a..b; cost 2" \
           "task 2/2; ledger T2 complete b..c; cost 2.25" \
           "ledger final review done; cost 3" \
           "emit $PRD_FIX; ledger P1 Play: jump on the box; ledger shipped https://github.com/o/r/pull/9; stage idle; task -; cost 1"
  run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: done$" "a done unit with denials gets no suffix"
  assert_not_contains "$(last_run_dir)/report.md" "permission-route" "nowhere in the report"
}
# #67: an empty denied command prints -, as a missing one does.
test_overnight_denied_note_empty_command() {
  { printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_E","name":"Bash","input":{"command":""}}]}}'
    printf '%s\n' '{"type":"system","subtype":"permission_denied","tool_name":"Bash","tool_use_id":"toolu_E","decision_reason_type":"classifier"}'; } > "$TMP/dnempty.jsonl"
  assert_eq " [permission-route — denied: -]" "$(sh "$RUNNER" activity --denied "$TMP/dnempty.jsonl")" "an empty denied command prints -"
}
RD_FIX="$REPO_ROOT/tests/fixtures/overnight-rule-denied.jsonl"
RD_LEAD='stop: permission denied — git add .github/scripts/merge.sh tools/x.py (×2); unit result: I'"'"'ve stopped task 1 of KAN-1961.'
# #113 item 3: the lead activity --denials prints is the one run_unit keeps.
test_overnight_denials_scan() {
  assert_eq "$RD_LEAD" "$(sh "$RUNNER" activity --denials "$RD_FIX")" \
    "rule denials (subcommandResults, rule): the first's command, the count, the result's first line; quoted event text not counted"
  assert_eq "" "$(sh "$RUNNER" activity --denials "$PRD_FIX")" "classifier and asyncAgent denials are not counted (the permission-route note has them)"
  grep -v '"type":"result"' "$RD_FIX" > "$TMP/rdnr.jsonl"
  assert_eq "stop: permission denied — git add .github/scripts/merge.sh tools/x.py (×2); unit result: -" \
    "$(sh "$RUNNER" activity --denials "$TMP/rdnr.jsonl")" "no result event (a killed unit): unit result -"
  : > "$TMP/rde.jsonl"
  assert_eq "" "$(sh "$RUNNER" activity --denials "$TMP/rde.jsonl")" "an empty log: no lead"
  # Review fix: a guard hook's refusal writes no permission_denied event, only an
  # is_error tool_result (phoenix KAN-1917 T7's shape); it counts too.
  { printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_H","name":"Bash","input":{"command":".github/scripts/merge.sh 2189"}}]}}'
    printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"PreToolUse:Bash hook error: game-dev: refused running the project'"'"'s merge script","is_error":true,"tool_use_id":"toolu_H"}]}}'
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_K","name":"Bash","input":{"command":"ls"}}]}}'
    printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","content":"echo game-dev: refused","tool_use_id":"toolu_K"}]}}'; } > "$TMP/rdh.jsonl"
  assert_eq "stop: permission denied — .github/scripts/merge.sh 2189 (×1); unit result: -" "$(sh "$RUNNER" activity --denials "$TMP/rdh.jsonl")" \
    "a guard hook refusal counts (an is_error result with the guard's text); a plain result naming it does not"
}
# Review fix: hold_hint reads the ending under the deny lead, so a capped task keeps its say --task hint.
test_overnight_hold_hint_strips_lead() {
  eval "$(sed -n '/^hold_hint() {/,/^}/p' "$RUNNER")"
  assert_eq "say A --task T2 -- '<done/left/next>' · resume A" "$(hold_hint "timed out on T2 (session_minutes 90; 2 capped units) — checkpoint: x" A)" "the plain ending"
  assert_eq "say A --task T2 -- '<done/left/next>' · resume A" \
    "$(hold_hint "stop: permission denied — git add x (×2); unit result: y; ending: timed out on T2 (session_minutes 90; 2 capped units) — checkpoint: x" A)" "under the lead"
}
# #113 item 3: a unit with no new Stop line and rule denials leads its
# ending with them; the ending it leads (origin's, no progress) follows, and
# the lead never decides a hold. A Stop line keeps its own ending.
test_overnight_denials_lead_ending() {
  _rl="$(printf '%s' "$RD_LEAD" | sed 's/[.[*^$\\]/\\&/g')"
  fixture rdo; holds_on 60
  scenario "$ISO1; unpushed; emit $RD_FIX"
  start_bg
  wait_held 60; assert_file "$R/control/-.held" "the isolated story still holds (holdable strips the lead)"
  assert_contains "$R/control/-.held" "^held $_rl; ending: stop: $PUSH_WHY until " "the lead, then the origin check's stop"
  verb stop -; bg_end 20 "the run ends within a poll"
  holds_off
  fixture rdn; scenario "emit $RD_FIX; cost 1" "emit $RD_FIX; cost 1"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: $_rl; ending: no progress on T1\$" "a no-progress ending is led by the last unit's denials"
  fixture rds; scenario "emit $RD_FIX; ledger Stop: tests blocked"; run_start
  assert_contains "$(last_run_dir)/report.md" "^Ending: stop: tests blocked\$" "a unit that wrote a Stop line keeps it, unled"
}
# stall_log FILE CMD — a session log: init, then one open Bash call running CMD.
stall_log() {
  printf '%s\n' '{"type":"system","subtype":"init"}' \
    "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"id\":\"toolu_1\",\"name\":\"Bash\",\"input\":{\"command\":\"$2\"}}]}}" > "$1"
}
idle_on() {   # idle_on IDLE POLL [SESSION] — seconds seams for the next run
  STUDIO_OVERNIGHT_IDLE_SECONDS="$1"; STUDIO_OVERNIGHT_IDLE_POLL_SECONDS="$2"; STUDIO_OVERNIGHT_SESSION_SECONDS="${3:-30}"
  export STUDIO_OVERNIGHT_IDLE_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS STUDIO_OVERNIGHT_SESSION_SECONDS
}
idle_off() { unset STUDIO_OVERNIGHT_IDLE_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS STUDIO_OVERNIGHT_SESSION_SECONDS; }

# AC3: a silent session with an open plain command ends as stalled, long before the cap.
test_overnight_idle_stall() {
  fixture stall '{ "overnight": { "retries": 0 } }'
  stall_log "$TMP/stall.jsonl" "sleep 999"
  scenario "emit $TMP/stall.jsonl; hang"
  # Idle 3 s: the stub's preamble (before emit) may take ~2 s under load.
  idle_on 3 1 30; run_start; idle_off
  R="$(last_run_dir)"
  # The unit's own minutes (session start to reap), not the run's: preflight
  # and the report are slow under load. 0.4 min = 24 s, under the 30 s cap.
  assert_eq short "$(awk -F'\t' 'NR == 1 { print ($5 < 0.4 ? "short" : $5) }' "$R/units.tsv")" "ended by the idle watchdog, well before the 30 s cap"
  assert_eq "stalled" "$(awk -F'\t' 'NR == 1 { print $7 }' "$R/units.tsv")" "outcome stalled"
  assert_eq 0 "$(awk -F'\t' 'NR == 1 { print $6 }' "$R/units.tsv")" "timed_out stays the session-cap flag"
  assert_contains "$R/events.jsonl" '"event":"unit_stalled",.*"idle_min":20,"command":"Bash: sleep 999"' "unit_stalled names the open command"
  assert_contains "$R/report.md" '^Ending: stalled on T1 (no output for 20 min: Bash: sleep 999)$' "the ending"
}
# AC4 + Review Focus 1: an open gate-routed call (past the cut) or a registered gate is never stalled.
test_overnight_idle_spares_gate_call() {
  _long="cd /Users/dev/GameDev/proj/phoenix/.claude/worktrees/kan-1540-greater-slime-av-integration-lane-1-story-s1-retry-two && studio-test --file tests/unit/test_x.gd"
  assert_eq 1 "$([ "$(printf 'Bash: %s' "$_long" | awk '{ print index($0, "studio-test") }')" -gt 120 ] && echo 1 || echo 0)" "fixture: studio-test sits past the 120-char cut"
  fixture spare '{ "overnight": { "retries": 0 } }'
  stall_log "$TMP/gate.jsonl" "$_long"
  scenario "emit $TMP/gate.jsonl; hang"
  # Idle 3 s (not 1): a stub slow to emit under load must not stall first.
  idle_on 3 1 10; run_start; idle_off
  R="$(last_run_dir)"
  assert_eq "timed out" "$(awk -F'\t' 'NR == 1 { print $7 }' "$R/units.tsv")" "the session cap ends it, not the idle watchdog"
  assert_not_contains "$R/events.jsonl" '"unit_stalled"' "no stall"
  fixture spare2 '{ "overnight": { "retries": 0 } }'
  stall_log "$TMP/plain.jsonl" "sleep 999"
  scenario "emit $TMP/plain.jsonl; gatereg; hang"
  idle_on 3 1 10; run_start; idle_off
  assert_eq "timed out" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "a gate registered under the unit's tag exempts it"
}
# #63 item 4 (A2 minor 2): a gate registration whose pid is dead, or now runs
# something other than studio-gate, exempts nothing (live_gates).
test_overnight_idle_dead_gate_registration() {
  stall_log "$TMP/plain.jsonl" "sleep 999"
  fixture spare3 '{ "overnight": { "retries": 0 } }'
  scenario "emit $TMP/plain.jsonl; stalegate; hang"
  idle_on 3 1 12; run_start; idle_off
  assert_eq "stalled" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "a stale registration (dead gate) does not exempt it"
  fixture spare4 '{ "overnight": { "retries": 0 } }'
  scenario "emit $TMP/plain.jsonl; reusedgate; hang"
  idle_on 3 1 12; run_start; idle_off
  assert_eq "stalled" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "a registration whose pid now runs something other than studio-gate does not exempt it"
  kill -9 "$(cat "$CALLS/reused.pid" 2>/dev/null)" 2>/dev/null
}
# AC5: 0 turns it off; bad values are refused.
test_overnight_idle_off_and_refusals() {
  fixture idleoff '{ "overnight": { "retries": 0, "idle_minutes": 0 } }'
  stall_log "$TMP/off.jsonl" "sleep 999"
  scenario "emit $TMP/off.jsonl; hang"
  idle_on 1 1 5; run_start; idle_off
  assert_eq "timed out" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "idle_minutes 0: the watchdog is off even with the seconds seam set"
  fixture idlebad '{ "overnight": { "idle_minutes": 121 } }'
  refuse_case "idle_minutes 121" "config overnight.idle_minutes must be from 0 to 120, got 121"
  fixture idleseam; STUDIO_OVERNIGHT_IDLE_SECONDS=abc; export STUDIO_OVERNIGHT_IDLE_SECONDS
  refuse_case "bad idle seam" "STUDIO_OVERNIGHT_IDLE_SECONDS must be a whole number"; unset STUDIO_OVERNIGHT_IDLE_SECONDS
  fixture pollseam; STUDIO_OVERNIGHT_IDLE_POLL_SECONDS=0; export STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  refuse_case "zero poll seam" "STUDIO_OVERNIGHT_IDLE_POLL_SECONDS must be a whole number"; unset STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  fixture wdpoll; STUDIO_OVERNIGHT_WD_POLL_SECONDS=0; export STUDIO_OVERNIGHT_WD_POLL_SECONDS
  refuse_case "zero merge poll seam" "STUDIO_OVERNIGHT_WD_POLL_SECONDS must be a whole number"; unset STUDIO_OVERNIGHT_WD_POLL_SECONDS
}
# Both idle seams at their production defaults (idle_minutes 20, a 30 s poll):
# a unit silent for about 5 s with an open plain call ends on its own, never stalled.
test_overnight_idle_default_seams() {
  fixture idledef '{ "overnight": { "retries": 0 } }'
  stall_log "$TMP/idef.jsonl" "sleep 999"
  scenario "emit $TMP/idef.jsonl; sleep 5"
  idle_off; run_start
  R="$(last_run_dir)"
  assert_eq 1 "$(awk -F'\t' 'END { print NR }' "$R/units.tsv")" "the unit ran"
  assert_eq ended "$(awk -F'\t' 'NR == 1 { print ($7 == "stalled" || $7 == "timed out") ? $7 : "ended" }' "$R/units.tsv")" "it ends on its own, neither stalled nor timed out"
  assert_not_contains "$R/events.jsonl" '"unit_stalled"' "no stall event"
}
# ---- #63 item 1: the unit watchdog tracks itself and dies with its parent ----
# wd_hook_on [KILL] — the watchdogs' STUDIO_OVERNIGHT_WD_HOOK for the next run: each
# logs "<at> <its pid> <its birth parent>" to $CALLS/wd.log; with KILL=1 it SIGKILLs
# its parent at its deadline and waits (10 s ceiling) to be reparented. wd_hook_off
# unsets it.
wd_hook_on() {
  cat > "$TMP/wd-hook.sh" <<'EOF'
printf '%s %s %s\n' "$_wd_at" "$WD_ME" "$WD_PP0" >> "$WD_TEST_LOG"
if [ "$_wd_at" = deadline ] && [ "${WD_TEST_KILL:-0}" = 1 ]; then
  kill -9 "$WD_PP0"; _h=0
  while [ "$(ps -o ppid= -p "$WD_ME" | tr -d ' ')" = "$WD_PP0" ] && [ "$_h" -lt 100 ]; do sleep 0.1; _h=$((_h + 1)); done
fi
EOF
  STUDIO_OVERNIGHT_WD_HOOK=". '$TMP/wd-hook.sh'"; WD_TEST_LOG="$CALLS/wd.log"; WD_TEST_KILL="${1:-0}"
  export STUDIO_OVERNIGHT_WD_HOOK WD_TEST_LOG WD_TEST_KILL
}
wd_hook_off() { unset STUDIO_OVERNIGHT_WD_HOOK WD_TEST_LOG WD_TEST_KILL; }
# wd_pid_gone PID — waits (60 s hang guard) until PID is gone; status 0 when it is.
wd_pid_gone() {
  _wg_i=0; while kill -0 "${1:-999999}" 2>/dev/null && [ "$_wg_i" -lt 300 ]; do sleep 0.2; _wg_i=$((_wg_i + 1)); done
  ! kill -0 "${1:-999999}" 2>/dev/null
}
# wd_reparent_case NAME CONFIG — a hung unit with a 30 s cap and a 1 s poll; the runner
# (the watchdog's parent) is SIGKILLed and not reaped yet (a zombie parent). While the
# session's process group lives the orphaned watchdog stays (its cap must still hold);
# once the group is gone it leaves on its next poll, never reaching its deadline.
wd_reparent_case() {
  fixture "$1" "$2"; scenario "hang"; wd_hook_on 0
  STUDIO_OVERNIGHT_SESSION_SECONDS=30; STUDIO_OVERNIGHT_IDLE_POLL_SECONDS=1
  export STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  start_bg; unset STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS; wd_hook_off
  wait_for "$CALLS/wd.log"; wait_for "$CALLS/1.pid"
  _w="$(awk '$1 == "start" { print $2; exit }' "$CALLS/wd.log" 2>/dev/null)"
  assert_eq "$RPID" "$(awk '$1 == "start" { print $3; exit }' "$CALLS/wd.log" 2>/dev/null)" "$1: the watchdog's birth parent is the runner"
  kill -9 "$RPID"
  sleep 3   # three polls: a watchdog that left on parent loss alone is gone by now
  assert_status 0 "$1: with its session group alive, the orphaned watchdog stays" -- kill -0 "${_w:-999999}"
  _s="$(cat "$CALLS/1.pid" 2>/dev/null)"
  kill -9 -"${_s:-999999}" "${_s:-999999}" 2>/dev/null
  assert_status 0 "$1: once the group is gone it exits on its next poll" -- wd_pid_gone "$_w"
  assert_not_contains "$CALLS/wd.log" "^deadline" "$1: it never reached its deadline"
  bg_status
}
test_overnight_watchdog_exits_when_reparented() {
  wd_reparent_case wdrep '{ "overnight": { "retries": 0 } }'
}
# With the idle check off the watchdog still naps at most one poll, so it still sees its group go.
test_overnight_watchdog_idle_off_still_polls() {
  wd_reparent_case wdoff '{ "overnight": { "retries": 0, "idle_minutes": 0 } }'
}
# Review fix: a runner SIGKILLed mid-unit leaves its session capped. The orphaned
# watchdog still ends the live group at the deadline, then exits.
test_overnight_watchdog_orphan_keeps_cap() {
  fixture wdcap '{ "overnight": { "retries": 0 } }'; scenario "hang"; wd_hook_on 0
  STUDIO_OVERNIGHT_SESSION_SECONDS=6; STUDIO_OVERNIGHT_IDLE_POLL_SECONDS=1
  export STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  start_bg; unset STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS; wd_hook_off
  wait_for "$CALLS/wd.log"; wait_for "$CALLS/1.pid"
  _w="$(awk '$1 == "start" { print $2; exit }' "$CALLS/wd.log" 2>/dev/null)"; _s="$(cat "$CALLS/1.pid" 2>/dev/null)"
  kill -9 "$RPID"
  assert_status 0 "the orphaned watchdog still ends the session at its cap" -- wd_pid_gone "$_s"
  assert_contains "$CALLS/wd.log" "^deadline " "it reached its deadline"
  assert_status 0 "then it exits" -- wd_pid_gone "$_w"
  kill -9 -"${_s:-999999}" "${_s:-999999}" 2>/dev/null; bg_status
}
# The parent dies at the deadline itself: the group still lives, so the cap still ends it.
test_overnight_watchdog_rechecks_before_kill() {
  fixture wdrck '{ "overnight": { "retries": 0 } }'; scenario "hang"; wd_hook_on 1
  STUDIO_OVERNIGHT_SESSION_SECONDS=3; STUDIO_OVERNIGHT_IDLE_POLL_SECONDS=1
  export STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  start_bg; unset STUDIO_OVERNIGHT_SESSION_SECONDS STUDIO_OVERNIGHT_IDLE_POLL_SECONDS; wd_hook_off
  _i=0; while ! grep -q '^deadline' "$CALLS/wd.log" 2>/dev/null && [ "$_i" -lt 300 ]; do sleep 0.2; _i=$((_i + 1)); done
  assert_contains "$CALLS/wd.log" "^deadline " "the watchdog reached its deadline"
  _w="$(awk '$1 == "start" { print $2; exit }' "$CALLS/wd.log" 2>/dev/null)"
  _s="$(cat "$CALLS/1.pid" 2>/dev/null)"
  assert_status 0 "the parent died at the deadline, but its session group lived: the cap still ends it" -- wd_pid_gone "$_s"
  assert_status 0 "and the watchdog exits" -- wd_pid_gone "$_w"
  kill -9 -"${_s:-999999}" "${_s:-999999}" 2>/dev/null; bg_status
}
# A regression pin: the teardown ends the watchdog's pending nap (its sleep child too).
test_overnight_teardown_ends_nap() {
  fixture wdnap '{ "overnight": { "retries": 0 } }'; scenario "cost 1"
  STUDIO_OVERNIGHT_IDLE_POLL_SECONDS=600; export STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  start_bg; unset STUDIO_OVERNIGHT_IDLE_POLL_SECONDS
  bg_end 120 "a unit that ends with a 600 s watchdog nap pending: the teardown never waits it out"
  assert_eq 1 "$(calls)" "one unit ran"
}
# Review Focus 3: ps failing its ppid reads keeps the watchdog (the cap must not fail open).
test_overnight_watchdog_ps_failure_keeps_cap() {
  mkdir -p "$TMP/psfail"
  printf '#!/bin/sh\ncase "$*" in *ppid=*) exit 1 ;; esac\nexec /bin/ps "$@"\n' > "$TMP/psfail/ps"; chmod +x "$TMP/psfail/ps"
  fixture wdps '{ "overnight": { "retries": 0 } }'; scenario "hang"
  STUDIO_OVERNIGHT_SESSION_SECONDS=3; export STUDIO_OVERNIGHT_SESSION_SECONDS
  _op="$PATH"; PATH="$TMP/psfail:$PATH"; run_start; PATH="$_op"; unset STUDIO_OVERNIGHT_SESSION_SECONDS
  assert_eq "timed out" "$(awk -F'\t' 'NR == 1 { print $7 }' "$(last_run_dir)/units.tsv")" "ps failing: the watchdog stays, the cap still ends it"
}
# Review Focus 2: a stalled command containing " until " holds, shows and ends intact.
# The first (isolating) unit emits an open studio-test call first, so a slow
# git worktree add under load can never stall it (the gate exemption).
test_overnight_stall_holds_with_until_command() {
  # A 15 s hold: status must still see it held under load; the deadline then ends the run.
  fixture sthold; holds_on 15
  stall_log "$TMP/until.jsonl" "until false; do sleep 1; done"
  stall_log "$TMP/until-gate.jsonl" "studio-test"
  scenario "emit $TMP/until-gate.jsonl; $ISO1" "emit $TMP/until.jsonl; hang" "emit $TMP/until.jsonl; hang"
  idle_on 3 1 30; start_bg; wait_held 30; idle_off
  assert_contains "$R/control/-.held" '^held stalled on T2 (no output for 20 min: Bash: until false; do sleep 1; done) until 20[0-9-]*T[0-9:]*Z$' "the held record keeps the command"
  verb status
  assert_contains "$V_OUT" '^held — stalled on T2 (no output for 20 min: Bash: until false; do sleep 1; done) — until [0-9][0-9]:[0-9][0-9] — say / resume / stop -$' "held_line splits on the last ' until '"
  assert_contains "$R/events.jsonl" '"state":"held","why":"stalled on T2 (no output for 20 min: Bash: until false; do sleep 1; done)","until":"20' "story_state too"
  bg_end 45 "the hold deadline ends the run"
  assert_contains "$R/report.md" '^Ending: stalled on T2 (no output for 20 min: Bash: until false; do sleep 1; done) (held 0h0m, no reply)$' "the report keeps it"
  holds_off
}
# fx_norm SRC DEST NAME — a copy of the work tree SRC at DEST (.git left out), with the
# tree's own path ($TMP/NAME) turned into @N@ in every file that holds it.
fx_norm() {
  rm -rf "$2"; mkdir -p "$2"
  ( cd "$1" && tar -cf - --exclude=./.git . ) | ( cd "$2" && tar -xf - )
  for _fn_f in $(grep -rlF "$TMP/$3" "$2" 2>/dev/null); do
    sed "s|$TMP/$3|@N@|g" "$_fn_f" > "$_fn_f.n" && mv "$_fn_f.n" "$_fn_f"
  done
}
test_overnight_fixture_copy_equals_build() {
  _eq_save="$OVERNIGHT_FIXTURE_TEMPLATES"
  for _eq_cfg in '' '{"overnight": {"kill_grace_seconds": 5}}'; do
    OVERNIGHT_FIXTURE_TEMPLATES=1; fixture eqA "$_eq_cfg"
    OVERNIGHT_FIXTURE_TEMPLATES=0; fixture eqB "$_eq_cfg"
    OVERNIGHT_FIXTURE_TEMPLATES="$_eq_save"
    fx_norm "$TMP/eqA" "$TMP/eqn/A" eqA; fx_norm "$TMP/eqB" "$TMP/eqn/B" eqB
    _eq_d="$(diff -r "$TMP/eqn/A" "$TMP/eqn/B" 2>&1)"
    assert_eq "" "$_eq_d" "a copied fixture's tree (git-ignored files too) equals a fresh build's [${_eq_cfg:-no config}]"
    assert_eq "$(git -C "$TMP/eqB" log --all --format='%T %s')" "$(git -C "$TMP/eqA" log --all --format='%T %s')" "the same commits (tree and subject) [${_eq_cfg:-no config}]"
    assert_eq "" "$(git -C "$TMP/eqA" status --porcelain)$(git -C "$TMP/eqB" status --porcelain)" "both trees are clean [${_eq_cfg:-no config}]"
    assert_eq "$TMP/eqA.git" "$(git -C "$TMP/eqA" remote get-url origin)" "the copy's origin is its own bare repo [${_eq_cfg:-no config}]"
    assert_eq "" "$(grep -rF "$TMP/tpl" "$TMP/eqA" 2>/dev/null | head -n 1)" "nothing in the copy names the template [${_eq_cfg:-no config}]"
  done
  # A reused name is a fresh project, not a copy nested into the old one.
  OVERNIGHT_FIXTURE_TEMPLATES=1
  fixture eqX '{"a":1}'; fixture eqX '{"b":2}'
  OVERNIGHT_FIXTURE_TEMPLATES="$_eq_save"
  assert_eq '{"b":2}' "$(cat "$TMP/eqX/.studio/config.json")" "a second fixture of the same name carries the new config"
  assert_missing "$TMP/eqX/eqX" "and does not nest the copy inside the old project"
}
test_overnight_fixture_failed_build_not_reused() {
  mkdir -p "$TMP/fbbin"; _fb_real="$(command -v git)"
  cat > "$TMP/fbbin/git" <<'FAKE'
#!/bin/sh
for a in "$@"; do
  if [ "$a" = push ] && [ ! -e "$FB_COUNT" ]; then : > "$FB_COUNT"; exit 1; fi
done
exec "$FB_REAL" "$@"
FAKE
  chmod +x "$TMP/fbbin/git"
  _fb_path="$PATH"; _fb_save="$OVERNIGHT_FIXTURE_TEMPLATES"; OVERNIGHT_FIXTURE_TEMPLATES=1
  FB_COUNT="$TMP/fb.count"; FB_REAL="$_fb_real"; export FB_COUNT FB_REAL
  PATH="$TMP/fbbin:$PATH"
  _fb_key="$(printf '%s|%s' '{"t":1}' "$(date +%Y-%m-%d)" | cksum | tr ' ' -)"
  _fb_before="$TESTS_FAILED"
  fixture fb1 '{"t":1}' > "$TMP/fb1.out"
  PATH="$_fb_path"; unset FB_COUNT FB_REAL
  assert_contains "$TMP/fb1.out" "fixture fb1: setup failed" "a failed build is reported"
  assert_eq $((_fb_before + 1)) "$TESTS_FAILED" "and counted as a failure"
  TESTS_FAILED=$((TESTS_FAILED - 1))
  assert_missing "$TMP/tpl/o-$_fb_key/ok" "a failed build leaves no ok marker"
  fixture fb2 '{"t":1}'
  OVERNIGHT_FIXTURE_TEMPLATES="$_fb_save"
  assert_eq "$_fb_before" "$TESTS_FAILED" "the next fixture of that config builds afresh and succeeds"
  assert_file "$TMP/tpl/o-$_fb_key/ok" "the rebuilt template is marked ok"
  assert_eq '{"t":1}' "$(cat "$TMP/fb2/.studio/config.json")" "and the project carries the config"
}
# exclusive-scan: test_overnight_cost_estimate_empty_transcript out (d) the first unit's sleep 4 is a floor that gives it 0.1 min of a $3 cost; a late start only lengthens it (a lower $/min, still far above the default), and the 12 s cap leaves 8 s for the stub
# exclusive-scan: test_overnight_overhead in (a) it bounds the runner's own gap between units, a pure elapsed ceiling that a loaded machine breaks
# exclusive-scan: test_overnight_timeout in (a) it asserts the watchdog cut a long session far short of its sleep, which needs a quiet machine
# exclusive-scan: test_overnight_kill_after_grace out (d) the one-second watchdog only has to fire, and a late start gives the same ending; the grace runs on the real clock, so the test is also in the real-clock list
# exclusive-scan: test_overnight_reap_poll_keeps_budget out (b) the HUP lands after an event wait for the session's hang loop, which only starts once its TERM trap is set, and the elapsed check is a lower bound only
# exclusive-scan: test_overnight_inhibitor in (seed) a spec seed kept in the exclusive phase; its caffeinate-death wait is an event with a long ceiling
# exclusive-scan: test_overnight_sigterm in (b) the TERM must land while the one live session is still inside its sleep, a short window
# exclusive-scan: test_overnight_sigint in (b) the INT must land while the one live session is still inside its sleep, a short window
# exclusive-scan: test_overnight_sighup out (b) the session sleeps for a long time and the HUP lands after an event wait, so no window; it is in the real-clock list
# exclusive-scan: test_overnight_claim_without_run_dir in (d) the one-second watchdog and an elapsed ceiling on the whole run
# exclusive-scan: test_overnight_hold_on_feature_stop in (c) the stop must end the held run within one hold poll, an elapsed upper bound that a loaded machine breaks
# exclusive-scan: test_overnight_stop_held_by_operator in (c) the stop must end the operator-held run within one hold poll, an elapsed upper bound that a loaded machine breaks
# exclusive-scan: test_overnight_notify_hang_capped out (d) the one-second cap only has to fire on a 30-second notifier, and the elapsed bound is 30 s, so a loaded machine does not break it
# exclusive-scan: test_overnight_tools_capped out (d) the one-second cap only has to fire on a tool that never answers, and a late cap gives the same exit 124
# exclusive-scan: test_overnight_hold_config_refused out (d) the values are refused at start, nothing runs against a clock
# exclusive-scan: test_inbox_lock_failures out (d) a lock wait that only gives up; the result is the same however slowly it runs
# exclusive-scan: test_inbox_lock_busy in (d) lock contention timed against the wait the code under test is given
# exclusive-scan: test_overnight_stop_beats_resume in (d) both files must land between two polls of the runner, a window
# exclusive-scan: test_overnight_resume_wins_at_deadline in (d) the resume must land between the hold deadline and the next poll, a window
# exclusive-scan: test_overnight_sighup_while_held in (b) a spec seed kept in the exclusive phase; the HUP follows an event wait, so it would also be safe in parallel
# exclusive-scan: test_overnight_stop_file out (static) its window is now the stub's wait for the stop flag, an event
# exclusive-scan: test_overnight_status out (static) its window is now the stub's wait for the stop flag, an event
# exclusive-scan: test_overnight_idle_stall in (a, d) asserts the unit's minutes stay under 0.4, and the stub must emit its open call inside the 3 s idle window or the stall names -
# exclusive-scan: test_overnight_idle_spares_gate_call in (d) with idle 3 s and poll 1 s the stub must emit (and gatereg) before the window closes, or the unit stalls
# exclusive-scan: test_overnight_stall_holds_with_until_command in (b, d) status must see the 15 s hold still held, and the stub must emit inside the 3 s idle window
# exclusive-scan: test_overnight_idle_off_and_refusals out (d) idle_minutes 0 turns the check off, so the 5 s session cap ends it however late; the rest are refusals at start
# exclusive-scan: test_overnight_idle_default_seams out (d) the 5 s session must outlast nothing: at the 20 min default no idle check can fire, and load only lengthens the run
# exclusive-scan: test_overnight_unit_caps out (static) reads the caps the stub recorded from its environment; no clock
# exclusive-scan: test_overnight_open_calls out (d) a false hit: "--seconds 5" is text in a fixture log line; activity only parses the log
# exclusive-scan: test_overnight_watchdog_rechecks_before_kill out (d) the 3 s cap only has to arrive: the hook kills the parent at the deadline however late, and each wait after it is an event wait with a 60 s guard
# exclusive-scan: test_overnight_watchdog_orphan_keeps_cap out (d) the 6 s cap only has to arrive after the runner is killed; every wait is an event wait with a 60 s guard
# exclusive-scan: test_overnight_watchdog_ps_failure_keeps_cap out (d) the 3 s cap only has to fire on a hung session; a late cap gives the same timed out
# exclusive-scan: test_overnight_idle_dead_gate_registration in (d) the same idle 3 s / poll 1 s window as test_overnight_idle_spares_gate_call: the stub must emit and register before it closes
TESTS_EXCLUSIVE="test_overnight_hold_on_feature_stop test_overnight_stop_held_by_operator test_overnight_overhead test_overnight_timeout test_overnight_inhibitor test_overnight_claim_without_run_dir test_inbox_lock_busy test_overnight_sighup_while_held test_overnight_sigterm test_overnight_sigint test_overnight_stop_beats_resume test_overnight_resume_wins_at_deadline \
  test_overnight_idle_stall test_overnight_idle_spares_gate_call test_overnight_idle_dead_gate_registration test_overnight_stall_holds_with_until_command \
  test_overnight_deadline_small_session"
TESTS_REAL_CLOCK="test_overnight_kill_after_grace test_overnight_sighup test_inbox_lock_released_on_signal test_overnight_hold_default_poll"
# The knobs run at their production value in the real-clock and exclusive tests; every
# other test polls fast. A test that sets its own POLL_SECONDS (holds_on) still wins.
before_each() {
  unset STUDIO_SETUP_POLL_SECONDS STUDIO_GATE_POLL_SECONDS \
        STUDIO_OVERNIGHT_REAP_POLL_SECONDS STUDIO_OVERNIGHT_DETACH_POLL_SECONDS STUDIO_OVERNIGHT_POLL_SECONDS
  is_real_clock && return 0
  STUDIO_SETUP_POLL_SECONDS=0.2; STUDIO_GATE_POLL_SECONDS=0.2
  STUDIO_OVERNIGHT_REAP_POLL_SECONDS=0.2; STUDIO_OVERNIGHT_DETACH_POLL_SECONDS=0.2
  STUDIO_OVERNIGHT_POLL_SECONDS=1   # land-lock and hold polls: 5 s -> 1 s (existing knob, whole seconds)
  export STUDIO_SETUP_POLL_SECONDS STUDIO_GATE_POLL_SECONDS STUDIO_OVERNIGHT_REAP_POLL_SECONDS \
         STUDIO_OVERNIGHT_DETACH_POLL_SECONDS STUDIO_OVERNIGHT_POLL_SECONDS
}
# #81 and #73: the help documents Final base: and the direct --detach refusal.
test_help_final_base_and_direct_detach() {
  sh "$RUNNER" --help > "$TMP/help-fb.txt" 2>&1
  assert_contains "$TMP/help-fb.txt" 'Final base: <branch>' "help names the Final base header"
  assert_contains "$TMP/help-fb.txt" 'moved since start --detach checked it' "help names the direct --detach refusal"
  assert_contains "$TMP/help-fb.txt" 'use integration mode' "and the workaround"
  assert_contains "$REPO_ROOT/README.md" 'moved since start --detach checked it' "README names the refusal"
  assert_contains "$REPO_ROOT/README.md" 'Final base:' "README names the Final base header"
}
run_tests test_overnight_setup_preflight_single test_help_final_base_and_direct_detach test_overnight_tools_after_setup test_overnight_help_setup_preflight \
  test_overnight_fixture_copy_equals_build test_overnight_fixture_failed_build_not_reused \
  test_overnight_open_calls test_overnight_idle_exemption_anchored test_overnight_denied_scan test_overnight_denials_scan test_overnight_denials_lead_ending test_overnight_hold_hint_strips_lead test_overnight_denied_note_empty_command test_overnight_permission_route_ending test_overnight_idle_stall test_overnight_idle_spares_gate_call \
  test_overnight_idle_dead_gate_registration \
  test_overnight_idle_off_and_refusals test_overnight_idle_default_seams test_overnight_stall_holds_with_until_command \
  test_overnight_watchdog_exits_when_reparented test_overnight_watchdog_idle_off_still_polls test_overnight_watchdog_orphan_keeps_cap test_overnight_watchdog_rechecks_before_kill \
  test_overnight_teardown_ends_nap test_overnight_watchdog_ps_failure_keeps_cap \
  test_overnight_report_done test_overnight_report_not_done test_overnight_preflight_env_warns_not_blocks test_preflight_runner_behind_warns \
  test_overnight_report_anchors test_overnight_report_blocks test_overnight_report_gate_block test_overnight_resume_quote test_overnight_label_t1 \
  test_overnight_session_seconds_refused test_overnight_claim_without_run_dir \
  test_overnight_report_runner_error test_overnight_crash_resume test_overnight_status test_overnight_status_short_lane \
  test_overnight_timeout test_overnight_kill_after_grace test_overnight_bound_single_plan test_overnight_wrap_capped_unit test_overnight_stall_past_wrap_not_capped \
  test_overnight_docs_sync_commit_not_partial test_overnight_unpushed_commit_stays_timed_out test_overnight_partly_pushed_capped_is_partial test_overnight_partial_resets_noprog \
  test_overnight_reap_poll_keeps_budget test_overnight_reap_poll_rejects_bad_value \
  test_overnight_stop_file test_overnight_sigterm test_overnight_sigint test_overnight_sighup \
  test_overnight_stop_no_run test_overnight_inhibitor test_overnight_no_inhibitor \
  test_overnight_help test_overnight_unit_caps test_events_contract_doc test_overnight_dry_run \
  test_overnight_preflight_refusals test_overnight_preflight_spikes test_overnight_preflight_all_failures \
  test_overnight_push_check_refuses_without_workflow test_overnight_push_check_ok_line test_single_plan_one_lane_note test_overnight_caps_readout test_overnight_caps_readout_clamped_and_short test_overnight_caps_readout_per_command test_overnight_node_workers_preflight test_suite_every_single_plan_off test_single_plan_unit_lacks_suite_every test_help_lists_new_keys test_overnight_cfg_quoted_values_opt_in test_overnight_push_check_no_workflows \
  test_overnight_push_check_ssh test_overnight_push_check_unknown_scopes test_overnight_push_check_other_helper \
  test_overnight_tools_missing_refuses test_overnight_tools_present_passes test_overnight_tools_venv_version \
  test_overnight_tools_version_unreadable_warns test_overnight_tools_version_args test_overnight_tools_capped \
  test_overnight_tools_malformed test_overnight_tools_multiline_config test_overnight_tools_absent_unchanged \
  test_overnight_tools_check_modes test_overnight_help_required_tools test_overnight_tools_dotdot_refused \
  test_overnight_config_refusals test_overnight_stop_repairs_config test_overnight_deny_file_required \
  test_overnight_orphan_with_push_not_partial test_overnight_long_checkpoint_tail_moves \
  test_overnight_capped_orphan_not_partial test_overnight_plan_units_not_counted test_overnight_plan_unit_push_not_partial \
  test_overnight_lock test_overnight_first_use_ignores \
  test_overnight_start_args test_overnight_reclaim_race test_overnight_reclaim_finds_live_lock \
  test_overnight_sequence_to_done test_overnight_launch_argv test_overnight_launch_allow_rules test_overnight_ignores_inherited_lane_vars \
  test_overnight_retry_then_no_progress test_overnight_orphaned_unit test_overnight_progress_resets_retry \
  test_overnight_retries_zero test_overnight_stop_line test_overnight_copied_stop_not_new \
  test_overnight_run_budget test_overnight_cost_no_result_estimated test_overnight_cost_estimate_helpers \
  test_overnight_cost_estimate_killed_unit test_overnight_cost_estimate_calibrated test_overnight_cost_estimate_empty_transcript \
  test_overnight_cost_counts_toward_budget test_overnight_unexpected_stage \
  test_overnight_overhead test_overnight_unknown_label_stops \
  test_overnight_models_by_unit test_overnight_check_unit test_overnight_adopt_config_refusals test_overnight_config_refusals_v2 \
  test_overnight_default_branch_required test_overnight_deny_merge_basename \
  test_overnight_run_usd_default_uncapped \
  test_overnight_deny_rules_basic test_overnight_deny_rules_no_origin_head test_overnight_deny_rules_no_merge_command \
  test_overnight_deny_rules_dir test_overnight_deny_rules_outside_git test_overnight_deny_rules_empty_file \
  test_overnight_deny_rules_usage test_overnight_deny_rules_match_launch \
  test_overnight_origin_written test_overnight_origin_absent_without_variable test_overnight_origin_refused \
  test_overnight_hold_config_refused test_overnight_channel_file test_overnight_unit_env \
  test_overnight_deadline_exported test_overnight_deadline_small_session test_help_exits_clean \
  test_overnight_events_two_units \
  test_say_writes_message \
  test_say_dash_text_and_unit \
  test_say_empty_text_exit_2 \
  test_say_ids_ledger_and_inbox \
  test_say_cap \
  test_say_cap_counts_characters test_say_cap_retiring_not_counted test_say_bad_directive_chars_defaults test_inbox_lock_failures \
  test_said_lists_states \
  test_unsay_pending_active_delivered \
  test_unsay_id_prefix \
  test_unsay_loses_race_to_hook \
  test_hold_resume_stop_table \
  test_hold_resume_stop_usage_and_unwritable test_hold_minutes_zero \
  test_single_plan_verbs \
  test_resume_refused_dirty_ledger \
  test_resume_from_feature_worktree \
  test_verbs_refusals \
  test_verbs_run_pinning test_verbs_per_run_channel_and_stop_run test_overnight_lock_refuses_live_manifest \
  test_inbox_lock_stale_broken \
  test_inbox_lock_busy \
  test_inbox_lock_released_on_signal \
  test_inbox_unlock_after_release_keeps_foreign_lock \
  test_channel_sourced_only \
  test_overnight_hold_on_feature_stop \
  test_overnight_start_ledger_stop_ends_at_once \
  test_overnight_resume_runs_next_unit \
  test_overnight_new_stop_holds_again \
  test_overnight_hold_deadline test_overnight_hold_default_poll \
  test_overnight_hold_notifies_once test_overnight_hold_reminder_before_expiry \
  test_overnight_notify_failure_not_fatal test_overnight_notify_hang_capped test_overnight_notify_seconds_refused \
  test_overnight_stop_beats_resume \
  test_overnight_resume_wins_at_deadline \
  test_overnight_requeue_then_hold \
  test_overnight_recorded_directive_stays_delivered \
  test_overnight_requeue_id_prefix \
  test_overnight_requeue_done_no_hold \
  test_overnight_requeue_corrupt_header \
  test_overnight_prestop_and_limit_end_at_once \
  test_overnight_stop_story_running \
  test_overnight_hold_story_running \
  test_overnight_hold_last_unit_done_finishes \
  test_overnight_run_stop_while_held \
  test_overnight_hold_minutes_zero_ends_at_once \
  test_overnight_requeue_minimal_path test_overnight_subagent_claim_not_a_requeue \
  test_overnight_orphaned_holds_after_isolation \
  test_overnight_stop_held_by_operator \
  test_overnight_stop_pending_never_holds \
  test_overnight_sighup_while_held \
  test_overnight_requeue_retire \
  test_overnight_origin_check_holds_unpushed test_overnight_origin_check_ends_without_holds \
  test_overnight_origin_check_resume_after_push test_overnight_origin_check_skips_default_branch \
  test_overnight_origin_check_noprog_not_checked test_overnight_origin_check_single_branch_clone \
  test_status_two_runs_blocks_oldest_first test_status_run_not_live test_status_registry_root_once \
  test_watch_run_selects test_stop_two_runs_refuses test_stop_run_writes_own_flag test_stop_all_writes_each_flag \
  test_stop_story_unchanged test_verbs_channel_resolution_by_story test_verbs_channel_run_flag_slug_or_basename \
  test_verbs_channel_no_run_lists_story test_verbs_channel_ambiguous_story_refused test_verbs_channel_start_dir_from_lock test_help_names_concurrent_runs \
  test_status_sessions_line_first \
  test_single_plan_follows_story_after_unit_1 test_single_plan_rerun_after_stop_before_handoff \
  test_single_plan_story_not_found_stops test_single_plan_resume_line_names_story_worktree \
  test_single_plan_ambiguous_story_stops test_single_plan_preflight_names_story \
  test_single_plan_from_story_worktree test_single_plan_in_place_keeps_main_pointer \
  test_channel_say_task_scope_retires test_channel_say_task_bare_resolves_current test_channel_say_task_refusals \
  test_channel_say_file_verbatim test_channel_say_stdin test_requeue_task_directive_recorded \
  test_say_env_writes_set test_say_env_refusals test_say_env_unsay_removes test_overnight_env_directive_reaches_retry \
  test_overnight_task_directive_reshown \
  test_requeue_note_never_requeued test_requeue_multiline_left_one_line test_queue_note_writes_runner_note test_requeue_stale_task_not_delivered \
  test_channel_ledger_follows_story test_status_reads_persisted_spec \
  test_single_plan_follows_adopted_legacy_story test_single_plan_legacybranch_in_unit_follows \
  test_single_plan_ignores_new_story_in_start
