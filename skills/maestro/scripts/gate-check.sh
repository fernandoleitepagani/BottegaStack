#!/usr/bin/env bash
# The gate engine behind `bottega`. Internal: skills and people call `bottega`, never this.
#
#   gate-check.sh --start "<goal>" --condition "<c>"... [--risk normal|high]... [--expect "<path>"]...
#   gate-check.sh --verify [--check "<cmd>"]... [--drop-check "<cmd>" "<reason>"]... [--risk high]
#                 [--condition "<c>"]... [--expect "<path>"]... [--proof <cN>=<RESULT> "<evidence>"]...
#   gate-check.sh [--status | --fingerprint | --unshipped | --root]
#   gate-check.sh --review PASS|FAIL "<reviewer>" "<findings>" [--tree <tree>]
#   gate-check.sh --abandon "<reason>" | --reset "user: <their words>"
#
# With no argument it decides like --verify, without running checks (bottega ship). --unshipped
# lists every uncommitted path, whatever git's config hides.
# State is <repo root>/.bottega/proofs.tsv (the current directory outside git). Only rows after
# the last `run` row count. A check or review counts only for the exact tree it saw: the
# fingerprint covers every tracked and untracked, non-ignored file and survives a commit.
# Assume-unchanged and skip-worktree files count; only a sparse checkout's absent files don't.
# Not seen: files ignored by .gitignore or .git/info/exclude, mode changes under
# core.fileMode=false, differences line-ending normalisation removes, edits that keep size and
# mtime under core.trustctime=false, and changes to a file a check swaps out and back. Outside a
# run's scope: this repository's other worktrees inside the root, and committed content that
# matches the merge base with origin's default branch, so also this run's own commits once
# they reach that branch.
# It stops shortcuts, not forgery: whoever can write the ledger can lie in it.
#
# Exit 0: APPROVE allowed. 1: ESCALATE (a FAIL or INCONCLUSIVE proof, or a FAIL review).
# 2: a step is missing, or a usage error.
set -u
unset CDPATH
user_lc="${LC_ALL-}"; user_lc_set="${LC_ALL+x}"
export LC_ALL=C

here=$(cd "$(dirname "$0")" && pwd -P)
cli=$(printf '%q' "$here/bottega")
log="$here/log.sh"
sep=$(printf '\037'); tab=$(printf '\t'); cr=$(printf '\r')
nl='
'
tmpd=""
trap '[ -z "$tmpd" ] || rm -rf "$tmpd"' EXIT

die() { echo "error: $1" >&2; echo "next: ${3:-$cli ${2:-status}}" >&2; exit 2; }
need() { [ "$1" -ge "$2" ] || die "$3" "$help"; }
blank() { case "$1" in *[![:space:]]*) return 1 ;; esac; }
is_valid_waiver() {
	case "$1" in user:*) ! blank "${1#user:}" ;; *) return 1 ;; esac
}
one_line() { case "$1" in *"$tab"*|*"$nl"*|*"$cr"*|*"$sep"*) return 1 ;; esac; }
# A pattern is too broad when it has no literal text, or matches two names nobody would choose.
is_broad_expect() {
	case "$1" in *[!*?/.]*) ;; *) return 0 ;; esac
	local name
	for name in "zqx7~kv9" "Qw8/_0.j"; do
		# shellcheck disable=SC2254
		case "$name" in $1) ;; *) return 1 ;; esac
	done
}
nameable() { one_line "$1" && ! blank "$1" && ! is_broad_expect "$1"; }
for arg in "$@"; do
	case "$arg" in
	*"$sep"*) die "an argument contains the control character \\037" "--help" ;;
	"<evidence>"|"<reviewer>"|"<findings>"|"<test or lint command>"|"<condition>"|"<acceptance condition>"|"<reason>"|"<goal>"|"user: <their words>"|\
	"<test/lint cmd>"|"<file or dir/>"|"<path>"|"<c>"|"<command run, file:line, or commit>"|"<reviewer, model>"|"FINDINGS: <n>; WORST: <line>")
		die "'$arg' is a placeholder; replace it with the real text" "--help" ;;
	esac
done

