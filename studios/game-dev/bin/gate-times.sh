#!/bin/sh
# gate-times.sh — sourced by studio-gate (not run on its own): the gate.times
# writer (#71 R6, D9) and its readers.
#
# A row is `<epoch> <who> <seconds> <rc> <wait s> <lane> <class> <unit|-> <key>`;
# <key> (#130) is the command's key (gate_cmd_key). A row written before #130 has
# 8 fields and no key.
#
# gate_cmd_key WT CMD… — `k<crc>`: the cksum of CMD's argv words, one per line,
# each normalised so a run's temp dirs, pids and worktree do not make it a new
# command, while two different commands never share a key (a collision is #130's
# bug; a split only falls back to the flat cap): (1) the worktree root WT (also
# without a leading /private), where a whole path component (a slash, space,
# quote, ; ) , : & | or the end after it), becomes `.`; (2) a temp path — /tmp/…,
# /private/tmp/…, /var/folders/…, /private/var/folders/… or under $TMPDIR — at
# the start of a word or after a space, quote, `=`, `:`, `(` or `>`, up to the
# next space, quote or separator, becomes `<tmp>/<its file name>`; (3) a word
# that is then an absolute path becomes its basename, and so does the first
# word; (4) in a blank-separated word that holds / . - or _, each run of 4 or
# more digits becomes `#` (a word that is a number, or a number after `=`, is
# kept). Nothing for an empty CMD.
#
# gate_times_append FILE EPOCH WHO HOLD RC WAIT LANE CLASS UNIT [KEY] — append
# one row (8 fields without KEY) and keep (D9) the newest 50 rows per who and key
# (old keyless rows are one group per who) OR any row younger than 14 days, then
# the newest 20000 lines. The rewrite runs under the reclaim mutex (mutex_take /
# mutex_drop, defined by the sourcing script) when it can be had within ~5 s;
# otherwise unlocked, as before #71, so a release is never blocked.
#
# gate_times_holds FILE WHO [KEY] — the only reader of gate.times rows for
# timing: the hold seconds (field 3) of WHO's well-formed rows, oldest first, one
# per line. Well-formed: 8 or 9 fields, a numeric hold, rc 0 and lane `main` or
# `main:<reason>` (a short-slot run is niced and says nothing of a main run).
# With KEY (even empty), only 9-field rows whose key is KEY: an old keyless row
# never feeds a command's history. Any other line (an old 4-field row, garbage)
# is skipped, never an error.
#
# gate_median FILE WHO [KEY] — `<median s> <n>`: the nearest-rank median (the
# ceil(N/2)-th smallest) of the newest 50 gate_times_holds rows and their count
# N; nothing with fewer than 5 rows. studio-test's early stop (#112) reads it
# who-wide.
#
# gate_learned_cap FILE WHO FACTOR MAXMIN [KEY] — a run cap in whole minutes
# learned from the history (KEY: that command's), or nothing. It prints
# clamp(ceil(FACTOR x median / 60), 15, MAXMIN), the median gate_median's; MAXMIN
# wins over the 15 floor. The median, not a high percentile: one slow outlier must
# not stretch the cap for 50 runs, and a run slowed by load is studio-gate's
# retry's to absorb (spec 2026-10-24 A1). Nothing is printed with fewer than 5
# rows, FACTOR 0 or not a whole number, or MAXMIN empty, 0 or not a whole number.
#
# gate_keys FILE WHO — the keys of WHO's 9-field rows, in order of first appearance.

