#!/usr/bin/env bash
# Smoke tests for bottega's bundled scripts. Run from anywhere; exits 1 on any failure.
# Works on Linux and macOS (bash 3.2, BSD or GNU tools). Uses temp dirs only.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
maestro="$root/skills/maestro/scripts"
logsh="$root/skills/maestro/scripts/log.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/scratch"; export TMPDIR="$tmp/scratch"
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # <name> <expected exit> <command...>
	local name="$1" want="$2"; shift 2
	"$@" >"$tmp/out" 2>&1
	local got=$?
	if [ "$got" -eq "$want" ]; then pass "$name"; else fail "$name (exit $got, want $want)"; sed 's/^/      /' "$tmp/out"; fi
}
# Runs a command in its own process group, killed after <seconds>, with a cap on processes.
limited() {
	local secs="$1" n; shift
	n=$({ ps -L -u "$(id -u)"; ps -u "$(id -u)"; } 2>/dev/null | wc -l)
	(
		ulimit -u $((n + 400)) 2>/dev/null
		exec perl -e '$t = shift; $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV; exit 127 }
			$SIG{ALRM} = sub { kill -9, $p; exit 124 }; alarm $t; waitpid $p, 0; exit($? >> 8)' "$secs" "$@"
	)
}
git_q() { git -c user.email=t@example.com -c user.name=t "$@"; }

# log.sh: header once, one row per call, formula-looking cells prefixed.
cd "$tmp" && mkdir logt && cd logt
"$logsh" .bottega/l.tsv proof "cond" "=cmd()" "ev" PASS && "$logsh" .bottega/l.tsv proof "c2" "w" "e" FAIL
[ "$(grep -c . .bottega/l.tsv)" -eq 3 ] && grep -q "'=cmd()" .bottega/l.tsv \
	&& pass "log.sh writes header, rows, formula guard" || fail "log.sh writes header, rows, formula guard"

# The gate, through bottega. gaterepo makes a repo with an open run; each block starts from one.
B="$maestro/bottega"
says() { # <name> <text the last expect printed>
	if grep -qF -- "$2" "$tmp/out"; then pass "$1"; else fail "$1"; sed 's/^/      /' "$tmp/out"; fi
}
newrepo() { cd "$tmp" && rm -rf "$1" && mkdir "$1" && cd "$1" && git init -q -b main && echo 1 > a && echo u > user.txt && git_q add -A && git_q commit -qm i; }
gaterepo() { newrepo "$1"; shift; "$B" start goal --condition "works" "$@" >/dev/null; echo 2 > a; }
ok_verify() { "$B" verify --check "test -f a" --expect a --proof c1=PASS "ran it"; }
ok_review() { "$B" review PASS "fresh reviewer" "no findings"; }

# The happy path, and each missing step.
newrepo g1
expect "gate: no run is incomplete" 2 "$B" verify --check true
expect "gate: start needs a condition" 2 "$B" start goal
expect "gate: start needs a goal" 2 "$B" start "  " --condition c
expect "gate: bad risk is a usage error" 2 "$B" start goal --condition c --risk medium
gaterepo g1
expect "status: an open run is incomplete" 2 "$B" status
says "status: names the next command" "bottega verify --check"
says "status: numbers the conditions" "c1 no proof: works"
before=$(cat .bottega/proofs.tsv); "$B" status >/dev/null
[ "$before" = "$(cat .bottega/proofs.tsv)" ] && pass "status: writes nothing" || fail "status: writes nothing"
expect "gate: normal risk needs a review" 2 ok_verify
says "gate: says it needs a review" "no review of this run"
expect "review: needs findings" 2 "$B" review PASS "someone"
expect "review: bad result is a usage error" 2 "$B" review MAYBE "someone" "x"
expect "review: PASS is recorded" 0 ok_review
expect "gate: checks, proofs, scope and review approve" 0 "$B" verify
git_q add a && git_q commit -qm change
expect "gate: committing the verified tree keeps the approval" 0 "$B" status
gaterepo g1
ok_review >/dev/null
expect "gate: a missing check is refused" 2 "$B" verify --expect a --proof c1=PASS e
says "gate: says no check has run" "no check has run"
expect "gate: a FAIL review escalates" 1 sh -c "\"$B\" review FAIL r found >/dev/null; \"$B\" verify --check true"

# The bypasses reproduced before 4.7.0.
gaterepo by
ok_review >/dev/null
expect "bypass: gate-check.sh alone, no checks" 2 "$maestro/gate-check.sh"
says "bypass: gate-check.sh alone says no check ran" "no check has run"
expect "bypass: a failing check" 2 "$B" verify --check false --expect a --proof c1=PASS e
expect "bypass: gate-check.sh after a failing check" 2 "$maestro/gate-check.sh"
expect "bypass: a different passing check after a failing one" 2 "$B" verify --check true
expect "gate: a dropped check stops blocking" 0 "$B" verify --drop-check false "mistyped"
says "gate: a dropped check is shown" "check dropped: false (mistyped)"
echo BROKEN > a
expect "bypass: edit after approve" 2 "$maestro/gate-check.sh"
says "bypass: the stale check is named" "files changed since this check passed"
says "bypass: the stale review is named" "files changed since the review"
expect "bypass: rerunning checks doesn't refresh the review" 2 "$B" verify
echo untracked > new.txt
expect "bypass: a new file needs --expect" 2 "$B" verify
says "gate: names the stray file in the next command" "--expect new.txt"
gaterepo by2
tree=$("$maestro/gate-check.sh" --fingerprint); echo 3 > a
expect "review --tree: refuses a tree that changed during review" 2 "$B" review PASS r none --tree "$tree"
gaterepo by3 --risk high
expect "bypass: reopening an unfinished run" 2 "$B" start goal --condition c --risk normal
expect "gate: abandon needs a reason" 2 "$B" abandon
expect "gate: abandon closes the run" 0 "$B" abandon "wrong plan"
expect "gate: an abandoned run can't be verified" 2 "$B" verify --check true
expect "gate: a new run opens after abandon" 0 "$B" start goal --condition c --risk normal
says "bypass: risk carries past abandon" "(risk high)"
expect "bypass: edits carry past abandon" 2 "$B" status
says "bypass: the carried edit is in scope" "  - a"
expect "gate: --reset needs the user's words" 2 "$B" abandon --reset "because"
expect "gate: --reset with the user's words" 0 "$B" abandon --reset "user: start over"
expect "gate: reset drops the carry-over" 0 "$B" start goal --condition c
says "gate: reset drops the risk" "(risk normal)"
gaterepo by4
ok_review >/dev/null; ok_verify >/dev/null
expect "gate: a new run opens after an approved one" 0 "$B" start next --condition c
expect "gate: the earlier run's rows don't count" 2 "$B" verify --check true --proof c1=PASS e
newrepo by5 && mkdir sub && cd sub && "$B" start goal --condition works >/dev/null && cd ..
expect "bypass: a run opened in a subfolder belongs to the repo" 2 "$B" status
says "bypass: the subfolder run is found" "run: goal"
cd sub && expect "log: .bottega/ paths anchor at the repo root" 0 "$B" log .bottega/decisions.tsv p d w e r
[ -f ../.bottega/decisions.tsv ] && [ ! -e .bottega ] && pass "log: wrote to the root" || fail "log: wrote to the root"
expect "bypass: bottega log can't write the ledger" 2 "$B" log .bottega/proofs.tsv check x y z PASS
expect "bypass: nor through a different spelling of it" 2 "$B" log "$tmp/by5/.bottega/proofs.tsv" check x y z PASS

# Fingerprint edges: what changes the tree, and what doesn't.
gaterepo fp
fp() { "$maestro/gate-check.sh" --fingerprint; }
f1=$(fp); chmod +x a; f2=$(fp); chmod -x a
[ "$f1" != "$f2" ] && pass "fingerprint: file mode counts" || fail "fingerprint: file mode counts"
[ "$f1" = "$(fp)" ] && pass "fingerprint: a reverted change matches again" || fail "fingerprint: a reverted change matches again"
echo x > "sp ace"; f2=$(fp); rm "sp ace"
[ "$f1" != "$f2" ] && pass "fingerprint: untracked files count" || fail "fingerprint: untracked files count"
git_q add a; [ "$f1" = "$(fp)" ] && pass "fingerprint: staging doesn't matter" || fail "fingerprint: staging doesn't matter"
rm user.txt; [ "$f1" != "$(fp)" ] && pass "fingerprint: deletions count" || fail "fingerprint: deletions count"
git_q checkout -q user.txt
objs=$(find .git/objects -type f | wc -l); echo zz > zz; fp >/dev/null; rm zz
[ "$objs" = "$(find .git/objects -type f | wc -l)" ] && pass "fingerprint: leaves no objects behind" || fail "fingerprint: leaves no objects behind"
mkdir deep && cd deep && [ "$f1" = "$(fp)" ] && pass "fingerprint: same from a subfolder" || fail "fingerprint: same from a subfolder"
cd ..; git init -q nested && expect "fingerprint: an unreadable nested repo is refused" 2 "$maestro/gate-check.sh" --fingerprint
rm -rf nested
newrepo fp2; git_q add -A; git init -q subm && (cd subm && echo s > s && git_q add s && git_q commit -qm s); git_q add subm 2>/dev/null; git_q commit -qm sub
f1=$(fp); echo dirty > subm/s
[ "$f1" != "$(fp)" ] && pass "fingerprint: a dirty submodule counts" || fail "fingerprint: a dirty submodule counts"
git init -q -b main "$tmp/empty" && cd "$tmp/empty"
expect "fingerprint: a repo with no commits works" 0 "$maestro/gate-check.sh" --fingerprint

# Proofs: numbered, validated before anything is written, latest one counts.
gaterepo pr
ok_review >/dev/null
n0=$(grep -c . .bottega/proofs.tsv)
expect "proof: old free-text form is refused" 2 "$B" verify --check true --proof works "ran" PASS
expect "proof: no evidence is refused" 2 "$B" verify --check true --proof c1=PASS
expect "proof: an option isn't evidence" 2 "$B" verify --proof c1=PASS --check true
expect "proof: bad RESULT is refused" 2 "$B" verify --check true --proof c1=MAYBE e
expect "proof: blank evidence is refused" 2 "$B" verify --check true --proof c1=PASS " "
expect "proof: an unknown number is refused" 2 "$B" verify --check true --proof c2=PASS e
says "proof: says which numbers exist" "c1 to c1"
expect "proof: c0 is refused" 2 "$B" verify --check true --proof c0=PASS e
[ "$n0" = "$(grep -c . .bottega/proofs.tsv)" ] && pass "proof: a refused call writes nothing" || fail "proof: a refused call writes nothing"
expect "proof: bottega proof points at verify" 2 "$B" proof c1 e
says "proof: names the right command" "bottega verify --proof c1=PASS"
expect "proof: FAIL escalates" 1 "$B" verify --check true --expect a --proof c1=FAIL "repro.py"
expect "proof: INCONCLUSIVE escalates" 1 "$B" verify --proof c1=INCONCLUSIVE "no device"
expect "proof: a later PASS approves" 0 "$B" verify --proof c1=PASS "rerun: OK"
expect "proof: a late condition needs its own" 2 "$B" verify --condition "=a | pipe, 'quotes' and \\back"
expect "proof: the late condition takes the next number" 0 "$B" verify --proof c2=PASS "file:3"
expect "proof: a repeated condition is not a new one" 0 "$B" verify --condition "works"
expect "proof: a waiver needs the user's words" 2 "$B" verify --proof c1=WAIVED "skipped"
expect "proof: a waiver with empty words is refused" 2 "$B" verify --proof c1=WAIVED "user:  "
expect "proof: a waiver quoting the user approves" 0 "$B" verify --proof c1=WAIVED "user: skip it"
says "proof: lists the waiver for the user" "WAIVED (verify the user actually granted it): user: skip it"

# Checks: rerun when the tree moved, not otherwise; awkward commands.
gaterepo ck
ok_review >/dev/null
expect "check: a multi-line command is refused" 2 "$B" verify --check "true
true"
expect "check: an option isn't a command" 2 "$B" verify --check --expect a
expect "check: quotes and pipes run as given" 0 "$B" verify --check "echo run >> '$tmp/ck.log'; echo \"a'b\" | grep -q \"a'b\"" --expect a --proof c1=PASS e
"$B" verify >/dev/null; [ "$(grep -c run "$tmp/ck.log")" = 1 ] && pass "check: not rerun on the same tree" || fail "check: not rerun on the same tree"
echo 3 > a; "$B" verify >/dev/null; [ "$(grep -c run "$tmp/ck.log")" = 2 ] && pass "check: rerun when files changed" || fail "check: rerun when files changed"
expect "check: one that edits the tree is stale" 2 "$B" verify --check "echo gen >> a"
gaterepo ck2
ok_review >/dev/null
expect "check: one that reads stdin doesn't eat the next" 2 "$B" verify --check "cat" --check "false" --expect a --proof c1=PASS e

gaterepo selfcheck
expect "check: one that runs bottega verify on its own repo is refused" 2 limited 60 "$B" verify --check "'$B' verify"
grep -q "can't run bottega verify on its own repo" .bottega/last-verify.log && pass "check: and it says so" || fail "check: and it says so"