git_vars() { git rev-parse --local-env-vars; }
git_dir() { git rev-parse --absolute-git-dir 2>/dev/null; }
# Sets root: the work tree's top, or empty when there is no git repository here.
find_root() {
	local top gd own v d
	top=$(git rev-parse --show-toplevel 2>/dev/null)
	gd=$(git_dir)
	if [ -n "${GIT_DIR:-}" ] && [ -z "${GIT_WORK_TREE:-}" ]; then
		# Git would call the current folder the root, so ask again without GIT_DIR.
		# shellcheck disable=SC2046
		own=$(unset $(git_vars); git_dir)
		[ -n "$gd" ] && [ "$own" = "$gd" ] || die "GIT_DIR is set without GIT_WORK_TREE, and this folder isn't in its work tree" "" "set GIT_WORK_TREE, or unset GIT_DIR"
		# shellcheck disable=SC2046
		top=$(unset $(git_vars); git rev-parse --show-toplevel 2>/dev/null)
	fi
	root="$top"
	if [ -z "$root" ]; then
		d=$(pwd -P)
		while [ -n "$d" ] && [ ! -e "$d/.git" ]; do d=${d%/*}; done
		[ ! -e "$d/.git" ] && [ -z "$gd${GIT_DIR:-}" ] \
			|| die "git can't use the repository here: $(git rev-parse --show-toplevel 2>&1 >/dev/null | sed -n 1p)" "" "fix that git error, or run from inside the work tree"
		return 0
	fi
	v="${GIT_WORK_TREE:-}"
	# Config passed by environment stays: it may hold safe.directory.
	for d in $(git_vars); do case "$d" in GIT_CONFIG*) ;; *) unset "$d" ;; esac; done
	[ -z "$v" ] || export GIT_DIR="$gd" GIT_WORK_TREE="$root"
}
find_root
base="${root:-$(pwd -P)}"
state="$base/.bottega"
ledger="$state/proofs.tsv"
snap="$state/run-start.tsv"
approved_snap="$state/approved.tsv"
logfile="$state/last-verify.log"

state_dir() {
	mkdir -p "$state" || die "could not write $state"
	[ -e "$state/.gitignore" ] || printf '*\n' >"$state/.gitignore" || die "could not write $state/.gitignore"
	for f in "$snap" "$approved_snap"; do [ ! -d "$f" ] || die "could not write $f (it is a directory)"; done
	{ [ ! -d "$ledger" ] && : >>"$ledger"; } 2>/dev/null || die "could not write $ledger"
}
row() { "$log" "$ledger" "$@" || die "could not write $ledger"; }
all_rows() {
	[ -f "$ledger" ] || return 0
	awk 'BEGIN { FS = OFS = "\t" }
		{ sub(/\r$/, ""); for (i = 3; i <= NF; i++) if ($i ~ /^\047+[-+=@]/) $i = substr($i, 2); print }' "$ledger"
}
rows() { all_rows | awk -F'\t' '$2 == "run" { buf = ""; on = 1; next } on { buf = buf $0 "\n" } END { printf "%s", buf }'; }
run_field() { all_rows | awk -F'\t' -v f="$1" '$2 == "run" { v = $f } END { print v }'; }
has_row() { rows | awk -F'\t' -v p="$1" '$2 == p { f = 1 } END { exit !f }'; }
run_risk() {
	if [ "$(run_field 5)" = "risk=high" ] || has_row risk; then echo high; else echo normal; fi
}
need_run() {
	[ -n "$(run_field 3)" ] || die "no open run in $ledger" 'start "<goal>" --condition "<acceptance condition>"'
	if has_row abandoned || has_row reset; then
		die "the last run was abandoned" 'start "<goal>" --condition "<acceptance condition>"'
	fi
}

# Git on this repo, without config that hides files or writes to .git.
g() {
	GIT_LITERAL_PATHSPECS=0 GIT_GLOB_PATHSPECS=0 GIT_NOGLOB_PATHSPECS=0 GIT_ICASE_PATHSPECS=0 \
		GIT_OPTIONAL_LOCKS=0 git -C "$root" -c core.fsmonitor=false -c core.splitIndex=false \
		-c core.sparseCheckout=false -c core.safecrlf=false -c advice.addEmbeddedRepo=false "$@"
}
repo_path() {
	local p; p=$(git -C "$root" rev-parse --git-path "$1") || return 1
	case "$p" in /*) printf '%s\n' "$p" ;; *) printf '%s\n' "$root/$p" ;; esac
}
scratch() {
	[ -z "$tmpd" ] || return 0
	# An explicit template, since BSD mktemp without one can ignore TMPDIR; both sides physical.
	local real
	tmpd=$(mktemp -d "${TMPDIR:-/tmp}/bottega.XXXXXX") && tmpd=$(cd "$tmpd" && pwd -P) || die "could not make a temporary directory"
	[ -n "$root" ] || return 0
	real=$(cd "$root" && pwd -P) || real=$root
	case "$tmpd/" in
	"$real"/*) rmdir "$tmpd"; tmpd=""; die "TMPDIR is inside the repository ($root)" "" "set TMPDIR to a folder outside it" ;;
	esac
}
common_dir() { (cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P) 2>/dev/null; }
# Sets skip to pathspecs that leave out this repository's other worktrees inside the root. One
# that git ignores needs none, and one that replaced tracked files still counts.
skip_worktrees() {
	local line p common
	skip=()
	common=$(common_dir "$root") || return 1
	git -C "$root" worktree list --porcelain >"$tmpd/worktrees" || return 1
	while IFS= read -r line; do
		case "$line" in "worktree $root/"*) p=${line#"worktree $root/"} ;; *) continue ;; esac
		# shellcheck disable=SC2046
		[ -f "$root/$p/.git" ] && [ "$(unset $(git_vars); common_dir "$root/$p")" = "$common" ] || continue
		g check-ignore -q -- "./$p" && continue
		[ -n "$(g ls-files -- ":(literal)$p")" ] || skip+=(":(exclude,literal)$p")
	done <"$tmpd/worktrees"
}
# A throwaway copy of the index that hides nothing: no assume-unchanged, and skip-worktree only
# on the files a sparse checkout leaves out.
make_index() {
	local index entry p sparse
	skip_worktrees && index=$(repo_path index) || return 1
	rm -f "$tmpd/index"
	[ ! -f "$index" ] || cp -p "$index" "$tmpd/index" || return 1
	GIT_INDEX_FILE="$tmpd/index" g ls-files -v -z >"$tmpd/tags" || return 1
	sparse=$(git -C "$root" config --bool core.sparseCheckout)
	while IFS= read -r -d '' entry; do
		p=${entry:2}
		case "$entry" in [a-z]*) printf '%s\0' "$p" >&3 ;; esac
		case "$entry" in
		[Ss]*) if [ "$sparse" != true ] || [ -e "$root/$p" ] || [ -L "$root/$p" ]; then printf '%s\0' "$p" >&4; fi ;;
		esac
	done <"$tmpd/tags" 3>"$tmpd/assumed" 4>"$tmpd/skipped"
	GIT_INDEX_FILE="$tmpd/index" g update-index --no-assume-unchanged -z --stdin <"$tmpd/assumed" \
		&& GIT_INDEX_FILE="$tmpd/index" g update-index --no-skip-worktree -z --stdin <"$tmpd/skipped"
}
# The fingerprint of the nested repository or submodule at $1, relative to the root.
sub_fp() (
	cd "$root/$1" || exit 1
	# shellcheck disable=SC2046
	unset $(git_vars)
	if ! [ "$(git rev-parse --show-toplevel)" -ef . ] || ! "$here/gate-check.sh" --fingerprint; then
		echo "error: could not fingerprint the nested repository $1" >&2; exit 1
	fi
)
# A hash of the whole tree as it is on disk, built in a throwaway index and object store.
fingerprint() (
	[ -n "$root" ] || { echo nogit; exit 0; }
	make_index || exit 1
	rm -rf "$tmpd/objects"; mkdir -p "$tmpd/objects/info" || exit 1
	objects=$(repo_path objects) && objects=$(cd "$objects" && pwd -P) || exit 1
	printf '%s\n' "$objects" >"$tmpd/objects/info/alternates" || exit 1
	export GIT_INDEX_FILE="$tmpd/index" GIT_OBJECT_DIRECTORY="$tmpd/objects"
	if ! g add -A -- . "${skip[@]+"${skip[@]}"}" 2>"$tmpd/err"; then
		cat "$tmpd/err" >&2
		p=$(sed -n -e "s/^error: '\(.*\)' does not have a commit checked out.*/\1/p" -e 's/^error: open("\(.*\)"): .*/\1/p' "$tmpd/err" | sed -n 1p)
		die "could not fingerprint the working tree${p:+: $p is unreadable, or a repository without commits}" "" "remove, commit or gitignore ${p:-the path named above}, then rerun"
	fi
	g rm -r -q -f --cached --ignore-unmatch -- .bottega >/dev/null || exit 1
	tree=$(g write-tree) && g ls-files -s -z >"$tmpd/entries" || exit 1
	# A gitlink records only a commit, so add what is dirty inside it.
	extra=""
	while IFS= read -r -d '' entry; do
		case "$entry" in "160000 "*) ;; *) continue ;; esac
		p=${entry#*"$tab"}
		[ -e "$root/$p/.git" ] || continue
		fp=$(sub_fp "$p") || exit 1
		extra="$extra$fp $p$nl"
	done <"$tmpd/entries"
	if [ -n "$extra" ]; then printf '%s\n%s' "$tree" "$extra" | g hash-object --stdin; else echo "$tree"; fi
)
tree_now() { fingerprint || die "could not fingerprint the working tree (see the error above)" "" "fix that error, then rerun"; }

