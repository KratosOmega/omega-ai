#!/bin/sh
# overnight-channel.sh — the operator channel (#27; spec AC1-8): the verbs
# say, said, unsay, hold, resume and stop <story>, --run, run discovery, the
# inbox lock, ids and the cap; plus the message helpers the runner shares
# (msg_get, msg_body, inbox_lock, inbox_unlock). Sourced by studio-overnight
# before its dispatch; never run on its own. The verbs write only
# inbox/<story>/<id>.msg and control/<story>.<kind> in the live run's dir,
# each by temp file then mv, and never a story record (R1, R27); `say --env`
# also writes inbox/<story>/env/<id>.env (#131).
# Byte collation: under a UTF-8 locale macOS sh matches [a-z] by collation (A-Y too).
unset LC_ALL; LC_COLLATE=C
[ -n "${SELF_DIR:-}" ] || { echo "overnight-channel.sh: sourced by studio-overnight" >&2; exit 2; }
CH_TAB="$(printf '\t')"

# msg_get KEY FILE — a message header's value (header lines only).
msg_get() { LC_ALL=C sed -n "1,/^--\$/s/^$1: //p" "$2" 2>/dev/null | head -n 1; }
# msg_body FILE — the message text, verbatim (its lines kept: a `say --file`
# handoff is multi-line). Kept identical to operator-inbox.sh's copy.
msg_body() { LC_ALL=C sed '1,/^--$/d' "$1" 2>/dev/null; }
# mtime PATH — PATH's modification time in epoch seconds (GNU, else BSD).
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

# inbox_lock DIR WAIT [break] — R10: mkdir DIR/.lock, retried each second
# for up to WAIT seconds, the owner token "<pid> <epoch>" (IL_TOKEN) in
# DIR/.lock/owner. With `break`, a lock whose dir is over 10 s old is renamed
# to a unique name, then removed, or put back when the renamed dir is fresh
# (it was a waiter's new lock). Returns 1 on timeout, 2 when DIR cannot be
# created. A stale lock that cannot be renamed counts against WAIT like any
# other wait. The runner calls it without `break`, so it needs no stat (the
# minimal PATH).
inbox_lock() {
  mkdir -p "$1" 2>/dev/null || return 2
  _il_t=0; _il_c=0
  while ! mkdir "$1/.lock" 2>/dev/null; do
    if [ "${3:-}" = break ] && [ "$_il_c" -lt 20 ] && _il_m="$(mtime "$1/.lock")" && [ -n "$_il_m" ] \
       && [ $(( $(date +%s) - _il_m )) -gt 10 ]; then
      _il_c=$((_il_c + 1))
      _il_s="$1/.lock.stale.$$.$(date +%s)"
      if mv "$1/.lock" "$_il_s" 2>/dev/null; then
        _il_m="$(mtime "$_il_s")"
        if [ -n "$_il_m" ] && [ $(( $(date +%s) - _il_m )) -le 10 ]; then
          [ -e "$1/.lock" ] || mv "$_il_s" "$1/.lock" 2>/dev/null   # a new lock: put it back (never nest it)
        else
          rm -rf "$_il_s"
        fi
        continue
      fi
    fi
    [ "$_il_t" -lt "$2" ] || return 1
    sleep 1; _il_t=$((_il_t + 1))
  done
  IL_TOKEN="$$ $(date +%s)"; printf '%s\n' "$IL_TOKEN" > "$1/.lock/owner" 2>/dev/null
  return 0
}
# inbox_unlock DIR — release DIR/.lock when this process holds it.
inbox_unlock() {
  [ -n "${IL_TOKEN:-}" ] || return 0
  [ "$(cat "$1/.lock/owner" 2>/dev/null)" != "${IL_TOKEN:-}" ] || rm -rf "$1/.lock"
  IL_TOKEN=""
}