# Scope: every changed file must match an --expect.
newrepo sc; echo "user edit" >> user.txt
"$B" start goal --condition ok >/dev/null; echo fix >> a
scope() { "$B" verify --check true --proof c1=PASS ran "$@" >"$tmp/out" 2>&1; grep -q "outside --expect" "$tmp/out" && return 1; return 0; }
expect "scope: changed files with no --expect" 1 scope
for g in '*' '**/*' '.'; do expect "scope: --expect '$g' is too broad" 2 "$B" verify --expect "$g"; done
expect "scope: the user's earlier edit doesn't count" 0 scope --expect a
mkdir -p src && echo x > src/b && git_q add src && git_q commit -qm delegate
expect "scope: a commit since the start counts" 1 scope
expect "scope: a directory covers it" 0 scope --expect src/
git mv a "moved file" && echo y > "sub dir.txt"
expect "scope: a rename and a spaced name count" 1 scope
expect "scope: globs with spaces cover them" 0 scope --expect "moved file" --expect "sub *.txt"
git_q add "moved file" "sub dir.txt"; git_q commit -qm rename; git_q rm -q src/b; git_q commit -qm delete
expect "scope: committed renames and deletions stay covered" 0 scope
echo d > "-dash"; echo e > "+plus"
expect "scope: files starting with - or + count" 1 scope
expect "scope: globs starting with - and + match" 0 scope --expect "-dash" --expect "+pl*"
rm .bottega/run-start.tsv
expect "scope: a lost snapshot is incomplete" 2 "$B" status
says "scope: names the lost snapshot" "no run snapshot"

# Risk: high needs a crossfire verdict of its own, and risk never drops.
gaterepo rk
ok_review >/dev/null
expect "risk: normal approves" 0 ok_verify
expect "risk: raising it needs a crossfire verdict" 2 "$B" verify --risk high
says "risk: says so" "no crossfire row"
expect "risk: it stays raised without the flag" 2 "$B" verify
expect "risk: it can't be lowered" 2 "$B" verify --risk normal
expect "risk: a FAIL crossfire escalates" 1 sh -c "\"$B\" review FAIL swarm bug >/dev/null; \"$B\" verify"
expect "risk: a PASS crossfire approves" 0 sh -c "\"$B\" review PASS swarm none >/dev/null; \"$B\" verify"

# Help, symlinks, spaces, non-git, old ledgers.
for c in start status verify review abandon log ship pr worktree; do
	expect "help: bottega $c --help" 0 "$B" "$c" --help
	says "help: $c names itself" "bottega $c"
done
mkdir -p "$tmp/bin dir" && ln -sf "$B" "$tmp/bin dir/real" && ln -sf real "$tmp/bin dir/bottega"
expect "symlink: bottega runs through a chain of links" 0 "$tmp/bin dir/bottega" start goal --condition c
newrepo "sp ace"; "$B" start goal --condition works >/dev/null; echo 2 > a; ok_review >/dev/null
expect "gate: a repo path with a space" 0 ok_verify
git_q worktree add -q "$tmp/wt" -b wt && cd "$tmp/wt"
expect "gate: a worktree has its own run" 2 "$B" status
mkdir "$tmp/nogit" && cd "$tmp/nogit" && echo 1 > a && "$B" start goal --condition works >/dev/null && ok_review >/dev/null
expect "gate: outside git it still needs checks, proof and review" 0 ok_verify
newrepo old; "$logsh" .bottega/proofs.tsv run "4.6 run" "run start" "risk=normal" OPEN
expect "gate: an open 4.6 run doesn't block a new one" 0 "$B" start goal --condition c
gaterepo sh1; git_q checkout -q -b feat; git_q commit -qam change
expect "ship: an ungated run is refused" 1 "$B" ship --draft --title t --body b
says "ship: shows what is missing" "no check has run"

# .bottega/ ignores itself: log.sh writes .bottega/.gitignore, never overwrites it.
cd "$tmp" && mkdir gi1 && cd gi1
"$logsh" .bottega/x.tsv p d w e r
[ "$(cat .bottega/.gitignore 2>/dev/null)" = "*" ] && pass "log.sh creates .bottega/.gitignore" || fail "log.sh creates .bottega/.gitignore"
cd "$tmp" && mkdir gi2 && cd gi2 && mkdir .bottega && echo keep > .bottega/.gitignore
"$logsh" .bottega/x.tsv p d w e r
[ "$(cat .bottega/.gitignore)" = "keep" ] && pass "log.sh keeps existing .gitignore" || fail "log.sh keeps existing .gitignore"
cd "$tmp" && mkdir gi3 && cd gi3
"$logsh" other/x.tsv p d w e r
[ ! -e other/.gitignore ] && [ ! -e .bottega ] && pass "log.sh outside .bottega adds no .gitignore" || fail "log.sh outside .bottega adds no .gitignore"
cd "$tmp" && mkdir gi5 && cd gi5 && git init -q
"$logsh" .bottega/x.tsv p d w e r; "$maestro/bottega" start g --condition c >/dev/null
[ -z "$(git status --porcelain)" ] && pass "git status clean for .bottega" || fail "git status clean for .bottega"
cd "$tmp"

# worktree-audit.sh: classifies a worktree with uncommitted work, with and without sizes.
cd "$tmp" && git init -q --bare -b main origin.git && git clone -q origin.git main 2>/dev/null && cd main
echo a > a && git_q add -A && git_q commit -qm i && git push -q origin main && git remote set-head origin main
git worktree add -q -b feat ../feat && echo wip >> ../feat/a
for flag in "" --no-sizes; do
	# shellcheck disable=SC2086
	if "$maestro/worktree-audit.sh" $flag 2>/dev/null | grep -q "hold-wip"; then pass "worktree-audit ${flag:-(sizes)}: wip worktree held"
	else fail "worktree-audit ${flag:-(sizes)}: wip worktree held"; fi
done
git worktree add -q -b spaced "../with space" && echo junk > "../with space/new.txt"
git worktree add -q -b runstate ../runstate && mkdir -p ../runstate/.bottega && echo x > ../runstate/.bottega/proofs.tsv
out=$("$maestro/worktree-audit.sh" --no-sizes 2>/dev/null)
printf '%s\n' "$out" | grep -F "with space" | grep -q "scratch:1" && pass "worktree-audit: path with a space, untracked file counted" || fail "worktree-audit: path with a space, untracked file counted"
printf '%s\n' "$out" | grep -F "with space" | grep -qv "safe" && pass "worktree-audit: untracked files keep a worktree out of safe" || fail "worktree-audit: untracked files keep a worktree out of safe"
printf '%s\n' "$out" | grep -F "/runstate" | grep -q "bottega-state" && pass "worktree-audit: ignored .bottega run state is flagged" || fail "worktree-audit: ignored .bottega run state is flagged"
# No transcripts read: nothing is safe. With a transcript folder that never mentions it, a clean merged worktree can be.
git_q worktree add -q "$tmp/merged-wt" -b merged-wt >/dev/null 2>&1
out_nt=$("$maestro/worktree-audit.sh" --no-sizes -b HEAD --no-transcripts 2>/dev/null)
printf '%s\n' "$out_nt" | grep -F "/merged-wt" | grep -q "verify-recent-chat" \
	&& pass "worktree-audit: without transcripts a merged worktree is not safe" || fail "worktree-audit: without transcripts a merged worktree is not safe"
mkdir -p "$tmp/transcripts"
out_t=$("$maestro/worktree-audit.sh" --no-sizes -b HEAD --transcripts "$tmp/transcripts" 2>/dev/null)
printf '%s\n' "$out_t" | grep -F "/merged-wt" | grep -q "safe" \
	&& pass "worktree-audit: --transcripts with no chat lets a clean merged worktree be safe" || fail "worktree-audit: --transcripts with no chat lets a clean merged worktree be safe"

# worktree-audit.sh: files that removal would destroy keep a worktree out of safe.
audit_row() { "$maestro/worktree-audit.sh" --no-sizes -b HEAD --transcripts "$tmp/transcripts" 2>/dev/null | grep -F "/$1"; }
audit_wt() { git_q worktree add -q -b "$1" "$tmp/$1" >/dev/null 2>&1; }
audit_is() { # <worktree> <DIRTY text> <bucket>
	local r; r=$(audit_row "$1")
	if printf '%s\n' "$r" | awk -F'\t' -v d="$2" -v b="$3" '$4 == d && $8 == b { f = 1 } END { exit !f }'; then pass "worktree-audit: $1 is $2, $3"
	else fail "worktree-audit: $1 is $2, $3 (got: $r)"; fi
}
mkdir -p "$tmp/transcripts"; printf '*.env\nnode_modules/\n' >> .git/info/exclude
audit_wt au-clean; audit_wt au-ut; audit_wt au-env; audit_wt au-nm; audit_wt au-av; audit_wt au-sk; audit_wt au-nmenv
audit_is au-clean clean safe
git config status.showUntrackedFiles no; echo mine > "$tmp/au-ut/mine"; audit_is au-ut scratch:1 review; git config --unset status.showUntrackedFiles
echo k > "$tmp/au-env/x.env"; audit_is au-env ignored:1 review
mkdir "$tmp/au-nm/node_modules"; echo m > "$tmp/au-nm/node_modules/m"; audit_is au-nm clean safe
mkdir -p "$tmp/au-nmenv/p/node_modules"; echo m > "$tmp/au-nmenv/p/node_modules/m"; echo k > "$tmp/au-nmenv/p/k.env"; audit_is au-nmenv ignored:1 review
git -C "$tmp/au-av" update-index --assume-unchanged a; echo hid >> "$tmp/au-av/a"; audit_is au-av hidden:1 review
git -C "$tmp/au-sk" update-index --skip-worktree a; echo hid >> "$tmp/au-sk/a"; audit_is au-sk hidden:1 review
# Some file systems (APFS) refuse a name that isn't valid UTF-8; then there is nothing to test.
audit_wt au-bin; git config core.quotePath false
if (echo k > "$tmp/au-bin/$(printf 'x\377.env')") 2>/dev/null; then audit_is au-bin ignored:1 review; else pass "worktree-audit: non-UTF-8 names (file system refuses them)"; fi
git config --unset core.quotePath
git init -q ausm && (cd ausm && echo s > s && git_q add s && git_q commit -qm s) && git_q add ausm 2>/dev/null && git_q commit -qm sub
audit_wt au-sm; git clone -q ausm "$tmp/au-sm/ausm" 2>/dev/null; audit_is au-sm submodules:1 review
audit_wt au-sm0; audit_is au-sm0 clean safe

# bottega CLI wrapper: start, verify (pass/fail, needs --check).
cd "$tmp" && mkdir bcli && cd bcli && git init -q
echo hi > a.txt && git_q add -A && git_q commit -qm i
"$maestro/bottega" start "cli smoke" --condition "a works" >/dev/null \
	&& pass "bottega start opens run" || fail "bottega start opens run"
echo hi2 > a.txt
"$maestro/bottega" worktree audit -b HEAD --no-sizes >/dev/null 2>&1 \
	&& pass "bottega worktree audit wraps worktree-audit.sh" || fail "bottega worktree audit wraps worktree-audit.sh"
git checkout -q -b feat-migration && mkdir -p migrations && echo "DROP TABLE x;" > migrations/001.sql && git_q add migrations/001.sql && git_q commit -qm "add migration"
if "$maestro/bottega" ship --ready --title "drop x" --body "test" 2>&1 | grep -q "one-way-door"; then
	pass "bottega ship --ready blocks one-way-door migration"
else fail "bottega ship --ready blocks one-way-door migration"; fi
git checkout -q main 2>/dev/null || git checkout -q master
git checkout -q -b feat-flyway && mkdir -p db && echo "SELECT 1;" > db/V2__drop_users.sql && git_q add db/V2__drop_users.sql && git_q commit -qm "add flyway"
if "$maestro/bottega" ship --ready --title "drop users" --body "test" 2>&1 | grep -q "one-way-door"; then
	pass "bottega ship --ready blocks db/V2__drop_users.sql"
else fail "bottega ship --ready blocks db/V2__drop_users.sql"; fi
git checkout -q main 2>/dev/null || git checkout -q master
git checkout -q -b feat-sql-diff && mkdir -p db && echo "DROP TABLE users;" > db/V2__cleanup.sql && git_q add db/V2__cleanup.sql && git_q commit -qm "add sql cleanup"
if "$maestro/bottega" ship --ready --title "cleanup" --body "test" 2>&1 | grep -q "one-way-door"; then
	pass "bottega ship --ready blocks destructive SQL diff"
else fail "bottega ship --ready blocks destructive SQL diff"; fi
help_out="$("$maestro/bottega" --help)"
printf '%s\n' "$help_out" | grep -q "bottega start" && printf '%s\n' "$help_out" | grep -q "bottega pr merge" \
	&& ! printf '%s\n' "$help_out" | grep -q "pipefail" \
	&& pass "bottega --help lists the subcommands and no script lines" || fail "bottega --help lists the subcommands and no script lines"
if "$maestro/bottega" start --condition c >/dev/null 2>&1; then fail "bottega start refuses a missing goal"
else pass "bottega start refuses a missing goal"; fi
if "$maestro/bottega" start "goal only" >/dev/null 2>&1; then fail "bottega start refuses a run with no --condition"
else pass "bottega start refuses a run with no --condition"; fi
if "$maestro/log.sh" .bottega/x.tsv only-two >/dev/null 2>&1; then fail "log.sh refuses the wrong argument count"
else pass "log.sh refuses the wrong argument count"; fi

# bottega ship refusals (no network: gh is stubbed and nothing is pushed).
git checkout -q main 2>/dev/null || git checkout -q -b main
if "$maestro/bottega" ship --draft --title t --body b 2>&1 | grep -q "create a feature branch"; then pass "bottega ship refuses the default branch"
else fail "bottega ship refuses the default branch"; fi
git checkout -q -b feat-dirty && echo dirty > dirty.txt
if (mkdir -p sub && cd sub && "$maestro/bottega" ship --draft --title t --body b 2>&1) | grep -q "left changes uncommitted"; then
	pass "bottega ship from a subfolder checks the repo root and refuses a dirty tree"
else fail "bottega ship from a subfolder checks the repo root and refuses a dirty tree"; fi
rm -rf dirty.txt sub