# Paths travel as one line each: % newline and tab are encoded.
enc() { ENC=${1//\%/%25}; ENC=${ENC//$nl/%0A}; ENC=${ENC//$tab/%09}; }
dec() { DEC=${1//\%0A/$nl}; DEC=${DEC//\%09/$tab}; DEC=${DEC//\%25/%}; }
# Write the repo's dirty files to $tmpd/dirty, one `<signature><TAB><path>` line each.
dirty() {
	local entry p f sig
	make_index && GIT_INDEX_FILE="$tmpd/index" g status --porcelain=v1 -uall --no-renames --ignore-submodules=none -z \
		-- . "${skip[@]+"${skip[@]}"}" >"$tmpd/status" || return 1
	: >"$tmpd/paths"
	while IFS= read -r -d '' entry; do
		p=${entry:3}; p=${p%/}; f="$root/$p"
		case "$p" in .bottega|.bottega/*) continue ;; esac
		if [ -L "$f" ]; then sig="symlink:$(readlink "$f")"
		elif [ -f "$f" ]; then
			case "$p" in
			*"$nl"*|*"$cr"*) sig=$(g hash-object --no-filters -- "$p") || return 1 ;;
			*) sig="hash"; printf './%s\n' "$p" >>"$tmpd/paths" || return 1 ;;
			esac
			if [ -x "$f" ]; then sig="$sig+x"; fi
		elif [ -e "$f/.git" ]; then sig="repo:$(git -C "$f" rev-parse --verify --quiet HEAD):$(sub_fp "$p")" || return 1
		else sig=deleted; fi
		enc "$sig"; sig=$ENC; enc "$p"
		printf '%s\t%s\n' "$sig" "$ENC"
	done <"$tmpd/status" >"$tmpd/signatures"
	g hash-object --no-filters --stdin-paths <"$tmpd/paths" >"$tmpd/hashes" || return 1
	HASHES="$tmpd/hashes" awk '/^hash/ { getline h < ENVIRON["HASHES"]; sub(/^hash/, h) } { print }' "$tmpd/signatures" >"$tmpd/dirty"
}
# The commit HEAD names; the empty tree before the first commit.
head_now() { git -C "$root" rev-parse --verify --quiet HEAD || git -C "$root" hash-object -t tree /dev/null; }
# Where HEAD left origin's default branch, when there is one.
upstream() {
	local ref
	for ref in HEAD main master; do
		ref="refs/remotes/origin/$ref"
		if git -C "$root" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
			git -C "$root" merge-base HEAD "$ref" 2>/dev/null; return
		fi
	done
	return 1
}
# Paths that differ between commit $1 and HEAD, encoded.
differs() {
	local p
	g diff-tree -r -z --no-renames --ignore-submodules=none --name-only "$1" "$(head_now)" >"$tmpd/names" || return 1
	while IFS= read -r -d '' p; do
		case "$p" in .bottega|.bottega/*) ;; *) enc "$p"; printf '%s\n' "$ENC" ;; esac
	done <"$tmpd/names"
}
# The same, without the paths that hold what upstream holds.
committed() {
	local from
	differs "$1" >"$tmpd/ours" || return 1
	if from=$(upstream); then
		differs "$from" >"$tmpd/theirs" || return 1
		sort "$tmpd/ours" "$tmpd/theirs" | uniq -d
	else cat "$tmpd/ours"; fi
}
snapshot() { # <file>
	[ -n "$root" ] || return 0
	dirty || die "could not list the changed files"
	{ printf 'head\t%s\n' "$(head_now)" && cat "$tmpd/dirty"; } >"$1.new" && mv -f "$1.new" "$1" || die "could not write $1"
}
# A snapshot for a run that starts after an approval: the current HEAD, and the files dirty at
# the approval that still are, so only uncommitted edits made after it are in scope.
snapshot_since_approval() {
	[ -n "$root" ] || return 0
	[ -s "$approved_snap" ] || die "the approval's snapshot is gone ($approved_snap)" 'abandon --reset "user: <their words>"'
	dirty || die "could not list the changed files"
	{ printf 'head\t%s\n' "$(head_now)" &&
		D="$tmpd/dirty" awk '
			BEGIN { while ((getline l < ENVIRON["D"]) > 0) now[substr(l, index(l, "\t") + 1)] = 1 }
			NR > 1 && (substr($0, index($0, "\t") + 1) in now)' "$approved_snap"
	} >"$snap.new" && mv -f "$snap.new" "$snap" || die "could not write $snap"
}
# Every file changed since the snapshot, encoded, one per line. Returns 3 outside git, 4 with no
# snapshot, 5 when the start commit is gone, 6 when git fails.
changed_files() {
	[ -n "$root" ] || return 3
	[ -f "$snap" ] || return 4
	local before
	before=$(sed -n '1s/^head	//p' "$snap")
	[ -n "$before" ] && g cat-file -e "$before" 2>/dev/null || return 5
	dirty && committed "$before" >"$tmpd/committed" || return 6
	{
		SNAP="$snap" awk '
			BEGIN { while ((getline l < ENVIRON["SNAP"]) > 0) if (n++) b[substr(l, index(l, "\t") + 1)] = substr(l, 1, index(l, "\t") - 1) }
			{ p = substr($0, index($0, "\t") + 1); now[p] = 1; if (b[p] "" != substr($0, 1, index($0, "\t") - 1) "") print p }
			END { for (p in b) if (!(p in now)) print p }' "$tmpd/dirty"
		cat "$tmpd/committed"
	} | sort -u
}
# Files on stdin that no argument covers: an exact path, a glob, or a directory ending in /.
outside() {
	local f e hit
	while IFS= read -r e; do
		[ -n "$e" ] || continue
		dec "$e"; f=$DEC; hit=0
		for e in "$@"; do
			[ "$f" = "$e" ] || [ "$f/" = "$e" ] && hit=1
			case "$e" in */) case "$f" in "$e"*) hit=1 ;; esac ;; esac
			# shellcheck disable=SC2254
			case "$f" in $e) hit=1 ;; esac
			[ "$hit" = 1 ] && break
		done
		if [ "$hit" = 0 ]; then enc "$f"; printf '%s\n' "$ENC"; fi
	done
}
# The --expect that names file $1: its name, or a glob when that name is refused and the file is
# gone, so it can't be renamed.
expect_for() {
	local e odd="[][*?\\\\$tab$nl$cr]"
	if ! nameable "$1"; then
		[ ! -e "$root/$1" ] && [ ! -L "$root/$1" ] || return 1
		for e in "${1//$odd/?}" "[${1:0:1}]${1:1}"; do
			! nameable "$e" || break
			e=""
		done
		[ -n "$e" ] || return 1
		set -- "$e"
	fi
	printf '%s\n' "$1"
}
# Active checks of this run, `<RESULT><TAB><tree><TAB><cmd>` (latest row per command, dropped ones gone).
checks() {
	rows | awk -F'\t' '$2 == "check" || $2 == "dropped" { if (!($3 in r)) o[++n] = $3; r[$3] = ($2 == "dropped") ? "" : $6 "\t" $4 }
		END { for (i = 1; i <= n; i++) if (r[o[i]] != "") print r[o[i]] "\t" o[i] }'
}
conditions() { rows | awk -F'\t' '$2 == "condition" && !($3 in s) { s[$3] = 1; print $3 }'; }
# The tree of the latest approval, unless something since then undid it.
approval() {
	rows | awk -F'\t' '
		$2 == "approved" { ok = 1; t = $3; split("", r) }
		$2 == "risk" || $2 == "condition" { ok = 0 }
		$2 == "proof" && ($6 == "FAIL" || $6 == "INCONCLUSIVE") { ok = 0 }
		($2 == "review" || $2 == "crossfire") && $6 == "FAIL" { ok = 0 }
		$2 == "check" { r[$3] = $6; if ($6 == "FAIL") ok = 0 }
		$2 == "dropped" { r[$3] = "PASS" }
		END { for (c in r) if (r[c] != "PASS") ok = 0; if (ok) print t; exit !ok }'
}

# Run one check from the repo root. TREE is the tree before it, and is updated after it.
run_check() {
	local rc=0 start_line after res=PASS
	row check "$1" "$TREE" "started" RUNNING
	printf '=== %s ===\n' "$1" >>"$logfile" || die "could not write $logfile"
	start_line=$(($(wc -l <"$logfile") + 1))
	(
		cd "$base" || exit 1
		if [ -n "$user_lc_set" ]; then LC_ALL=$user_lc; else unset LC_ALL; fi
		BOTTEGA_VERIFYING="${BOTTEGA_VERIFYING:-}$sep$base$sep" PYTHONDONTWRITEBYTECODE=1 exec bash -c -- "$1" 3<&-
	) >>"$logfile" 2>&1 </dev/null || rc=$?
	[ "$rc" -eq 0 ] || res=FAIL
	row check "$1" "$TREE" "exit $rc" "$res"
	printf '%s  %s\n' "$res" "$1"
	if [ "$rc" -ne 0 ]; then
		echo "  output: $logfile"
		tail -n +"$start_line" "$logfile" | tail -n 15 | sed 's/^/  | /'
	fi
	after=$(tree_now) || exit 2
	[ "$after" = "$TREE" ] || echo "note: the check changed files; gitignore or stabilise its output: $1"
	TREE=$after
}
# Named checks always run; recorded ones rerun when they failed or the tree moved on.
run_checks() {
	local recorded res tree c rest done_="$sep"
	: >"$logfile" || die "could not write $logfile"
	recorded=$(checks)
	TREE=$(tree_now) || exit 2
	rest="$checks_in"
	while [ -n "$rest" ]; do
		c=${rest%%"$sep"*}; rest=${rest#*"$sep"}
		run_check "$c"; done_="$done_$c$sep"
	done
	while IFS="$tab" read -r -u 3 res tree c; do
		[ -n "$c" ] || continue
		case "$done_" in *"$sep$c$sep"*) continue ;; esac
		if [ "$res" != PASS ] || [ "$tree" != "$TREE" ]; then run_check "$c"; fi
	done 3<<EOF_RECORDED
$recorded
EOF_RECORDED
}

decide() {
	local now missing=0 escalate=0 flags="" todo_review=0 n=0 c latest res evid list tree cmd changed scope g_ stray f e kind last q
	miss() { echo "MISSING: $1"; missing=1; }
	now=$(tree_now) || exit 2

	echo "run: $(run_field 3) (risk $(run_risk), tree $now)"
	[ -n "$(conditions)" ] || { miss "no acceptance conditions declared."; flags="$flags --condition \"<condition>\""; }
	while IFS= read -r c; do
		[ -n "$c" ] || continue
		n=$((n + 1))
		latest=$(rows | awk -F'\t' -v id="c$n" '$2 == "proof" && $4 == id { v = $6 "\t" $5 } END { print v }')
		res=${latest%%"$tab"*}; evid=${latest#*"$tab"}
		echo "  c$n ${res:-no proof}: $c"
		case "$res" in
		PASS) ;;
		WAIVED)
			if is_valid_waiver "$evid"; then echo "    WAIVED (verify the user actually granted it): $evid"
			else miss "c$n is WAIVED without the user's words."; flags="$flags --proof c$n=WAIVED \"user: <their words>\""; fi ;;
		FAIL|INCONCLUSIVE) echo "ESCALATE: c$n is $res ($evid)."; escalate=1 ;;
		*) miss "c$n has no proof."; flags="$flags --proof c$n=PASS \"<evidence>\"" ;;
		esac
	done <<EOF_CONDITIONS
