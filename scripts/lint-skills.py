#!/usr/bin/env python3
"""Repo lint for bottega skill content. Run from the repo root. Exit 1 on any problem.

Checks that prose alone can't keep in sync:
- every skills/<dir>/SKILL.md has frontmatter whose name matches <dir> and a description
- disable-model-invocation is true everywhere except the skills in AUTO_INVOKE
- the README skill table lists each skill exactly once; the router routes every skill and playbook
- every playbooks/, harness/ or references/ path named in a skill exists
- the README, guide and harness counts of skills and principles match the files
- both plugin.json files carry the same version, and the Codex marketplace parses
- every relative Markdown link resolves
- single sources: no token budgets (270k/300k/330k), fix-round caps only in review/fix.md
- every documented `bottega` command, subcommand and option exists in the CLI; gate-check.sh stays internal
- no doc or skill names a skill that isn't bundled (CUT lists the removed ones)
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKILLS = os.path.join(ROOT, "skills")
AUTO_INVOKE = set()
NOT_INDEXED = set()
problems = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read()


def frontmatter(text):
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not m:
        return None
    fm = {}
    for line in m.group(1).splitlines():
        k, sep, v = line.partition(":")
        if sep:
            fm[k.strip()] = v.strip()
    return fm


skills = sorted(d for d in os.listdir(SKILLS) if os.path.isfile(os.path.join(SKILLS, d, "SKILL.md")))
for d in sorted(os.listdir(SKILLS)):
    if os.path.isdir(os.path.join(SKILLS, d)) and d not in skills:
        problems.append(f"skills/{d}: no SKILL.md")

for s in skills:
    fm = frontmatter(read("skills", s, "SKILL.md"))
    where = f"skills/{s}/SKILL.md"
    if fm is None:
        problems.append(f"{where}: missing frontmatter")
        continue
    if fm.get("name") != s:
        problems.append(f"{where}: name '{fm.get('name')}' does not match directory")
    if not fm.get("description"):
        problems.append(f"{where}: missing description")
    dmi = fm.get("disable-model-invocation") == "true"
    if s in AUTO_INVOKE and dmi:
        problems.append(f"{where}: must stay model-invocable")
    if s not in AUTO_INVOKE and not dmi:
        problems.append(f"{where}: missing disable-model-invocation: true")

principles = [t.strip() for t in re.findall(r"^## (.+)$", read("skills", "maestro", "principles.md"), re.M)]
others = [s for s in skills if s not in NOT_INDEXED]

# README skill table lists each skill once.
readme = read("README.md")
table = re.findall(r"^\| \[`/([a-z0-9-]+)`\]", readme, re.M)
for s in others:
    if table.count(s) != 1:
        problems.append(f"README.md skill table: '{s}' listed {table.count(s)} times, want 1")
for s in set(table) - set(others):
    problems.append(f"README.md skill table: '{s}' is not a bundled skill")

# Playbooks are routed by the router; every playbooks/ or harness/ path named in skills exists.
pb_dir = os.path.join(ROOT, "skills", "maestro", "playbooks")
playbooks = sorted(f[:-3] for f in os.listdir(pb_dir) if f.endswith(".md"))
router = read("skills", "maestro", "SKILL.md")
for pbk in playbooks:
    if pbk.startswith("prototype-") or pbk == "final-gate":
        continue
    if f"playbooks/{pbk}.md" not in router:
        problems.append(f"maestro SKILL.md: playbook '{pbk}' not routed")
for s in others:
    if s != "maestro" and f"`/{s}`" not in router:
        problems.append(f"maestro SKILL.md: skill '{s}' not routed")
for root, _, files in os.walk(os.path.join(ROOT, "skills")):
    for f in files:
        if not f.endswith((".md", ".sh")) and f != "bottega":
            continue
        text = open(os.path.join(root, f), encoding="utf-8").read()
        for kind, name in re.findall(r"\b(playbooks|harness|references)/([a-z0-9-]+\.md)", text):
            if not os.path.isfile(os.path.join(ROOT, "skills", "maestro", kind, name)):
                problems.append(f"{os.path.relpath(os.path.join(root, f), ROOT)}: names missing {kind}/{name}")

# Version sync across manifests.
import json
vers = {}
for mf in ("plugin.json", os.path.join(".claude-plugin", "plugin.json")):
    try:
        vers[mf] = json.load(open(os.path.join(ROOT, mf), encoding="utf-8")).get("version")
    except FileNotFoundError:
        problems.append(f"{mf}: missing")
if len(set(vers.values())) > 1:
    problems.append(f"plugin versions differ: {vers}")

# Single sources.
for root, _, files in os.walk(SKILLS):
    for f in files:
        if not f.endswith(".md"):
            continue
        rel = os.path.relpath(os.path.join(root, f), ROOT)
        text = open(os.path.join(root, f), encoding="utf-8").read()
        if re.search(r"\b(270|300|330)k\b", text):
            problems.append(f"{rel}: names a token budget; budgets were removed")
        if rel != os.path.join("skills", "review", "fix.md") and re.search(r"\b(at most )?\**2 fix rounds", text, re.I):
            problems.append(f"{rel}: restates the fix-round cap; link ../review/fix.md (Caps)")

# Codex marketplace parses and points at this repo.
mp = os.path.join(ROOT, ".agents", "plugins", "marketplace.json")
try:
    m = json.load(open(mp, encoding="utf-8"))
    if not any(pl.get("name") == "bottega" for pl in m.get("plugins", [])):
        problems.append(".agents/plugins/marketplace.json: no 'bottega' plugin entry")
except (OSError, ValueError) as e:
    problems.append(f".agents/plugins/marketplace.json: {e}")

# Relative Markdown links resolve.
for root, dirs, files in os.walk(ROOT):
    dirs[:] = [d for d in dirs if d not in (".git", "node_modules", "evals")]
    for f in files:
        if not f.endswith(".md"):
            continue
        path = os.path.join(root, f)
        text = re.sub(r"```.*?```", "", open(path, encoding="utf-8").read(), flags=re.S)
        for m_ in re.finditer(r"\[[^\]]*\]\(([^)\s]+)", text):
            target = m_.group(1).split("#")[0]
            if target and not target.startswith(("http:", "https:", "mailto:")) and not os.path.exists(os.path.join(root, target)):
                problems.append(f"{os.path.relpath(path, ROOT)}: broken link {target}")

words = {8: "eight", 9: "nine", 10: "ten", 11: "eleven", 12: "twelve", 13: "thirteen", 14: "fourteen", 15: "fifteen", 16: "sixteen", 17: "seventeen", 18: "eighteen", 19: "nineteen", 20: "twenty"}
COUNTED = (
    ["README.md", "harnesses/README.md"] + (["evals/README.md"] if os.path.isfile(os.path.join(ROOT, "evals", "README.md")) else [])
    + ["docs/guide/" + f for f in sorted(os.listdir(os.path.join(ROOT, "docs", "guide"))) if f.endswith(".md")]
    + [f"harnesses/{h}/README.md" for h in sorted(os.listdir(os.path.join(ROOT, "harnesses")))
       if os.path.isfile(os.path.join(ROOT, "harnesses", h, "README.md"))]
)
for path in COUNTED:
    text = read(*path.split("/"))
    for kind, want in (("skills", len(skills)), ("principles", len(principles))):
        for m in re.finditer(r"\b(\d+|[A-Z]?[a-z]+teen|eight|nine|ten|twenty)\s+(?:(?:bundled|core)\s+)?" + kind + r"\b", text):
            got = m.group(1).lower()
            if got.isdigit() or got in words.values():
                if got not in (str(want), words.get(want, "")):
                    problems.append(f"{path}: says '{m.group(0)}', there are {want} {kind}")

# Skills that were cut must not be named as live anywhere a user or agent reads.
CUT = ["understand", "crossfire", "parallel", "architect", "wayfinder", "setup-maestro", "pr",
       "grill", "unattended",
       "interface-review", "better-interface", "better-accessibility", "better-colors", "better-layout",
       "better-typography", "better-ui", "better-writing", "tdd"]
CUT_REF = re.compile(r"(?:`/?|/)(" + "|".join(re.escape(c) for c in CUT) + r")(?:`| skill)")
LIVE = list(COUNTED)
for dirpath, _, files in os.walk(SKILLS):
    LIVE += [os.path.relpath(os.path.join(dirpath, f), ROOT) for f in files if f.endswith(".md")]
for path in LIVE:
    for n, line in enumerate(read(*path.split(os.sep if os.sep in path else "/")).splitlines(), 1):
        if "Pocock" in line or "mattpocock" in line:
            continue
        for m in CUT_REF.finditer(line):
            if m.group(1) == "crossfire" and line[m.end():].startswith((" row", "\" row")):
                continue
            problems.append(f"{path}:{n}: names cut skill '{m.group(1)}'")

# Bundled file references: a backticked or linked path to a bundled .md or script resolves from
# the file's own dir, the maestro skill dir (`references/`, `scripts/`), or the
# skills dir. Runtime paths (.bottega/, ~/, a user project's files) are not bundled, so skipped.
MAESTRO = os.path.join(SKILLS, "maestro")
REF = re.compile(r"(?:`|\]\()((?:<maestro dir>/|<skills dir>/|\.\./|references/|scripts/)(?:[\w.-]+/)*[\w.-]+\.(?:md|sh|py|mjs))[`)#]")
for base_dir in (SKILLS, os.path.join(ROOT, "harnesses", "claude", "agents")):
    for dirpath, _, files in os.walk(base_dir):
        for f in files:
            if not f.endswith(".md"):
                continue
            path = os.path.join(dirpath, f)
            rel = os.path.relpath(path, ROOT)
            parts = os.path.relpath(dirpath, SKILLS).split(os.sep)
            skill_root = os.path.join(SKILLS, parts[0]) if base_dir == SKILLS and parts[0] != "." else MAESTRO
            for n, line in enumerate(open(path, encoding="utf-8"), 1):
                for m in REF.finditer(line):
                    ref = m.group(1)
                    if ref.startswith("<maestro dir>/"):
                        cands = [os.path.join(MAESTRO, ref[len("<maestro dir>/"):])]
                    elif ref.startswith("<skills dir>/"):
                        cands = [os.path.join(SKILLS, ref[len("<skills dir>/"):])]
                    else:  # relative: from this file, from its skill's root, or from maestro (agents)
                        cands = [os.path.join(dirpath, ref), os.path.join(skill_root, ref), os.path.join(MAESTRO, ref)]
                    if not any(os.path.exists(c) for c in cands):
                        problems.append(f"{rel}:{n}: '{ref}' does not resolve to a bundled file")

# Documented bottega commands, subcommands and options exist, per the CLI's own help. Only code
# counts: inline spans and fenced blocks, where bottega stands as a command.
def help_text(*args):
    cli = os.path.join(SKILLS, "maestro", "scripts", "bottega")
    return subprocess.run(["bash", cli, *args, "--help"], capture_output=True, text=True, cwd=ROOT).stdout


USAGE = help_text()
COMMANDS = set(re.findall(r"^  bottega ([a-z]+)", USAGE, re.M))
SUBCOMMANDS = {c: set(re.findall(rf"^  bottega {c} ([a-z]+)", USAGE, re.M)) for c in COMMANDS}
OPTION = re.compile(r"(?<![\w-])(?:--[a-z][\w-]*=?|-[a-zA-Z](?![\w-]))")  # no option takes =value
HELP = {c: help_text(c) for c in COMMANDS}
OPTIONS = {c: set(OPTION.findall(HELP[c])) | {"--help", "-h"} for c in COMMANDS}
for c, subs in list(SUBCOMMANDS.items()):
    for s in subs:
        line = re.search(rf"^bottega {c} {s}\b.*", HELP[c], re.M)
        OPTIONS[f"{c} {s}"] = set(OPTION.findall(line.group() if line else "")) | {"--help", "-h"}
COMMANDS.add("help")
OPTIONS["help"], SUBCOMMANDS["help"] = {"--help", "-h"}, set()
NOUNS = {"skill", "skills", "plugin", "plugins"}
SHELLS = {"", "bash", "sh", "shell", "console", "zsh", "shell-session"}
SEPARATORS = re.compile(r"\n|&&|\|\||;|\s\|\s|[()]|\s&\s")
INVOKED = re.compile(r"\s*(?:(?:\w+=\S*|\$|if|!|then|do|else|while|until|sudo|exec|time|command|env|nohup|bash|sh"
                     r"|timeout\s+\S+)\s+)*(\S*/)?bottega\s+([a-z][a-z-]*)(.*)", re.S)


def code_blocks(text):
    """Yield (line number, code, language) for each fenced shell block and inline code span."""
    prose, block, fence, lang, depth = [], [], None, "", 0
    for n, line in enumerate(text.splitlines(), 1):
        m = re.match(r"[\s>]*(?:[-*+]\s+|\d+\.\s+)?(`{3,}|~{3,})([^`]*)$", line)
        if fence and m and m.group(1).startswith(fence) and not m.group(2).strip():
            if lang in SHELLS:
                yield start, "\n".join(block), lang
            fence, block = None, []
        elif fence:
            block.append(re.sub(r"^(?:\s*>){%d} ?" % depth, "", line) if depth else line)
        elif m:
            fence, start, lang = m.group(1), n + 1, (m.group(2).split() or [""])[0].lower()
            depth = line[:m.start(1)].count(">")
            line = ""
        prose.append("" if fence or m else line)
    if fence and lang in SHELLS:
        yield start, "\n".join(block), lang
    text = "\n".join(prose)
    # Backticks pair within a paragraph.
    for m in re.finditer(r"(?<!`)(`+)(?!`)((?:(?!\n[ \t]*\n).)+?)(?<!`)\1(?!`)", text, re.S):
        yield text.count("\n", 0, m.start()) + 1, re.sub(r"\\?\n\s*", " ", m.group(2)), "inline"


def bottega_calls(code):
    """Yield (line offset, path, command, rest) for each bottega call in a piece of shell code."""
    code = re.sub(r"\\\n", "\x00", code)  # keeps the line count
    code = re.sub(r"<[^<>\n]*>", "X", code)
    code = re.sub(r"""(["'])((?:[^"'\n]*/)?bottega)\1""", r"\2", code)
    code = re.sub(r"\"[^\"]*\"|'[^'\n]*'|(?<![^\s\x00;&|(])#[^\n\x00]*",
                  lambda q: "" if q.group()[0] == "#" else "Q" + "\x00" * (q.group().count("\n") + q.group().count("\x00")), code)
    at = 0
    for part in re.split("(" + SEPARATORS.pattern + ")", code):
        m = INVOKED.match(part.replace("\x00", " "))
        if m:
            lead = part[:part.find("bottega")]
            yield at + lead.count("\x00"), m.group(1), m.group(2), m.group(3)
        at += part.count("\n") + part.count("\x00")


DOCS = sorted({os.path.relpath(os.path.join(d, f), ROOT) for top in ("skills", "docs", "harnesses")
               for d, _, fs in os.walk(os.path.join(ROOT, top)) for f in fs if f.endswith(".md")} | {"README.md"})
for path in DOCS:
    text = read(path)
    for n, line in enumerate(text.splitlines(), 1):
        if "gate-check.sh" in line:
            problems.append(f"{path}:{n}: names gate-check.sh, which is internal; use bottega")
    for first, code, lang in code_blocks(text):
        for offset, prefix, cmd, rest in bottega_calls(code):
            where = f"{path}:{first + offset}"
            if cmd not in COMMANDS:
                # An untagged fence may hold output.
                if cmd not in NOUNS and (lang or prefix):
                    problems.append(f"{where}: 'bottega {cmd}' is not a command")
                continue
            sub = re.match(r"\s+([a-z][a-z|-]*)", rest)
            subs = set(sub.group(1).split("|")) if SUBCOMMANDS[cmd] and sub else set()
            for s in subs - SUBCOMMANDS[cmd]:
                problems.append(f"{where}: 'bottega {cmd} {s}' is not a command")
            known = subs & SUBCOMMANDS[cmd]
            allowed = set().union(*(OPTIONS[f"{cmd} {s}"] for s in known)) if known else OPTIONS[cmd]
            for opt in sorted(set(OPTION.findall(rest)) - allowed):
                problems.append(f"{where}: 'bottega {' '.join([cmd, *sorted(known)])}' has no {opt}")

for p in problems:
    print(p)
print(f"{len(skills)} skills, {len(principles)} principles, {len(problems)} problems")
sys.exit(1 if problems else 0)