# bottega pr watch/merge against a stubbed gh.
ghbin="$tmp/ghstub" && mkdir -p "$ghbin" && cat > "$ghbin/gh" <<'GH'
#!/bin/sh
case "$1 $2" in
"pr view") printf '%s\n' "$FAKE_VIEW" ;;
"pr merge") echo "merge $3 $4 $5" >> "$FAKE_LOG" ;;
*) exit 0 ;;
esac
GH
chmod +x "$ghbin/gh"; : > "$tmp/gh.log"
prx() { PATH="$ghbin:$PATH" FAKE_LOG="$tmp/gh.log" FAKE_VIEW="$1" BOTTEGA_PR_INTERVAL=0 "$maestro/bottega" pr "$2" 7 ${3:-}; }
prx "green CLEAN APPROVED false" watch >/dev/null && pass "pr watch: green exits 0" || fail "pr watch: green exits 0"
prx "red CLEAN NONE false" watch >/dev/null; [ $? -eq 1 ] && pass "pr watch: failed check exits 1" || fail "pr watch: failed check exits 1"
prx "green CLEAN CHANGES_REQUESTED false" watch >/dev/null; [ $? -eq 1 ] && pass "pr watch: requested changes exit 1" || fail "pr watch: requested changes exit 1"
prx "pending BLOCKED NONE false" watch --once >/dev/null; [ $? -eq 2 ] && pass "pr watch --once: pending exits 2" || fail "pr watch --once: pending exits 2"
prx "green BEHIND NONE false" merge >/dev/null 2>&1 && fail "pr merge refuses a branch behind its base" || pass "pr merge refuses a branch behind its base"
prx "green DIRTY NONE false" merge >/dev/null 2>&1 && fail "pr merge refuses conflicts" || pass "pr merge refuses conflicts"
prx "green CLEAN NONE true" merge >/dev/null 2>&1 && fail "pr merge refuses a draft" || pass "pr merge refuses a draft"
prx "green CLEAN APPROVED false" merge --admin >/dev/null 2>&1 && fail "pr merge refuses extra flags such as --admin" || pass "pr merge refuses extra flags such as --admin"
[ ! -s "$tmp/gh.log" ] && pass "pr merge: nothing merged on refusal" || fail "pr merge: nothing merged on refusal"
prx "green CLEAN APPROVED false" merge >/dev/null 2>&1 && grep -qx "merge 7 --squash --delete-branch" "$tmp/gh.log" \
	&& pass "pr merge: green, clean PR is squash-merged without --admin" || fail "pr merge: green, clean PR is squash-merged without --admin"
if "$maestro/bottega" verify --risk normal >/dev/null 2>&1; then fail "bottega verify refuses to run with no --check"
else pass "bottega verify refuses to run with no --check"; fi

G="$maestro/gate-check.sh"
refuses() { # <name> <exact text in its output> <command...>: exit 2, the text, and a `next:` line
	local name="$1" text="$2"; shift 2
	"$@" >"$tmp/out" 2>&1 </dev/null
	local got=$?
	if [ "$got" -eq 2 ] && grep -qF -- "$text" "$tmp/out" && grep -q '^next: ' "$tmp/out"; then pass "$name"
	else fail "$name (exit $got, want 2, '$text' and next:)"; sed 's/^/      /' "$tmp/out"; fi
}
is() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
no_says() { if grep -qF -- "$2" "$tmp/out"; then fail "$1"; sed 's/^/      /' "$tmp/out"; else pass "$1"; fi; }
ledger() { cat .bottega/proofs.tsv 2>/dev/null; }
changed() { "$B" status 2>/dev/null | LC_ALL=C awk '/^files changed/ { on = 1; next } on && /^  - / { print substr($0, 5); next } { on = 0 }' | tr '\n' '|'; }
approved() { gaterepo "$1"; ok_review >/dev/null; ok_verify >/dev/null; }

# 1-2. The CLI can't reach engine modes, and a result can't be recorded without running.
newrepo wl
for o in --record-check --review --reset --abandon --log-only --fingerprint --check --verify --status; do
	refuses "start: refuses $o" "start takes only" "$B" start g --condition c "$o" x y z
done
[ ! -e .bottega ] && pass "start: a refused call writes nothing" || fail "start: a refused call writes nothing"
gaterepo rc
refuses "engine: no --record-check" "unknown mode: record-check" "$G" --record-check true t 0
refuses "verify: refuses engine modes" "unknown verify argument: --record-check" "$B" verify --record-check true t 0
refuses "verify: unknown argument" "unknown verify argument: extra" "$B" verify extra
refuses "start: unknown argument" "start takes only" "$B" start g --condition c extra
expect "check: killed while running" 2 sh -c '"$1" verify --expect a --proof c1=PASS e --check "kill -9 \$PPID" 2>/dev/null; exit 2' sh "$B"
is "check: it is logged as RUNNING first" "$(awk -F'\t' '$2 == "check" { print $6 }' .bottega/proofs.tsv)" RUNNING
ok_review >/dev/null
refuses "check: an interrupted one blocks approval" "check was interrupted: kill -9" "$B" status

# 3. Where and how checks run.
gaterepo cw; mkdir sub; cd sub
ok_review >/dev/null
expect "check: runs from the repo root" 0 "$B" verify --check "test -f a && test -d sub" --expect a --proof c1=PASS e
"$B" verify --help >"$tmp/out"; says "check: verify --help says where they run" "run from the repo root"
cd ..
echo secret | "$B" verify --check "cat > '$tmp/stdin.txt'" >/dev/null 2>&1
is "check: stdin is empty" "$(cat "$tmp/stdin.txt")" ""
"$B" verify --check "cat <&3 > '$tmp/fd3.txt'" 3<a >/dev/null 2>&1
is "check: descriptor 3 is closed" "$(cat "$tmp/fd3.txt")" ""
refuses "check: one that edits the tree is recorded for the tree before it" "files changed since this check passed: echo x > gen" "$B" verify --check "echo x > gen" --expect gen
says "check: and it says the check changed files" "the check changed files; gitignore or stabilise its output"
gaterepo cw2
ok_review >/dev/null
for q in "'-x' foo || true" "'=x' || true" "'+x' || true" "'@x' || true" "''-x || true" "'''-x' foo || true"; do
	expect "check: $q round-trips" 0 "$B" verify --check "$q" --expect a --proof c1=PASS e
	says "check: $q is printed as given" "check PASS: $q"
	echo "$q" >> a
	"$B" verify >"$tmp/out" 2>&1; says "check: $q is rerun as given" "PASS  $q"
	ok_review >/dev/null
	expect "check: $q can be dropped by name" 0 "$B" verify --check true --drop-check "$q" done
done
expect "check: a command starting with - is a command" 2 "$B" verify --check "-x"
says "check: -x is reported as a failed check" "check failed: -x"
for c in "$(printf 'a\tb')" "$(printf 'a\rb')" "$(printf 'a\nb')"; do
	refuses "check: a tab, CR or newline is refused" "one line with no tabs" "$B" verify --check "$c"
	refuses "drop-check: a tab, CR or newline is refused" "one line with no tabs" "$B" verify --drop-check "$c" why
done
us=$(printf 'a\037b')
before=$(ledger)
for a in "verify --check" "verify --condition" "verify --expect" "verify --proof c1=PASS" "verify --drop-check true" "review PASS r" "abandon" "abandon --reset" "log x p d w e" "ship --title" "pr watch"; do
	# shellcheck disable=SC2086
	refuses "\\037: refused in bottega $a" "control character" "$B" $a "$us"
	# shellcheck disable=SC2086
	[ "${a%% *}" != verify ] || refuses "\\037: refused by the engine in $a" "control character" "$G" --$a "$us"
done
is "\\037: nothing is written" "$(ledger)" "$before"

# 4. Validation and write failures.
gaterepo va
before=$(ledger)
refuses "verify: validates every value before writing" "--proof c1: RESULT" "$B" verify --risk high --condition c2 --expect a --proof c1=NO e
is "verify: nothing was written" "$(ledger)" "$before"
refuses "verify: validates proof numbers before writing" "this run has c1 to c2" "$B" verify --risk high --condition c2 --expect a --proof c3=PASS e
is "verify: an unknown number writes nothing" "$(ledger)" "$before"
refuses "verify: a repeated new condition counts once" "this run has c1 to c2" "$B" verify --condition n --condition n --proof c3=PASS e
"$B" verify --condition "late one" --proof c2=PASS e --check true >"$tmp/out" 2>&1
says "verify: a proof can name a condition of the same call" "c2 PASS: late one"
newrepo wf; mkdir -p .bottega/proofs.tsv
refuses "write: start refuses an unwritable ledger" "could not write" "$B" start g --condition c
newrepo wf2; mkdir -p .bottega/run-start.tsv
refuses "write: start refuses an unwritable snapshot" "could not write" "$B" start g --condition c
is "write: and records no run" "$(ledger | grep -c run)" 0
gaterepo wf3; ok_review >/dev/null; mkdir .bottega/approved.tsv
refuses "write: no approval without its snapshot" "could not write" ok_verify
is "write: and no approved row" "$(ledger | grep -c approved)" 0
gaterepo wf4; ok_review >/dev/null; mkdir .bottega/last-verify.log
refuses "write: an unwritable check log" "could not write" ok_verify
if [ "$(id -u)" -ne 0 ]; then
	gaterepo wf5; chmod a-w .bottega/proofs.tsv
	refuses "write: verify refuses a read-only ledger" "could not write" ok_verify
	refuses "write: review refuses a read-only ledger" "could not write" ok_review
	refuses "write: abandon refuses a read-only ledger" "could not write" "$B" abandon x
fi

# 5. Conditions are text.
newrepo tx; "$B" start g --condition 10 --condition 1e1 --condition 1.0 --condition 1 --condition "=f()" >/dev/null
"$B" verify --check true --proof c1=PASS one --proof c5=PASS five >"$tmp/out" 2>&1
says "conditions: 10 is proven" "c1 PASS: 10"
says "conditions: 1e1 is another" "c2 no proof: 1e1"
"$B" verify --proof c3=PASS three >"$tmp/out" 2>&1
says "conditions: 1.0 and 1 differ" "c4 no proof: 1"
says "conditions: a guarded cell shows as given" "c5 PASS: =f()"

# 6. FAIL and INCONCLUSIVE end a run.
gaterepo es
expect "escalate: a FAIL proof with a failed check and no review" 1 "$B" verify --check false --proof c1=FAIL "capped"
says "escalate: still names the failed check" "MISSING: check failed: false"
says "escalate: still names the missing review" "MISSING: no review"
says "escalate: says so" "gate-check: ESCALATE"
expect "escalate: status agrees" 1 "$B" status
expect "escalate: so does INCONCLUSIVE" 1 "$B" verify --proof c1=INCONCLUSIVE "no device"
expect "escalate: without a FAIL, a failed check is incomplete" 2 "$B" verify --proof c1=PASS ok
says "escalate: the failed check is named" "check failed: false"
says "escalate: and it is incomplete" "gate-check: incomplete"
"$B" review FAIL r found >/dev/null
expect "escalate: a FAIL review with a failed check" 1 "$B" verify
echo 9 >> a
expect "escalate: a FAIL review of an older tree is stale" 2 "$B" verify
says "escalate: it asks for a new review" "files changed since the review"
"$B" review FAIL r found >/dev/null; "$B" verify --risk high >"$tmp/out" 2>&1
is "escalate: a FAIL review still counts after the risk rises" $? 1

# 7. Starting after an approval.
approved ap
expect "approval: a new run opens" 0 "$B" start next --condition c
for later in "--risk high" "--condition late" "--proof c1=FAIL no" "--proof c1=INCONCLUSIVE no" "--check false"; do
	approved ap
	# shellcheck disable=SC2086
	"$B" verify $later >/dev/null 2>&1
	refuses "approval: undone by verify $later" "a run is already open: goal" "$B" start next --condition c
done
approved ap; "$B" review FAIL r found >/dev/null
refuses "approval: undone by a FAIL review" "a run is already open: goal" "$B" start next --condition c
approved ap; "$B" verify --check 'kill -9 $PPID' >/dev/null 2>&1
refuses "approval: undone by a RUNNING check" "a run is already open: goal" "$B" start next --condition c
approved ap; "$B" verify --check true >/dev/null
echo 3 > a
expect "approval: a later passing check keeps it" 0 "$B" start next --condition c
gaterepo ap; ok_verify >/dev/null 2>&1; ok_review >/dev/null
expect "approval: status would approve" 0 "$B" status
is "approval: status never records it" "$(ledger | grep -c approved)" 0
expect "approval: start accepts a review recorded after verify" 0 "$B" start next --condition c
is "approval: nothing is in the new run's scope" "$(changed)" ""
approved ap; echo 3 > a; echo n > new.txt
expect "approval: start after edits" 0 "$B" start next --condition c
says "approval: says the edits are in scope" "in this run's scope"
is "approval: edits made after it are in scope" "$(changed)" "a|new.txt|"
approved ap; echo later > user.txt; git_q add a; git_q commit -qm done; "$B" start next --condition c >/dev/null
is "approval: committing the approved file isn't a change" "$(changed)" "user.txt|"
newrepo ap; echo mine > user.txt; "$B" start goal --condition works >/dev/null; echo 2 > a; ok_review >/dev/null; ok_verify >/dev/null
git_q commit -qam all; echo pulled > p; git_q add p; git_q commit -qm pull; "$B" start next --condition c >/dev/null
is "approval: later commits and pulls aren't in scope" "$(changed)" ""
approved ap; git_q checkout -q a; "$B" start next --condition c >/dev/null
is "approval: reverting an approved edit is not a change" "$(changed)" ""
approved ap; rm .bottega/approved.tsv; echo 3 > a
refuses "approval: a lost snapshot is refused" "snapshot is gone" "$B" start next --condition c