$(conditions)
EOF_CONDITIONS

	list=$(checks)
	if [ -z "$list" ]; then
		miss "no check has run."; flags=" --check \"<test or lint command>\"$flags"
	else
		while IFS="$tab" read -r res tree cmd; do
			if [ "$res" = RUNNING ]; then miss "check was interrupted: $cmd"
			elif [ "$res" != PASS ]; then miss "check failed: $cmd (see $logfile)"
			elif [ "$tree" != "$now" ]; then miss "files changed since this check passed: $cmd"
			else echo "  check PASS: $cmd"; fi
		done <<EOF_CHECKS
$list
EOF_CHECKS
	fi
	rows | awk -F'\t' '$2 == "dropped" { print "  check dropped: " $3 " (" $5 ")" }'

	changed=$(changed_files); scope=$?
	case "$scope" in
	3) echo "note: not a git repo, so changed files, and edits after a check or review, can't be detected." ;;
	4) miss "no run snapshot at $snap; abandon --reset this run and start again." ;;
	5) miss "the run's start commit is gone, so its changes can't be listed; abandon --reset this run and start again." ;;
	6) die "could not list the changed files (see the git error above)" "" "fix that error, then rerun" ;;
	esac
	if [ -n "$changed" ]; then
		set --
		while IFS= read -r g_; do
			[ -n "$g_" ] || continue
			if is_broad_expect "$g_"; then miss "--expect '$g_' is too broad."; else set -- "$@" "$g_"; fi
		done <<EOF_EXPECTS
