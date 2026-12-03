---
name: implement
description: "Run one ticket in a fresh session: load it, pick the playbook for its kind (small fix, bug fix, feature, refactoring), follow it to the final gate, and update the ticket. Use for /implement <ticket path>; a change with no ticket goes through /maestro to its playbook."
disable-model-invocation: true
---

# Implement

One ticket per fresh session. You orchestrate: you decide, brief, review, and prove. Subagents explore and write. `<maestro dir>` is `../maestro` from this file, as an absolute path.

## 1. Load

- **Ticket mode** (`/implement <path>`): read the ticket and the spec it belongs to. Check that every `Blocked by` ticket says `Status: done`; if one doesn't, stop and say which. Set the ticket to `Status: in-progress`. Its acceptance criteria are your conditions, its risk is your risk, and its **Orchestrator does** and **Subagents** sections are your plan and override the playbook where they differ. A change to that split goes in your reply with the reason.
- **Another worktree:** `.bottega/` is untracked, so the ticket, spec and `PLAN.md` exist only in the main checkout (the first line of `git worktree list`). Use their absolute paths there, to read them and to write `Status`, `PLAN.md` and the trail. The run itself belongs to your worktree.
- **No ticket:** route through maestro's table instead (`<maestro dir>/SKILL.md`, **Route**); the matching playbook runs without `/implement`.

## 2. Pick the playbook

By the ticket's kind, read one of these in `<maestro dir>/playbooks/` and follow it from step 1. Open the run with `<maestro dir>/scripts/bottega start "<goal>" --risk <normal|high> --condition '<acceptance condition>' --expect '<path>'`: the ticket's title and risk, one `--condition` per acceptance criterion (word for word, nested ones too), and one `--expect` per path in **Writes**. `start` prints the numbered conditions; count them and compare their text with the ticket before any edit. Single-quote ticket text (write a `'` inside it as `'\''`): in double quotes the shell runs its backticks and expands its `$`. Drop the backticks around a **Writes** path. Then:

| Kind | Playbook |
|---|---|
| One file, about 20 changed lines or fewer, normal risk | `small-fix.md` |
| Broken, throwing, or wrong behavior | `bug-fix.md` |
| New behavior | `feature.md` |
| Structure changes, behavior doesn't | `refactoring.md` |

A ticket that mixes kinds runs the structural part as Refactoring first, then the rest.

**Context.** When the session's context is nearly full, finish the current step and run `<maestro dir>/playbooks/pause-safely.md`.

## 3. Close the ticket

After the playbook's final gate:

- **Ticket mode:** tick the acceptance criteria that passed, set `Status: done` (or `blocked: <why>` on ESCALATE), and update the ticket's row in `PLAN.md`, both in the main checkout. List the tickets this one unblocked and the command to start each, with the model level each one names.

**Reply:** the playbook's reply, then the principles that changed a choice, and the next tickets.
