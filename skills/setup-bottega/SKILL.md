---
name: setup-bottega
description: "Choose which model each bottega subagent slot uses on this harness (writer, explore, check) and write it to ~/.bottega/models.md. Use for /setup-bottega, /maestro setup, or changing bottega's models."
disable-model-invocation: true
---

# Setup bottega

Bottega needs no setup: each harness file's **Models** table (`../maestro/harness/<your harness>.md`) has working defaults. Run this only to change a slot. Adapted from pstack's `setup-pstack` (MIT, see LICENSE).

**Slots** (router **Subagents**, `../maestro/SKILL.md`): `writer` (writes code), `explore` (reads and maps), `check` (reviews and proves). The orchestrator is the user's own `/model`; this skill never sets it.

## 1. Show

Read your harness file's **Models** table and this harness's section of `~/.bottega/models.md`, if any. Show one table: slot, current model, and where it comes from (default or file). Say the rule: `check` is `inherit` by default (the session's model), so it must differ from `writer`.

If the file has lines from an older bottega (per-difficulty cells, or roles named `implementer`, `explorer`, `reviewer`, `verifier`) or no `## <harness>` section, say they are no longer read and offer to replace them with this harness's section.

## 2. Ask once

Ask the user with options: keep the defaults, or change slots. For a change, take one model per slot, by the name the harness file uses (its **Models** table and notes list what this harness accepts), optionally with an effort up to `high` where the harness takes one. Refuse a `writer` equal to the session model the user names for `check: inherit`, and say why.

## 3. Write

Rewrite only this harness's section; keep other harnesses' sections. Write only the slots that differ from the default. No frontmatter. Shape:

```
# bottega models (written by /setup-bottega; rerun it to change). One section per harness;
# a slot left out uses the harness file's default.
## claude-code
explore: sonnet
## antigravity
explore: inherit
```

**Reply:** the slots as written, which are defaults, and the file path. Changes apply to new sessions. Then, once: if the project has no `verify-<app>` skill, offer `/create-verification-skill`.
