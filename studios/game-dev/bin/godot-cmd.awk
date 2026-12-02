# godot-cmd.awk — the game-dev studio's Godot command detector, shared by
# hooks/godot-guard.sh (#59 R4, #66 R1) and studio-brief (#66 R4). Data, not
# a command: run it as
#   LC_ALL=C awk -v mode=json|md [-v out=rows|hook|rewrite] [-v nonl=1] [-v ms=SCRIPT -v top=DIR -v pwd=DIR] -f godot-cmd.awk [FILE]
# LC_ALL=C makes length/substr count bytes under every awk (macOS awk always
# does; gawk does only in the C locale).
#
# Input, slurped and processed in END (a heredoc needs the whole command):
#   mode=json  a PreToolUse payload; its first "command" string is extracted
#              and JSON-unescaped here (no jq, no python).
#   mode=md    markdown; each line inside a ``` or ~~~ fence, and each inline
#              backtick span outside fences, is one command text. Prose
#              outside spans is never read. Fences follow CommonMark: one
#              opens with >= 3 ` or ~ and closes only with the same character,
#              at least as many; an unclosed fence runs to the end. A fenced
#              line ending in an unescaped \ joins the next fenced line(s)
#              into one command. A span may wrap across the lines of one
#              paragraph (a newline in it reads as a space); a blank line, a
#              fence, a heading, a table row or a list item ends the paragraph.
# Each command text is split quote-aware at ; & && | || ( ) and newlines;
# >& <& &> &>> (as in 2>&1) are redirections, not separators. A simple
# command is a Godot invocation when its first word (quotes removed; after
# NAME=value assignments, the keywords ! { if then else elif do while until,
# and the wrappers env, exec (-a NAME), sudo (with -u/-g and the like), command, builtin, eval (its first
# word only: this detector does not follow eval's quoted text, a shell's -c
# string or $( … ); #125's nested-text queue completes it), time, nohup, nice,
# timeout/gtimeout <n>, each matched by basename, so /usr/bin/env too) has a basename starting "godot" in any case, or is $GODOT, $GODOT_PATH
# or $GODOT_BIN (braces allowed). Its verdict:
#   b  a word names gut_cmdln (a hand-built GUT run);
#   c  else -s, --script, --script=… or --import before a bare -- (an
#      unwrapped script/import run; what follows -- is the game's own args);
#   a  else --headless, --path or --path=… and none of -s, --script,
#      --import, -e, --editor, --export*, --version, --doctool, --quit,
#      --quit-after, --help, -h anywhere (a headless boot never exits).
# json mode with ms (the project's merge script's path, relative to the repo
# root, set by the hook only inside an overnight unit, #113) also gives,
# before the Godot checks:
#   m  the first word (after the same skip) names ms. A relative path resolves
#      against the call's cwd (the payload's "cwd", else pwd) and must be
#      top/ms. The command's own cd/pushd segments move the cwd: a cd that
#      starts its and-or list with && after it sets the cwd for the commands
#      its && chain runs; any other cd (after || or &&, before ; & | or a
#      newline, in a function or an if, or after !) may not have run, so its
#      target only joins the set of possible cwds, and the path names ms if
#      any of them gives top/ms; a ( … ) subshell's cds end with it; a
#      newline right after && || or | continues the list. The set holds at
#      most 16 cwds; past that it is unknown (fail closed by basename). An absolute path
#      matches by tail (it is ms or ends in /ms); a bare first word is a PATH
#      lookup and matches only a root-level ms. Paths compare in any case
#      (APFS). Fail closed on ms's basename: a cd whose target cannot be
#      known ($…, `…`, ~, a leading - or +, a glob, popd), a $VAR/… path, and
#      a glob run word whose last component matches it (an unbalanced [, as
#      in [ and [[, is a plain character). Also m: . or source
#      and the next word names it; sh, bash, zsh, dash, ksh, mksh, pdksh,
#      csh or tcsh (any path) with no single-dash option cluster holding c (a
#      command string) or n (a syntax check), and the first word after its
#      options names it (- ends the options; -O, +O, --rcfile and
#      --init-file take an argument), or with no script word, sh < FILE (or
#      0<FILE) with ms's basename, a here-string (<<<) whose first word names
#      it, or a pipe into the shell when the text holds ms's basename; python*,
#      node, ruby, perl, deno or bun with no cluster holding c, e or m, and
#      the first word after its options names it. Options
#      are the words starting - or + up to the first other word (-- ends
#      them; an -o or +o cluster takes the next word). Every other first word
#      is never m: git add, git commit -m, cat, grep, bash -n, command -v,
#      studio-state ledger may name the script.
# json mode reads \ + newline as a line continuation and $'…' and $"…" as
# quotes (the $ goes; in $'…' a \ escapes the next byte, not decoded), drops
# # comments (at a word start, outside quotes) from its normalized copy, and
# skips a text
# whose lowercased copy, without quotes and backslashes, holds neither
# "godot" nor ms's basename nor a glob character (the prefilter).
# In json mode a "$(…)" inside double quotes is one opaque piece of its word:
# its heredoc bodies are skipped whole (an odd quote or a backtick in a
# commit or PR body is text), and an unclosed one runs to the end.
# A refused simple command's segment is its source text from the Godot word
# (m: the first word) to its last word (assignments and wrappers dropped,
# quoting kept).
#
# Output:
#   out=rows (default)  <line>\t<verdict>\t<segment> per refused simple
#                       command, in input order (line: 1-based, where the
#                       segment starts; a newline inside a segment prints as a
#                       space, md: a \ continuation as the shell joins it).
#                       Nothing when clean.
#   out=hook (json)     line 1: the verdicts present, in the order b c m a
#                       (e.g. "ca"); line 2: the first c segment cut to 400
#                       bytes on a UTF-8 boundary ("…" appended when cut),
#                       then JSON-escaped (empty when there is no c).
#                       Nothing when clean.
#   out=rewrite (md)    the input with "studio-gate godot -- " inserted before
#                       each c segment; every other byte unchanged. nonl=1:
#                       the input had no final newline, so none is printed.
BEGIN {
  if (out == "") out = "rows"
  for (i = 128; i < 192; i++) CONT[sprintf("%c", i)] = 1
  for (i = 1; i < 32; i++) CTL[sprintf("%c", i)] = sprintf("\\u%04x", i)
  CTL["\n"] = "\\n"; CTL["\t"] = "\\t"; CTL["\r"] = "\\r"
  NL = 0; NS = 0
  MB = ms; while (substr(MB, 1, 2) == "./") MB = substr(MB, 3)
  TOP = top; sub(/\/+$/, "", TOP)
}
{ L[++NL] = $0 }
END {
  if (mode == "json") json_main()
  else if (mode == "md") md_main()
}