# 8. High risk outlives an abandoned or unfinished run.
newrepo hr; "$B" start goal --condition works --risk high >/dev/null; "$B" abandon x >/dev/null
expect "risk: start after an abandoned high-risk run without edits" 0 "$B" start next --condition c --risk normal
says "risk: it stays high" "(risk high)"
"$B" abandon y >/dev/null; "$B" start third --condition c >"$tmp/out"; says "risk: and the one after it" "(risk high)"
"$B" abandon --reset "user: drop it" >/dev/null; "$B" start fourth --condition c >"$tmp/out"; says "risk: until --reset" "(risk normal)"
mkdir "$tmp/hrn" && cd "$tmp/hrn" && "$B" start goal --condition works >/dev/null && "$B" verify --risk high >/dev/null 2>&1; "$B" abandon x >/dev/null
"$B" start next --condition c >"$tmp/out"; says "risk: a raised risk carries outside git" "(risk high)"
newrepo hr2; "$logsh" .bottega/proofs.tsv run "4.6 run" "run start" "risk=high" OPEN
expect "risk: an open 4.6 high-risk run" 0 "$B" start goal --condition c
says "risk: keeps the next one high" "(risk high)"
says "risk: with a note" "note: the last run was high risk"
newrepo hr3; "$logsh" .bottega/proofs.tsv run "4.6 run" "run start" "risk=high" OPEN; "$B" abandon --reset "user: drop" >/dev/null
"$B" start goal --condition c >"$tmp/out"; says "risk: --reset closes a 4.6 run too" "(risk normal)"
for r in "--risk high --risk normal" "--risk normal --risk high"; do
	newrepo hr4
	# shellcheck disable=SC2086
	"$B" start goal --condition c $r >"$tmp/out"; says "risk: $r is high" "(risk high)"
done
gaterepo hr6; "$B" abandon x >/dev/null; rm .bottega/run-start.tsv
refuses "abandon: a lost snapshot can't drop the carried edits" "can't be carried over" "$B" start next --condition c

# 9. Fingerprint: what hides files, and odd places.
for flag in assume-unchanged skip-worktree; do
	gaterepo hf; git update-index --"$flag" user.txt; f1=$(fp); echo hidden >> user.txt
	[ "$f1" != "$(fp)" ] && pass "fingerprint: sees a $flag edit" || fail "fingerprint: sees a $flag edit"
	is "scope: lists a $flag edit" "$(changed)" "a|user.txt|"
	case "$flag" in a*) want="h user.txt" ;; *) want="S user.txt" ;; esac
	is "fingerprint: leaves $flag set" "$(git ls-files -v user.txt)" "$want"
done
newrepo sp1; mkdir in out; echo i > in/f; echo o > out/f; git_q add -A; git_q commit -qm two; full=$(fp)
git sparse-checkout set --cone in >/dev/null 2>&1 || git sparse-checkout set in >/dev/null 2>&1
[ ! -e out/f ] && pass "sparse: the test has a sparse checkout" || fail "sparse: the test has a sparse checkout"
expect "sparse: start works" 0 "$B" start goal --condition works
is "sparse: absent files aren't changes" "$(changed)" ""
is "sparse: the fingerprint is the full checkout's" "$(fp)" "$full"
f1=$(fp); mkdir -p out; echo new > out/new
[ -n "$(fp)" ] && [ "$f1" != "$(fp)" ] && pass "sparse: an untracked file outside the cone counts" || fail "sparse: an untracked file outside the cone counts"
is "sparse: and is in scope" "$(changed)" "out/new|"
echo edited > out/f; f2=$(fp); echo again > out/f
[ "$f2" != "$(fp)" ] && pass "sparse: a file brought back counts" || fail "sparse: a file brought back counts"
newrepo rt; mkdir -p pkg/.bottega .bottega; "$B" start goal --condition works >/dev/null; f1=$(fp); echo x > pkg/.bottega/f
[ "$f1" != "$(fp)" ] && pass "fingerprint: a nested .bottega/ counts" || fail "fingerprint: a nested .bottega/ counts"
is "scope: a nested .bottega/ counts" "$(changed)" "pkg/.bottega/f|"
git_q add -f pkg; git_q commit -qm nested; is "scope: a committed nested .bottega/ counts" "$(changed)" "pkg/.bottega/f|"
f1=$(fp); git_q add -f .bottega/proofs.tsv; git_q commit -qm root; [ "$f1" = "$(fp)" ] && pass "fingerprint: a tracked root .bottega/ doesn't count" || fail "fingerprint: a tracked root .bottega/ doesn't count"
is "scope: nor is it in scope" "$(changed)" "pkg/.bottega/f|"
addsub() { git init -q "$1" && (cd "$1" && echo s > s && git_q add s && git_q commit -qm s) && git_q add "$1" 2>/dev/null && git_q commit -qm sub; }
newrepo nb; sm=$(printf 's\303\274b\tm "q"'); addsub "$sm"; f1=$(fp); echo dirty > "$sm/s"
[ "$f1" != "$(fp)" ] && pass "fingerprint: a dirty submodule with an odd name counts" || fail "fingerprint: a dirty submodule with an odd name counts"
echo gitdir: /nonexistent > "$tmp/badgit"; rm -rf "$sm/.git"; cp "$tmp/badgit" "$sm/.git"
expect "fingerprint: a failing submodule fails the whole" 2 "$G" --fingerprint
newrepo nb2; addsub subm; rm -rf subm/s; mkdir subm/in; git init -q subm/in
refuses "fingerprint: a nested repo inside a submodule is refused" "could not fingerprint the nested repository subm" "$G" --fingerprint
newrepo loop; addsub subm; f1=$(fp)
GIT_DIR="$PWD/.git" GIT_WORK_TREE="$PWD" limited 20 "$G" --fingerprint >"$tmp/out" 2>&1
is "fingerprint: GIT_DIR and GIT_WORK_TREE don't recurse into submodules" "$(cat "$tmp/out")" "$f1"
(cd subm && GIT_DIR=../.git GIT_WORK_TREE=.. limited 20 "$G" --fingerprint) >"$tmp/out" 2>&1
is "fingerprint: nor relative ones" "$(cat "$tmp/out")" "$f1"
(cd subm && git config core.worktree "$tmp/loop")
limited 20 "$G" --fingerprint >"$tmp/out" 2>&1
is "fingerprint: nor a submodule that points at its parent" $? 2
for d in 'co:lon' 'back\slash' 'nb\tab' '"quo"ted' 'am&p=x'; do
	gaterepo "$d"; ok_review >/dev/null
	expect "path: a repo at $d" 0 ok_verify
	fp >"$tmp/out" 2>&1; is "path: no git errors at $d" "$(grep -vc '^[0-9a-f]*$' "$tmp/out")" 0
	expect "path: start after approval at $d" 0 "$B" start next --condition c
	newrepo "$d"; echo mine > user.txt; "$B" start goal --condition c >/dev/null
	is "path: the snapshot is read back at $d" "$(changed)" ""
done
gaterepo cdp; f1=$(fp); mkdir -p "$tmp/cdpath/scripts" "$tmp/cdpath/.bottega"
mkdir -p "$tmp/cdpin" && cp -R "$maestro" "$tmp/cdpin/scripts"
(cd "$tmp/cdpin" && git init -q && CDPATH="$tmp/cdpath" bash scripts/gate-check.sh --start goal --condition c) >"$tmp/out" 2>&1
says "path: CDPATH doesn't confuse the engine" "run opened"
(CDPATH=".:$tmp/cdpath" "$logsh" .bottega/cd.tsv p d w e r; CDPATH=.:/ "$B" status) >"$tmp/out" 2>&1
says "path: CDPATH doesn't confuse bottega" "run: goal"
(cd "$tmp/cdpin" && CDPATH="$tmp/cdpath" bash scripts/bottega status) >"$tmp/out" 2>&1; says "path: nor a relative bottega" "run: goal"
mkdir -p "$tmp/reltmp" sub; (cd sub && TMPDIR=../../reltmp "$G" --fingerprint) >"$tmp/out" 2>&1
is "path: a relative TMPDIR works" "$(cat "$tmp/out")" "$f1"
mkdir -p intmp; TMPDIR="$PWD/intmp" "$G" --fingerprint >"$tmp/out" 2>&1
says "path: a TMPDIR inside the repo is refused" "TMPDIR is inside the repository"
is "path: and left empty" "$(ls intmp)" ""

# 10. Git that fails is not "no git".
newrepo du
GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/nohome" refuses "git: dubious ownership is refused" "git can't use the repository here" "$B" start g --condition c
(cd .git && refuses "git: a run inside .git is refused" "git can't use the repository here" "$B" start g --condition c; echo "$fails" > "$tmp/fails"); fails=$(cat "$tmp/fails")
[ ! -e .git/.bottega ] && [ ! -e .bottega ] && pass "git: and writes nothing" || fail "git: and writes nothing"
mkdir "$tmp/brokengit" && cd "$tmp/brokengit" && echo "gitdir: /nonexistent" > .git && mkdir in && cd in
refuses "git: a broken .git file above is refused" "git can't use the repository here" "$B" start g --condition c
gaterepo hk; mkdir -p sub; cd sub
GIT_DIR=../.git "$G" --root >"$tmp/out" 2>&1
is "git: GIT_DIR alone, from a subfolder, finds the repo root" "$(cat "$tmp/out")" "$(cd .. && pwd -P)"
GIT_DIR=../.git "$B" status >"$tmp/out" 2>&1; says "git: and its run" "run: goal"
mkdir "$tmp/elsewhere"; cd "$tmp/elsewhere"
GIT_DIR="$tmp/hk/.git" refuses "git: GIT_DIR alone, from elsewhere, is refused" "GIT_DIR is set without GIT_WORK_TREE" "$B" status
cd "$tmp/hk"; f1=$(fp)
is "git: a hook's GIT_INDEX_FILE doesn't matter" "$(GIT_DIR=.git GIT_INDEX_FILE="$tmp/none" "$G" --fingerprint)" "$f1"

# 11. Scope.
newrepo s11; "$B" start goal --condition works >/dev/null
bad8=$(printf 'bad\377.txt'); : > "a\"b"; ( : > "$bad8" ) 2>/dev/null
is "scope: a quoted name is listed" "$(changed | tr '|' '\n' | grep -c '^a"b$')" 1
if [ -e "$bad8" ]; then
	is "scope: an invalid UTF-8 name is listed" "$(changed | LC_ALL=C tr '|' '\n' | LC_ALL=C grep -acF "$bad8")" 1
	expect "scope: and --expect covers it" 1 sh -c '"$1" verify --check true --proof c1=PASS e --expect "a\"b" --expect "$2" | grep -q outside' sh "$B" "$bad8"
	git_q add -A; git_q commit -qm odd
	is "scope: both are listed once committed" "$(changed | LC_ALL=C tr '|' '\n' | LC_ALL=C grep -c .)" 2
	LC_ALL=C.UTF-8 "$B" status >"$tmp/out" 2>&1; is "scope: no locale warnings" "$(grep -aci multibyte "$tmp/out")" 0; is "scope: in a UTF-8 locale too" "$(LC_ALL=C grep -acF "  - $bad8" "$tmp/out")" 1
fi
newrepo s11u; "$B" start goal --condition works >/dev/null; echo x > "$(printf '\303\274')"
LC_ALL=C.UTF-8 "$B" verify --check true --expect '[!a][!a]' >"$tmp/out" 2>&1; no_says "scope: globs match bytes in every locale" "outside --expect"
gaterepo s11b; sed 's/^head.*/head	1111111111111111111111111111111111111111/' .bottega/run-start.tsv > "$tmp/snap" && cp "$tmp/snap" .bottega/run-start.tsv
refuses "scope: a missing start commit is incomplete" "start commit is gone" "$B" status
newrepo s11c; addsub subm; git config submodule.subm.ignore all; printf '[submodule "subm"]\n\tpath = subm\n\turl = ./subm\n\tignore = all\n' > .gitmodules; git_q add .gitmodules; git_q commit -qm m
git config diff.ignoreSubmodules all; echo d1 > subm/s; "$B" start goal --condition works >/dev/null
is "scope: an already dirty submodule doesn't count" "$(changed)" ""
echo d2 > subm/s
is "scope: one that changes further does" "$(changed)" "subm|"
expect "scope: --expect subm/ covers it" 1 sh -c '"$1" verify --check true --proof c1=PASS e --expect subm/ | grep -q outside' sh "$B"
(cd subm && git_q commit -qam d2); git_q -c diff.ignoreSubmodules=none commit -qm bump --no-verify -- subm 2>/dev/null || { git_q update-index --cacheinfo "160000,$(git -C subm rev-parse HEAD),subm"; git_q commit -qm bump; }
is "scope: a committed submodule bump counts" "$(changed)" "subm|"
newrepo s11d; echo mine >> user.txt; "$B" start goal --condition works >/dev/null; chmod +x user.txt
is "scope: a mode change on an already dirty file counts" "$(changed)" "user.txt|"
newrepo s11e; seq 1 50 > a; git_q commit -qam long; git config status.renames copies; "$B" start goal --condition works >/dev/null; git mv a b
is "scope: a staged rename lists both names" "$(changed)" "a|b|"
git_q commit -qm mv; git config diff.renames copies; is "scope: so does a committed one" "$(changed)" "a|b|"
newrepo s11f; "$B" start goal --condition works >/dev/null
nlname=$(printf 'new\nline'); echo x > "$nlname"; crname=$(printf 'cr\r'); echo x > "$crname"; echo x > "$(printf 'tab\tname')"; echo x > "100%0A"
is "scope: names with line breaks, tabs and % stay one line each" "$("$B" status | grep -c '^  - ')" 8
f1=$(changed); echo y > "$nlname"; git_q add -A; git_q commit -qm odd; is "scope: and are the same once committed" "$(changed)" "$f1"
newrepo s11g; nlname=$(printf 'new\nline'); echo 1 > "$nlname"; "$B" start goal --condition works >/dev/null
is "scope: an already dirty odd name doesn't count" "$(changed)" ""
echo 2 > "$nlname"; is "scope: until it changes" "$(changed)" "new%0Aline|"
git config core.autocrlf true; printf 'l\r\n' > crlf; expect "scope: line-ending settings don't break the listing" 2 "$B" status
says "scope: the file is listed" "  - crlf"
newrepo big; mkdir many; i=0; while [ $i -lt 3000 ]; do echo $i > many/f$i; i=$((i + 1)); done
start_s=$(date +%s); "$B" start goal --condition works >/dev/null; "$B" status >"$tmp/out" 2>&1; took=$(($(date +%s) - start_s))
# 15s leaves room for slow CI runners; a per-file git call would take minutes.
[ "$took" -le 15 ] && pass "scope: start and status with 3,000 dirty files take at most 15s" || fail "scope: start and status with 3,000 dirty files take at most 15s (took ${took}s)"

