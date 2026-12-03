#!/bin/sh
# operator-inbox.sh — delivers a live overnight run's operator messages to a
# unit's main session (#27; spec AC9-12). Registered for SessionStart
# (startup|compact) and PostToolUse (*). Outside an overnight unit (no
# STUDIO_UNIT_TAG or no STUDIO_RUN_DIR) it exits at once, reading nothing:
# it runs on every tool call of every claude-gd session. Never fails a tool
# call: exit 0 on every path, errors to <run dir>/hook.log (AC29).
#
# startup, PostToolUse: claim each pending message of the unit's story,
# lowest id first, by mv into inbox/<story>/delivered/<unit tag>/ (a message
# another hook claimed first is skipped), and print one delivery block —
# plain text at SessionStart, hookSpecificOutput.additionalContext JSON at
# PostToolUse.
# A subagent's PostToolUse (a top-level agent_id, #116) claims too, so a
# message reaches a unit whose main session waits on a subagent. It never
# claims a runner note, and its block says to apply the message, not record
# it. Each message it claims leaves a relay marker
# inbox/<story>/relay/<unit tag>/<id>.msg (the agent id): the main session's
# next claim takes each marker once (mv; a lost race skips it) and shows
# those messages as already delivered to a subagent, with the usual record
# instructions. message_delivered is logged once per message, at the claim.
# compact: re-show what this unit tag already claimed, claiming nothing.
#
# Deadline notices (every session of the unit, subagents too, with or without
# a story): once STUDIO_UNIT_WRAP_AT has passed, a WRAP-UP line; from
# STUDIO_UNIT_DEADLINE - 180 s, a FINAL line. Each fires once per (unit tag,
# main|agent_id), claimed by a marker file under <run dir>/deadline/. Before
# WRAP_AT the cost is one `date +%s`. Inbox messages and a notice due in the
# same call go out in one block, the notice first.
# Byte collation: under a UTF-8 locale macOS sh matches [a-z] by collation (A-Y too).
unset LC_ALL; LC_COLLATE=C
trap 'exit 0' EXIT
[ -n "${STUDIO_UNIT_TAG:-}" ] && [ -n "${STUDIO_RUN_DIR:-}" ] || exit 0
RD="$STUDIO_RUN_DIR"; TAG="$STUDIO_UNIT_TAG"
LC_ALL=C; export LC_ALL
[ -d "$RD" ] || exit 0
# A manifest run's unit with no story (the final step) gets nothing (AC9).
NOSTORY=0
if [ -f "$RD/rows.tsv" ]; then S="${STUDIO_STORY:-}"; [ -n "$S" ] || NOSTORY=1; else S=-; fi
# Nothing due, nothing to read: a storyless unit before WRAP_AT exits here, as before.
NOW=""
case "${STUDIO_UNIT_WRAP_AT:-}" in
  ''|*[!0-9]*) [ "$NOSTORY" = 0 ] || exit 0 ;;
  *) NOW="$(date +%s)"
     [ "$NOW" -ge "$STUDIO_UNIT_WRAP_AT" ] || [ "$NOSTORY" = 0 ] || exit 0 ;;
esac
exec 2>> "$RD/hook.log"
HERE="$(cd "$(dirname "$0")" && pwd)"
EV="$HERE/../bin/studio-event"
IN="$(cat)"

# field KEY — a top-level string field of the hook input (R19: no jq).
field() { printf '%s' "$IN" | tr -d '\n' | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1; }
# msg_get and msg_body are the same as in overnight-channel.sh, and sq the
# same as in studio-overnight (kept identical; byte-wise, so invalid UTF-8 in
# a message body is carried whole). msg_body is the text verbatim, its lines
# kept (a `say --file` handoff is multi-line).
msg_get() { LC_ALL=C sed -n "1,/^--\$/s/^$1: //p" "$2" 2>/dev/null | head -n 1; }
msg_body() { LC_ALL=C sed '1,/^--$/d' "$1" 2>/dev/null; }
sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
# esc TEXT — TEXT as one ledger line: \ doubled, each newline written \n
# (studio-brief and `said` undo both).
esc() { printf '%s' "$1" | LC_ALL=C sed 's/\\/\\\\/g' | LC_ALL=C awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }'; }
# top_agent_id — prints the top-level agent_id's value (x when empty) and
# succeeds when the hook input has one (a subagent's call). A cheap grep
# first; only a match pays for the depth scan that ignores an agent_id key
# nested in tool_input or tool_response.
top_agent_id() {
  printf '%s' "$IN" | grep -q '"agent_id"' || return 1
  printf '%s' "$IN" | tr -d '\n' | awk '{
    n = length($0); d = 0; ins = 0; cur = ""; last = ""; lastd = -1
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1)
      if (ins) {
        if (c == "\\") i++
        else if (c == "\"") { ins = 0; last = cur; lastd = d }
        else cur = cur c
      } else if (c == "\"") { ins = 1; cur = "" }
      else if (c == "{" || c == "[") d++
      else if (c == "}" || c == "]") d--
      else if (c == ":" && d == 1 && lastd == 1 && last == "agent_id") {
        i++; while (substr($0, i, 1) ~ /[ \t]/) i++
        v = ""
        if (substr($0, i, 1) == "\"") {
          for (i++; i <= n; i++) {
            c = substr($0, i, 1)
            if (c == "\\") i++
            else if (c == "\"") break
            else v = v c
          }
        }
        gsub(/[^A-Za-z0-9_-]/, "_", v)
        print (v == "" ? "x" : v); exit 0
      }
    }
    exit 1 }'
}
# list DIR — DIR's message file names, lowest id first.
list() {
  for _f in "$1"/[0-9]*.msg; do [ -f "$_f" ] && printf '%s\n' "${_f##*/}"; done \
    | grep -E '^[0-9]+\.msg$' | sort -n
}