$(rows | awk -F'\t' '$2 == "expect" { print $3 }')
EOF_EXPECTS
		echo "files changed in this run:"
		printf '%s\n' "$changed" | sed 's/^/  - /'
		stray=$(printf '%s\n' "$changed" | outside "$@")
		if [ -n "$stray" ]; then
			miss "changed file(s) outside --expect. Revert them, or declare them if the change needs them:"
			printf '%s\n' "$stray" | sed 's/^/  - /'
			while IFS= read -r f; do
				dec "$f"
				if e=$(expect_for "$DEC"); then printf -v q '%q' "$e"; flags="$flags --expect $q"
				else printf 'next: rename %q; --expect cannot name it\n' "$DEC"; fi
			done <<EOF_STRAY
$stray
EOF_STRAY
		fi
	fi

	kind=review; [ "$(run_risk)" = high ] && kind=crossfire
	last=$(rows | awk -F'\t' -v p="$kind" '$2 == p { v = $6 "\t" $4 } END { print v }')
	case "$last" in
	"") todo_review=1
		if [ "$kind" = review ]; then miss "no review of this run ($here/../../review/SKILL.md)."
		else miss "no crossfire row. High risk needs the adversarial review ($here/../../review/SKILL.md, High-risk split)."; fi ;;
	*"$tab$now") [ "${last%%"$tab"*}" != PASS ] || echo "  $kind PASS" ;;
	*) todo_review=1; miss "files changed since the $kind (reviewed tree ${last#*"$tab"}). Review the new diff." ;;
	esac
	last=$(rows | awk -F'\t' '$2 == "review" || $2 == "crossfire" { v = $2 " " $6 "\t" $4 } END { print v }')
	case "$last" in *" FAIL$tab$now") echo "ESCALATE: the latest ${last%% *} is FAIL."; escalate=1 ;; esac

	if [ "$escalate" -eq 1 ]; then
		echo "gate-check: ESCALATE"
		echo "the user decides first. If they reject or rework it:"
		echo "next: $cli abandon \"<reason>\""
		exit 1
	elif [ "$missing" -eq 1 ]; then
		if [ "$todo_review" -eq 1 ]; then
			echo "review the diff, then record PASS (or FAIL):"
			echo "next: $cli review PASS \"<reviewer>\" \"<findings>\" --tree $now"
		fi
		echo "next: $cli verify$flags"
		echo "gate-check: incomplete. This run is not done; do the steps above."
		exit 2
	fi
	case "$mode" in verify|decide)
		if [ "$(approval)" != "$now" ]; then
			state_dir
			snapshot "$approved_snap"
			row approved "$now" "gate passed" "n/a" APPROVED
		fi ;;
	esac
	echo "gate-check: APPROVE allowed"
	exit 0
}

