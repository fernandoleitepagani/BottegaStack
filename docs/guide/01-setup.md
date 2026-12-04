# Set up bottega

In this page you install the plugin, pick which models bottega uses, and run your first task. Setup is one command plus a short conversation.

## Install the plugin

In a shell, run:

```bash
claude plugin marketplace add fernandoleitepagani/BottegaStack
claude plugin install bottega@bottega
```

Claude Code prefixes plugin commands, so each command in this guide can also be typed with a `bottega:` prefix, such as `/bottega:maestro`. Start a new session after installing.

### Other harnesses (experimental)

```bash
agy plugin install https://github.com/fernandoleitepagani/BottegaStack                     # Antigravity CLI
codex plugin marketplace add fernandoleitepagani/BottegaStack && codex plugin add bottega@bottega   # Codex
npx skills add fernandoleitepagani/BottegaStack -g -a opencode   # OpenCode
```

OpenCode installs through Vercel's `skills` CLI into `~/.config/opencode/skills/`. See [`harnesses/README.md`](../../harnesses/README.md) for experimental status (#46) and how each harness dispatches subagents.

## Pick your models

The defaults need no setup. Each role has one model slot, listed in the router's **Subagents** table ([`skills/maestro/SKILL.md`](../../skills/maestro/SKILL.md#subagents)) and named per harness (Claude Code, Antigravity CLI, Codex, OpenCode) in each harness file's **Models** table ([`skills/maestro/harness/`](../../skills/maestro/harness/)):

- **orchestrator**: the session you type in, on your `/model`. Each ticket says `strong` or `everyday`; the harness file names the model for each.
- **writer** (`writer` slot): writes code and tests, the only role that edits the change. A mid model (`sonnet` on Claude Code).
- **reader**, exploring (`explore` slot): read-only mapping and research. A cheap model (`haiku`).
- **reader**, checking (`check` slot): reviews the finished diff, blast-radius checks and swarm repros. `inherit`: it runs on your session's model, so a strong session means strong checks, and it never runs on the writer's model.

Bottega sets no effort: `inherit` takes your session's, and the other slots use the model's default. To change a slot, run `/maestro setup`: it shows the three slots, asks once, and writes this harness's section of `~/.bottega/models.md`. Bottega's scripts make `.bottega/` ignore itself, so there is nothing to add to your git excludes.

## Add a verification skill

If your project has no scripted way to prove app behavior, run [`/create-verification-skill`](../../skills/create-verification-skill/SKILL.md) once.

It writes `<project-skills-dir>/verify-<app>/` (`.claude/skills/` on Claude Code), a project-local skill that teaches agents to drive your app the way a user does. It proves the skill works once before handing it over. [Verify and ship](./05-verify-and-ship.md#create-a-project-verification-skill) covers it in depth.

If you're new to bottega, do this first. An agent that can check its own work keeps going until the check passes. An agent that can't hands every result back to you to check by hand. Of everything in this guide, the verification skill pays off the most.

An edit to the model file (`~/.bottega/models.md`) applies to new sessions.

## Keep the cost in check

bottega spends extra tokens on subagents and review. That's the price of the rigor. To spend fewer:

- Run `everyday` tickets on your `everyday` model. `/tickets` marks which ones need `strong`, and checks inherit the session, so this one choice sets most of the cost.
- Keep `writer` and `explore` on mid and cheap models; they do most of the writing and reading.
- Save `/maestro` for work that needs rigor. A small, obvious edit doesn't.

## Run your first task

Pick something real but small, and describe it the way you'd describe it to a colleague:

```text
/maestro add a --json flag to this command. text output stays byte-identical. verify both.
```

That fits one session, so `/maestro` routes it straight to the feature playbook. Watch the todo list: it shows what the orchestrator does itself and what it hands to readers and a writer. The run ends at the final gate with the evidence for each check.

From here you can type normal follow-ups. To keep `/maestro` in effect for the whole project, add a one-line pointer to your `CLAUDE.md`, such as "Work in the `/maestro` style", and re-invoke `/maestro` when the chat drifts. Typing `/maestro` attaches the skill to one message, and it fades as the chat moves on.

Next: [Route work through `/maestro`](./02-maestro.md).