# hhmm EPOCH — local HH:MM (BSD date -r, else GNU date -d).
hhmm() { date -r "$1" +%H:%M 2>/dev/null || date -d "@$1" +%H:%M 2>/dev/null || echo "?"; }
# notice_once KIND WHO — claim the marker (atomic: noclobber create); true when
# this call won it.
notice_once() {
  _mk="$RD/deadline/$TAG.$2.$1"
  [ -f "$_mk" ] && return 1
  mkdir -p "$RD/deadline" 2>/dev/null || return 1
  ( set -C; : > "$_mk" ) 2>/dev/null
}
# wrap_text / final_text — the main session's notice lines (NOW, _dl set).
wrap_text() {
  if [ -n "$_dl" ]; then
    printf 'WRAP-UP (STUDIO_UNIT_WRAP_AT passed): %s min to the hard stop at %s. Start no gate and no subagent. Commit and push green work, write the T<n> checkpoint ledger line (execute §8), end the turn.' "$(( (_dl - NOW > 0 ? _dl - NOW + 59 : 0) / 60 ))" "$(hhmm "$_dl")"
  else
    printf 'WRAP-UP (STUDIO_UNIT_WRAP_AT passed): the hard stop is near. Start no gate and no subagent. Commit and push green work, write the T<n> checkpoint ledger line (execute §8), end the turn.'
  fi
}
final_text() { printf 'FINAL: %s min left — commit what is green and end now.' "$(( (_dl - NOW > 0 ? _dl - NOW + 59 : 0) / 60 ))"; }
# deadline_notices WHO — NOTICE: the lines due now for session WHO (main or an
# agent id). Called only once NOW >= WRAP_AT, or for the final line.
deadline_notices() {
  NOTICE=""
  _dl="${STUDIO_UNIT_DEADLINE:-}"
  case "$_dl" in ''|*[!0-9]*) _dl="" ;; esac
  if [ "$NOW" -ge "$STUDIO_UNIT_WRAP_AT" ] && notice_once wrap "$1"; then
    if [ "$1" = main ]; then
      NOTICE="$(wrap_text)"
    else
      NOTICE="WRAP-UP: return to the orchestrator now with what is done and what is left; start nothing new."
    fi
  fi
  if [ -n "$_dl" ] && [ "$NOW" -ge $(( _dl - 180 )) ] && notice_once final "$1"; then
    _f="$(final_text)"
    NOTICE="${NOTICE:+$NOTICE
}$_f"
  fi
}

EVN="$(field hook_event_name)"
AGENT=0
case "$EVN" in
  SessionStart)
    case "$(field source)" in
      startup) MODE=claim; VIA=session_start ;;
      compact) MODE=reshow ;;
      *) exit 0 ;;
    esac ;;
  PostToolUse)
    AGENT_ID="$(top_agent_id)" && AGENT=1
    MODE=claim; VIA=tool_call ;;
  *) exit 0 ;;
esac
NOTICE=""
if [ -n "$NOW" ] && [ "$NOW" -ge "$STUDIO_UNIT_WRAP_AT" ]; then
  WHO=main
  if [ "$AGENT" = 1 ]; then
    WHO="agent-$AGENT_ID"
  fi
  deadline_notices "$WHO"
