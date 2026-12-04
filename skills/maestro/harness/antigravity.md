# Bottega in Antigravity CLI (experimental, #46)

Bottega's skills use harness-neutral words. Read this file once per session, before your first spawn, and map each word with the tables below. If a word has no row, use the plain meaning and say so. Rows marked *check* come from bottega's port notes, not from current Antigravity docs; confirm them against the tool before relying on them.

## Subagents

| Bottega says | Antigravity CLI |
|---|---|
| spawn a **reader** to explore | the native subagent tool with `TypeName: research`, `Workspace: inherit`; the brief says "do not edit files" |
| spawn a **writer**, or a **reader** to check | `TypeName: self`, `Workspace: share`; the brief's first line is `Read <maestro dir>/worker.md before starting.` |
| in **its own worktree** | `Workspace: branch` |
| in the **background** | reactive wakeup; never poll |
| the role's **model** | **Models** below |

## Models

| Slot | Model |
|---|---|
| **`writer`** | `hydrogen` |
| **`explore`** | `hydrogen` |
| **`check`** | `inherit` (the session's model and effort) |
| your **session** (`/model`) | `strong`: Neon or Carbon at medium or high; `everyday`: Neon low |

`invoke_subagent` takes a keyword, not a model name, and no effort: pass `Model: flash` for `hydrogen` (it runs Gemini 4 Hydrogen at high effort) and `Model: inherit` for the session. Any other model, or any effort, can only run as the session model: use `inherit` and say so once.

Slots per role are in the router's **Subagents** table; this harness's section of `~/.bottega/models.md` overrides any slot.

## Tools and commands

| Bottega says | Antigravity CLI |
|---|---|
| the **todo list** | the native task list if the session has one; otherwise keep it in your reply |
| **ask the user** with options | ask in plain text, numbered options |
| **run a bundled skill** | read `<skills dir>/<name>/SKILL.md` and follow it |

## Paths

Find `<maestro dir>` at `~/.gemini/config/plugins/bottega/skills/maestro/`. A home search limited to depth 4 misses it, and `bottega` is never on PATH. Skills of the same name under `~/.agents/skills/` (`implement`, `triage`, `wizard`, `frontend-design`) are not bottega's.

| Bottega says | Antigravity CLI |
|---|---|
| **transcripts** | `~/.gemini/antigravity-cli/brain/` (*check*) |
| **project skills dir** | `.agents/skills/` |
| **installed skills** | the plugin under `~/.gemini/config/plugins/bottega/` (`agy plugin install`) |

## Manual-only skills

Every bottega skill sets `disable-model-invocation: true`, so none loads or triggers until `/maestro` or the user calls it.