# 12-14. Messages, and nothing written by a read.
gaterepo m12; git init -q inner
refuses "fingerprint: a nested repo without commits is named" "inner/" "$B" status
grep -q '^next: remove, commit or gitignore inner/' "$tmp/out" && pass "fingerprint: and says what to do" || fail "fingerprint: and says what to do"
rm -rf inner
if [ "$(id -u)" -ne 0 ]; then
	echo x > locked; chmod 0 locked
	refuses "fingerprint: an unreadable file is named" "next: remove, commit or gitignore locked" "$B" status
	rm -f locked
fi
touch -t 200001010000 a; sum=$(cksum .git/index); ls -la .git > "$tmp/ls1"; "$B" status >/dev/null; fp >/dev/null; ls -la .git > "$tmp/ls2"
is "status: leaves .git/index alone" "$(cksum .git/index)" "$sum"
cmp -s "$tmp/ls1" "$tmp/ls2" && pass "status: and the rest of .git" || fail "status: and the rest of .git"
newrepo m14; git config core.splitIndex true; git config core.untrackedCache true; git update-index --split-index --untracked-cache 2>/dev/null; echo n > n; find . -type f | sort | xargs cksum > "$tmp/ls1"; fp >/dev/null; "$B" status >/dev/null 2>&1
find . -type f | sort | xargs cksum > "$tmp/ls2"
cmp -s "$tmp/ls1" "$tmp/ls2" && pass "status and fingerprint: write nothing at all" || fail "status and fingerprint: write nothing at all"

# 15. bottega log stays out of the gate's files.
gaterepo lg; before=$(ledger); ln -s .bottega/proofs.tsv link.tsv; ln -s link.tsv link2.tsv; ln -s .bottega dirlink; ln .bottega/proofs.tsv hard.tsv
for p in .bottega/proofs.tsv ./.bottega/proofs.tsv .//.bottega/proofs.tsv .bottega//proofs.tsv .bottega/./proofs.tsv .bottega/../.bottega/proofs.tsv .bottega/PROOFS.TSV link.tsv ./link2.tsv "$PWD/link.tsv" dirlink/proofs.tsv hard.tsv .bottega/run-start.tsv .bottega/approved.tsv; do
	refuses "log: refuses $p" "is written by bottega verify and bottega review" "$B" log "$p" check x y z PASS
done
is "log: the ledger is untouched" "$(ledger)" "$before"
rm -f link.tsv link2.tsv; newrepo lg2; ln -s .bottega/proofs.tsv dangling
refuses "log: refuses a dangling link to it" "is written by" "$B" log dangling check x y z PASS
mkdir sub; cd sub; "$B" log ./.bottega/d.tsv p d w e r
[ -f ../.bottega/d.tsv ] && [ ! -e .bottega ] && pass "log: ./.bottega/ anchors at the root too" || fail "log: ./.bottega/ anchors at the root too"
refuses "log: needs all six values" "log takes 6 values, got 2" "$B" log x y

# 16. Help before anything else, and a next: line on every usage error.
newrepo he
for a in "pr watch" "pr watch 7" "pr merge 7" "start g" "verify --check" "verify --check false" "review PASS" "abandon" "abandon --reset" "ship --draft" "worktree" "worktree audit" "status" "log"; do
	for h in --help -h; do
		# shellcheck disable=SC2086
		PATH="/nonexistent-gh:$PATH" BOTTEGA_PR_INTERVAL=0 limited 10 "$B" $a $h >"$tmp/out" 2>&1
		[ $? -eq 0 ] && grep -q "^bottega ${a%% *}" "$tmp/out" && pass "help: bottega $a $h" || fail "help: bottega $a $h"
	done
done
[ ! -e .bottega ] && pass "help: writes nothing" || fail "help: writes nothing"
for o in "ship --draft" "ship --ready" "ship --title" "ship --body" "pr --timeout" "pr --once" "log <logfile>"; do
	"$B" "${o%% *}" --help >"$tmp/out"; says "help: ${o%% *} lists ${o#* }" "${o#* }"
	[ "$o" = "log <logfile>" ] || no_says "help: ${o%% *} is its own text" "bottega verify ["
done
refuses "usage: no command" "name a command" "$B"
refuses "usage: unknown command" "unknown command: bogus" "$B" bogus
refuses "usage: ship without a mode" "needs --draft|--ready and --title" "$B" ship
refuses "usage: ship --title without a value" "--title needs a value" "$B" ship --title
refuses "usage: ship --body without a value" "--body needs a value" "$B" ship --body
refuses "usage: unknown ship option" "unknown ship option" "$B" ship --force
refuses "usage: pr without a PR" "pr needs a PR number" "$B" pr watch
refuses "usage: pr with an option for a PR" "pr needs a PR number" "$B" pr merge --admin
refuses "usage: unknown pr command" "pr takes watch or merge" "$B" pr close 7
refuses "usage: pr watch --timeout without a value" "--timeout needs seconds" "$B" pr watch 7 --timeout
refuses "usage: pr watch --timeout needs a number" "needs whole seconds" limited 10 "$B" pr watch 7 --timeout soon
refuses "usage: unknown pr watch option" "unknown pr watch option" "$B" pr watch 7 --fast
refuses "usage: worktree without audit" "worktree takes audit" "$B" worktree
refuses "usage: unknown worktree option" "unknown option" "$B" worktree audit --bogus
refuses "usage: status takes nothing" "status takes no arguments" "$B" status x
refuses "usage: abandon takes one reason" "quote the reason" "$B" abandon two words
mkdir -p "$tmp/in st'all" && cp -R "$maestro" "$tmp/in st'all/scripts"
"$tmp/in st'all/scripts/bottega" status >"$tmp/out" 2>&1
next=$(sed -n 's/^next: \(.*\) start .*/\1/p' "$tmp/out"); eval "set -- $next"
is "usage: the printed path is quoted" "${1:-}" "$(cd "$tmp/in st'all/scripts" && pwd -P)/bottega"
"$tmp/in st'all/scripts/bottega" ship >"$tmp/out" 2>&1
next=$(sed -n 's/^next: \(.*\) ship --help/\1/p' "$tmp/out"); eval "set -- $next"
is "usage: also by the CLI" "${1:-}" "$(cd "$tmp/in st'all/scripts" && pwd -P)/bottega"

# 17. Ship.
ghbin="$tmp/ghstub" && mkdir -p "$ghbin" && cat > "$ghbin/gh" <<'GH'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
"pr view") printf '%s\n' "$FAKE_VIEW" ;;
esac
GH
chmod +x "$ghbin/gh"
shipx() { PATH="$ghbin:$PATH" FAKE_LOG="$tmp/ship.log" "$B" ship "$@" --title t --body b; }
: > "$tmp/ship.log"
git init -q --bare "$tmp/ship.git"
gaterepo sh2; git_q remote add origin "$tmp/ship.git"; git_q checkout -q -b feat; git_q commit -qam change; ok_review >/dev/null
ok_verify >/dev/null; "$B" review FAIL r found >/dev/null
expect "ship: ESCALATE is refused" 1 shipx --draft
says "ship: shows the verdict" "gate-check: ESCALATE"
says "ship: and refuses" "final gate not passed"
"$B" abandon x >/dev/null; expect "ship: an abandoned run is refused" 1 shipx --draft
is "ship: refusals never reach gh" "$(cat "$tmp/ship.log")" ""
newrepo sh3; "$B" start goal --condition works >/dev/null; git_q remote add origin "$tmp/ship.git"; git_q push -q -f "$tmp/ship.git" HEAD:main; git --git-dir="$tmp/ship.git" symbolic-ref HEAD refs/heads/main; git_q checkout -q -b feat; echo 2 > a; git_q commit -qam change; ok_review >/dev/null; ok_verify >/dev/null
expect "ship: an approved run ships" 0 shipx --draft
is "ship: as a draft" "$(grep -c 'pr create --draft --title t --body b' "$tmp/ship.log")" 1
onedoor() { # <name> <path>
	newrepo sh4; git_q checkout -q -b feat; mkdir -p "$(dirname "$2")"; echo x > "$2"; git_q add -A; git_q commit -qm c
	expect "ship: $1 blocks --ready" 1 shipx --ready; says "ship: $1 is named" "one-way-door files changed"
}
onedoor "a non-ASCII one-way-door path" "$(printf 'auth/\303\274.py')"
onedoor "a quoted one-way-door path" 'billing/a"b.py'
onedoor "a one-way-door path ending in .tf" "$(printf '\303\274.tf')"
newrepo sh5; git_q checkout -q -b feat; { echo "DROP TABLE users;"; seq 1 60000; } > "$(printf '\303\274.SQL')"; git_q add -A; git_q commit -qm c
expect "ship: destructive SQL in an odd, large file blocks --ready" 1 shipx --ready; says "ship: it is named" "one-way-door files changed"
newrepo sh6; mkdir auth; echo x > auth/x; git_q add -A; git_q commit -qm x; git_q checkout -q -b feat; git_q mv auth/x moved; git_q commit -qm mv; git config diff.renames true
expect "ship: moving a file out of a one-way-door path blocks --ready" 1 shipx --ready; says "ship: the old path is named" "auth/x"
newrepo sh7; git_q branch -m work; git_q checkout -q -b feat
expect "ship: --ready with no base is refused" 1 shipx --ready; says "ship: no base is named" "cannot determine base branch"
newrepo sh8; git_q checkout -q --orphan feat; git_q commit -qm root
expect "ship: --ready with no common commit is refused" 1 shipx --ready; says "ship: no common commit is named" "cannot diff against main"

# 19. Patterns that match everything, and commands that can't run.
gaterepo e19
for p in '[!x]*' '*[!x]' '?*' '[!x]*[!y]' '[A-Za-z]*' './' '*.*/*' '**/?*' '[!/]*'; do
	case "$p" in '*.*/*') continue ;; esac
	refuses "expect: '$p' is too broad" "is too broad" "$B" verify --expect "$p"
done
for p in 'src/*' '*.py' '[a-c]*.md' 'x*'; do "$B" verify --expect "$p" >"$tmp/out" 2>&1; no_says "expect: '$p' is fine" "too broad"; done
for p in "$(printf 'a\tb')" "$(printf 'a\nb')" "$(printf 'a\rb')"; do refuses "expect: a tab or line break is refused" "rename the file" "$B" verify --expect "$p"; done
for f in '*' "$(printf 't\tb')" "$(printf 'n\nl')" "$(printf 'c\rr')" '[!x]*' ' '; do
	gaterepo e19b; echo x > "$f"; "$B" status >"$tmp/out" 2>&1
	says "expect: $(printf %q "$f") gets a rename hint" "next: rename $(LC_ALL=C; printf '%q' "$f")"
	grep '^next: .*verify' "$tmp/out" | grep -q -- '--expect.*--expect' && fail "expect: and is left out of the next command" || pass "expect: and is left out of the next command"
done
gaterepo e19c; for f in 'sp ace' 'a[1]' "it's" '$x' "$(printf '\303\274')" '-d' "'-q" 'back\s'; do echo x > "$f"; done
next=$("$B" status | sed -n 's/^next: \(.*bottega verify.*\)/\1/p' | sed 's/<[^>]*>/true/g'); eval "$next" >"$tmp/out" 2>&1
no_says "expect: the printed command covers every stray file" "outside --expect"
for w in .gitignore info/exclude core.fileMode=false line-ending core.trustctime=false; do
	sed -n '1,/^set -u/p' "$G" | grep -qF "$w" && pass "header: says $w hides changes" || fail "header: says $w hides changes"
done

# 20. Refusals nothing else pinned.
newrepo n20
refuses "abandoned run: verify needs a run" "no open run" "$B" verify --check true
refuses "abandoned run: abandon needs a run" "no open run" "$B" abandon x
refuses "abandoned run: --reset needs a run" "there is no run to reset" "$B" abandon --reset "user: x"
for how in "abandon x" "abandon --reset user:x"; do
	gaterepo n20
	# shellcheck disable=SC2086
	"$B" $how >/dev/null
	before=$(ledger)
	for c in "verify --check true" "review PASS r f" "status" "abandon again"; do
		# shellcheck disable=SC2086
		refuses "after $how: $c is refused" "the last run was abandoned" "$B" $c
	done
	is "after $how: nothing is written" "$(ledger)" "$before"