# chan_fail CODE TEXT — one stderr line, exit CODE.
chan_fail() { say "$2"; exit "$1"; }
# chan_lock — take CH_IB's lock (waiting up to the inbox wait) or fail with
# the real reason: busy, or the inbox dir cannot be created.
chan_lock() {
  inbox_lock "$CH_IB" "${STUDIO_OVERNIGHT_INBOX_WAIT:-15}" break; _cl_rc=$?
  if [ "$_cl_rc" = 0 ]; then
    # a verb is its own process: a signal or an exit releases the lock (the
    # runner never breaks a lock, so a stale one would skip its checks all night)
    trap 'inbox_unlock "$CH_IB"' EXIT
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    return 0
  fi
  if [ "$_cl_rc" = 2 ]; then chan_fail 1 "cannot create $CH_IB"; fi
  chan_fail 1 "inbox busy: story $CH_STORY (try again)"
}
chan_usage() {
  {
    echo "usage: studio-overnight say <story> [--unit | --task [T<n>] [--env KEY=VALUE]…] [--run <run>] ('<text>' | -- <text> | --file <path> | -)"
    echo "       studio-overnight said|hold|resume|stop <story> [--run <run>] | unsay <story> <id> [--run <run>] | stop [--run <run>]"
    echo "       (<story> is - in a single-plan run; <run> is the run dir's basename;"
    echo "       --file and - keep the text verbatim except its trailing blank lines, which are dropped;"
    echo "       --env: STUDIO_GATE_SECONDS=<n> or STUDIO_GATE_MINUTES=<n>, text optional)"
  } >&2
  exit 2
}
# chan_args ARGS… — A_RUN, A_UNIT, A_TASK (1 with --task) and A_TASKN (its
# T<n>, empty for a bare --task: a next word T<n> or t<n> is taken as its
# value, as T<n>; T0 or a leading zero such as T05 returns 2),
# A_FILE (--file), A_DASH, A_TEXT (every word after --, joined by spaces),
# A_N positionals in A_P1..A_P3 (a lone - is one: say's stdin), and (#131)
# A_ENVN, how many --env were given, A_ENV the allowed KEY=VALUE words
# (chan_env_ok) in order, A_ENVBAD the first word that is not one. Returns 2 on
# an unknown option, --run, --file or --env with no value, or a fourth positional.
chan_args() {
  A_RUN=""; A_UNIT=0; A_TASK=0; A_TASKN=""; A_FILE=""; A_DASH=0; A_TEXT=""; A_N=0; A_P1=""; A_P2=""; A_P3=""
  A_ENVN=0; A_ENV=""; A_ENVBAD=""
  while [ "$#" -gt 0 ]; do
    if [ "$A_DASH" = 1 ]; then A_TEXT="${A_TEXT:+$A_TEXT }$1"; shift; continue; fi
    case "$1" in
      --) A_DASH=1 ;;
      --run) [ "$#" -ge 2 ] || return 2; A_RUN="$2"; shift ;;
      --unit) A_UNIT=1 ;;
      --task) A_TASK=1
              # T<n> or t<n> (normalised to T<n>); T0 or a leading zero is usage
              case "${2:-}" in
                [Tt][0-9]*) case "${2#?}" in
                              *[!0-9]*) ;;
                              0*) return 2 ;;
                              *) A_TASKN="T${2#?}"; shift ;;
                            esac ;;
              esac ;;
      --file) [ "$#" -ge 2 ] || return 2; A_FILE="$2"; shift ;;
      --env) [ "$#" -ge 2 ] || return 2; A_ENVN=$((A_ENVN + 1))
             if chan_env_ok "$2"; then A_ENV="${A_ENV:+$A_ENV }$2"; else [ -n "$A_ENVBAD" ] || A_ENVBAD="$2"; fi
             shift ;;
      -?*) return 2 ;;
      *) [ "$A_N" -lt 3 ] || return 2; A_N=$((A_N + 1)); eval "A_P$A_N=\$1" ;;
    esac
    shift
  done
}
# chan_env_ok WORD — #131's allowlist: STUDIO_GATE_SECONDS=<n> or
# STUDIO_GATE_MINUTES=<n>, n a whole number 1-999999 with no leading zero. A
# directive can set how studio-gate caps a run, nothing else.
chan_env_ok() {
  case "$1" in STUDIO_GATE_SECONDS=*|STUDIO_GATE_MINUTES=*) ;; *) return 1 ;; esac
  case "${1#*=}" in ''|0*|*[!0-9]*|???????*) return 1 ;; esac
  return 0
}