fi
# A compaction must not drop the nudge: re-show what the main session was told.
if [ "$MODE" = reshow ] && [ -n "$NOW" ]; then
  _dl="${STUDIO_UNIT_DEADLINE:-}"; case "$_dl" in ''|*[!0-9]*) _dl="" ;; esac
  if [ -f "$RD/deadline/$TAG.main.wrap" ]; then NOTICE="$(wrap_text)"; fi
  if [ -n "$_dl" ] && [ -f "$RD/deadline/$TAG.main.final" ]; then
    NOTICE="${NOTICE:+$NOTICE
}$(final_text)"
  fi
fi

BLOCKOUT=""
inbox_part() {
[ "$NOSTORY" = 0 ] || return 0
IB="$RD/inbox/$S"; DL="$IB/delivered/$TAG"; RL="$IB/relay/$TAG"
[ -d "$IB" ] || return 0

SHOW=""; RELAY=""; RWHO=""
if [ "$MODE" = claim ]; then
  if [ "$AGENT" = 0 ]; then
    # Messages a subagent of this unit claimed: shown here once (#116).
    for m in $(list "$RL"); do
      # Take the marker by mv to a name of this hook alone, as messages are claimed:
      # a rename has one winner; two racing plain rm calls could both report success.
      mv "$RL/$m" "$RL/.taken.$$.$m" 2>/dev/null || continue   # another hook showed it first
      _who="$(cat "$RL/.taken.$$.$m" 2>/dev/null)"; rm -f "$RL/.taken.$$.$m"
      [ -f "$DL/$m" ] || continue           # requeued since: it is pending again
      RELAY="$RELAY $m"
      case " $RWHO " in *" ${_who:-x} "*) ;; *) RWHO="${RWHO:+$RWHO }${_who:-x}" ;; esac
    done
    HEAD="OPERATOR MESSAGES — from the user, for story $S (overnight run)."
  else
    HEAD="OPERATOR MESSAGES — from the user, for story $S (overnight run), delivered to you as a subagent."
  fi
  for m in $(list "$IB"); do
    case "$(msg_get scope "$IB/$m")" in
      note) [ "$AGENT" = 0 ] || continue ;;   # the runner's note briefs the orchestrator
      story|unit|task|retire) ;;
      *) [ -f "$IB/$m" ] || continue   # another hook claimed it first: not malformed
         # a malformed message is logged once, not on every tool call
         grep -qF "operator-inbox: $IB/$m has no scope header" "$RD/hook.log" 2>/dev/null \
           || echo "operator-inbox: $IB/$m has no scope header; left pending" >&2
         continue ;;
    esac
    mkdir -p "$DL" || break
    mv "$IB/$m" "$DL/$m" 2>/dev/null || continue   # another hook claimed it first
    SHOW="$SHOW $m"
    if [ "$AGENT" = 1 ]; then
      { mkdir -p "$RL" && printf '%s\n' "$AGENT_ID" > "$RL/$m"; } || true
      sh "$EV" "$RD" message_delivered "story=$S" "id:=${m%.msg}" "scope=$(msg_get scope "$DL/$m")" "unit=$TAG" "via=subagent" "agent=$AGENT_ID" || true
    else
      sh "$EV" "$RD" message_delivered "story=$S" "id:=${m%.msg}" "scope=$(msg_get scope "$DL/$m")" "unit=$TAG" "via=$VIA" || true
    fi
  done
else
  HEAD="OPERATOR MESSAGES — reminder: already delivered in this unit, from the user, for story $S (overnight run)."
  SHOW="$(list "$DL")"
  # The re-show is the main session seeing them: a subagent claim among them
  # is shown, so its relay marker goes (no second showing, and requeue_check
  # counts it as seen).
  for m in $SHOW; do rm -f "$RL/$m" 2>/dev/null; done
fi
[ -n "$(printf '%s' "$SHOW$RELAY" | tr -d ' \n')" ] || return 0

