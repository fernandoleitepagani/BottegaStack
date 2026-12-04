# Bottega in OpenCode (experimental, #46)

Bottega's skills use harness-neutral words. Read this file once per session, before your first spawn, and map each word with the tables below. If a word has no row, use the plain meaning and say so. Rows marked *check* come from bottega's port notes, not from current OpenCode docs; confirm them against the tool before relying on them.

## Subagents

| Bottega says | OpenCode |
|---|---|
| spawn a **reader** to explore | the native subagent (task) tool with a read-only agent; the brief says "do not edit files" (*check* the agent name) |
| spawn a **writer**, or a **reader** to check | the native subagent tool; the brief's first line is `Read <maestro dir>/worker.md before starting.` |
| in **its own worktree** | a separate git worktree per parallel writer |
| in the **background** | the native subagent tool's background mode when it has one; otherwise spawn and wait, one at a time |
| the role's **model** | **Models** below, as `provider/model` |

## Models

| Slot | Model |
|---|---|
| **`writer`** | `deepseek v4.1 flash`* |
| **`explore`** | `glm-5.3-flash`* |
| **`check`** | `inherit` (leave the model unset) |
| your **session** (`/model`) | `strong`: `opus`; `everyday`: `sonnet` |

`*` marks a non-Anthropic model: try the free version first, then OpenCode Go's if it is unavailable or rate-limited.

Slots per role are in the router's **Subagents** table; this harness's section of `~/.bottega/models.md` overrides any slot.

## Tools and commands

| Bottega says | OpenCode |
|---|---|
| the **todo list** | OpenCode's todo tool when present; otherwise keep it in your reply |
| **ask the user** with options | ask in plain text, numbered options |
| **run a bundled skill** | read `<skills dir>/<name>/SKILL.md` and follow it |

## Paths

| Bottega says | OpenCode |
|---|---|
| **transcripts** | OpenCode's session storage under `~/.local/share/opencode/` (*check*) |
| **project skills dir** | `.opencode/skills/` (*check*) |
| **installed skills** | `~/.config/opencode/skills/<name>` (from `npx skills add fernandoleitepagani/BottegaStack -g -a opencode`) |

## Manual-only skills

Every bottega skill sets `disable-model-invocation: true`, so none loads or triggers until `/maestro` or the user calls it.
