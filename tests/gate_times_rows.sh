# gate_times_rows.sh — sourced by suites that read STATE_ROOT/.studio/gate.times (not a suite).
# gt_rows FILE WHO RC — well-formed gate.times rows of WHO with rc RC: 8 fields (#71 R6), or 9
# with the command's key (#130).
gt_rows() { awk -v w="$2" -v r="$3" '(NF == 8 || NF == 9) && $2 == w && $4 == r { n++ } END { print n + 0 }' "$1" 2>/dev/null; }
# gt_row FILE WHO — the newest well-formed (8- or 9-field) row of WHO.
gt_row() { awk -v w="$2" '(NF == 8 || NF == 9) && $2 == w { l = $0 } END { print l }' "$1" 2>/dev/null; }
# GT_KEY_RE — the 9th field a gate run adds, as a BRE suffix for a row regex (#130).
GT_KEY_RE=' k[0-9][0-9]*$'
