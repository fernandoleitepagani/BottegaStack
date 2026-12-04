# bottega

![Linux](https://img.shields.io/badge/Linux-supported-FCC624?logo=linux&logoColor=black) ![macOS](https://img.shields.io/badge/macOS-supported-000000?logo=apple&logoColor=white)

bottega is an agent workflow plugin for Claude Code (with experimental Antigravity CLI, Codex and OpenCode ports, #46) for one workflow: **plan, split into tickets, implement**. You write a prompt. The agent grills you until the plan is clear, splits it into tickets that each fit one fresh session, says what the orchestrator does and what each subagent does, orders the tickets into parallel waves, names the session model (`strong` or `everyday`) for each, then builds them one session at a time and proves every result.

**credit.** bottega started as a Claude Code port of [pstack](https://github.com/cursor/plugins), the skill set written by [Lauren Tan (poteto)](https://x.com/poteto) for Cursor. The principles and much of the rule text come from her work, used under the MIT license (see [LICENSE](./LICENSE)). The grilling, spec, ticket-slicing and map ideas are adapted from Matt Pocock's [skills](https://github.com/mattpocock/skills) (MIT).

The goal is not more code. It's less code, of higher quality, that you can trust enough to run in parallel.

## install

Each harness installs bottega with its own plugin command. Start a new session afterwards.

**Claude Code** (supported):

```bash
claude plugin marketplace add fernandoleitepagani/BottegaStack
claude plugin install bottega@bottega
```

Claude Code prefixes plugin commands, so `/plan` is also `/bottega:plan`; use the prefix when Claude Code's built-in `/plan` clashes (built-in plan mode stays off during grilling). bottega uses no hooks.

**Antigravity CLI** (experimental, #46):

```bash
agy plugin install https://github.com/fernandoleitepagani/BottegaStack
```

**Codex** (experimental, #46):

```bash
codex plugin marketplace add fernandoleitepagani/BottegaStack
codex plugin add bottega@bottega
```

**OpenCode** (experimental, #46), with Vercel's `skills` CLI:

```bash
npx skills add fernandoleitepagani/BottegaStack -g -a opencode
```

Uninstall with `claude plugin uninstall bottega`, `agy plugin uninstall bottega`, `codex plugin remove bottega@bottega`, or `npx skills remove` for OpenCode. See [`harnesses/`](./harnesses/) for status and subagent notes.

**platforms.** Linux and macOS only. The scripts need only `bash` and `git`, plus `gh` for opening and watching PRs. Native Windows is not supported; under WSL, bottega runs as on Linux.

## the workflow

```mermaid
flowchart TD
    Prompt["Your prompt"] --> Maestro["/maestro (router)"]
    Maestro -->|"Small, clear change"| Playbook["Playbook (small fix, bug fix, feature, refactoring)"]
    Maestro -->|"Needs decisions or >1 session"| Plan["/plan (grill -> spec.md)"]
    Plan --> Tickets["/tickets (waves, roles, session -> PLAN.md)"]
    Tickets -->|"Interactive: /clear + /model per ticket"| Impl["/implement (picks the ticket's playbook)"]
    Tickets -->|"Unattended queue"| Auto["/autopilot"]
    Auto --> Impl
    Impl --> Playbook

    subgraph RunLoop["Inside a playbook (one session = one vertical slice)"]
        direction TB
        Start["bottega start (snapshot + acceptance conditions)"] --> Build["Explore, shape & delegate (writer in worktree)"]
        Build --> Review["/review (Spec + Standards; high risk adds /blast-radius or /swarm)"]
        Review --> Gate["bottega verify (checks, scope, proofs, review)"]
    end

    Playbook --> RunLoop
    Gate -->|"Exit 0: APPROVE"| Ship["/ship (bottega ship: Draft or Ready PR; blocks one-way doors)"]
    Gate -->|"Exit 1: ESCALATE"| Human["Human decision"]
    Gate -->|"Exit 2: incomplete"| Build
```

```
/maestro <prompt>          routes the prompt; big work goes to /plan
/plan                      grills you one decision at a time, writes .bottega/plans/<slug>/spec.md
/tickets                   one ticket per session, roles, waves, models → PLAN.md
/clear, /model <level>     a fresh session per ticket, with the model the ticket names
/implement <ticket>        explore, shape, delegate, verify, review, final gate
/ship                      open a Draft (/ship stop) or Ready PR + merge (/ship full)
```

Small, clear changes skip the plan: `/maestro fix the off-by-one in pagination` goes straight to the matching playbook.

Each ticket file carries:

- what to build (one vertical slice) and acceptance criteria written as runnable checks
- what the orchestrator does itself, and a table of subagents: role (writer, or reader exploring or checking), task, write scope, and which run together
- blocked by and wave: `PLAN.md` lists which tickets can run in parallel and which must wait
- the session model (`strong` or `everyday`, named per harness in each harness file's **Models** table) and why

New here? The [bottega guide](./docs/guide/README.md) walks through it with real prompts.

## skills

20 skills. Each sets `disable-model-invocation: true`, so none costs context until it runs.

| skill | use it when |
|---|---|
| [`/maestro`](./skills/maestro/SKILL.md) | the front door: routes a prompt and holds the shared rules (risk, autonomy, subagents, context). |
| [`/reframe`](./skills/reframe/SKILL.md) | you know what you want but lack the exact technical vocabulary. Outputs interpretations, ranked expert terms, analogies, and a crisp prompt. |
| [`/recall`](./skills/recall/SKILL.md) | starting a fresh session on an ongoing or related problem; rebuilds compressed context from recent session transcripts and `.bottega/` state. |
| [`/triage`](./skills/triage/SKILL.md) | working with more than one bug report, issue, or PR; clusters by shared root cause, flags non-repros, and routes each cluster. |
| [`/plan`](./skills/plan/SKILL.md) | work needs decisions or more than one session. Grills you into a spec; map mode for efforts too big to settle at once. |
| [`/sharpen`](./skills/sharpen/SKILL.md) | strip vague adjectives from a prompt or spec into concrete, testable claims and explicit non-goals. |
| [`/tickets`](./skills/tickets/SKILL.md) | you have a spec and want session-sized tickets with roles, waves and a session model. |
| [`/implement`](./skills/implement/SKILL.md) | you have a ticket. Picks the playbook for its kind: small fix, bug fix, feature or refactoring. |
| [`/ship`](./skills/ship/SKILL.md) | commit, open a PR, and either babysit CI/review bots to merge (`/ship full`) or open a Draft PR and stop (`/ship stop`). |
| [`/autopilot`](./skills/autopilot/SKILL.md) | run a task, ticket queue (`PLAN.md`), or standing program unattended until checkable exit conditions pass; asks upfront whether to auto-merge or stop at verified PRs. |
| [`/correct`](./skills/correct/SKILL.md) | you keep correcting agents for the same mistake. Fixes each class at the highest level that works: architecture, then types and lint, then tests, docs last. `/correct scan` audits recent commits without editing. |
| [`/unslop`](./skills/unslop/SKILL.md) | you're cleaning up writing. Removes AI tells. |
| [`/frontend-design`](./skills/frontend-design/SKILL.md) | you want a distinct visual direction for new UI. Agents write the code; you check the rendered result. |
| [`/create-verification-skill`](./skills/create-verification-skill/SKILL.md) | your project has no scripted way to prove app behavior. Generates a `verify-<app>` skill with a feature map. |
| [`/maintain-verification-skill`](./skills/maintain-verification-skill/SKILL.md) | your verify skill's feature map has drifted from the app. |
| [`/wizard`](./skills/wizard/SKILL.md) | a step needs your hands: a dashboard, an API key, a CI secret, a cutover. Writes a script that walks you through it and saves the values. |
| [`/review`](./skills/review/SKILL.md) | review a finished diff on two axes in parallel, Spec and Standards, then verify findings and fix. Every code playbook runs it. |
| [`/blast-radius`](./skills/blast-radius/SKILL.md) | "what could this break?": finds breakage outside the diff and proves the one fact the change is safe because of. |
| [`/swarm`](./skills/swarm/SKILL.md) | fan out parallel workers and merge one report; also the high-risk checking swarm for a large diff. |
| [`/setup-bottega`](./skills/setup-bottega/SKILL.md) | change the `writer`, `explore` or `check` model for this harness; writes `~/.bottega/models.md`. |

`/maestro` is a router: it picks one **playbook** per task from [`skills/maestro/playbooks/`](./skills/maestro/playbooks/) and loads only that one (small fix, bug fix, feature, refactoring, figure it out, investigation, prototype, pause safely, session pickup, worktree cleanup, authoring a skill), and the code playbooks end at the shared final-gate playbook. Delegates read [`worker.md`](./skills/maestro/worker.md); the 18 principles are one page, [`principles.md`](./skills/maestro/principles.md). `/review`, `/blast-radius`, `/swarm` and `/setup-bottega` are skills of their own, called by the playbooks or by you.

## risk and the final gate

Each run states a risk, `normal` or `high`, and risk only goes up during a run. High risk asks for a `strong` session (which checks inherit) and hardens the review: a small diff gets a blast-radius check that proves the one fact it's safe because of, a larger one a swarm of checking readers, and a finding counts only when a run proves it.

Every change ends at the final gate. `bottega verify` runs the checks and records them, with the review verdict, against a fingerprint of the working tree, so any later edit makes both stale. It wants a proof for each numbered condition, checks that every changed file matches a specific `--expect` pattern (rejecting catch-all globs like `*`), and decides: exit 0 allows APPROVE, exit 1 is ESCALATE (your decision), exit 2 means the run is incomplete and names the next step. `bottega status` shows what is missing and the next command. The gate stops shortcuts; it is not a security boundary, since an agent that can write files could forge its ledger. A waiver needs your words and is echoed for verification. Fix rounds stop at 2. `bottega ship --ready` blocks one-way-door paths and destructive SQL diffs, forcing them to a Draft PR.

## subagents

Three roles: the orchestrator (your session), **writers** (the only role that edits the change) and **readers**, which explore or check and never edit the change. Writers and checking readers are the harness's own general-purpose subagents. Each brief's first line makes the subagent read `skills/maestro/worker.md` before any work: scope, commits, the no-comments rule and its self-check, verification, and the report format. Exploring readers are the harness's read-only subagents. The per-harness names live in [`skills/maestro/harness/`](./skills/maestro/harness/).

## models

Three slots, set per harness in each [harness file](./skills/maestro/harness/)'s **Models** table and listed in the router's **Subagents** table ([`skills/maestro/SKILL.md`](./skills/maestro/SKILL.md#subagents)):

| slot | role | default |
|---|---|---|
| `writer` | writes code | a mid model (`sonnet` on Claude Code) |
| `explore` | reader: maps and researches | a cheap model (`haiku`) |
| `check` | reader: reviews and proves | `inherit`: your session's model |

The orchestrator is your `/model`: each ticket says `strong` or `everyday`, and checks inherit it, so a high-risk ticket on a strong session gets strong checks. A check never runs on the writer's model. Bottega sets no effort. To change a slot, run `/setup-bottega` (or `/maestro setup`); it writes this harness's section of `~/.bottega/models.md`.

## principles

18 principles on one page: [`skills/maestro/principles.md`](./skills/maestro/principles.md). Agents name each one that changed a decision, and you can use the names to steer ([guide](./docs/guide/07-principles.md)).

## not shipped here

bottega does not drive or screenshot a UI: the agent says what to look at and you check it. PR watching and merging go through `bottega pr watch` and `bottega pr merge` (on top of `gh`), which merge only a green, up-to-date, conflict-free PR and never with `--admin`. There are no hooks and no compiled binary (only the thin Bash wrapper [`skills/maestro/scripts/bottega`](./skills/maestro/scripts/bottega) around the gate engine, `log.sh`, `worktree-audit.sh`, and `gh` for PRs). Plans and tickets live in `.bottega/` (untracked) unless you ask for GitHub issues.

## development

`scripts/check.sh` runs the same checks as CI (`.github/workflows/validate.yml`): shell syntax, the skill and doc lint (frontmatter, routing, paths, links, counts, manifest versions), the script tests on Linux and macOS bash 3.2, ShellCheck, and `claude plugin validate`. Run it before pushing.

## license

MIT. Original pstack by Lauren Tan (poteto). See [LICENSE](./LICENSE); `skills/frontend-design` keeps its own Apache 2.0 [LICENSE.txt](./skills/frontend-design/LICENSE.txt).

## credits

- `plan` and `tickets` adapt the grilling, `to-spec`, `to-tickets` and `wayfinder` ideas from Matt Pocock's [mattpocock/skills](https://github.com/mattpocock/skills) (MIT), rewritten for bottega. `wizard` and its `template.sh` library are adapted from the same repo's `wizard` skill.
- The `/autopilot` skill and the investigation playbook are original works by the bottega author, drawing on pstack. The prototype and pause playbooks and the two-axis review adapt Matt Pocock's `prototype`, `handoff` and `code-review`. The playbook layout and the session-pickup, worktree-cleanup and authoring-a-skill playbooks, plus the blast-radius, swarm and setup-bottega skills, adapt pstack's `poteto-mode` playbooks and skills.
- `frontend-design` is Anthropic's skill from [anthropics/skills](https://github.com/anthropics/skills/tree/main/skills/frontend-design), adapted under the Apache License 2.0 (see [its LICENSE.txt](./skills/frontend-design/LICENSE.txt)).