review() {
	local now phase
	[ "$#" -ge 3 ] || die "review needs PASS or FAIL, the reviewer, and the findings" "$help"
	case "$1" in PASS|FAIL) ;; *) die "a review result is PASS or FAIL, got '$1'" "$help" ;; esac
	if blank "$2" || blank "$3"; then die "review needs the reviewer and the findings" "$help"; fi
	case "$#:${4:-}" in 3:|5:--tree) ;; *) die "unexpected review arguments" "$help" ;; esac
	need_run
	now=$(tree_now) || exit 2
	[ "$#" -eq 3 ] || [ "$5" = "$now" ] || die "the tree changed while it was reviewed (reviewed $5, now $now); review the new diff"
	phase=review; [ "$(run_risk)" = high ] && phase=crossfire
	row "$phase" "$2" "$now" "$3" "$1"
	echo "$phase $1 recorded for tree $now"
}

mode=decide; help="status --help"
if [ $# -gt 0 ]; then mode=${1#--}; help="$mode --help"; shift; fi
start=""; risk=""; conds_in=""; expects_in=""; proofs_in=""; drops_in=""; checks_in=""
[ "$mode" = root ] || scratch
case "$mode" in
root) printf '%s\n' "$base"; exit 0 ;;
fingerprint) tree_now; exit $? ;;
unshipped)
	# What the run changed and left uncommitted, plus a file dirty at the start whose committed
	# content the run changed (upstream content included), since the push would leave it behind.
	# The user's own untouched edits stay out: they block nothing.
	need_run
	changed_files >"$tmpd/changed"; rc=$?
	[ "$rc" = 3 ] && exit 0
	[ "$rc" = 0 ] || die "could not list the changed files"
	sed 1d "$snap" | cut -f 2- | sort -u >"$tmpd/started"
	sort -u "$tmpd/ours" | comm -12 "$tmpd/started" - >"$tmpd/moved"
	cut -f 2- "$tmpd/dirty" | sort -u >"$tmpd/now"
	sort -u "$tmpd/changed" "$tmpd/moved" | comm -12 - "$tmpd/now" | while IFS= read -r e; do
		dec "$e"; printf '%s\n' "$DEC"
	done; exit 0 ;;
