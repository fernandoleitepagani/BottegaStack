#!/usr/bin/env bash
# Append a well-formed row to a bottega TSV log: the gate's proof ledger or a decision trail.
# Usage: log.sh <logfile> <phase> <decision> <why> <evidence> <result>
set -euo pipefail
unset CDPATH
export LC_ALL=C

if [ "$#" -ne 6 ]; then
	printf 'usage: log.sh <logfile> <phase> <decision> <why> <evidence> <result>\n' >&2
	exit 1
fi

logfile="$1"
shift

logdir="$(dirname "$logfile")"
if [ -n "$logdir" ] && [ "$logdir" != "." ] && [ ! -d "$logdir" ]; then
	mkdir -p "$logdir"
fi

# Keep .bottega/ untracked: self-ignore the enclosing .bottega dir, never overwrite.
bdir=""
d="$(cd "$logdir" 2>/dev/null && pwd -P || true)"
while [ -n "$d" ] && [ "$d" != "/" ]; do
	if [ "$(basename "$d")" = ".bottega" ]; then bdir="$d"; break; fi
	d="$(dirname "$d")"
done
if [ -n "$bdir" ] && [ ! -e "$bdir/.gitignore" ]; then
	printf '*\n' > "$bdir/.gitignore"
fi

# Use `>>` here, never `>`. A network mount can fail this test for a log
# that exists. Then the cost is one stray header line, not the rows.
if [ ! -s "$logfile" ]; then
	printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n' >> "$logfile"
fi

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# Strip tabs/newlines/CR so cells stay on one line, and prefix any cell
# whose first char a spreadsheet would parse as a formula (=, +, -, @)
# with a single quote. A cell already quoted that way gets one more, so
# dropping one always restores it. The skill expects this log to be read in
# spreadsheets, so attacker-controlled evidence (PR titles, filenames,
# generated text) must not become formula execution when a reviewer
# opens the file.
clean() {
	local v bare q="'"
	v=$(printf '%s' "$1" | tr '\t\n\r' '   ')
	bare="${v#"${v%%[!$q]*}"}"
	case "$bare" in
		=*|+*|-*|@*) printf "'%s" "$v" ;;
		*) printf '%s' "$v" ;;
	esac
}
printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
	"$ts" "$(clean "$1")" "$(clean "$2")" "$(clean "$3")" "$(clean "$4")" "$(clean "$5")" \
	>> "$logfile"