done
gaterepo n20; before=$(ledger)
refuses "blank: reviewer" "needs the reviewer and the findings" "$B" review PASS " " f
refuses "blank: findings" "needs the reviewer and the findings" "$B" review PASS r " "
refuses "review: an extra argument" "unexpected review arguments" "$B" review PASS r f extra
refuses "review: --tree without a tree" "unexpected review arguments" "$B" review PASS r f --tree
refuses "review: an argument after --tree" "unexpected review arguments" "$B" review PASS r f --tree "$(fp)" extra
refuses "review: an unknown option" "unexpected review arguments" "$B" review PASS r f --trees "$(fp)"
refuses "review: a stale --tree" "the tree changed while it was reviewed" "$B" review PASS r f --tree 123
refuses "blank: condition" "needs the condition text" "$B" verify --condition " "
refuses "blank: expect" "needs a path or glob" "$B" verify --expect " "
refuses "blank: check" "--check needs a command" "$B" verify --check " "
refuses "blank: drop reason" "needs the command and a reason" "$B" verify --drop-check true " "
refuses "blank: dropped command" "needs the command and a reason" "$B" verify --drop-check " " why
refuses "blank: abandon reason" "abandon needs a reason" "$B" abandon " "
refuses "blank: start condition" "needs the condition text" "$B" start g --condition " "
refuses "a missing value: --risk" "--risk needs" "$B" verify --risk
is "refusals write nothing" "$(ledger)" "$before"
expect "review: the current --tree is accepted" 0 "$B" review PASS r f --tree "$(fp)"
"$logsh" .bottega/proofs.tsv proof works c1 "no words" WAIVED
refuses "waiver: one without the user's words is rechecked" "c1 is WAIVED without the user's words" "$B" status
gaterepo n20; ok_review >/dev/null
"$B" verify --expect a --proof c1=PASS e --check "echo run >> '$tmp/rr.log'; false" >/dev/null 2>&1; "$B" verify >/dev/null 2>&1
is "check: a failed one reruns on the same tree" "$(grep -c run "$tmp/rr.log")" 2
"$B" status >/dev/null 2>&1; is "check: status reruns nothing" "$(grep -c run "$tmp/rr.log")" 2
"$G" >/dev/null 2>&1; is "check: the ship gate reruns nothing" "$(grep -c run "$tmp/rr.log")" 2
mergex() { # <name> <view> <why>
	: > "$tmp/gh.log"
	PATH="$ghbin:$PATH" FAKE_LOG="$tmp/gh.log" FAKE_VIEW="$2" expect "pr merge: refuses $1" 1 "$B" pr merge 7
	says "pr merge: says why ($1)" "not merging PR 7: $3"
	grep -q "pr merge" "$tmp/gh.log" && fail "pr merge: nothing merged ($1)" || pass "pr merge: nothing merged ($1)"
}
mergex "requested changes" "green CLEAN CHANGES_REQUESTED false" "a reviewer requested changes"
mergex "red checks" "red CLEAN APPROVED false" "checks are red"
mergex "pending checks" "pending CLEAN APPROVED false" "checks are pending"
mergex "a BLOCKED PR" "green BLOCKED NONE false" "branch protection blocks it"
mergex "an unknown merge state" "green UNKNOWN NONE false" "merge state is UNKNOWN"
mergex "an unexpected merge state" "green UNSTABLE NONE false" "merge state is UNSTABLE"
mergex "a draft" "green CLEAN NONE true" "it is a draft"

# 24. Hidden deletions.
for flag in assume-unchanged skip-worktree; do
	newrepo hd; git update-index --"$flag" user.txt; "$B" start goal --condition works >/dev/null
	f1=$(fp); mv user.txt "$tmp/gone.txt"
	[ "$f1" != "$(fp)" ] && pass "fingerprint: sees a deleted $flag file" || fail "fingerprint: sees a deleted $flag file"
	is "scope: lists a deleted $flag file" "$(changed)" "user.txt|"
done
newrepo hd2; mkdir in out; echo i > in/f; echo o > out/f; git_q add -A; git_q commit -qm two
git sparse-checkout set --cone in >/dev/null 2>&1 || git sparse-checkout set in >/dev/null 2>&1
git update-index --assume-unchanged in/f; "$B" start goal --condition works >/dev/null; mv in/f "$tmp/gone.txt"
is "sparse: a deleted assume-unchanged file is the only change" "$(changed)" "in/f|"

# 25. Ship pushes only what was approved.
ship_sh="$tmp/ship25.git"; git init -q --bare "$ship_sh"; git --git-dir="$ship_sh" symbolic-ref HEAD refs/heads/main
shiprepo() { newrepo "$1"; git_q remote add origin "$ship_sh"; git_q push -q -f "$ship_sh" HEAD:main; git_q checkout -q -b "$1"; }
gated() { "$B" review PASS r none >/dev/null; "$B" verify --check true --proof c1=PASS e "$@" >/dev/null 2>&1; }
pushed() { git --git-dir="$ship_sh" show "refs/heads/$1:$2" 2>/dev/null; }
shiprepo wip; echo todo > todo.txt; echo mine >> user.txt; mine=$(cat user.txt); "$B" start goal --condition works >/dev/null
echo 2 > a; git_q commit -qm change -- a; gated --expect a
expect "ship: the user's own untouched edits don't block" 0 shipx --draft
is "ship: the change is pushed" "$(pushed wip a)" 2
is "ship: the user's edit is not" "$(pushed wip user.txt)" u
is "ship: the user's edit stays in the tree" "$(cat user.txt)" "$mine"
is "ship: so does their untracked file" "$(cat todo.txt)" todo
shiprepo lost; git_q update-ref refs/remotes/origin/main HEAD; echo l > lib; git_q add lib; git_q commit -qm lib; echo w > lib
"$B" start goal --condition works >/dev/null; echo 2 > a; git_q reset -q --soft origin/main; git_q commit -qm a -- a; gated --expect a
expect "ship: a commit missing a file the checks used is refused" 1 shipx --draft; says "ship: and the file is listed" "  - lib"
is "ship: and it is not pushed" "$(pushed lost a)" ""
shiprepo trunk0; remote2="$tmp/trunk.git"; git init -q --bare "$remote2"; git --git-dir="$remote2" symbolic-ref HEAD refs/heads/trunk
git_q remote set-url origin "$remote2"; git_q branch -m trunk; git_q push -q "$remote2" trunk
"$B" start goal --condition works >/dev/null; echo 2 > a; git_q commit -qam change; gated --expect a
expect "ship: the remote's default branch is refused without origin/HEAD" 1 shipx --draft; says "ship: and it is named" "create a feature branch before shipping (currently on 'trunk')"
is "ship: the default branch didn't move" "$(git --git-dir="$remote2" show trunk:a)" 1
git_q checkout -q -b feat; expect "ship: a feature branch beside it ships" 0 shipx --draft
fd="$tmp/featdef.git"; git init -q --bare "$fd"; git --git-dir="$fd" symbolic-ref HEAD refs/heads/feat; git_q push -q "$fd" feat
git_q remote set-url --add --push origin "$remote2"; git_q remote set-url --add --push origin "$fd"
expect "ship: a second push URL whose default branch is this one is refused" 1 shipx --draft; says "ship: and it says so" "create a feature branch before shipping (currently on 'feat')"
git config --unset-all remote.origin.pushurl
git init -q --bare "$tmp/emptyr.git"; git_q remote set-url origin "$tmp/emptyr.git"
expect "ship: an unknown default branch is refused" 1 shipx --draft; says "ship: and it says so" "can't tell the remote's default branch"
git_q remote set-url origin "$tmp/nosuch.git"; expect "ship: an unreachable remote is refused" 1 shipx --draft; says "ship: the same way" "can't tell the remote's default branch"
shiprepo lit; mkdir s; git_q update-ref refs/remotes/origin/main HEAD; echo 'DROP TABLE x;' > s/q.sql; git_q add s; git_q commit -qm q
for v in GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS; do
	export "$v=1"; expect "ship: $v doesn't hide a one-way door" 1 shipx --ready; unset "$v"; says "ship: under $v it is listed" "  - s/q.sql"
done
unshipped() { # <name> <path listed>
	expect "ship: $1 is refused" 1 shipx --draft
	says "ship: $1 is listed" "  - $2"; says "ship: $1: says commit it" "commit the run's changes"
}
shiprepo us1; git config status.showUntrackedFiles no; "$B" start goal --condition works >/dev/null; echo 2 > a; echo n > new; git_q commit -qam change; gated --expect a --expect new
unshipped "an untracked file git status hides" new
shiprepo us2; git update-index --assume-unchanged user.txt; "$B" start goal --condition works >/dev/null; echo fix >> user.txt; echo 2 > a; git_q commit -qm change -- a; gated --expect a --expect user.txt
unshipped "an assume-unchanged edit" user.txt
shiprepo us3; addsub subm; printf '[submodule "subm"]\n\tpath = subm\n\turl = ./subm\n\tignore = all\n' > .gitmodules; git_q add -A; git_q commit -qm m
"$B" start goal --condition works >/dev/null; echo 2 > a; git_q commit -qm change -- a; echo fix > subm/s; gated --expect a --expect subm
unshipped "an edit inside a submodule" subm
shiprepo us4; echo wip >> user.txt; "$B" start goal --condition works >/dev/null; echo more >> user.txt; echo 2 > a; git_q commit -qm change -- a; gated --expect a --expect user.txt
unshipped "a further edit to an already dirty file" user.txt
shiprepo us5; echo wip > user.txt; "$B" start goal --condition works >/dev/null; echo untested > user.txt; echo 2 > a; git_q commit -qam change; echo wip > user.txt; gated --expect a --expect user.txt
unshipped "a commit that differs from the tree approved" user.txt
shiprepo us6; "$B" start goal --condition works >/dev/null; git rm -q --cached user.txt; git_q commit -qm gone; gated --expect user.txt
unshipped "a file committed as deleted but kept" user.txt
newrepo dw; echo mine >> user.txt; "$B" start goal --condition works >/dev/null; git_q checkout -q user.txt; echo 2 > a; git_q commit -qam a
"$B" review PASS r none >/dev/null; expect "scope: a run that discards the user's edit is out of scope" 2 "$B" verify --check true --proof c1=PASS e --expect a

# 26. Ship and the default branch.
shiprepo db; git_q branch -m develop; git update-ref refs/remotes/origin/develop HEAD; git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
expect "ship: refuses origin/HEAD's branch" 1 shipx --draft; says "ship: names origin/HEAD's branch" "create a feature branch before shipping (currently on 'develop')"
for name in main master; do
	newrepo db2; git_q branch -M "$name"; git_q tag -f main; git_q tag -f master
	expect "ship: refuses $name beside a tag of that name" 1 shipx --draft; says "ship: says so for $name" "(currently on '$name')"
done
newrepo db2; git_q checkout -q --detach; expect "ship: refuses a detached HEAD" 1 shipx --draft; says "ship: says detached" "(currently on 'detached')"
shiprepo db3; mkdir auth; echo x > auth/x; git_q add -A; git_q commit -qm x; git_q tag main; git_q tag origin/main; git_q tag db3
expect "ship: a tag named main doesn't replace the base" 1 shipx --ready; says "ship: the one-way door is still seen" "auth/x"
shiprepo db4; "$B" start goal --condition works >/dev/null; echo 2 > a; git_q commit -qam change; git_q tag db4; gated --expect a
expect "ship: a tag named like the branch doesn't stop the push" 0 shipx --draft
is "ship: and the branch is pushed" "$(pushed db4 a)" 2

# 27. One-way doors.
onedoor "a migrate folder" db/migrate/001_x.rb
onedoor "authz" packages/authz/x.ts
onedoor "a word after a dot" src/user.schema.ts
sqldoor() { # <name> <sql>
	newrepo sq; git_q checkout -q -b feat; echo "$2" > q.sql; git_q add -A; git_q commit -qm c
	expect "ship: $1 blocks --ready" 1 shipx --ready; says "ship: $1 is named" "one-way-door files changed"
}
sqldoor "TRUNCATE without TABLE" "TRUNCATE users;"
sqldoor "DROP VIEW" "drop view v;"
sqldoor "DROP MATERIALIZED VIEW" "DROP MATERIALIZED VIEW v;"
newrepo sq; echo '*.sql -diff' > .gitattributes; git_q add -A; git_q commit -qm attr; git_q checkout -q -b feat; echo 'DROP TABLE x;' > q.sql; git_q add -A; git_q commit -qm c
expect "ship: SQL marked -diff blocks --ready" 1 shipx --ready; says "ship: SQL marked -diff is named" "one-way-door files changed"
newrepo sq; git_q checkout -q -b feat; mkdir emigrated; echo 'SELECT TRUNCATE(1.5, 1);' > emigrated/authors.sql; git_q add -A; git_q commit -qm c
expect "ship: lookalikes are still gated" 1 shipx --ready; no_says "ship: lookalikes are not one-way doors" "one-way-door"

# 28. Scope of a run that starts after an approval.
approved af; git_q checkout -q -b feat; git_q commit -qam change; git_q checkout -q main; echo new >> user.txt
expect "approval: start on main after committing on a branch" 0 "$B" start next --condition c
is "approval: only the new edit is in scope" "$(changed)" "user.txt|"
approved af2; git_q stash -q; echo new >> user.txt; "$B" start next --condition c >/dev/null
is "approval: a stashed approved edit is not a change" "$(changed)" "user.txt|"
approved af3; git_q commit -qam change; git_q revert --no-edit HEAD >/dev/null; echo new >> user.txt; "$B" start next --condition c >/dev/null
is "approval: a reverted approved commit is not a change" "$(changed)" "user.txt|"
gaterepo af4; echo n > new; ok_review >/dev/null; "$B" verify --check true --proof c1=PASS e --expect a --expect new >/dev/null; git_q checkout -q -b feat; git_q add -A; git_q commit -qm c; git_q checkout -q main; echo x >> user.txt; "$B" start next --condition c >/dev/null
is "approval: nor is an approved new file left on a branch" "$(changed)" "user.txt|"
approved af5; git_q commit -qam change; echo more >> a; "$B" start next --condition c >/dev/null
is "approval: a further edit to a committed file is in scope" "$(changed)" "a|"
approved af6; echo new >> user.txt; "$B" start next --condition c >/dev/null
is "approval: an approved edit still there is not a change" "$(changed)" "user.txt|"
approved af6; echo 3 > a; echo new >> user.txt; "$B" start next --condition c >/dev/null
is "approval: one edited again is" "$(changed)" "a|user.txt|"
approved af6; old=$(git rev-parse HEAD); git_q commit -q --amend --allow-empty -m z; git reflog expire --expire=now --all; git gc -q --prune=now; echo 3 > a
git cat-file -e "$old" 2>/dev/null && fail "approval: the test lost the approval's commit" || pass "approval: the test lost the approval's commit"
expect "approval: a lost commit doesn't stop the next run" 0 "$B" start next --condition c

