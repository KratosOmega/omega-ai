#!/bin/sh
# PreToolUse hook for the game-dev studio (matcher Bash), active in every
# session (#59 R4, #66 R1). Refuses a hand-built Godot call that the gate
# verbs exist to replace, per simple command:
#   (b) a hand-built GUT run (gut_cmdln): it skips the gate lock;
#   (c) an unwrapped script/import run (-s, --script, --import before --):
#       outside studio-gate it skips the lock, the run cap and gate.times,
#       and auto mode may deny it and then every later Bash call (phoenix
#       kan-1496 T1, 2026-10-09);
#   (a) a raw headless boot (--path/--headless with no exiting option);
#   (g) a direct run of the project's gate script (gate_command's, #60:
#       guarded when it holds / or ends in .sh): outside studio-gate it
#       skips the lock, the run cap and gate.times, and status shows the
#       gate free. studio-test, studio-setup gate and studio-gate <who> --
#       run it, and cat, grep, git add or bash -n may name it.
# Inside an overnight unit (STUDIO_UNIT_TAG set; the runner exports it for
# every unit session) it also refuses
#   (m) a run of the project's merge script (merge_command's, #113): the
#       runner lands the story itself. Only a run: naming the script (git
#       add, a commit message, a ledger line, bash -n, cat) is allowed.
# The detector is ../bin/godot-cmd.awk (shared with studio-brief); this file
# builds the message: one sentence per verdict present, in the order b, c,
# g, m, a, then the use line when b, c, g or a is there. The c and g
# sentences name the retry (`studio-gate godot -- <segment>`, `studio-gate
# <who> -- <segment>`), each segment cut and JSON-escaped by the detector,
# so the output is always valid JSON.
#
# Exit 0 on every path and print nothing to allow: a missing detector or an
# unreadable config never blocks a call. A detector error is not an allow:
# a text naming Godot or a guarded script is then refused (parse_fail). It reads all
# of stdin before anything else. No jq, no
# python, no lib/.
#
# A guardrail, not a sandbox. The detector reads one command line statically.
# It follows the forms in godot-cmd.awk's header (cd segments, wrappers by
# path, eval, shells and their stdin), but it cannot see a run through
# xargs, find -exec, perl/python/node one-liners, caffeinate, arch or script,
# env -S or -P, timeout --kill-after's own argument, variable indirection
# (x=./merge.sh; $x), a symlink or copy of the script, or a cd through
# CDPATH, $'…' escapes that spell the name (only the $ is dropped), brace
# expansion ({./merge.sh,} or ./mer{g,}e.sh), a redirection before the
# command (> log ./merge.sh), a script read through a substitution
# (bash -c "$(cat merge.sh)"), text nested deeper than 3
# levels, or a cost quadratic in a pathological input (a 100 KB word, 2000
# pipe segments). The config is read with a flat sed: a gate_command or
# merge_command value holding \" is not decoded, and fails open.
# Byte collation: under a UTF-8 locale macOS sh matches [a-z] by collation (A-Y too).
unset LC_ALL; LC_COLLATE=C
trap 'exit 0' EXIT
# All of stdin first (#67): an exit before the read would leave Claude Code's
# writer a closed pipe.
input="$(cat 2>/dev/null || true)"
det="$(dirname "$0")/../bin/godot-cmd.awk"
[ -f "$det" ] || exit 0
[ -n "${input:-}" ] || exit 0

