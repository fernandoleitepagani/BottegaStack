# Final gate

The light route and read-only work skip this file and still state their evidence. Every other run opened with `bottega start` (router **The gate**) and ends here. Run `bottega` from the checkout that holds the change; `bottega status` and `bottega <command> --help` give the syntax.

## 1. Pass the gate

1. **Review.** Every run needs a fresh checking reader's verdict on the final tree (`../../review/SKILL.md`). Record it: see **Crossfire row**.
2. **Verify.** One call runs the checks, logs the proofs and decides:

```bash
<maestro dir>/scripts/bottega verify --check "<test/lint cmd>" --expect "<file or dir/>" \
  --proof c1=PASS "<command run, file:line, or commit>" --proof c2=PASS "<evidence>"
```

- **Checks** must exercise the change, and run from the repo root. Later calls rerun them when files changed, so name each once.
- **Expect** covers every file the change is meant to touch. Revert a stray file, or delete what a check left behind, rather than declaring it. A glob's `*` also matches `/`. Files already dirty before the run and left alone don't count. A ticket run already has its write scope.
- **Proof.** One per condition, by number. Only its latest counts. Never waive on your own.
- **Any edit** makes the checks and the review stale. Fix first, commit inside any submodule you changed, then review, then verify.
- **Exit 0** allows APPROVE. **Exit 1** means ESCALATE. **Exit 2** means a check failed or a step is missing: do what it names and rerun. Never end a run on exit 2.

The gate stops shortcuts, not lies: it can't tell a real reviewer or a meaningful check from a made-up one. Never record a review nobody ran.

## 2. Write the decision

Write it as the first block of the report:

- **Decision.** APPROVE or ESCALATE, and one sentence why.
- **Evidence.** Each acceptance condition with the command run and its output, or the verdict that covers it.
- **Open risks.** What is unproven and who would notice.
- **Needs from you.** Only for ESCALATE: the exact decision, with the options.

ESCALATE when `bottega verify` exits 1, the fix-round cap was hit, or a high-risk finding is unresolved. A capped run (fix rounds used up, or no way forward) records a FAIL proof or a FAIL review and ends as ESCALATE, even when checks fail. ESCALATE stops before marking a PR ready or merging. An Unattended run may push draft branches earlier. When the user then rejects or reworks it, close the run with `bottega abandon "<reason>"`.

## 3. Close out

Unless the user already said what to do, end with one line: `Next: open a PR, commit only, rework <what>, or reject. Reply with one.` An unattended run skips it and follows its own merge rules. When `.bottega/followups.md` has unchecked lines, list them in one line and offer to file them as issues (`gh issue create`, after one confirmation).

## 4. Opening a PR

All PR creation, watching, and landing live in `../../ship/SKILL.md` (`/ship stop` for a Draft PR, `/ship full` for a Ready PR + CI/review watching + merge). On `open a PR`, invoke `/ship`.

## Crossfire row

After the review, record its verdict on the tree it read (`bottega status` prints the tree before you spawn the checking reader):

```bash
<maestro dir>/scripts/bottega review PASS "<reviewer, model>" "FINDINGS: <n>; WORST: <line>" --tree <tree>
```

At normal risk this logs a `review` row; at high risk a `crossfire` row, which only the high-risk review (`../../review/SKILL.md`, **High-risk split**) may earn. PASS when no verified blocker is open and, for a blast-radius check, its safety fact was proven by a run (step 4 or 5); FAIL otherwise. After a fix round, review the new diff and record it again.