# 29. Upstream content.
uprepo() { # <name> [default branch]
	newrepo "$1"; git branch -m "${2:-main}"; git init -q --bare -b "${2:-main}" "$tmp/$1.git"
	git remote add origin "$tmp/$1.git"; git push -q -u origin "${2:-main}" >/dev/null; git remote set-head origin "${2:-main}"
	git clone -q "$tmp/$1.git" "$tmp/$1-other"
}
upstream_edits() { (cd "$tmp/$1-other" && echo up > up.txt && git_q rm -q user.txt && git_q mv a renamed && git_q add -A && git_q commit -qm up && git push -q); }
for how in merge rebase; do
	uprepo "up-$how"; git checkout -q -b feat; "$B" start goal --condition works >/dev/null; echo n > mine; git_q add -A; git_q commit -qm mine
	upstream_edits "up-$how"; git fetch -q
	if [ "$how" = merge ]; then git_q merge -q --no-edit origin/main; else git_q rebase -q origin/main; fi
	is "scope: git $how of the default branch adds nothing" "$(changed)" "mine|"
done
echo 3 >> renamed; echo w > w; git_q add w; git_q commit -qam own
is "scope: edits on top of it count" "$(changed)" "mine|renamed|w|"
git_q rm -q up.txt; git_q commit -qm del; echo more >> renamed
is "scope: an uncommitted edit counts; deleting what the run never had doesn't" "$(changed)" "mine|renamed|w|"
git_q commit -qam more; git_q mv renamed again; git_q commit -qm mv
is "scope: renaming what upstream added lists the new name" "$(changed)" "again|mine|w|"
uprepo up1; git checkout -q -b feat; "$B" start goal --condition works >/dev/null; git_q rm -q user.txt; git_q mv a b; git_q commit -qm del
is "scope: committed deletions and renames count" "$(changed)" "a|b|user.txt|"
uprepo up2 trunk; git checkout -q -b feat; "$B" start goal --condition works >/dev/null; upstream_edits up2; git fetch -q; git update-ref refs/remotes/origin/main HEAD; git_q merge -q --no-edit origin/trunk
is "scope: the default branch is origin/HEAD, whatever its name" "$(changed)" ""
uprepo up3 master; git checkout -q -b feat; "$B" start goal --condition works >/dev/null; upstream_edits up3; git fetch -q; git_q merge -q --no-edit origin/master; git symbolic-ref -d refs/remotes/origin/HEAD
is "scope: without origin/HEAD it is origin/master" "$(changed)" ""
git update-ref -d refs/remotes/origin/master; is "scope: with neither, every commit counts" "$(changed)" "a|renamed|up.txt|user.txt|"
uprepo up4; "$B" start goal --condition works >/dev/null; "$B" abandon "changed mind" >/dev/null; upstream_edits up4; git pull -q
[ -f up.txt ] && pass "abandon: the test pulled" || fail "abandon: the test pulled"
expect "abandon: start after abandon and a pull" 0 "$B" start next --condition c
no_says "abandon: a pull is not a carried edit" "edits carry"
is "abandon: nor in scope" "$(changed)" ""
uprepo up5; "$B" start goal --condition works >/dev/null; echo 2 > a; git_q commit -qam mine; is "scope: an unpushed commit on the default branch counts" "$(changed)" "a|"
for t in "the merge base with origin's default branch" "other worktrees inside the root" "Assume-unchanged and skip-worktree files count"; do
	sed -n '1,/^set -u/p' "$G" | tr '\n' ' ' | sed 's/ # / /g' | grep -qF "$t" && pass "header: says $t" || fail "header: says $t"
done

# 30. Linked worktrees inside the root.
approved lw; f1=$(fp); git_q worktree add -q .claude/worktrees/x -b x; git_q worktree add -q 'odd [w]*' -b odd
is "worktree: a linked one inside the root doesn't change the fingerprint" "$(fp)" "$f1"
echo dirty > .claude/worktrees/x/a; (cd 'odd [w]*' && echo n > n && git_q add n && git_q commit -qm n)
is "worktree: nor do its edits and commits" "$(fp)" "$f1"
expect "worktree: the approval stands" 0 "$B" status
is "worktree: it is not in scope" "$(changed)" "a|"
for v in GIT_LITERAL_PATHSPECS GIT_ICASE_PATHSPECS GIT_NOGLOB_PATHSPECS; do is "worktree: also under $v" "$(env $v=1 "$G" --fingerprint)" "$f1"; done
git worktree add -q --orphan -b orph orph 2>/dev/null && is "worktree: one without commits is ignored too" "$(fp)" "$f1"
echo x > 'odd wide'; [ "$f1" != "$(fp)" ] && pass "worktree: its name is not a pattern" || fail "worktree: its name is not a pattern"; mv 'odd wide' "$tmp/wide-out"
git init -q inner; (cd inner && echo s > s && git_q add s && git_q commit -qm s)
[ "$f1" != "$(fp)" ] && pass "worktree: another nested repo still counts" || fail "worktree: another nested repo still counts"
mv inner "$tmp/inner-out"; git init -q "$tmp/lwo"; (cd "$tmp/lwo" && echo s > s && git_q add s && git_q commit -qm s && git_q worktree add -q "$tmp/lw/foreign" -b f)
[ "$f1" != "$(fp)" ] && pass "worktree: another repo's worktree still counts" || fail "worktree: another repo's worktree still counts"
mv foreign "$tmp/foreign-out"; mv .claude/worktrees/x "$tmp/x-out"; mkdir -p .claude/worktrees/x; echo hidden > .claude/worktrees/x/f
[ "$f1" != "$(fp)" ] && pass "worktree: plain files where a worktree was count" || fail "worktree: plain files where a worktree was count"
is "worktree: and are in scope" "$(changed)" ".claude/worktrees/x/f|a|"
git init -q .claude/worktrees/x; (cd .claude/worktrees/x && git_q add f && git_q commit -qm f)
is "worktree: so does another repo there" "$(changed)" ".claude/worktrees/x|a|"
newrepo lw2; echo .claude/ > .gitignore; mkdir src; echo s > src/s; git_q add -A; git_q commit -qm s; "$B" start goal --condition works >/dev/null; f1=$(fp); git_q worktree add -q .claude/worktrees/x -b x
is "worktree: one that git ignores is fine" "$(fp)" "$f1"
mv src "$tmp/src-out"; git_q worktree add -q src -b y
changed | tr '|' '\n' | grep -q '^src' && pass "worktree: tracked files it replaced are in scope" || fail "worktree: tracked files it replaced are in scope"
[ "$f1" != "$(fp)" ] && pass "worktree: and change the fingerprint" || fail "worktree: and change the fingerprint"

# 31. Checks don't recurse through another repo.
newrepo ra; "$B" start goal --condition works >/dev/null; newrepo rb; "$B" start goal --condition works >/dev/null
echo "cd '$tmp/ra' && '$B' verify --check 'sh .bottega/to-b'" > .bottega/to-a
echo "echo x >> '$tmp/depth'; [ \$(wc -l < '$tmp/depth') -lt 4 ] && cd '$tmp/rb' && '$B' verify --check 'sh .bottega/to-a'" > "$tmp/ra/.bottega/to-b"
cd "$tmp/ra"; limited 60 "$B" verify --check "sh .bottega/to-b" >"$tmp/out" 2>&1
is "check: A to B to A stops at the second A" "$(grep -c x "$tmp/depth")" 1
grep -q "can't run bottega verify on its own repo" "$tmp/rb/.bottega/last-verify.log" && pass "check: and says so in B" || fail "check: and says so in B"
newrepo ra2; "$B" start goal --condition works >/dev/null
expect "check: verify in another repo, once, is fine" 2 limited 60 "$B" verify --check "cd '$tmp/rb' && echo 3 > a && '$B' abandon x && '$B' start g2 --condition c --expect a && '$B' review PASS r f && '$B' verify --check true --proof c1=PASS e"
says "check: and passes" "PASS  cd"

# 32. Output that is pasted.
gaterepo pa; "$B" verify --expect a >"$tmp/out" 2>&1
grep -q '^review the diff, then record PASS (or FAIL):$' "$tmp/out" && pass "paste: FAIL is outside the command" || fail "paste: FAIL is outside the command"
before=$(ledger); grep '^next: ' "$tmp/out" | sed 's/^next: //' > "$tmp/pasted"
is "paste: two next lines" "$(grep -c . "$tmp/pasted")" 2
while IFS= read -r line; do refuses "paste: refused unfilled (${line#*bottega })" "is a placeholder" bash -c "$line"; done < "$tmp/pasted"
is "paste: nothing is written" "$(ledger)" "$before"
sed 's/"<reviewer>"/me/; s/"<findings>"/none/; s/"<test or lint command>"/true/; s/"<evidence>"/ran/' "$tmp/pasted" > "$tmp/filled"
expect "paste: filled in, they approve" 0 sh "$tmp/filled"
ph() { refuses "placeholder: $*" "is a placeholder" "$B" "$@"; }
before=$(ledger)
ph verify --proof c1=PASS "<evidence>"; ph review PASS "<reviewer>" f; ph review PASS r "<findings>"; ph verify --check "<test or lint command>"; ph verify --condition "<condition>"
ph verify --proof c1=WAIVED "user: <their words>"; ph verify --drop-check true "<reason>"; ph abandon "<reason>"; ph abandon --reset "user: <their words>"; ph start "<goal>" --condition c; ph start g --condition "<acceptance condition>"
is "placeholder: nothing is written" "$(ledger)" "$before"
runs_abandon() { # <name>: the last output's abandon line works once filled in
	line=$(sed -n 's/^next: \(.* abandon "<reason>"\)$/\1/p' "$tmp/out")
	expect "$1: the abandon line runs" 0 sh -c "$(printf '%s' "${line:-false}" | sed 's/<reason>/rework/')"
	says "$1: and closes the run" "run abandoned"
}
gaterepo pa2; "$B" verify --proof c1=FAIL capped --check true >"$tmp/out" 2>&1
says "escalate: the user decides first" "the user decides first"; runs_abandon escalate
gaterepo pa3; refuses "open run: says ESCALATE needs the user" "after an ESCALATE, the user decides first" "$B" start next --condition c; runs_abandon "open run"
for f in "$(printf 'a\tb')" "$(printf 'n\nl')" "$(printf 'b\\\t[x')" '*' ' ' '?*' '.*'; do
	newrepo pa4; echo x > "$f"; git_q add -A; git_q commit -qm odd; "$B" start goal --condition works >/dev/null; mv -- "$f" "$tmp/gone.txt"
	"$B" status >"$tmp/out" 2>&1; no_says "expect: gone $(printf %q "$f") is not to be renamed" "next: rename"
	next=$(sed -n 's/^next: \(.*bottega verify.*\)/\1/p' "$tmp/out" | sed 's/<[^>]*>/true/g'); eval "$next" >"$tmp/out" 2>&1
	no_says "expect: the printed glob covers it" "outside --expect"; says "expect: it is listed" "files changed in this run"; no_says "expect: the glob is not too broad" "too broad"
done

# 34. bottega log.
newrepo l34; expect "log: -h as a cell writes the row" 0 "$B" log .bottega/d.tsv p -h --help -h PASS
is "log: with the cell" "$(awk -F'\t' 'NR == 2 { print $3 " " $5 }' .bottega/d.tsv 2>/dev/null)" "'-h '-h"
expect "log: -h first is help" 0 "$B" log -h; says "log: help names itself" "bottega log <logfile>"
refuses "log: -h later is not" "log takes 6 values, got 2" "$B" log x --help
ln -s l2 l1; ln -s l1 l2; limited 10 "$B" log l1 a b c d e >"$tmp/out" 2>&1
is "log: a symlink loop is an error" $? 2; says "log: and says so" "l1 is a loop of symlinks"
i=0; mkdir chain; echo > chain/end; ln -s end chain/l0; while [ $i -lt 20 ]; do ln -s l$i chain/l$((i + 1)); i=$((i + 1)); done
expect "log: a long chain of symlinks works" 0 "$B" log chain/l20 p d w e r

# 21-23. Text and lint.
newrepo sp1; expect "start: opens with several conditions and expects" 0 "$B" start goal --condition 'run `x` for $5' --condition "two
lines" --expect src/ --expect '*.md'
for l in '  c1  run `x` for $5' '  c2  two lines' '  expect  src/' '  expect  *.md'; do
	grep -qxF -- "$l" "$tmp/out" && pass "start: prints '$l'" || fail "start: prints '$l'"
done
newrepo sp2
refuses "placeholder: implement's condition" "is a placeholder" "$B" start g --condition "<c>"
refuses "placeholder: implement's path" "is a placeholder" "$B" start g --condition c --expect "<path>"
newrepo noticket; refuses "start: there is no --ticket" "start needs a goal first" "$B" start --ticket a
grep -qF '`<maestro dir>/scripts/bottega start "<goal>" --risk <normal|high>' "$root/skills/implement/SKILL.md" && pass "text: implement has a runnable start" || fail "text: implement has a runnable start"
for p in small-fix bug-fix feature refactoring; do
	grep '^1\. ' "$root/skills/maestro/playbooks/$p.md" | grep -qF '<maestro dir>/scripts/bottega start' && pass "text: $p step 1 has a runnable start" || fail "text: $p step 1 has a runnable start"
done
fg="$root/skills/maestro/playbooks/final-gate.md"
for t in "glob's \`*\` also matches \`/\`" "already dirty before the run and left alone don't count" "records a FAIL proof or a FAIL review and ends as ESCALATE" "commit inside any submodule" "run from the repo root"; do
	grep -qF "$t" "$fg" && pass "text: final-gate says: $t" || fail "text: final-gate says: $t"