# chan_find_run — R2: CH_RUN, CH_ROOT, CH_START, CH_PID and CH_LOCK of the
# one live run this verb acts on, or exit 1. Inside a project: a live run of
# runs_live, the one --run names (its slug or run dir basename, runs_match),
# its start dir the run's recorded one (D12). Outside: the live registry
# entries, filtered by --run; CH_LOCK from that root's runs_live.
chan_find_run() {
  CH_RUN=""; CH_ROOT=""; CH_START=""; CH_PID=""; CH_LOCK=""
  if [ -n "$STATE_ROOT" ] && [ -d "$STATE_ROOT/.studio" ]; then
    _cf_live="$(runs_live "$STATE_ROOT")"
    if [ -n "$A_RUN" ]; then
      _cf_l="$(printf '%s\n' "$_cf_live" | runs_match "$A_RUN")"
      [ -n "$_cf_l" ] || chan_fail 1 "run $A_RUN is not live"
    else
      _cf_n="$(printf '%s\n' "$_cf_live" | grep -c .)"
      [ "$_cf_n" -gt 0 ] || chan_fail 1 "no live run in $STATE_ROOT"
      # AC13: the live run that lists the story (oldest first); none lists it:
      # the only live run (chan_open then refuses with its own text), else a
      # failure. A verb with no story uses the only-live-run rule.
      _cf_l=""
      if [ -n "$A_P1" ]; then
        # Every run listing it, by cut (see below): two or more is a refusal.
        _cf_hits=""; _cf_names=""; _cf_k=0
        while IFS= read -r _cf_ln; do
          [ -n "$_cf_ln" ] || continue
          _cf_d="$(printf '%s\n' "$_cf_ln" | cut -f5)"
          awk -F'\t' -v s="$A_P1" '$1 == s { f = 1 } END { exit !f }' "$_cf_d/rows.tsv" 2>/dev/null || continue
          _cf_k=$((_cf_k + 1)); _cf_l="$_cf_ln"
          _cf_names="${_cf_names:+$_cf_names, }$(printf '%s\n' "$_cf_ln" | cut -f2)"
        done <<EOF
$_cf_live
EOF
        [ "$_cf_k" -lt 2 ] || chan_fail 1 "$A_P1 is in $_cf_k live runs ($_cf_names) — use --run <slug>"
      fi
      if [ -z "$_cf_l" ]; then
        [ "$_cf_n" = 1 ] || chan_fail 1 "no live run lists ${A_P1:-that story}"
        _cf_l="$_cf_live"
      fi
    fi
    # Fields by cut, not `read`: a tab is IFS white space, so an empty start
    # dir would shift the lock path into its place.
    CH_PID="$(printf '%s\n' "$_cf_l" | cut -f4)"; CH_RUN="$(printf '%s\n' "$_cf_l" | cut -f5)"
    _cf_sd="$(printf '%s\n' "$_cf_l" | cut -f6)"; CH_LOCK="$(printf '%s\n' "$_cf_l" | cut -f7)"
    CH_ROOT="$STATE_ROOT"; CH_START="${_cf_sd:-$START_DIR}"
    return 0
  fi
  _cf_n=0; _cf_names=""
  for _cf_e in "$REGISTRY"/overnight-*; do
    [ -f "$_cf_e" ] && reg_live "$_cf_e" || continue
    _cf_r="$(reg_get run "$_cf_e")"
    [ -z "$A_RUN" ] || [ "${_cf_r##*/}" = "$A_RUN" ] || continue
    _cf_n=$((_cf_n + 1)); _cf_names="${_cf_names:+$_cf_names, }${_cf_r##*/}"
    CH_RUN="$_cf_r"; CH_ROOT="$(reg_get root "$_cf_e")"; CH_START="$(reg_get start "$_cf_e")"; CH_PID="$(reg_get pid "$_cf_e")"
  done
  if [ "$_cf_n" -eq 0 ]; then
    [ -z "$A_RUN" ] || chan_fail 1 "run $A_RUN is not live"
    chan_fail 1 "no live run (run the verb in the run's project, or name the run with --run)"
  fi
  [ "$_cf_n" -eq 1 ] || chan_fail 1 "$_cf_n live runs ($_cf_names): name one with --run"
  CH_LOCK="$(runs_live "$CH_ROOT" | runs_match "${CH_RUN##*/}" | cut -f7)"
}
# chan_open VERB STORY — R3, AC4, AC6: the run's channel file, the story's
# membership and record (CH_REC), and its paths. Exit 1 on any refusal.
chan_open() {
  CH_NAME="${CH_RUN##*/}"; CH_STORY="$2"
  [ -f "$CH_RUN/channel" ] || chan_fail 1 "run $CH_NAME predates the operator channel (restart it to use $1)"
  CH_HOLD_MIN="$(sed -n 's/^hold_minutes=//p' "$CH_RUN/channel" | head -n 1)"
  CH_DCHARS="$(sed -n 's/^directive_chars=//p' "$CH_RUN/channel" | head -n 1)"
  # a malformed value falls back to the default (config range 500-16000)
  case "$CH_DCHARS" in ''|*[!0-9]*) CH_DCHARS=4000 ;; esac
  { [ "$CH_DCHARS" -ge 500 ] && [ "$CH_DCHARS" -le 16000 ]; } || CH_DCHARS=4000
  if [ -f "$CH_RUN/rows.tsv" ]; then
    CH_MODE=manifest
    awk -F'\t' -v id="$2" '$1 == id { f = 1 } END { exit !f }' "$CH_RUN/rows.tsv" \
      || chan_fail 1 "story $2 is not in run $CH_NAME"
    CH_REC="$(cat "$CH_RUN/stories/$2" 2>/dev/null)"
  else
    CH_MODE=single
    [ "$2" = - ] || chan_fail 1 "run $CH_NAME is a single-plan run: its story is -"
    CH_REC="$(cat "$CH_RUN/control/-.held" 2>/dev/null)"; [ -n "$CH_REC" ] || CH_REC=running
  fi
  case "$CH_REC" in landed*|stopped*|skipped*) chan_fail 1 "story $2 has ended: $CH_REC" ;; esac
  CH_IB="$CH_RUN/inbox/$2"; CH_CTL="$CH_RUN/control"
}
# chan_show — the story's `studio-state show` (its pointer header, then its
# feature-ledger lines `- <date> <text>`), read in its feature checkout when
# one exists, else in the start checkout. Never the verb's cwd (R22). A
# single-plan story (-) is read where its pointer is, through the run's
# persisted spec (studio-overnight's story_dir, #42 AC38), never from
# worktree's candidate list.
chan_show() {
  ( cd "$CH_START" 2>/dev/null || exit 0
    if [ "$CH_STORY" = - ]; then
      unset STUDIO_STORY
      LOCK="${CH_LOCK:-$CH_ROOT/.studio/overnight.lock}"; START_DIR="$CH_START"; STATE_ROOT="$CH_ROOT"
      cd "$(story_dir)" 2>/dev/null || exit 0
    else
      STUDIO_STORY="$CH_STORY"; export STUDIO_STORY
      _cl_w="$(sh "$STATE_BIN" worktree 2>/dev/null)"
      [ -z "$_cl_w" ] || [ ! -d "$_cl_w" ] || cd "$_cl_w"
    fi
    sh "$STATE_BIN" show 2>/dev/null )
}
# chan_load — from chan_show: CH_LEDGER (the feature-ledger lines), CH_STAGE,
# CH_TASK (`k/N` or -) and CH_K, the tasks done: k, else 0, or every task
# once the ledger has a `shipped` line (task - again). CH_LEDGER and CH_K are
# exported for chan_list.
chan_load() {
  _ld="$(chan_show)"
  CH_LEDGER="$(printf '%s\n' "$_ld" | sed -n '/^## Feature ledger: /,$p' | sed 1d)"
  _ld_h="$(printf '%s\n' "$_ld" | sed '/^## /,$d')"
  CH_STAGE="$(printf '%s\n' "$_ld_h" | sed -n 's/^stage: //p' | head -n 1)"
  CH_TASK="$(printf '%s\n' "$_ld_h" | sed -n 's/^task: //p' | head -n 1)"
  case "$CH_TASK" in
    [0-9]*/[0-9]*) CH_K="${CH_TASK%%/*}" ;;
    *) if printf '%s\n' "$CH_LEDGER" | grep -q '^- [0-9-]* shipped '; then CH_K=999999; else CH_K=0; fi ;;
  esac
  case "$CH_K" in ''|*[!0-9]*) CH_K=0 ;; esac
  export CH_LEDGER CH_K
}
# chan_list DIR — the story's directives and messages, one TSV row each,
# `id state scope text target`, in id order. It reads the ledger lines in
# CH_LEDGER and the tasks done CH_K (both exported) and DIR's pending and
# delivered files. States: active and retiring (ledgered); pending (any
# scope); delivered (a story or task message not yet ledgered, or a retire
# whose target is not yet retired); retired, a task directive (ledgered,
# pending or delivered) whose task k has reached. A task or note row's
# target is its T<n>. A runner message (`from: runner`) is a note. Ledger
# text is unescaped (\n a space, \\ a backslash) and every tab is a space,
# so a row stays one line. Retired story directives and spent unit and note
# messages are not listed.
chan_list() {
  _cl_d="$1"; set --
  for _cl_f in "$_cl_d"/[0-9]*.msg "$_cl_d"/delivered/*/[0-9]*.msg; do [ -f "$_cl_f" ] && set -- "$@" "$_cl_f"; done
  [ "$#" -gt 0 ] || set -- /dev/null
  LC_ALL=C awk '
    function out(a, b, c, d, e) { print a "\t" b "\t" c "\t" d "\t" e }
    function unesc(s,   o, i, c, n) {
      o = ""; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\" && i < n) {
          c = substr(s, i + 1, 1)
          if (c == "n") { o = o " "; i++; continue }
          if (c == "\\") { o = o "\\"; i++; continue }
          c = "\\"
        }
        o = o c
      }
      gsub(/\t/, " ", o)
      return o
    }
    # done(t) — task T<n> is done (k >= n)
    function done(t) { return t != "" && substr(t, 2) + 0 <= K }
    BEGIN {
      K = ENVIRON["CH_K"] + 0
      n = split(ENVIRON["CH_LEDGER"], L, "\n")
      for (i = 1; i <= n; i++) {
        l = L[i]
        if (match(l, /^- [0-9-]+ Directive [0-9]+( T[0-9]+)?: /)) {
          h = substr(l, 1, RLENGTH - 2); sub(/^- [0-9-]+ Directive /, "", h); t = h; sub(/ .*/, "", h)
          if (!(h in act)) { act[h] = unesc(substr(l, RLENGTH + 1)); atk[h] = (t ~ / T/) ? substr(t, index(t, "T")) : "" }
        } else if (l ~ /^- [0-9-]+ Directive [0-9]+ retired *$/) {
          h = l; sub(/^- [0-9-]+ Directive /, "", h); sub(/ .*/, "", h); ret[h] = 1
        }
      }
    }
    FILENAME == "/dev/null" { next }
    FNR == 1 { f = FILENAME; F[++nf] = f; inb[f] = 0; tg[f] = "-"; tk[f] = ""; fr[f] = ""; dl[f] = (f ~ /\/delivered\//) }
    !inb[f] {
      if ($0 == "--") {
        inb[f] = 1
        if (fr[f] == "runner") sc[f] = "note"
        if (sc[f] == "task" || sc[f] == "note") tg[f] = (tk[f] == "" ? "-" : tk[f])
        next
      }
      if (match($0, /^[a-z]+: /)) {
        k = substr($0, 1, RLENGTH - 2); v = substr($0, RLENGTH + 1)
        if (k == "id") id[f] = v; else if (k == "scope") sc[f] = v; else if (k == "target") tg[f] = v
        else if (k == "task") tk[f] = v; else if (k == "from") fr[f] = v
      }
      next
    }
    { gsub(/\t/, " "); tx[f] = (tx[f] == "" ? $0 : tx[f] " " $0) }
    END {
      for (i = 1; i <= nf; i++) { f = F[i]; if (sc[f] == "retire" && !(tg[f] in ret)) rt[tg[f]] = id[f] }
      for (h in act) if (!(h in ret)) {
        if (atk[h] == "") out(h, (h in rt) ? "retiring" : "active", "story", act[h], "-")
        else out(h, done(atk[h]) ? "retired" : (h in rt) ? "retiring" : "active", "task", act[h], atk[h])
      }
      for (i = 1; i <= nf; i++) {
        f = F[i]
        if (!dl[f]) out(id[f], (sc[f] == "task" && done(tk[f])) ? "retired" : "pending", sc[f], tx[f], tg[f])
        else if ((sc[f] == "story" || sc[f] == "task") && !(id[f] in act) && !(id[f] in ret))
          out(id[f], (sc[f] == "task" && done(tk[f])) ? "retired" : (id[f] in rt) ? "retiring" : "delivered", sc[f], tx[f], tg[f])
        else if (sc[f] == "retire" && !(tg[f] in ret)) out(id[f], "delivered", "retire", tx[f], tg[f])
      }
    }' "$@" | sort -t "$CH_TAB" -k1,1n
}
# chan_next_id DIR — one more than the highest id among CH_LEDGER's
# Directive lines and DIR's message files, pending first, then delivered
# (R10, R11), and its env sets (DIR/env/<id>.env, #131).
chan_next_id() {
  _ni_d="$1"; set --
  for _ni_f in "$_ni_d"/[0-9]*.msg "$_ni_d"/delivered/*/[0-9]*.msg "$_ni_d"/env/[0-9]*.env; do [ -f "$_ni_f" ] && set -- "$@" "${_ni_f##*/}"; done
  { printf '%s\n' "$CH_LEDGER" | sed -n 's/^- [0-9-]* Directive \([0-9][0-9]*\)[: ].*/\1/p'
    for _ni_b in "$@"; do _ni_b="${_ni_b%.msg}"; printf '%s\n' "${_ni_b%.env}"; done
  } | awk '$1 + 0 > m { m = $1 + 0 } END { print m + 1 }'
}
# chan_write_msg ID SCOPE TARGET TEXT [T<n> [FROM]] — CH_IB/ID.msg, by temp
# file then mv: a `task: T<n>` header when T<n> is given (task and note), and
# `from:` FROM (default operator; the runner's notes are runner).
chan_write_msg() {
  _wm_t="$CH_IB/.say.$$"
  { printf 'id: %s\nscope: %s\ntarget: %s\nstory: %s\n' "$1" "$2" "$3" "$CH_STORY"
    [ -z "${5:-}" ] || printf 'task: %s\n' "$5"
    printf 'from: %s\nqueued: %s\nrequeues: 0\n--\n%s\n' "${6:-operator}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$4"
  } 2>/dev/null > "$_wm_t" && mv -f "$_wm_t" "$CH_IB/$1.msg" && return 0
  rm -f "$_wm_t"; return 1
}
# chan_event EVENT FIELD… — studio-event into the run's log; a failure is
# one line in hook.log, never fatal (AC29).
chan_event() { sh "$SELF_DIR/studio-event" "$CH_RUN" "$@" 2>> "$CH_RUN/hook.log" || true; }
# chan_chars — the character count of stdin (UTF-8 lead bytes; R13).
chan_chars() { LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' '; }