# Byte collation: under a UTF-8 locale macOS sh matches [a-z] by collation (A-Y too).
unset LC_ALL; LC_COLLATE=C
gate_times_holds() {
  awk -v w="$2" -v k="${3:-}" -v kf="${3+x}" '(NF == 8 || NF == 9) && $2 == w && $3 ~ /^[0-9]+$/ && $4 == 0 && ($6 == "main" || $6 ~ /^main:/) \
    && (kf == "" || (NF == 9 && $9 == k)) { print $3 + 0 }' "$1" 2>/dev/null
}
gate_median() {
  gate_times_holds "$1" "$2" ${3+"$3"} | tail -n 50 | sort -n | awk '
    { h[NR] = $1 }
    END { if (NR >= 5) print h[int((NR + 1) / 2)], NR }'
}
gate_learned_cap() {
  case "${3:-}" in ''|*[!0-9]*) return 0 ;; esac
  case "${4:-}" in ''|*[!0-9]*) return 0 ;; esac
  [ "$3" -gt 0 ] && [ "$4" -gt 0 ] || return 0
  gate_median "$1" "$2" ${5+"$5"} | awk -v f="$3" -v mx="$4" '
    NF == 2 {
      m = int((f * $1 + 59) / 60)
      if (m < 15) m = 15
      if (m > mx) m = mx
      print m
    }'
}
gate_keys() {
  awk -v w="$2" 'NF == 9 && $2 == w && !s[$9]++ { print $9 }' "$1" 2>/dev/null
}
gate_cmd_key() {
  _gk_w="$1"; shift
  [ "$#" -gt 0 ] || return 0
  printf '%s\n' "$@" | LC_ALL=C awk -v wt="$_gk_w" -v td="${TMPDIR:-}" '
    # sep(c) — c ends a path: nothing, a space, a quote or a shell separator ; ) , : & |.
    function sep(c) { return c == "" || index(" \t\"\047;),:&|", c) > 0 }
    # lead(c) — c may stand before a path: a space, a quote, = : ( >.
    function lead(c) { return index(" \t\"\047=:(>", c) > 0 }
    # rep(s, a, b) — each A in S that is a whole path prefix (a slash or sep after it) becomes B.
    function rep(s, a, b,   o, i, c) {
      o = ""
      if (a == "") return s
      while ((i = index(s, a)) > 0) {
        c = substr(s, i + length(a), 1)
        if (c == "/" || sep(c)) o = o substr(s, 1, i - 1) b
        else o = o substr(s, 1, i - 1 + length(a))
        s = substr(s, i + length(a))
      }
      return o s
    }
    # tmp(s, a) — each path that starts with A at a lead: its directories become <tmp>/, its
    # file name stays (two temp scripts are two commands; #133 review).
    function tmp(s, a,   o, i, j, c, p) {
      o = ""
      while ((i = index(s, a)) > 0) {
        if (i > 1 && !lead(substr(s, i - 1, 1))) { o = o substr(s, 1, i - 1 + length(a)); s = substr(s, i + length(a)); continue }
        j = i + length(a)
        while (j <= length(s) && !sep(substr(s, j, 1))) j++
        p = substr(s, i, j - i); sub(/.*\//, "", p)
        o = o substr(s, 1, i - 1) "<tmp>/" p; s = substr(s, j)
      }
      return o s
    }
    # digits(w) — a word that holds / . - or _ (a path, a name with a pid or a timestamp) has
    # each run of 4 or more digits as #; a word that is a number, or a number after =, keeps it.
    function digits(w,   n, P, i, o) {
      n = split(w, P, "=")
      o = ""
      for (i = 1; i <= n; i++) {
        if (P[i] !~ /^[0-9]+$/ && P[i] ~ /[\/._-]/) gsub(/[0-9][0-9][0-9][0-9]+/, "#", P[i])
        o = o (i > 1 ? "=" : "") P[i]
      }
      return o
    }
    BEGIN {
      sub(/\/+$/, "", wt); wp = wt; if (wp ~ /^\/private\//) wp = substr(wp, 9); else wp = ""
      sub(/\/+$/, "", td)
      if (td != "" && td !~ /^\/[^\/]/) td = ""
    }
    {
      s = $0
      if (wt ~ /^\/./) { s = rep(s, wt, "."); s = rep(s, wp, ".") }
      if (td != "") s = tmp(s, td "/")
      s = tmp(s, "/private/var/folders/"); s = tmp(s, "/var/folders/")
      s = tmp(s, "/private/tmp/"); s = tmp(s, "/tmp/")
      if (NR == 1 || s ~ /^\/[^ \t]*$/) sub(/.*\//, "", s)
      n = split(s, W, /[ \t]+/); s = ""
      for (i = 1; i <= n; i++) s = s (i > 1 ? " " : "") digits(W[i])
      print s
    }' | cksum | awk '{ print "k" $1 }'
}
gate_times_append() {
  _ga_f="$1"; shift
  # an empty KEY writes today's 8-field row (no trailing space)
  [ -n "${9:-}" ] || [ "$#" -lt 9 ] || set -- "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8"
  _ga_row="$*"; _ga_now="$1"; _ga_i=0; _ga_lk=0
  while [ "$_ga_i" -lt 50 ]; do
    if mutex_take; then _ga_lk=1; break; fi
    _ga_i=$((_ga_i + 1)); sleep 0.1
  done
  { [ -f "$_ga_f" ] && cat "$_ga_f"; printf '%s\n' "$_ga_row"; } | awk -v now="$_ga_now" '
    { w[NR] = $2 " " (NF == 9 ? $9 : ""); t[NR] = $1 + 0; l[NR] = $0 }
    END {
      for (i = NR; i >= 1; i--) keep[i] = (++c[w[i]] <= 50) || (now - t[i] < 1209600)
      n = 0; for (i = NR; i >= 1; i--) if (keep[i] && ++n > 20000) keep[i] = 0
      for (i = 1; i <= NR; i++) if (keep[i]) print l[i]
    }' > "$_ga_f.$$" 2>/dev/null && mv -f "$_ga_f.$$" "$_ga_f" 2>/dev/null
  rm -f "$_ga_f.$$"
  [ "$_ga_lk" = 0 ] || mutex_drop
}