# record_how — the recording instruction's lines after its first, shared by
# story and task messages.
record_how() {
  printf '%s\n' "    ledger at your recording point — after §0 step (c), not merely after" \
    "    EnterWorktree; in a --land, --gate-repair or --debug-repair unit, after entering the" \
    "    feature checkout — single-quoted, and commit it with your next ledger" \
    "    commit (push only what you would push anyway):"
}
# block HEAD LIST [sub|notes|ops] — LIST's runner notes first (each under its
# own heading, never recorded), then its operator messages under HEAD, then the
# conflict rule. sub: a subagent's block (apply the messages, record nothing);
# notes: only the notes; ops: only the operator messages (no rule).
block() {
  HEAD="$1"; SHOW="$2"; MODE="${3:-}"; OPS=0
  for m in $SHOW; do
    f="$DL/$m"
    if [ "$(msg_get scope "$f")" != note ]; then OPS=1; continue; fi
    [ "$MODE" != ops ] || continue
    printf 'RUNNER NOTE (previous attempt of %s)\n' "$(msg_get task "$f")"
    printf '%s\n' "$(msg_body "$f")"
    printf '%s\n' "  → From the overnight runner, not the user: where the last unit left this" \
      "    task. Pick up from it; do not record it."
  done
  [ "$MODE" != notes ] && [ "$OPS" = 1 ] || return 0
  printf '%s\n' "$HEAD"
  if [ "$MODE" = sub ]; then
    for m in $SHOW; do
      f="$DL/$m"; id="${m%.msg}"
      case "$(msg_get scope "$f")" in
        retire) printf '[retire %s]\n' "$(msg_get target "$f")"
                printf '%s\n' "  → Stop following directive $(msg_get target "$f") now." ;;
        task)   printf '[%s, task %s] %s\n' "$id" "$(msg_get task "$f")" "$(msg_body "$f")" ;;
        *)      printf '[%s, %s] %s\n' "$id" "$(msg_get scope "$f")" "$(msg_body "$f")" ;;
      esac
    done
    printf '%s\n' "Apply these to the work you are doing now. Do not record them: your orchestrator" \
      "is shown them when you return and records them. Say in your report that you got them," \
      "and name any that conflicts with your brief."
    return 0
  fi
  for m in $SHOW; do
    f="$DL/$m"; id="${m%.msg}"
    case "$(msg_get scope "$f")" in
      story)
        printf '[%s, story] %s\n' "$id" "$(msg_body "$f")"
        printf '%s\n' "  → Follow this for the rest of the story. Record it in the feature checkout's"
        record_how
        printf '    studio-state ledger %s\n' "$(sq "Directive $id: $(esc "$(msg_body "$f")")")" ;;
      task)
        tk="$(msg_get task "$f")"
        printf '[%s, task %s] %s\n' "$id" "$tk" "$(msg_body "$f")"
        printf '%s\n' "  → Follow this until $tk is complete. Record it in the feature checkout's"
        record_how
        printf '    studio-state ledger %s\n' "$(sq "Directive $id $tk: $(esc "$(msg_body "$f")")")" ;;
      unit)
        printf '[%s, unit] %s\n' "$id" "$(msg_body "$f")"
        printf '%s\n' "  → Follow this in this unit only. Do not record it." ;;
      retire)
        tg="$(msg_get target "$f")"
        printf '[retire %s]\n' "$tg"
        printf '%s\n' "  → Stop following directive $tg. Record, the same way:"
        printf '    studio-state ledger %s\n' "$(sq "Directive $tg retired")" ;;
    esac
  done
  [ "$MODE" != ops ] || return 0
  conflict_rule
}
conflict_rule() {
  printf '%s\n' "If a message conflicts with the approved plan or spec, follow it for how you" \
    'work; for what you build, record a `Stop: [scope] …` with the conflict instead.'
}

if [ "$AGENT" = 1 ]; then
  BLOCKOUT="$(block "$HEAD" "$SHOW" sub)"
else
  # The runner notes first, then the messages a subagent took, then the ones
  # claimed here; the conflict rule once, when any operator message is shown.
  _nb="$(block "$HEAD" "$SHOW" notes)"; _rb=""; _tb=""
  [ -z "$RELAY" ] || _rb="$(block "OPERATOR MESSAGES — already delivered to a subagent ($RWHO) of this unit, which applied them; from the user, for story $S (overnight run). Follow and record them as below." "$RELAY" ops)"
  _cb="$(block "$HEAD" "$SHOW" ops)"
  [ -z "$_rb$_cb" ] || _tb="$(conflict_rule)"
  BLOCKOUT=""
  for _bp in "$_nb" "$_rb" "$_cb" "$_tb"; do [ -z "$_bp" ] || BLOCKOUT="${BLOCKOUT:+$BLOCKOUT
}$_bp"; done
fi
}
inbox_part
OUT="$BLOCKOUT"
if [ -n "$NOTICE" ]; then OUT="$NOTICE${OUT:+
$OUT}"; fi
[ -n "$OUT" ] || exit 0
if [ "$EVN" = SessionStart ]; then
  printf '%s\n' "$OUT"
else
  # session-start.sh's escape pipeline (trial t5): \r and control bytes
  # dropped, \ " and tab escaped, lines joined with \n.
  TAB="$(printf '\t')"
  ESC="$(printf '%s\n' "$OUT" | tr -d '\r' | tr -d '\000-\010\013\014\016-\037' \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e "s/$TAB/\\\\t/g" \
    | awk 'BEGIN { ORS = "" } NR > 1 { printf "\\n" } { printf "%s", $0 }')"
  printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s"}}\n' "$ESC"
fi
exit 0