# chan_rows [directives] — chan_list rows on stdin as `id  state  text`
# lines (said's form): a task row's state names its task (`active (T5)`,
# `retired (T5 done)`), a pending unit message is `pending (unit)` and a
# pending runner note `pending (note T<n>)`; retire rows are left out, and
# with `directives` every row but story and task ones.
chan_rows() {
  awk -F'\t' -v only="${1:-}" '$3 == "retire" { next }
    only != "" && $3 != "story" && $3 != "task" { next }
    { s = $2
      if ($3 == "task") s = (s == "retired") ? "retired (" $5 " done)" : s " (" $5 ")"
      else if ($3 == "unit" && s == "pending") s = "pending (unit)"
      else if ($3 == "note") s = s " (note " $5 ")"
      printf "%s  %s  %s\n", $1, s, $4 }'
}
# chan_task_scope — say --task: the T<n> (CH_TASKN), a bare --task resolved
# to the story's current task k+1 (stage execute and `task k/N`, k < N), or
# exit 1 when the story is not at a task, T<n> is already done (n <= k), or
# T<n> is past the plan's last task (n > N, when `task k/N` is known).
chan_task_scope() {
  CH_TASKN="$A_TASKN"
  if [ -z "$CH_TASKN" ]; then
    _ts_n="${CH_TASK#*/}"
    case "$CH_STAGE:$CH_TASK" in
      execute:[0-9]*/[0-9]*) [ "$CH_K" -lt "$_ts_n" ] 2>/dev/null || chan_fail 1 "say: story $CH_STORY is not at a task — use --task T<n>" ;;
      *) chan_fail 1 "say: story $CH_STORY is not at a task — use --task T<n>" ;;
    esac
    CH_TASKN="T$((CH_K + 1))"
  fi
  [ "${CH_TASKN#T}" -gt "$CH_K" ] 2>/dev/null || chan_fail 1 "say: $CH_TASKN is already complete"
  case "$CH_TASK" in
    [0-9]*/[0-9]*) [ "${CH_TASKN#T}" -le "${CH_TASK#*/}" ] 2>/dev/null \
                     || chan_fail 1 "say: $CH_TASKN is past the plan's last task T${CH_TASK#*/}" ;;
  esac
}
# chan_say TEXT — AC1, AC5: the next id, the cap (story and task scope), the
# message, a message_queued event (with task=T<n> for a task message);
# prints the id. With --env (#131, task scope only), the env set
# env/<id>.env (`task: T<n>`, then one KEY=VALUE line each) is written first,
# and the message's text gains the runner's line (it is the whole text when
# TEXT is blank): the runner exports the set into every unit of T<n> it starts
# from then on, and a unit already running prefixes its gated commands. With
# STUDIO_GATE_MINUTES and no STUDIO_GATE_SECONDS, one stderr note (and the line)
# says a learned cap still applies (studio-gate lifts it only for SECONDS). The cap counts active, pending and delivered directives,
# not retiring or retired ones (nor unit messages or the runner's notes): a
# queued retire is irrevocable and is delivered before any later message
# (lowest id first), so a held story can swap a stale directive for a new
# one at once.
chan_say() {
  _cs_sc=story; [ "$A_UNIT" = 0 ] || _cs_sc=unit; [ "$A_TASK" = 0 ] || _cs_sc=task
  chan_load
  CH_TASKN=""; [ "$_cs_sc" != task ] || chan_task_scope
  # #131: an env directive's text is the operator's (when any) then the runner's line.
  if [ -n "$A_ENV" ]; then
    # The runner exports a set only when it starts a unit: a unit already
    # running (it reads this at its next tool call) must prefix (#134 review).
    _cs_rl="[runner] From the next unit of $CH_TASKN on, retries included, until $CH_TASKN is done, the runner starts every unit with $A_ENV in its environment. A unit already running when this arrives prefixes its gated commands with $A_ENV."
    # studio-gate lifts a learned cap only for STUDIO_GATE_SECONDS.
    case " $A_ENV" in
      *" STUDIO_GATE_SECONDS="*) ;;
      *) _cs_rl="$_cs_rl STUDIO_GATE_MINUTES sets the flat cap only: a learned cap still applies; STUDIO_GATE_SECONDS overrides it."
         say "say: STUDIO_GATE_MINUTES sets the flat cap only; a learned cap still applies — use STUDIO_GATE_SECONDS=<n> to override it" ;;
    esac
    case "$1" in *[![:space:]]*) set -- "$1