review) review "$@"; exit $? ;;
abandon)
	if [ $# -ne 1 ] || blank "$1"; then die "abandon needs a reason" "$help"; fi
	need_run; row abandoned "$1" "run abandoned" "n/a" ABANDONED
	echo "run abandoned; its remaining edits and a high risk carry into the next run"; exit 0 ;;
reset)
	if [ $# -ne 1 ] || ! is_valid_waiver "$1"; then die "abandon --reset needs 'user: <their words>'" "abandon --help"; fi
	[ -n "$(run_field 3)" ] || die "there is no run to reset"
	row reset "$1" "carry-over dropped" "n/a" RESET
	echo "run closed; the next run starts from the current tree"; exit 0 ;;
start)
	if [ $# -eq 0 ] || blank "$1"; then die "start needs the goal" "$help"; fi
	start="$1"; shift ;;
status|decide) [ $# -eq 0 ] || die "unexpected argument: $1" "status --help"; need_run; decide ;;
verify)
	case "${BOTTEGA_VERIFYING:-}" in *"$sep$base$sep"*)
		die "a check can't run bottega verify on its own repo" "" "use the real test command as the check" ;;
	esac ;;
*) die "unknown mode: $mode" "--help" ;;
esac

while [ $# -gt 0 ]; do
	case "$mode:$1" in
	*:--risk) need $# 2 "--risk needs normal or high"
		case "$2" in normal|high) ;; *) die "--risk is normal or high, got '$2'" "$help" ;; esac
		[ "$risk" = high ] || risk="$2"
		shift 2 ;;
	*:--condition) need $# 2 "--condition needs the condition text"; blank "$2" && die "--condition needs the condition text" "$help"
		c=${2//$tab/ }; c=${c//$nl/ }; c=${c//$cr/ }
		conds_in="$conds_in$c$sep"; shift 2 ;;
	*:--expect) need $# 2 "--expect needs a path or glob"; blank "$2" && die "--expect needs a path or glob" "$help"
		one_line "$2" || die "--expect can't hold a tab or line break; rename the file" "$help"
		is_broad_expect "${2#./}" && die "--expect pattern '$2' is too broad; name files, globs or directories" "$help"
		expects_in="$expects_in${2#./}$sep"; shift 2 ;;
	verify:--check) need $# 2 "--check needs a command"; blank "$2" && die "--check needs a command" "$help"
		case "$2" in --*) die "--check needs a command, found '$2'" "$help" ;; esac
		one_line "$2" || die "--check is one line with no tabs; put a longer check in a script" "$help"
		checks_in="$checks_in$2$sep"; shift 2 ;;
	verify:--proof)
		need $# 3 '--proof takes two values: <cN>=<RESULT> "<evidence>", for example --proof c1=PASS "npm test: 12 passed"'
		cid=${2%%=*}; res=${2#*=}
		case "$cid" in c[1-9]|c[1-9][0-9]|c[1-9][0-9][0-9]) ;; *) die "--proof names a condition by number, like c1=PASS; got '$2' (bottega status lists them)" "$help" ;; esac
		case "$res" in PASS|FAIL|INCONCLUSIVE|WAIVED) ;; *) die "--proof $cid: RESULT is PASS, FAIL, INCONCLUSIVE or WAIVED; got '$2'" "$help" ;; esac
		case "$3" in --*) die "--proof $cid has no evidence (found '$3')" "$help" ;; esac
		blank "$3" && die "--proof $cid needs evidence" "$help"
		if [ "$res" = WAIVED ]; then
			is_valid_waiver "$3" || die "a WAIVED proof needs evidence like 'user: <their words>'" "$help"
		fi
		proofs_in="$proofs_in${cid#c}$sep$res$sep$3$sep"; shift 3 ;;
	verify:--drop-check) need $# 3 "--drop-check needs the command and a reason"
		if blank "$2" || blank "$3"; then die "--drop-check needs the command and a reason" "$help"; fi
		one_line "$2" || die "--drop-check is one line with no tabs" "$help"
		drops_in="$drops_in$2$sep$3$sep"; shift 3 ;;
	*) die "unknown $mode argument: $1" "$help" ;;
	esac
