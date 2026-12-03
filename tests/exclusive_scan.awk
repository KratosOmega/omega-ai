# excl-scan.awk — mechanical R5 scan. For each test_* function body, flag:
#  a: an elapsed upper bound (date +%s arithmetic compared with -lt/-le, or "under N s"/"well under" text)
#  b: a signal sent to a live process the test started (kill -INT/-TERM/-HUP/-QUIT/-s)
#  d: a short window: a literal sleep/--seconds/*_SECONDS=/*_WAIT=/*_MINUTES-free value 1..6 that code under test or a stub must beat
#  Comment lines (first non-blank char #) and lines after a test's closing "}" at column 0 are never scanned.
#  A heredoc body inside a test (<<X, <<'X', <<"X", <<-X; also inside "$(...)") is text: it is
#  skipped up to its delimiter, so a column-0 "}" in it does not end the test. A "<<" inside
#  quotes opens nothing. A heredoc still open at the end of the file is a loud H row (#64 item 1).
# Output: suite<TAB>test<TAB>flags<TAB>first evidence line numbers; or suite<TAB>test (unterminated
# heredoc X)<TAB>H<TAB>its line
function flush() {
  if (name != "" && flags != "") printf "%s\t%s\t%s\t%s\n", suite, name, flags, ev
  name = ""; flags = ""; ev = ""
}
function flag(f, why) {
  if (index(flags, f) == 0) flags = flags f
  if (length(ev) < 160) ev = ev (ev == "" ? "" : " ") f ":" FNR
}
function hd_open() { if (hd != "") printf "%s\t%s (unterminated heredoc %s)\tH\t%d\n", suite, hdname, hd, hdl; hd = "" }
# hd_find(s): the first heredoc opener outside quotes, as "-X" (<<-) or "X"; "" if none.
# The stack st holds N (unquoted, or inside $( )), S (single quotes) and D (double quotes):
# in "$(cat <<'EOF'" the << is in a command substitution, so it opens. Backticks are not tracked.
function hd_find(s,   i, c, n, st, top, r, d) {
  n = length(s); st = "N"
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1); top = substr(st, length(st), 1)
    if (top == "S") { if (c == "\047") st = substr(st, 1, length(st) - 1); continue }
    if (c == "\\") { i++; continue }
    if (top == "D") {
      if (c == "\"") st = substr(st, 1, length(st) - 1)
      else if (substr(s, i, 2) == "$(") { st = st "N"; i++ }
      continue
    }
    if (c == "\047") { st = st "S"; continue }
    if (c == "\"") { st = st "D"; continue }
    if (substr(s, i, 2) == "$(") { st = st "N"; i++; continue }
    if (c == ")" && length(st) > 1) { st = substr(st, 1, length(st) - 1); continue }
    if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t;]/)) return ""
    if (substr(s, i, 3) == "<<<") { i += 2; continue }   # a here-string opens nothing
    if (substr(s, i, 2) == "<<") {
      r = substr(s, i + 2)
      if (match(r, /^-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/)) {
        d = substr(r, 1, RLENGTH); gsub(/[ \t"\047]/, "", d); return d
      }
      i++
    }
  }
  return ""
}
FNR == 1 { flush(); hd_open(); suite = FILENAME; sub(/.*\//, "", suite); sub(/\.sh$/, "", suite) }
# Inside a heredoc body: skip to its delimiter line (<<-: leading tabs stripped first).
hd != "" { t = $0; if (hdt) sub(/^\t+/, "", t); if (t == hd) hd = ""; next }
/^test_[A-Za-z0-9_]*\(\) *\{/ { flush(); name = $0; sub(/\(.*/, "", name); next }
/^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { flush(); next }
name == "" { next }
# A column-0 closing brace ends the test function: later top-level lines belong to no test.
/^\}/ { flush(); next }
# Comment lines (first non-blank char is #) never create a flag.
/^[ \t]*#/ { next }
{
  line = $0
  if (line ~ /date \+%s/ && line ~ /-l[te] [0-9]/) flag("a")
  if (line ~ /(well )?(under|within) [0-9.]+ ?s|< ?[0-9]+ ?s|<= ?[0-9]+ ?s/) flag("a")
  if (line ~ /kill -(INT|TERM|HUP|QUIT|s )/) flag("b")
  if (line ~ /(^|[^0-9.])sleep [1-6]([^0-9]|$)/ && line ~ /printf|SCEN|scenario|STUB|_CMD|sh -c/) flag("d")
  if (line ~ /--seconds [1-6]([^0-9]|$)/) flag("d")
  if (line ~ /_(SECONDS|WAIT|TIMEOUT)=[1-6]([^0-9]|$)/) flag("d")
  if ((d = hd_find(line)) != "") {
    hdt = (substr(d, 1, 1) == "-"); if (hdt) d = substr(d, 2)
    hd = d; hdname = name; hdl = FNR
  }
}
END { flush(); hd_open() }