$_cs_rl" ;; *) set -- "$_cs_rl" ;; esac
  fi
  chan_lock
  if [ "$_cs_sc" != unit ]; then
    _cs_l="$(chan_list "$CH_IB")"
    _cs_used="$(printf '%s\n' "$_cs_l" | awk -F'\t' '($3 == "story" || $3 == "task") && $2 != "retiring" && $2 != "retired" { printf "%s", $4 }' | chan_chars)"
    _cs_new="$(printf '%s' "$1" | tr '\n' ' ' | chan_chars)"
    if [ $((_cs_used + _cs_new)) -gt "$CH_DCHARS" ]; then
      inbox_unlock "$CH_IB"
      say "say: story $CH_STORY would carry $((_cs_used + _cs_new)) directive characters (retiring ones not counted), over directive_chars $CH_DCHARS — retire one (unsay) first:"
      printf '%s\n' "$_cs_l" | chan_rows directives | sed 's/^/  /' >&2
      exit 1
    fi
  fi
  _cs_id="$(chan_next_id "$CH_IB")"
  _cs_ev=""
  if [ -n "$A_ENV" ]; then
    _cs_ev="$CH_IB/env/$_cs_id.env"; _cs_et="$CH_IB/env/.env.$$"
    { mkdir -p "$CH_IB/env" && printf 'task: %s\n' "$CH_TASKN" > "$_cs_et" \
        && for _cs_kv in $A_ENV; do printf '%s\n' "$_cs_kv"; done >> "$_cs_et" && mv -f "$_cs_et" "$_cs_ev"; } 2>/dev/null \
      || { rm -f "$_cs_et"; inbox_unlock "$CH_IB"; chan_fail 1 "cannot write $_cs_ev"; }
  fi
  chan_write_msg "$_cs_id" "$_cs_sc" - "$1" "$CH_TASKN" || { [ -z "$_cs_ev" ] || rm -f "$_cs_ev"; inbox_unlock "$CH_IB"; chan_fail 1 "cannot write $CH_IB/$_cs_id.msg"; }
  inbox_unlock "$CH_IB"
  if [ -n "$CH_TASKN" ]; then
    chan_event message_queued "story=$CH_STORY" "id:=$_cs_id" scope=task "task=$CH_TASKN"
  else
    chan_event message_queued "story=$CH_STORY" "id:=$_cs_id" "scope=$_cs_sc"
  fi
  printf '%s\n' "$_cs_id"
}
# chan_said — AC3, R15.
chan_said() {
  chan_load
  _sd="$(chan_list "$CH_IB" | chan_rows)"
  if [ -n "$_sd" ]; then printf '%s\n' "$_sd"; else echo "(no directives)"; fi
}
# chan_unsay ID — AC2, R12. A removed or retired directive's env set
# (env/<id>.env, #131) is removed with it.
chan_unsay() {
  chan_load
  chan_lock
  _us="$(chan_list "$CH_IB" | awk -F'\t' -v id="$1" '$1 == id { print $2 "\t" $3; exit }')"
  _us_st="${_us%%"$CH_TAB"*}"; _us_sc="${_us#*"$CH_TAB"}"
  # a task directive whose task is done but which is still pending is
  # withdrawn like any pending message
  [ "$_us_st" != retired ] || [ ! -f "$CH_IB/$1.msg" ] || _us_st=pending
  case "$_us_st:$_us_sc" in
    pending:retire) inbox_unlock "$CH_IB"; chan_fail 1 "message $1 is a retire message: unsay retires directives, not retires" ;;
    pending:*)
      if rm "$CH_IB/$1.msg" 2>/dev/null; then
        rm -f "$CH_IB/env/$1.env"
        inbox_unlock "$CH_IB"
        echo "removed message $1 (it was not delivered)"; return 0
      fi
      inbox_unlock "$CH_IB"; chan_fail 1 "unsay: message $1 was just delivered; run unsay $1 again to retire it" ;;
    active:story|delivered:story|active:task|delivered:task)
      _us_id="$(chan_next_id "$CH_IB")"
      chan_write_msg "$_us_id" retire "$1" "retire directive $1" || { inbox_unlock "$CH_IB"; chan_fail 1 "cannot write $CH_IB/$_us_id.msg"; }
      rm -f "$CH_IB/env/$1.env"   # #131: its env set stops at once, from the next unit
      inbox_unlock "$CH_IB"
      chan_event message_queued "story=$CH_STORY" "id:=$_us_id" scope=retire
      echo "retire queued: message $_us_id retires directive $1"; return 0 ;;
    retiring:*) inbox_unlock "$CH_IB"; chan_fail 1 "directive $1 is already retiring" ;;
    retired:*) inbox_unlock "$CH_IB"; chan_fail 1 "directive $1 is already retired (its task is done)" ;;
    delivered:retire) inbox_unlock "$CH_IB"; chan_fail 1 "message $1 is a retire message: unsay retires directives, not retires" ;;
  esac
  inbox_unlock "$CH_IB"
  if printf '%s\n' "$CH_LEDGER" | grep -q "^- [0-9-]* Directive $1 retired *\$"; then chan_fail 1 "directive $1 is already retired"; fi
  for _us_f in "$CH_IB"/delivered/*/"$1.msg"; do
    [ -f "$_us_f" ] && chan_fail 1 "message $1 was for one unit only and is spent: nothing to retire"
  done
  chan_fail 1 "no message or directive $1 for story $CH_STORY"
}
# chan_stop_run — bare `stop --run <run>`: today's stop, aimed by --run, on
# the run's own flag (D5: runs_stop_of its lock; .studio/overnight.stop when
# the run's lock is unknown).
chan_stop_run() {
  if [ -n "${CH_LOCK:-}" ]; then _cs_f="$(runs_stop_of "$CH_LOCK")"; else _cs_f="$CH_ROOT/.studio/overnight.stop"; fi
  { : > "$_cs_f"; } 2>/dev/null || chan_fail 1 "cannot write $_cs_f"
  echo "stop requested: the run ends after its running unit (pid $CH_PID)"
}

# chan_ctl_write KIND — control/<story>.KIND, by temp file then mv, and a
# control event. Writing it again is the same success (R22).
chan_ctl_write() {
  mkdir -p "$CH_CTL" 2>/dev/null
  _cw_t="$CH_CTL/.$CH_STORY.$1.$$"
  if { date -u +%Y-%m-%dT%H:%M:%SZ > "$_cw_t"; } 2>/dev/null && mv -f "$_cw_t" "$CH_CTL/$CH_STORY.$1"; then
    chan_event control "story=$CH_STORY" "action=$1"; return 0
  fi
  rm -f "$_cw_t"; chan_fail 1 "cannot write $CH_CTL/$CH_STORY.$1"
}
# chan_holds_on — AC8: hold and resume exit 1 when the run's hold_minutes is 0.
chan_holds_on() { [ "${CH_HOLD_MIN:-0}" -gt 0 ] 2>/dev/null || chan_fail 1 "holds are off: hold_minutes 0"; }
# chan_hold — AC7's hold column.
chan_hold() {
  chan_holds_on
  case "$CH_REC" in
    held*) chan_fail 1 "story $CH_STORY is already held" ;;
    landing*|repair*) chan_fail 1 "story $CH_STORY is landing: landing holds the land lock" ;;
  esac
  chan_ctl_write hold
  case "$CH_REC" in
    queued*|waiting*) echo "hold requested: $CH_STORY holds when it would start" ;;
    *) echo "hold requested: $CH_STORY holds at its next unit boundary" ;;
  esac
}
# chan_resume — AC7's resume column, AC21's dirty check (R22: the run's
# start checkout, never the cwd).
chan_resume() {
  chan_holds_on
  case "$CH_REC" in held*) ;; *) chan_fail 1 "story $CH_STORY is not held ($CH_REC)" ;; esac
  if [ "$CH_MODE" = single ]; then _cr_p=.studio/ledger; else _cr_p=".studio/ledger/$CH_STORY.md"; fi
  _cr_d="$(git -C "$CH_START" status --porcelain -- "$_cr_p" 2>/dev/null | head -n 1)"
  [ -z "$_cr_d" ] || chan_fail 1 "resume refused: ${_cr_d#???} has uncommitted changes in $CH_START (a restart would refuse it too)"
  chan_ctl_write resume
  echo "resume requested: $CH_STORY resumes within one poll"
}
# chan_stop — AC7's stop column; AC23.
chan_stop() {
  case "$CH_REC" in landing*|repair*) chan_fail 1 "story $CH_STORY is landing: landing holds the land lock" ;; esac
  chan_ctl_write stop
  case "$CH_REC" in
    queued*|waiting*) echo "stop requested: $CH_STORY stops when its lane reaches it" ;;
    held*) echo "stop requested: $CH_STORY stops within one poll" ;;
    *) echo "stop requested: $CH_STORY stops after its running unit" ;;
  esac
}

# chan_main VERB ARGS… — parse, check usage (exit 2, before any run lookup),
# find the run, open the story, act. Never returns.
chan_main() {
  CH_VERB="$1"; shift
  chan_args "$@" || chan_usage
  [ "$CH_VERB" = say ] || { [ "$A_UNIT" = 0 ] && [ "$A_TASK" = 0 ] && [ -z "$A_FILE" ] && [ "$A_DASH" = 0 ] && [ "$A_ENVN" = 0 ]; } || chan_usage
  { [ "$A_UNIT" = 0 ] || [ "$A_TASK" = 0 ]; } || chan_usage
  # #131: --env is task-scoped and allowlisted; each refusal is one line.
  if [ "$A_ENVN" -gt 0 ]; then
    [ -z "$A_ENVBAD" ] || chan_fail 2 "say: --env takes STUDIO_GATE_SECONDS=<n> or STUDIO_GATE_MINUTES=<n> (n 1-999999), got $A_ENVBAD"
    [ "$A_TASK" = 1 ] || chan_fail 2 "say: --env needs --task [T<n>]"
  fi
  case "$CH_VERB" in
    say)
      # the text: --file <path>, a lone - (stdin), -- <words>, or one word
      if [ -n "$A_FILE" ]; then
        { [ "$A_DASH" = 0 ] && [ "$A_N" -eq 1 ]; } || chan_usage
        [ -f "$A_FILE" ] && [ -r "$A_FILE" ] || chan_fail 1 "say: cannot read $A_FILE"
        _cm_t="$(cat "$A_FILE")" || chan_fail 1 "say: cannot read $A_FILE"
      elif [ "$A_DASH" = 1 ]; then [ "$A_N" -eq 1 ] || chan_usage; _cm_t="$A_TEXT"
      elif [ "$A_N" -eq 1 ] && [ "$A_ENVN" -gt 0 ]; then _cm_t=""   # an env directive's text is optional
      else
        [ "$A_N" -eq 2 ] || chan_usage
        if [ "$A_P2" = - ]; then _cm_t="$(cat)"; else _cm_t="$A_P2"; fi
      fi
      [ "$A_ENVN" -gt 0 ] || chan_text_check "$_cm_t" ;;
    said) [ "$A_N" -eq 1 ] || chan_usage ;;
    unsay) [ "$A_N" -eq 2 ] || chan_usage
           case "$A_P2" in ''|0*|*[!0-9]*) chan_usage ;; esac ;;
    hold|resume) [ "$A_N" -eq 1 ] || chan_usage ;;
    stop) [ "$A_N" -le 1 ] || chan_usage ;;
    *) chan_usage ;;
  esac
  chan_find_run
  if [ "$CH_VERB" = stop ] && [ "$A_N" -eq 0 ]; then chan_stop_run; exit 0; fi
  chan_open "$CH_VERB" "$A_P1"
  case "$CH_VERB" in
    say) chan_say "$_cm_t" ;;
    said) chan_said ;;
    unsay) chan_unsay "$A_P2" ;;
    hold) chan_hold ;;
    resume) chan_resume ;;
    stop) chan_stop ;;
  esac
  exit 0
}
# chan_text_check TEXT — R14: exit 2 when TEXT has no non-blank character.
# (A function, so the case pattern never sits inside $(...).)
chan_text_check() {
  case "$1" in *[![:space:]]*) return 0 ;; esac
  say "say: empty text"; exit 2
}