function unesc(s,   o, c, i, n) {
  o = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\\" && i < n) {
      i++; c = substr(s, i, 1)
      if (c == "n" || c == "r") c = "\n"; else if (c == "t") c = "\t"
    }
    o = o c
  }
  return o
}
function json_main(   s, i, re, raw, cmd, c) {
  s = ""
  for (i = 1; i <= NL; i++) s = s (i > 1 ? " " : "") L[i]
  re = "\"command\"[ \t]*:[ \t]*\"([^\"\\\\]|\\\\.)*\""
  if (!match(s, re)) return
  raw = substr(s, RSTART, RLENGTH); sub(/^"command"[ \t]*:[ \t]*"/, "", raw); raw = substr(raw, 1, length(raw) - 1)
  cmd = unesc(raw)
  # Prefilter by basename, on a lowercased copy with quotes, backslashes and
  # backslash-newlines removed (./mer''ge.sh, ./MERGE.sh and go\dot are the
  # same words to the shell); a glob character always goes on to the parse.
  if (!prefilter(cmd)) return
  # The call's cwd (the payload's "cwd", else the hook's -v pwd): relative
  # script paths resolve against it. CUR is the set of cwds the next simple
  # command may run in, OUTER the set after the current and-or list ("?" is
  # an unknown cwd); see cd_to and link.
  c = pwd
  if (match(s, /"cwd"[ \t]*:[ \t]*"([^"\\]|\\.)*"/)) { c = substr(s, RSTART, RLENGTH); sub(/^"cwd"[ \t]*:[ \t]*"/, "", c); c = unesc(substr(c, 1, length(c) - 1)) }
  c = (substr(c, 1, 1) == "/") ? norm(c) : "?"
  CUR = c; OUTER = c; LSTART = 1; CSD = 0
  parse(cmd, 1, 1)
  if (out == "hook") emit_hook(); else emit_rows()
}
# normalize CMD — CMD lowercased, with backslash-newlines, the $ of $'…' and
# $"…", quotes and backslashes removed: the words as the shell runs them.
# pipetext — the current pipeline's text (PSTART to CURK), its # comments
# dropped, normalized: what a pipe into a shell may feed it.
# prefilter CMD — 1 when CMD may hold a Godot run or a run of ms.
function normalize(cmd,   t) {
  t = cmd; gsub(/\\\n/, "", t); gsub(/\$\047/, "\047", t); gsub(/\$"/, "\"", t); gsub(/[\047"\\]/, "", t)
  return tolower(t)
}
# nocomment CMD — CMD without its # comments: a # at a word start, outside
# quotes, to the end of its line (the newline is kept).
function nocomment(cmd,   o, k, n, c, q, p) {
  o = ""; q = ""; n = length(cmd); p = " "
  for (k = 1; k <= n; k++) {
    c = substr(cmd, k, 1)
    if (q == "\047") { if (c == "\047") q = ""; o = o c; p = c; continue }
    if (q == "\"" || q == "A") {
      if (c == "\\" && k < n) { o = o c substr(cmd, k + 1, 1); k++; p = "x"; continue }
      if ((q == "\"" && c == "\"") || (q == "A" && c == "\047")) q = ""
      o = o c; p = c; continue
    }
    if (c == "\\" && k < n) { o = o c substr(cmd, k + 1, 1); k++; p = "x"; continue }
    if (c == "$" && substr(cmd, k + 1, 1) == "\047") { q = "A"; o = o c substr(cmd, k + 1, 1); k++; p = "x"; continue }
    if (c == "\047" || c == "\"") { q = c; o = o c; p = c; continue }
    if (c == "#" && index(" \t\n;&|()", p)) { while (k < n && substr(cmd, k + 1, 1) != "\n") k++; continue }
    o = o c; p = c
  }
  return o
}
function pipetext() { return normalize(nocomment(substr(CMD, PSTART, CURK - PSTART))) }
function prefilter(cmd,   t) {
  t = normalize(cmd)
  return t ~ /godot/ || (MB != "" && (index(t, tolower(bn(MB))) || t ~ /[*?[]/))
}
function md_main(   i, s, t, st) {
  for (i = 1; i <= NL; i++) {
    s = L[i]
    if (fence_open(s)) {
      # Fenced lines are commands; a line ending in an unescaped \ continues
      # onto the next fenced line(s), and the joined text is one command.
      for (i++; i <= NL && !fence_close(L[i]); i++) {
        st = i; t = L[i]
        while (cont(t) && i < NL && !fence_close(L[i + 1])) { i++; t = t "\n" L[i] }
        if (tolower(t) ~ /godot/) parse(t, st, 1)
      }
      continue
    }
    if (s ~ /^[ \t\r]*$/) continue
    # A paragraph: this line and the lines after it up to a blank line or the
    # next block's first line. A span may wrap across its lines.
    st = i; t = s
    if (!single(s)) while (i < NL && !para_break(L[i + 1])) { i++; t = t "\n" L[i] }
    if (tolower(t) ~ /godot/) spans(t, st)
  }
  if (out == "rewrite") emit_rewrite(); else emit_rows()
}
# fence_open S — 1 when S opens a fenced block (CommonMark: a run of >= 3 ` or
# ~ after the indent; a ` fence's info string holds no `); sets FCH and FLEN.
# Any indent is taken: a fence inside a nested list item sits deeper than 3
# columns, and this reader does not track list containers.
function fence_open(s,   t, c, r) {
  t = s; sub(/^[ \t]*/, "", t); c = substr(t, 1, 1)
  if (c != "`" && c != "~") return 0
  r = 0; while (substr(t, r + 1, 1) == c) r++
  if (r < 3 || (c == "`" && index(substr(t, r + 1), "`"))) return 0
  FCH = c; FLEN = r; return 1
}
# fence_close S — 1 when S closes the open fence: FCH at least FLEN times, then blanks only.
function fence_close(s,   t, r) {
  t = s; sub(/^[ \t]*/, "", t)
  r = 0; while (substr(t, r + 1, 1) == FCH) r++
  return r >= FLEN && substr(t, r + 1) ~ /^[ \t\r]*$/
}
# cont S — 1 when S ends in an unescaped backslash (a shell line continuation).
function cont(s,   n, m) { n = length(s); m = 0; while (m < n && substr(s, n - m, 1) == "\\") m++; return m % 2 }
# single S — 1 for a one-line block (an ATX heading or a table row).
function single(s) { return s ~ /^[ \t]*#+([ \t\r]|$)/ || s ~ /^[ \t]*\|/ }
# para_break S — 1 when S cannot continue a paragraph: blank, a fence, a
# one-line block, or a list item's first line.
function para_break(s) { return s ~ /^[ \t\r]*$/ || fence_open(s) || single(s) || s ~ /^[ \t]*([-*+]|[0-9]+[.)])([ \t\r]|$)/ }
# spans T LN — parse each backtick span of paragraph T (its first line is input
# line LN) as one command; a newline inside a span reads as a space.
function spans(t, ln,   n, k, r, e, p, c, sp, pre) {
  n = length(t); k = 1
  while (k <= n) {
    if (substr(t, k, 1) != "`") { k++; continue }
    r = 0; while (substr(t, k + r, 1) == "`") r++
    e = close_run(t, k + r, r)
    if (e == 0) { k += r; continue }
    p = k + r; c = substr(t, p, e - p)
    if (tolower(c) ~ /godot/) {
      sp = c; gsub(/\n/, " ", sp); pre = substr(t, 1, p - 1)
      parse(sp, ln + nlc(pre), p - lastnl(pre), c)
    }
    k = e + r
  }
}
# nlc S — how many newlines S holds. lastnl S — where S's last newline is, 0 if none.
function nlc(s) { return gsub(/\n/, "", s) }
function lastnl(s,   p, q) { p = 0; while ((q = index(substr(s, p + 1), "\n")) > 0) p += q; return p }
# close_run S FROM R — where the next run of exactly R backticks starts, 0 if none.
function close_run(s, from, r,   n, k, m) {
  n = length(s); k = from
  while (k <= n) {
    if (substr(s, k, 1) != "`") { k++; continue }
    m = 0; while (substr(s, k + m, 1) == "`") m++
    if (m == r) return k
    k += m
  }
  return 0
}
# parse CMD LN COL [SRC] — split one command text (its first byte is column COL
# of input line LN) into simple commands and check each. SRC, when given, is
# CMD's source text, byte for byte the same length (a wrapped span: CMD has
# spaces where SRC has newlines); lines, columns and segments come from it.
function parse(cmd, ln, col, src,   n, k, c, q, e, d, hs, h, line, nh) {
  CMD = cmd; CLN = ln; CCOL = col; CSRC = (src == "" ? cmd : src)
  n = length(cmd); q = ""; cur = ""; inw = 0; nw = 0; nh = 0; PREVSEP = ""
  PSTART = 1
  for (k = 1; k <= n; k++) {
    c = substr(cmd, k, 1); CURK = k
    # md: \ + newline is a line continuation (a joined fenced command).
    if (mode == "md" && q == "" && c == "\\" && substr(cmd, k + 1, 1) == "\n") { k++; continue }
    # json: \ + newline is a line continuation, outside single quotes.
    if (mode == "json" && q != "\047" && c == "\\" && substr(cmd, k + 1, 1) == "\n") { k++; continue }
    if (q == "\047") { if (c == "\047") q = ""; else cur = cur c; we_ = k; continue }
    # $'…': \ escapes the next byte (the escape itself is not decoded).
    if (q == "A") { if (c == "\\" && k < n) { k++; cur = cur substr(cmd, k, 1) } else if (c == "\047") q = ""; else cur = cur c; we_ = k; continue }
    if (q == "\"") {
      if (c == "\\" && k < n) { k++; cur = cur substr(cmd, k, 1); we_ = k; continue }
      # json: a "$(…)" is one opaque piece of the word, heredoc bodies and
      # all (an odd quote in a commit body must not end the string); an
      # unclosed one runs to the end (fail open).
      if (mode == "json" && c == "$" && substr(cmd, k + 1, 1) == "(") {
        e = subst_end(cmd, k + 2); if (e == 0) e = n
        cur = cur substr(cmd, k, e - k + 1); k = e; we_ = k; continue
      }
      if (c == "\"") q = ""; else cur = cur c
      we_ = k; continue
    }
    if (c == "\\" && k < n) { if (!inw) ws_ = k; k++; cur = cur substr(cmd, k, 1); inw = 1; we_ = k; continue }
    # json: $'…' and $"…" (ANSI-C and locale quoting) are quotes; the $ goes.
    if (mode == "json" && c == "$" && substr(cmd, k + 1, 1) == "\047") { if (!inw) ws_ = k; k++; q = "A"; inw = 1; we_ = k; continue }
    if (mode == "json" && c == "$" && substr(cmd, k + 1, 1) == "\"") { if (!inw) ws_ = k; inw = 1; we_ = k; continue }
    if (c == "\047" || c == "\"") { if (!inw) ws_ = k; q = c; inw = 1; we_ = k; continue }
    if (c == "#" && !inw) { e = index(substr(cmd, k), "\n"); if (e == 0) break; k += e - 2; continue }
    # <<< is a here-string, one word (not a heredoc at its second <).
    if (c == "<" && substr(cmd, k + 1, 2) == "<<") { if (!inw) ws_ = k; cur = cur "<<<"; k += 2; inw = 1; we_ = k; continue }
    if (c == "<" && substr(cmd, k + 1, 1) == "<" && substr(cmd, k + 2, 1) != "<") {
      k += 2; hs = 0
      if (substr(cmd, k, 1) == "-") { hs = 1; k++ }
      while (substr(cmd, k, 1) == " " || substr(cmd, k, 1) == "\t") k++
      d = ""
      while (k <= n) {
        c = substr(cmd, k, 1)
        if (c == " " || c == "\t" || c == "\n" || c == ";" || c == "&" || c == "|" || c == "(" || c == ")" || c == "<" || c == ">") break
        if (c != "\047" && c != "\"" && c != "\\") d = d c
        k++
      }
      k--; nh++; hd[nh] = d; hstrip[nh] = hs; flush(); continue
    }
    if (c == "\n" && nh > 0) {
      endcmd("end")
      for (h = 1; h <= nh; h++) {
        for (;;) {
          if (k >= n) break
          e = index(substr(cmd, k + 1), "\n")
          if (e == 0) { line = substr(cmd, k + 1); k = n } else { line = substr(cmd, k + 1, e - 1); k += e }
          if (hstrip[h]) sub(/^\t+/, "", line)
          if (line == hd[h]) break
        }
      }
      nh = 0; PSTART = k + 1; continue
    }
    # json: a < or > (or &>) ends the word before it, unless that word is a
    # file-descriptor number (2>&1): ./merge.sh>log runs ./merge.sh.
    if (mode == "json" && inw && cur !~ /^[0-9]*$/ && (c == "<" || c == ">" || (c == "&" && substr(cmd, k + 1, 1) == ">"))) flush()
    # #66: >& <& &> &>> are redirections (2>&1), part of the word.
    if (c == "&" && (substr(cmd, k - 1, 1) == ">" || substr(cmd, k - 1, 1) == "<" || substr(cmd, k + 1, 1) == ">")) {
      if (!inw) ws_ = k; cur = cur c; inw = 1; we_ = k; continue
    }
    # The separator that ends a simple command is its link (see link).
    if (c == "&" && substr(cmd, k + 1, 1) == "&") { k++; endcmd("&&"); continue }
    if (c == "|" && substr(cmd, k + 1, 1) == "|") { k++; endcmd("||"); continue }
    if (c == "|") { endcmd("|"); continue }
    if (c == "(" || c == ")") { endcmd(c); continue }
    if (c == ";" || c == "&" || c == "\n") { endcmd("end"); continue }
    if (c == " " || c == "\t") { flush(); continue }
    if (!inw) ws_ = k
    cur = cur c; inw = 1; we_ = k
  }
  CURK = n + 1; endcmd("end")
}
function flush() { if (inw) { nw++; w[nw] = cur; wsp[nw] = ws_; wep[nw] = we_ }; cur = ""; inw = 0 }
# endcmd SEP — end the simple command at separator SEP (&& || | ( ) or end
# for ; & newline and the text's end): check it, then apply the link.
# A newline right after && || or | continues the list (no link of its own).
function endcmd(sep) {
  flush(); NEXTSEP = sep
  if (nw) check()
  else if (mode == "json" && sep == "end" && (PREVSEP == "&&" || PREVSEP == "||" || PREVSEP == "|")) return
  nw = 0
  # A ( right after | is still fed by the pipe: | carries into the subshell.
  if (mode == "json") {
    link(sep)
    if (sep != "|" && !(sep == "(" && PREVSEP == "|")) PSTART = CURK + 1
    if (!(sep == "(" && PREVSEP == "|")) PREVSEP = sep
  }
}
# link SEP — the cwd sets after separator SEP. && keeps CUR; || and | fall
# back to OUTER (an earlier command, a cd among them, may have failed or ran
# in a pipeline's subshell); a list end starts a new list on OUTER; ( saves
# both sets for its subshell, ) restores them.
function link(sep) {
  if (sep == "&&") { LSTART = 0; return }
  if (sep == "||" || sep == "|") { CUR = OUTER; LSTART = 0; return }
  if (sep == "(") { CSD++; CSC[CSD] = CUR; CSO[CSD] = OUTER; OUTER = CUR; LSTART = 1; return }
  if (sep == ")") { if (CSD > 0) { CUR = CSC[CSD]; OUTER = CSO[CSD]; CSD-- }; LSTART = 0; return }
  CUR = OUTER; LSTART = 1
}
function check(   i, j, t, b, hp, ok, cc, dd, v, pre) {
  i = 1; NEG = 0
  while (i <= nw) {
    t = w[i]
    if (t == "!") NEG = 1   # ! inverts the status: a cd after it may have failed
    if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || t == "!" || t == "{" || t == "if" || t == "then" || t == "else" || t == "elif" || t == "do" || t == "while" || t == "until") { i++; continue }
    b = bn(t)   # a wrapper may be spelled by path (/usr/bin/env)
    if (b == "env") { i++; while (i <= nw && (w[i] ~ /^-/ || w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/)) { if (w[i] == "-u") i++; i++ }; continue }
    if (b == "command" && i < nw && w[i + 1] ~ /^-[A-Za-z]*[vV]/) return   # command -v X looks X up, never runs it
    if (b == "exec") { i++; while (i <= nw && w[i] ~ /^-/) { if (w[i] == "-a") i++; i++ }; continue }
    if (b == "sudo") { i++; while (i <= nw && w[i] ~ /^-/) { if (w[i] == "--") { i++; break }; if (w[i] ~ /^-[ugCphrtUD]$/) i++; i++ }; continue }
    if (b == "command" || b == "builtin" || b == "time" || b == "nohup" || b == "eval") { i++; while (i <= nw && w[i] ~ /^-/) i++; continue }
    if (b == "nice") { i++; if (w[i] == "-n") i += 2; else while (i <= nw && w[i] ~ /^-/) i++; continue }
    if (b == "timeout" || b == "gtimeout") { i++; while (i <= nw && w[i] ~ /^-/) { if (w[i] == "-s" || w[i] == "-k") i++; i++ }; i++; continue }
    break
  }
  if (i > nw) return
  if (mode == "json" && (w[i] == "cd" || w[i] == "pushd" || w[i] == "popd")) { cd_to(i); return }
  if (mode == "json" && MB != "" && is_m(i)) { add_seg("m", i); return }
  b = w[i]; sub(/.*\//, "", b); b = tolower(b)
  if (b !~ /^godot/ && w[i] !~ /^\$\{?(GODOT|GODOT_PATH|GODOT_BIN)\}?$/) return
  hp = 0; ok = 0; cc = 0; dd = 0; v = ""
  for (j = i + 1; j <= nw; j++) {
    t = w[j]
    if (t ~ /gut_cmdln/) v = "b"
    if (t == "--") dd = 1
    if (!dd && (t == "-s" || t == "--script" || t ~ /^--script=/ || t == "--import")) cc = 1
    if (t == "--headless" || t == "--path" || t ~ /^--path=/) hp = 1
    if (t == "-s" || t == "--script" || t == "--import" || t == "-e" || t == "--editor" || t ~ /^--export/ || t == "--version" || t == "--doctool" || t == "--quit" || t == "--quit-after" || t == "--help" || t == "-h") ok = 1
  }
  if (v == "" && cc) v = "c"
  if (v == "" && hp && !ok) v = "a"
  if (v == "") return
  add_seg(v, i)
}
# bn X — X's basename. hit X P — 1 when word X names the configured path P
# (a leading ./ dropped from both): X is P, or ends in /P. A bare P (a script
# at the repo root) so matches its bare name; a script elsewhere never does.
function bn(x) { sub(/.*\//, "", x); return x }
function hit(x, p,   lx, lp) {
  while (substr(x, 1, 2) == "./") x = substr(x, 3)
  x = tolower(x); p = tolower(p)   # APFS and HFS+ are case-insensitive
  lx = length(x); lp = length(p)
  return p != "" && (x == p || (lx > lp && substr(x, lx - lp) == "/" p))
}
# is_m I — 1 when the simple command from word I runs the merge script
# (verdict m; see the header).
# norm P — absolute path P with . and .. segments and repeated / folded; "" stays "".
function norm(p,   n, a, o, k, m) {
  if (p == "") return ""
  n = split(p, a, "/"); m = 0
  for (k = 1; k <= n; k++) {
    if (a[k] == "" || a[k] == ".") continue
    if (a[k] == "..") { if (m > 0) m--; continue }
    o[++m] = a[k]
  }
  p = ""; for (k = 1; k <= m; k++) p = p "/" o[k]
  return p == "" ? "/" : p
}
# cd_to I — word I is cd, pushd or popd. Each cwd in CUR moves to its
# target; a target that cannot be known (none, ~, a leading - or + after the
# -L/-P/-e/-@ options, $…, `…`, a glob, popd) gives "?". The new cwds replace
# CUR only when the cd starts its and-or list and its link is && (then the
# next command runs only if the cd succeeded); otherwise they join CUR, since
# the cd may not have run or may have failed. They always join OUTER.
function cd_to(i,   j, t, n, k, A, c, N) {
  t = "?"
  if (w[i] != "popd") {
    for (j = i + 1; j <= nw && (w[j] ~ /^-[LPe@]+$/ || w[j] == "--"); j++) if (w[j] == "--") { j++; break }
    t = (j <= nw) ? w[j] : ""
    if (t == "" || t ~ /^[-+~]/ || index(t, "$") || index(t, "`") || t ~ /[*?[]/) t = "?"
  }
  N = ""; n = split(CUR, A, SUBSEP)
  for (k = 1; k <= n; k++) {
    c = A[k]
    if (t == "?") c = "?"
    else if (substr(t, 1, 1) == "/") c = norm(t)
    else if (c != "?") c = norm(c "/" t)
    N = sadd(N, c)
  }
  CUR = (LSTART && NEXTSEP == "&&" && !NEG) ? N : sunion(CUR, N)
  OUTER = sunion(OUTER, N)
}
# sadd SET X — SET (SUBSEP-joined) with X added once. sunion A B — A and B.
# A set holds at most 16 cwds: past that it collapses to "?" (unknown, which
# fails closed by basename), so a long chain of cds stays linear.
function sadd(set, x,   t) {
  if (set == "?" || x == "") return set == "" ? x : set
  if (index(SUBSEP set SUBSEP, SUBSEP x SUBSEP)) return set
  set = (set == "") ? x : set SUBSEP x
  t = set; if (gsub(SUBSEP, "", t) >= 16) return "?"
  return set
}
function sunion(a, b,   n, k, B) { n = split(b, B, SUBSEP); for (k = 1; k <= n; k++) a = sadd(a, B[k]); return a }
# globhit X P — X holds a glob character: 1 when its last component, as a
# glob, matches P's basename (in any case). It fails closed: the shell may
# expand it to the script.
function globhit(x, p,   g, r, k, c, e) {
  g = tolower(bn(x)); r = "^"
  for (k = 1; k <= length(g); k++) {
    c = substr(g, k, 1)
    if (c == "*") r = r ".*"; else if (c == "?") r = r "."
    else if (c == "[") {
      # A bracket expression matches one character: "." (wider than the set,
      # so it fails closed). A ] right after [, [! or [^ is a member; with no
      # closing ] the [ is a plain character.
      e = k + 1; if (substr(g, e, 1) == "!" || substr(g, e, 1) == "^") e++
      if (substr(g, e, 1) == "]") e++
      while (e <= length(g) && substr(g, e, 1) != "]") e++
      if (e <= length(g)) { r = r "."; k = e } else r = r "\\["
    }
    else if (c == "]") r = r "\\]"
    else if (index(".+()^$|{}\\/", c)) r = r "\\" c
    else r = r c
  }
  return tolower(bn(p)) ~ (r "$")
}
# names X P ARG — word X runs the configured script P (repo-root relative).
# ARG: X is a shell's or source's script argument (searched in the cwd);
# otherwise a bare first word is a PATH lookup and names only a root-level P.
# A glob fails closed (globhit); an absolute X matches by tail (hit); a
# relative one resolves against every cwd in CUR and names P when one gives
# TOP/P (by tail when TOP is unknown or not its prefix); an unknown cwd, or a
# $VAR/… base, fails closed on P's basename. Comparisons ignore case.
function names(x, p, arg,   f, n, k, A, c, tp) {
  if (p == "") return 0
  if (x ~ /[*?[]/) return globhit(x, p)
  if (substr(x, 1, 1) == "/") return hit(x, p)
  if (substr(x, 1, 1) == "$" || substr(x, 1, 1) == "~") return hit(x, p) || tolower(bn(x)) == tolower(bn(p))   # $VAR/… or ~/…: the base is unknown
  if (!arg && index(x, "/") == 0) return hit(x, p)
  tp = tolower(TOP)
  n = split(CUR, A, SUBSEP)
  for (k = 1; k <= n; k++) {
    c = A[k]
    if (c == "?") { if (tolower(bn(x)) == tolower(bn(p))) return 1; continue }
    f = tolower(norm(c "/" x))
    if (tp != "" && substr(f, 1, length(tp) + 1) == tp "/") { if (f == tp "/" tolower(p)) return 1; continue }
    if (hit(f, p)) return 1   # top unknown, or the cwd spelled through a symlink: by tail
  }
  return 0
}
# is_m I — 1 when the simple command from word I runs the merge script
# (verdict m; see the header).
# rdr J — word J is a redirection: how many words it takes (an operator
# alone takes its target too), 0 when it is none. A < target goes to RWIN.
function rdr(j,   t) {
  t = w[j]
  if (t ~ /^([0-9]*|&)(<|>|>>|<>|>\||<&|>&)$/) { if (t ~ /^[0-9]*<$/) RWIN = w[j + 1]; return 2 }
  if (t ~ /^[0-9]*<[^<>&]/) { RWIN = t; sub(/^[0-9]*</, "", RWIN); return 1 }
  if (t ~ /^([0-9]*|&)(>|>>|<>|>&|<&)/) return 1
  return 0
}
function is_m(i,   b, j, t, sh, f, d, sw, sstd, opts) {
  if (names(w[i], MB, 0)) return 1
  b = bn(w[i])
  if (b == "." || b == "source") return i < nw && names(w[i + 1], MB, 1)
  sh = (b ~ /^(sh|bash|zsh|dash|ksh|mksh|pdksh|csh|tcsh)$/)
  if (!sh) {
    if (b !~ /^(python[0-9.]*|node|ruby|perl|deno|bun)$/) return 0
    for (j = i + 1; j <= nw; j++) {
      t = w[j]
      if (t == "--") { j++; break }
      if (t !~ /^[-+]./) break
      if (t ~ /^-[^-]*[cem]/) return 0
    }
    return j <= nw && names(w[j], MB, 1)
  }
  # A shell: redirections may stand anywhere. The first word after the
  # options (- and -- end them; -O, +O, --rcfile, --init-file and an -o
  # cluster take an argument) is the script; -c or -n means none (#125 follows
  # -c); -s, or no script word, reads stdin: sh < FILE (or <FILE, 0<FILE)
  # with the script's basename runs it, and so does a pipe into the shell
  # when the text holds the basename; a here-string's first word is the
  # command.
  RWIN = ""; sstd = 0; opts = 1; sw = 0
  for (j = i + 1; j <= nw; j++) {
    if ((d = rdr(j)) > 0) { j += d - 1; continue }
    t = w[j]
    if (t == "<<<" || t ~ /^<<</) { f = (t == "<<<") ? w[j + 1] : substr(t, 4); sub(/[ \t\n;&|].*/, "", f); return f != "" && names(f, MB, 0) }
    if (sw || sstd) continue
    if (opts) {
      if (t == "--" || t == "-") { opts = 0; continue }
      if (t ~ /^[-+]./) {
        if (t ~ /^[-+]O$/ || t == "--rcfile" || t == "--init-file") { j++; continue }
        if (t ~ /^-[^-]*[cn]/) return 0
        if (t ~ /^-[^-]*s/) { sstd = 1; continue }
        if (t ~ /^[-+][^-]*o$/) j++
        continue
      }
      opts = 0
    }
    sw = j
  }
  if (sw) return names(w[sw], MB, 1)
  if (RWIN != "") return tolower(bn(RWIN)) == tolower(bn(MB))
  return PREVSEP == "|" && index(pipetext(), tolower(bn(MB))) > 0
}
# subst_end S FROM — where the ) closing a $( whose body starts at FROM is,
# quotes and nested parentheses tracked and heredoc bodies (<<X, <<-X,
# <<'X', <<"X") skipped whole; 0 when unclosed, or past a budget of 200000
# scanned bytes per input (fail open).
function subst_end(s, from,   n, k, c, q, d, nh, h, dl, hs, e, st, line) {
  n = length(s); q = ""; d = 1; nh = 0
  for (k = from; k <= n; k++) {
    if (++SE_STEPS > 200000) return 0
    c = substr(s, k, 1)
    if (q == "\047") { if (c == "\047") q = ""; continue }
    if (c == "\\") { k++; continue }
    if (q == "\"") { if (c == "\"") q = ""; continue }
    if (c == "\047" || c == "\"") { q = c; continue }
    if (c == "<" && substr(s, k + 1, 1) == "<") {
      if (substr(s, k + 2, 1) == "<") { k += 2; continue }
      k += 2; hs = 0; if (substr(s, k, 1) == "-") { hs = 1; k++ }
      while (substr(s, k, 1) == " " || substr(s, k, 1) == "\t") k++
      dl = ""
      for (; k <= n; k++) { c = substr(s, k, 1); if (c ~ /[ \t\n;&|()<>]/) break; if (c != "\047" && c != "\"" && c != "\\") dl = dl c }
      k--; if (dl != "") { nh++; SEH[nh] = dl; SES[nh] = hs }
      continue
    }
    if (c == "\n" && nh > 0) {
      for (h = 1; h <= nh; h++)
        for (;;) {
          if (k >= n) return 0
          st = k + 1; for (e = st; e <= n && substr(s, e, 1) != "\n"; e++) SE_STEPS++
          line = substr(s, st, e - st); k = e
          if (SES[h]) sub(/^\t+/, "", line)
          if (line == SEH[h]) break
        }
      nh = 0; continue
    }
    if (c == "(") d++
    else if (c == ")" && --d == 0) return k
  }
  return 0
}
# add_seg V I — record verdict V for the simple command from word I: its
# segment, line and column.
function add_seg(v, i,   pre) {
  NS++; SV[NS] = v
  ST[NS] = substr(CSRC, wsp[i], wep[nw] - wsp[i] + 1)
  # The segment's line and its column on that line (after the last newline
  # before it, when the command text spans lines).
  pre = substr(CSRC, 1, wsp[i] - 1); SL[NS] = CLN + nlc(pre)
  SC[NS] = (SL[NS] == CLN ? CCOL + wsp[i] - 1 : wsp[i] - lastnl(pre))
}
function emit_rows(   j, s) {
  for (j = 1; j <= NS; j++) {
    s = ST[j]
    if (mode == "md") {
      # one line: a continuation reads as the shell joins it, a wrap as a space
      while (match(s, /[ \t]*\\\n[ \t]*/)) s = substr(s, 1, RSTART - 1) (RLENGTH > 2 ? " " : "") substr(s, RSTART + RLENGTH)
      gsub(/[ \t]*\n[ \t]*/, " ", s)
    }
    gsub(/[\n\r]/, " ", s); print SL[j] "\t" SV[j] "\t" s
  }
}
function emit_hook(   j, hb, hc, hm, ha, seg) {
  hb = 0; hc = 0; hm = 0; ha = 0; seg = ""
  for (j = 1; j <= NS; j++) {
    if (SV[j] == "b") hb = 1
    else if (SV[j] == "a") ha = 1
    else if (SV[j] == "m") hm = 1
    else if (!hc) { hc = 1; seg = ST[j] }
  }
  if (!(hb || hc || hm || ha)) return
  print (hb ? "b" : "") (hc ? "c" : "") (hm ? "m" : "") (ha ? "a" : "")
  print jesc(cut(seg, 400))
}
# cut S N — S cut to N bytes, backing off to a UTF-8 character boundary, "…" appended when cut.
function cut(s, n,   k) {
  if (length(s) <= n) return s
  k = n; while (k > 0 && (substr(s, k + 1, 1) in CONT)) k--
  return substr(s, 1, k) "\342\200\246"
}
# jesc S — S as JSON string content: \ " and control characters escaped.
function jesc(s,   o, i, n, c) {
  o = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\\" || c == "\"") o = o "\\" c
    else if (c in CTL) o = o CTL[c]
    else o = o c
  }
  return o
}
function emit_rewrite(   i, j, s, p, o) {
  j = 1
  for (i = 1; i <= NL; i++) {
    s = L[i]; o = ""; p = 1
    while (j <= NS && SL[j] == i) {
      if (SV[j] == "c") { o = o substr(s, p, SC[j] - p) "studio-gate godot -- "; p = SC[j] }
      j++
    }
    printf "%s", o substr(s, p)
    if (i < NL || !nonl) printf "\n"
  }
}