done
[ "$(wc -w < "$fg")" -lt 650 ] && pass "text: final-gate is under 650 words" || fail "text: final-gate is under 650 words"
text() { # <file> <exact text>...
	local f="$root/$1" t; shift
	for t in "$@"; do if grep -qF -- "$t" "$f"; then pass "text: ${f#"$root"/} says: $t"; else fail "text: ${f#"$root"/} says: $t"; fi; done
}
gone() { # <file> <text that must not be there>...
	local f="$root/$1" t; shift
	for t in "$@"; do if grep -qF -- "$t" "$f"; then fail "text: ${f#"$root"/} no longer says: $t"; else pass "text: ${f#"$root"/} no longer says: $t"; fi; done
}
text skills/maestro/playbooks/final-gate.md 'close the run with `bottega abandon "<reason>"`'
text skills/ship/SKILL.md "review threads only. Open a run" "\`gh pr checkout <N>\`), open a run" "Stage every change of the run and nothing else"
gone skills/ship/SKILL.md "clean tree"
text skills/maestro/playbooks/session-pickup.md "Only then apply a saved"
text skills/tickets/SKILL.md "absolute ticket path in the main checkout"
gone skills/tickets/SKILL.md budget Budget 60k
text skills/implement/SKILL.md "one \`--condition\` per acceptance criterion" "count them" "Single-quote ticket text" "absolute paths there" "both in the main checkout"
gone skills/implement/SKILL.md "small direct task"
text skills/autopilot/SKILL.md "declare the parent's files with \`bottega verify --expect\` and re-review" "absolute path in the main checkout" "main checkout's \`.bottega/\` file"
text skills/review/SKILL.md 'Uncommitted work: `git diff HEAD` plus the untracked files'
text README.md "exit 2 means the run is incomplete" 'Exit 2: incomplete'
gone README.md "otherwise ESCALATE" "goes straight to \`/implement\`" "change that fits one session"
text docs/guide/01-setup.md "straight to the feature playbook"
gone docs/guide/01-setup.md "rule file"
text docs/guide/02-maestro.md "a clear change to its playbook"
text docs/guide/03-plan-and-tickets.md "absolute ticket path in your main checkout"
text docs/guide/09-recipes-and-pitfalls.md "absolute ticket path in your main checkout"
gone docs/guide/09-recipes-and-pitfalls.md budget
newrepo pz; pause=$(sed -n 's/.*`\(mkdir -p .bottega [^`]*\)`.*/\1/p' "$root/skills/maestro/playbooks/pause-safely.md"); eval "${pause:-false}" && echo x > .bottega/pause-1.patch
is "text: pause-safely's command makes .bottega/ ignore itself" "$(ls .bottega):$(git status --porcelain)" "pause-1.patch:"
echo keep > .bottega/.gitignore; eval "${pause:-false}"; is "text: and keeps an existing .gitignore" "$(cat .bottega/.gitignore)" keep
lintdir="$tmp/lint"; mkdir "$lintdir"
(cd "$root" && cp -R skills docs harnesses scripts README.md LICENSE plugin.json .claude-plugin .agents "$lintdir/")
if command -v python3 >/dev/null 2>&1; then
	expect "lint: the copy is clean" 0 python3 "$lintdir/scripts/lint-skills.py"
	lint() { # <name> <want exit> <file> <text to find in the output> <markdown to append, printf-style>
		cp "$lintdir/$3" "$tmp/lint.bak"; printf "\n$5\n" >> "$lintdir/$3"
		expect "lint: $1" "$2" python3 "$lintdir/scripts/lint-skills.py"
		[ -z "$4" ] || says "lint: $1 (message)" "$4"
		cp "$tmp/lint.bak" "$lintdir/$3"
	}
	D=docs/guide/02-maestro.md; b3='```'
	lint "unknown command, inline" 1 $D "'bottega frob' is not a command" 'Run `bottega frob` now.'
	lint "unknown command, double backticks" 1 $D "'bottega frob' is not a command" 'Run `` bottega frob `` now.'
	lint "unknown command, fenced" 1 $D "'bottega frob' is not a command" "${b3}bash\nbottega frob\n${b3}"
	lint "unknown command, indented tilde fence" 1 $D "'bottega frob' is not a command" "  ~~~sh\n  bottega frob\n  ~~~"
	lint "unknown option" 1 $D "'bottega verify' has no --bogus" 'Run `bottega verify --bogus x`.'
	lint "unknown bracketed option" 1 $D "'bottega verify' has no --bogus" 'Run `bottega verify [--bogus <x>]`.'
	lint "unknown option, continued line" 1 $D "'bottega verify' has no --bogus" "${b3}bash\nbottega verify --check \"a\" \\\\\\n  --bogus x\n${b3}"
	lint "unknown option behind a quoted line break" 1 $D "'bottega start' has no --bogus" "${b3}bash\nbottega start \"g\nh\" --bogus x\n${b3}"
	lint "unknown short option" 1 $D "'bottega verify' has no -x" 'Run `bottega verify -x`.'
	lint "any path prefix" 1 $D "'bottega frob' is not a command" 'Run `/opt/x/bottega frob`.'
	lint "placeholder path prefix" 1 $D "'bottega ship' has no --bogus" 'Run `<maestro dir>/scripts/bottega ship --bogus`.'
	lint "variable path prefix" 1 $D "'bottega frob' is not a command" 'Run `$HOME/b/bottega frob`.'
	lint "quoted path" 1 $D "'bottega frob' is not a command" 'Run `"<maestro dir>/scripts/bottega" frob`.'
	lint "after cd x &&" 1 $D "'bottega frob' is not a command" 'Run `cd x && bottega frob`.'
	lint "after cd x && in a fence" 1 $D "'bottega pr watch' has no --bogus" "${b3}sh\ncd x && ./bottega pr watch 7 --bogus\n${b3}"
	lint "after an assignment and a prompt" 1 $D "'bottega frob' is not a command" "${b3}console\n$ A=1 bottega frob\n${b3}"
	lint "unknown pr subcommand" 1 $D "'bottega pr close' is not a command" 'Run `bottega pr close 7`.'
	lint "one bad subcommand of two" 1 $D "'bottega pr close' is not a command" 'Run `bottega pr watch|close <pr>`.'
	lint "unknown worktree subcommand" 1 $D "'bottega worktree prune' is not a command" 'Run `bottega worktree prune`.'
	lint "a span broken over two lines" 1 $D "'bottega verify' has no --bogus" 'Run `bottega verify\n--bogus x` now.'
	lint "reports the line" 1 skills/plan/SKILL.md "skills/plan/SKILL.md:$(($(grep -c '' "$root/skills/plan/SKILL.md") + 4)): 'bottega verify' has no --bogus" "${b3}bash\n\nbottega verify --check x --bogus\n${b3}"
	lint "scans harness docs" 1 harnesses/codex/README.md "'bottega frob' is not a command" 'Run `bottega frob`.'
	lint "scans harness files in skills" 1 skills/maestro/harness/codex.md "'bottega frob' is not a command" 'Run `bottega frob`.'
	lint "scans the README" 1 README.md "'bottega frob' is not a command" 'Run `bottega frob`.'
	mkdir -p "$lintdir/docs/extra" "$lintdir/evals"; echo x > "$lintdir/docs/extra/new.md"; echo '`bottega frob`' > "$lintdir/evals/x.md"; echo '# evals' > "$lintdir/evals/README.md"
	lint "scans new doc folders, but not evals" 1 docs/extra/new.md "docs/extra/new.md:3: 'bottega frob'" 'Run `bottega frob`.'
	no_says "lint: evals are skipped" "evals/x.md"
	lint "gate-check.sh stays internal" 1 $D "names gate-check.sh" 'Run gate-check.sh.'
	lint "prose is not a command" 0 $D "" 'The bottega skills and bottega frob nothing; `bottega` skills, `bottega skills`, `npx skills add x/bottega -g`.'
	lint "fenced text is not a command" 0 $D "" "${b3}text\nbottega frob --bogus\n${b3}\n\n${b3}bash\nclaude plugin install bottega@bottega --scope user\nnpx skills add you/bottega --all\n${b3}"
	lint "unknown command, quoted fence" 1 $D "'bottega frob' is not a command" "> ${b3}bash\n> bottega frob\n> ${b3}"
	lint "unknown option, doubly quoted fence" 1 $D "'bottega verify' has no --bogus" "> > ${b3}bash\n> > bottega verify --check a \\\n> >   --bogus x\n> > ${b3}"
	lint "an option with =" 1 $D "'bottega verify' has no --risk=" 'Run \`bottega verify --risk=high\`.'
	lint "an option with = and a quoted value" 1 $D "'bottega verify' has no --proof=" 'Run \`bottega verify --proof="c1"\`.'
	lint "merge has no watch option" 1 $D "'bottega pr merge' has no --timeout" 'Run \`bottega pr merge 1 --timeout 3\`.'
	lint "nor --once" 1 $D "'bottega pr merge' has no --once" 'Run \`bottega pr merge 1 --once\`.'
	lint "quotes in comments hide nothing" 1 $D "'bottega frob' is not a command" "${b3}bash\n# a 5\" disk, don't\nbottega frob\n# a 3\" one\n${b3}"
	lint "nor does a trailing comment" 1 $D "'bottega frob' is not a command" "${b3}bash\nbottega status # 5\"\necho a; bottega frob # 3\"\n${b3}"
	lint "a known command in an untagged fence" 1 $D "'bottega verify' has no --bogus" "${b3}\nbottega verify --bogus x\n${b3}"
	lint "a path in an untagged fence" 1 $D "'bottega frob' is not a command" "${b3}\n<maestro dir>/scripts/bottega frob\n${b3}"
	lint "output in an untagged fence" 0 $D "" "${b3}\nbottega models (written by setup)\nbottega would refuse this --bogus\n${b3}"
	lint "comments and help are fine" 0 $D "" "${b3}bash\n# bottega frob --bogus\nbottega verify --check 'a' # -x note\nbottega start \"g\" \\\\\n  --condition \"a\" # --why\n${b3}\n\n\`bottega help\` \`bottega help verify\` \`# bottega models\` \`bottega pr watch 1 --once --timeout 3\` \`bottega pr watch|merge 1 --once\`"
	lint "documented forms are fine" 0 $D "" "\`bottega pr watch|merge <pr>\` \`bottega ship --draft|--ready --title \"a --b\"\` \`bottega worktree audit [-b <base>]\` \`bottega verify --check \"npm test -- --ci\"\` \`bottega start --help\`"
fi

repo_root="$(cd "$maestro/../../.." && pwd -P)"
# wizard template: library runs non-interactively, writes .env at 0600, upserts, and records a skipped secret when gh isn't ready (gh is stubbed so no real secret is ever set).
wiz_dir="$tmp/wizard" && mkdir -p "$wiz_dir/bin" && printf '#!/bin/sh\nexit 1\n' > "$wiz_dir/bin/gh" && chmod +x "$wiz_dir/bin/gh" && (
	cd "$wiz_dir"
	sed '/^run_wizard() {$/,$d' "$repo_root/skills/wizard/template.sh" > w.sh
	cat >> w.sh <<'WIZ'
run_wizard() {
TOTAL_STAGES=1
stage "Keys"
ask KEY_A "Key A:"
ask_secret KEY_B "Key B:"
write_env KEY_A "$KEY_A"
write_env KEY_B "$KEY_B"
set_secret KEY_B "$KEY_B"
finish
}
run_wizard "$@"; exit
WIZ
	printf "KEY_A='old'\n" > .env
	printf "\nit's\n" | PATH="$wiz_dir/bin:/usr/bin:/bin" bash w.sh >out.txt 2>&1 || exit 1
	grep -qxF "KEY_A='old'" .env && grep -qxF "KEY_B='it'\\''s'" .env \
		&& [ "$(grep -c '^KEY_A=' .env)" -eq 1 ] && grep -q "still to do by hand" out.txt
) && pass "wizard template: ask keeps existing value, upserts .env, quotes, skips gh when missing" || fail "wizard template: ask keeps existing value, upserts .env, quotes, skips gh when missing"
fresh="$tmp/wizard-fresh" && mkdir -p "$fresh" && (
	cd "$fresh"
	cp "$wiz_dir/w.sh" .
	printf 'a\nb\n' | PATH="$wiz_dir/bin:/usr/bin:/bin" bash w.sh >/dev/null 2>&1 || exit 1
	perm="$(stat -c %a .env 2>/dev/null || stat -f %Lp .env)"
	[ "$perm" = 600 ]
) && pass "wizard template: creates .env at mode 0600" || fail "wizard template: creates .env at mode 0600"
( sed '/^run_wizard() {$/,$d' "$repo_root/skills/wizard/template.sh" > "$tmp/wc.sh"
  printf 'if confirm "go?"; then echo YES; else echo NO; fi\n' >> "$tmp/wc.sh"
  out="$(printf 'n\n' | bash "$tmp/wc.sh" 2>/dev/null)"; printf '%s' "$out" | grep -q NO ) \
	&& pass "wizard template: confirm answered no returns false inside if" || fail "wizard template: confirm answered no returns false inside if"


gaterepo ph35
refuses "placeholder: final-gate's check" "is a placeholder" "$B" verify --check "<test/lint cmd>"
refuses "placeholder: final-gate's expect" "is a placeholder" "$B" verify --expect "<file or dir/>"
refuses "placeholder: final-gate's evidence" "is a placeholder" "$B" verify --proof c1=PASS "<command run, file:line, or commit>"
refuses "placeholder: final-gate's reviewer" "is a placeholder" "$B" review PASS "<reviewer, model>" none
refuses "placeholder: final-gate's findings" "is a placeholder" "$B" review PASS r "FINDINGS: <n>; WORST: <line>"
expect "placeholder: real findings in that form pass" 0 "$B" review PASS r "FINDINGS: 0; WORST: none <div>"


echo
[ "$fails" -eq 0 ] && echo "all script tests passed" || echo "$fails script test(s) failed"
[ "$fails" -eq 0 ]