done

if [ "$mode" = start ]; then
	[ -n "$conds_in" ] || die "start needs at least one --condition" "$help"
	tree_now >/dev/null || exit 2
	from=now
	if [ -n "$(run_field 3)" ] && ! has_row reset; then
		v2=$(run_field 4)
		if [ "$v2" != "run start v2" ] || has_row abandoned; then
			if [ "$(run_risk)" = high ]; then
				risk=high
				echo "note: the last run was high risk and was not finished, so this run is high too."
			fi
		fi
		if [ "$v2" != "run start v2" ]; then :
		elif has_row abandoned; then
			files=$(changed_files); rc=$?
			case "$rc" in
			0) if [ -n "$files" ]; then from=carry; echo "note: the abandoned run's edits carry into this run."; fi ;;
			3) ;;
			*) die "the abandoned run's changes can't be listed, so they can't be carried over" 'abandon --reset "user: <their words>"' ;;
			esac
		elif (decide) >/dev/null 2>&1; then :
		elif approval >/dev/null; then
			from=approval
			echo "note: the tree changed since the last approval; uncommitted edits made after it are in this run's scope."
		else
			die "a run is already open: $(run_field 3). Finish it, or abandon it (after an ESCALATE, the user decides first)" 'abandon "<reason>"'
		fi
	fi
	state_dir
	case "$from" in
	now) snapshot "$snap" ;;
	approval) snapshot_since_approval ;;
	esac
	row run "$start" "run start v2" "risk=${risk:-normal}" OPEN
else
	need_run
	total=$({ conditions; printf '%s' "$conds_in" | tr '\037' '\n'; } | awk '!s[$0]++ { n++ } END { print n + 0 }')
	rest="$proofs_in"
	while [ -n "$rest" ]; do
		n=${rest%%"$sep"*}; rest=${rest#*"$sep"}; rest=${rest#*"$sep"}; rest=${rest#*"$sep"}
		[ "$n" -le "$total" ] || die "there is no condition c$n (this run has c1 to c$total)"
	done
	state_dir
	if [ "$risk" = high ] && [ "$(run_risk)" = normal ]; then row risk high "risk raised" "n/a" HIGH
	elif [ "$risk" = normal ] && [ "$(run_risk)" = high ]; then echo "note: risk only rises; this run stays high."; fi
fi

rest="$conds_in"
while [ -n "$rest" ]; do
	v=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	row condition "$v" "acceptance condition" "n/a" OPEN
done
rest="$expects_in"
while [ -n "$rest" ]; do
	v=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	row expect "$v" "file the change touches" "n/a" OPEN
done

if [ "$mode" = start ]; then
	echo "run opened in $ledger (risk $(run_risk))"
	conditions | awk '{ print "  c" NR "  " $0 }'
	rows | awk -F'\t' '$2 == "expect" { print "  expect  " $3 }'
	echo "next: make the change, get it reviewed, then $cli status"
	exit 0
fi

rest="$drops_in"
while [ -n "$rest" ]; do
	cmd=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	why=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	row dropped "$cmd" "check dropped" "$why" DROPPED
done
rest="$proofs_in"
while [ -n "$rest" ]; do
	n=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	res=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	evid=${rest%%"$sep"*}; rest=${rest#*"$sep"}
	row proof "$(conditions | sed -n "${n}p")" "c$n" "$evid" "$res"
done
run_checks
decide