# cfg_files — CF1 CF2 CF3: the readable .studio/config.json files a key is
# looked up in, in order (empty when absent): the git top level's,
# $STUDIO_START_DIR's, the main worktree's (studio-setup's order). The top
# level is the nearest directory up from $PWD holding .git; a linked
# worktree's .git file (`gitdir: <main>/.git/worktrees/<name>`) names the
# main worktree. Builtins only: no git process on a hook that runs on every
# Bash call (a git rev-parse alone costs ~15 ms under load).
cfg_files() {
  CF1=""; CF2=""; CF3=""; _cf_t=""; _cf_c=""; _cf_d="${PWD:-}"
  case "$_cf_d" in /*) ;; *) _cf_d="" ;; esac   # only an absolute PWD shortens to ""
  while [ -n "$_cf_d" ]; do
    if [ -e "$_cf_d/.git" ]; then _cf_t="$_cf_d"; break; fi
    _cf_d="${_cf_d%/*}"
  done
  if [ -n "$_cf_t" ] && [ -f "$_cf_t/.git" ]; then
    _cf_g=""; IFS= read -r _cf_g < "$_cf_t/.git" 2>/dev/null || true
    case "$_cf_g" in "gitdir: "*/.git/worktrees/*) _cf_c="${_cf_g#gitdir: }"; _cf_c="${_cf_c%%/.git/worktrees/*}" ;; esac
    case "$_cf_c" in ''|/*) ;; *) _cf_c="$_cf_t/$_cf_c" ;; esac
  fi
  [ -z "$_cf_t" ] || [ ! -r "$_cf_t/.studio/config.json" ] || CF1="$_cf_t/.studio/config.json"
  [ -z "${STUDIO_START_DIR:-}" ] || [ ! -r "$STUDIO_START_DIR/.studio/config.json" ] || CF2="$STUDIO_START_DIR/.studio/config.json"
  [ -z "$_cf_c" ] || [ ! -r "$_cf_c/.studio/config.json" ] || CF3="$_cf_c/.studio/config.json"
}
# cfg_script KEY — CS: the script KEY's command line runs: the first
# non-empty "KEY": "…" string of the CF files (first match; one sed for all
# of them), its first word after any interpreter words (the shells, env,
# exec, python*, node, npx, ruby, perl, make, uv, poetry, npm, yarn, pnpm,
# bun, deno; each with its options and assignments); one pair of single
# quotes and any leading ./ removed. Empty — the key guards nothing — unless
# that word is a script path: it holds a / or ends in .sh or .py, its
# basename is not a builtin or common command (test, [, make, …), and it
# holds only A-Za-z0-9._/+- (it is passed to awk -v and into JSON).
# P1's merge_command and S3's gate_command both read through it.
cfg_script() {
  CS=""; _cs_k="$1"; set --
  for _cs_f in "$CF1" "$CF2" "$CF3"; do [ -z "$_cs_f" ] || set -- "$@" "$_cs_f"; done
  [ "$#" -gt 0 ] || return 0
  _cs_v="$(LC_ALL=C sed -n -e '/"'"$_cs_k"'"[[:space:]]*:[[:space:]]*"[^"]/{' -e 's/.*"'"$_cs_k"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' -e q -e '}' "$@" 2>/dev/null)"
  set -f; set -- $_cs_v; set +f
  while [ "$#" -gt 0 ]; do
    case "${1##*/}" in
      sh|bash|zsh|dash|env|exec|python*|node|npx|ruby|perl|make|gmake|uv|poetry|npm|yarn|pnpm|bun|deno)
        shift; while [ "$#" -gt 0 ]; do case "$1" in -*|*=*) shift ;; *) break ;; esac; done ;;
      *) break ;;
    esac
  done
  _cs_w="${1:-}"
  case "$_cs_w" in \'*\') _cs_w="${_cs_w#\'}"; _cs_w="${_cs_w%\'}" ;; esac
  case "$_cs_w" in ''|*[!A-Za-z0-9._/+-]*) return 0 ;; esac
  case "$_cs_w" in */*|*.sh|*.py) ;; *) return 0 ;; esac
  case "${_cs_w##*/}" in test|\[|make|true|false|echo|printf|cat|ls|cd|git|env|sh|bash|python*|node|npm|npx|ruby|perl|run) return 0 ;; esac
  while :; do case "$_cs_w" in ./*) _cs_w="${_cs_w#./}" ;; *) break ;; esac; done
  CS="$_cs_w"
}

# G: the gate script, in every session (one sed, no git);
# M: the merge script, inside a unit only. top and pwd let the detector
# resolve a relative script path against the call's cwd.
cfg_files
cfg_script gate_command; G="$CS"
M=""; [ -z "${STUDIO_UNIT_TAG:-}" ] || { cfg_script merge_command; M="$CS"; }
# parse_fail — the detector failed (an awk error). That never means allow:
# when the command (decoded from the payload: never its cwd or transcript
# path), with backslash-newlines joined, then quotes and backslashes removed
# and lowercased, names Godot or a guarded script's basename, refuse it;
# otherwise allow. A payload this small awk cannot read is refused whole.
parse_fail() {
  _pf_n="$(printf '%s' "$input" | LC_ALL=C awk 'BEGIN { RS = "\001" }
    { if (!match($0, /"command"[ \t]*:[ \t]*"([^"\\]|\\.)*"/)) exit 3
      s = substr($0, RSTART, RLENGTH); sub(/^"command"[ \t]*:[ \t]*"/, "", s); s = substr(s, 1, length(s) - 1)
      o = ""; n = length(s)
      for (i = 1; i <= n; i++) { c = substr(s, i, 1); if (c == "\\" && i < n) { i++; c = substr(s, i, 1); if (c == "n") c = "\n"; else if (c == "t") c = "\t" }; o = o c }
      gsub(/\\\n/, "", o); gsub(/[\047"\\]/, "", o); printf "%s", tolower(o) }' 2>/dev/null)" || _pf_n="$(printf '%s' "$input" | LC_ALL=C tr 'A-Z' 'a-z')"
  _pf_hit=""
  case "$_pf_n" in *godot*) _pf_hit=1 ;; esac
  for _pf_s in ${M:+"$M"} ${G:+"$G"}; do
    _pf_b="$(printf '%s' "${_pf_s##*/}" | LC_ALL=C tr 'A-Z' 'a-z')"
    case "$_pf_n" in *"$_pf_b"*) _pf_hit=1 ;; esac
  done
  [ -n "$_pf_hit" ] || exit 0
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
    "game-dev: the guard could not parse this command, and it names Godot or a guarded script (merge_command or gate_command), so it is refused. Split it into simpler commands."
  exit 0
}
out="$(printf '%s' "$input" | LC_ALL=C awk -v mode=json -v out=hook -v gs="$G" -v ms="$M" -v top="${_cf_t:-}" -v pwd="${PWD:-}" -f "$det" 2>/dev/null)" || parse_fail
[ -n "$out" ] || exit 0
cls="$(printf '%s\n' "$out" | sed -n 1p)"
seg="$(printf '%s\n' "$out" | sed -n 2p)"
gseg=""; case "$cls" in *g*) gseg="$(printf '%s\n' "$out" | sed -n 3p)" ;; esac
_b="game-dev: refused a hand-built GUT run (gut_cmdln): it skips the gate lock that keeps Godot runs one at a time across lanes, and without -gdir= it runs the whole suite."
_c="game-dev: refused an unwrapped Godot script/import run: outside the gate it skips the lock, the run cap and gate.times, and auto mode may deny it and every later Bash call. Run it as: studio-gate godot -- $seg (keep any cd/env before it)"
_g="game-dev: refused a direct run of the project's gate script \`$G\` (gate_command): outside the gate it skips the lock, the run cap and gate.times, and status shows the gate free while it runs. Run the suite with studio-test, one file with studio-test --file <tests/unit/x.gd>, or the project gate as studio-gate <who> -- $gseg (keep any cd/env before it)."
_m="game-dev: refused running the project's merge script \`$M\` (merge_command) inside an overnight unit: the runner lands the story itself once the unit ends. Commit and push the work and record the rest with studio-state ledger; naming the script in a command, a commit message or a ledger line is allowed."
_a="game-dev: refused a raw headless Godot command (--path or --headless without -s, --import, --export, --version or --quit): it boots the main scene and never exits."
_use="Run a test file with studio-test --file <tests/unit/x.gd> (repeatable), the suite with studio-test, the game with studio-run."
msg=""
case "$cls" in *b*) msg="$_b" ;; esac
case "$cls" in *c*) msg="${msg:+$msg\\n}$_c" ;; esac
case "$cls" in *g*) [ -z "$G" ] || msg="${msg:+$msg\\n}$_g" ;; esac
case "$cls" in *m*) [ -z "$M" ] || msg="${msg:+$msg\\n}$_m" ;; esac
case "$cls" in *a*) msg="${msg:+$msg\\n}$_a" ;; esac
[ -n "$msg" ] || exit 0
case "$cls" in *[bcga]*) msg="$msg\\n$_use" ;; esac
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$msg"
exit 0
