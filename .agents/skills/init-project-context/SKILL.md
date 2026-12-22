---
name: "init-project-context"
description: "Starts the project context by reading only the hot part of .agents/ (rules, state and indexes); lessons, history and inventory stay on demand through the Reading map"
---

You are opening a work session in this repository. Load the minimum that changes the next turn's action and nothing more: the rest is opened on demand, when the flow calls for it.

This skill is generic. Everything project-specific (multi-tab session registration, environment flags, report format) lives in `.agents/AGENTS.md`, in the **"Project specifics for the skills"** section (`[R-SKILL]`), read in step 1. If the project has no such section, follow only what is here. Section numbers below are the template's: when `AGENTS.md` has a `**ROADMAP map:**` line, use its numbers.

## File convention (hot/cold pattern)
- Each `.agents/` file has the `<!-- end-hot -->` marker alone on a line (legacy pt-BR projects: `<!-- fim-quente -->`). **Hot** = everything above it. **Cold** = everything below, with section numbering preserved, opened by `Grep` on the heading (`^### 3.3`) followed by `Read` from that line to the next heading.
- A section below the marker whose heading ends with `[HOT]` (legacy: `[QUENTE]`) is also read at startup (e.g. an index that routes lookups).
- The "Reading map" at the top of each file has a **"Read when"** column: that is the trigger to open a cold section. No trigger, no read.
- `LOGS.md` (when present) is write-only: never read at startup; looked up by `Grep` of issue/PR/test/date.
- In legacy projects the `[R-SKILL]` subsection for this skill may be named `inicia-contexto-projeto`: treat it as this skill's subsection.

## Steps
1. **`.agents/AGENTS.md`** — read from the start up to the marker line (exclusive). If the file has no marker, read it whole and warn in the report that the project is not yet on the hot/cold pattern. Locate the `[R-SKILL]` section (§6.1 is hot; §6.2/§6.3 belong to the other skills and stay cold) and **run first** whatever this skill's subsection says (e.g. session registration, tab label), before any other read.
2. **`.agents/ROADMAP.md`** and **`.agents/PROJECT_CONTEXT.md`** — read up to the marker, plus the `[HOT]` sections below it (find them with `Grep '^#.*\[(HOT|QUENTE)\]'`; read from the heading to the next heading of equal or higher level). If a chunk exceeds the read limit, read it in parts (offset/limit) until 100% of the hot part is covered; never stop at a truncated slice.
3. **Never read at startup:** cold sections without `[HOT]`, `LOGS.md`, line-by-line inventories/tables, delivery logs, whole request queues (if the project has them, `[R-QUEUE]`: `Grep` only the open statuses).
4. **Measure the real state, not only the documented one:** `grep -n "it\.only\|context\.only\|describe\.only"` and `grep -n "\.skip("` in the specs (or the isolation/skip marks `AGENTS.md` `[R-ONLY]` defines); locks and active sessions if the project uses them; `git status --short`. Any divergence between docs and code goes into the report.
5. **Load the active rules** from the hot part of `AGENTS.md`: discipline checklist, diagnostic budget, isolation/skip lifecycle (`[R-ONLY]`), test execution, multi-session, docs sync. Map the canonical counts (`[R-COUNT]`; `PROJECT_CONTEXT.md` §1, `ROADMAP.md` §1) and the coverage index (`PROJECT_CONTEXT.md` §10.0 or equivalent).

6. **Merge policy, once per project:** `Grep '\*\*(Merge policy|Política de merge):\*\*' .agents/AGENTS.md`. When the line is missing or still holds a `{{...}}` placeholder, ask the operator with the question tool (`[R-ASK]`) before finishing, and write the answer in `AGENTS.md` §6.3 (create the line if needed). When it is filled in, never ask again. Options:
   - `auto-on-green` (recommended): the agent merges a PR once CI is green; a PR with no CI check waits for the operator.
   - `manual`: the operator merges every PR.
   - another rule: record it in the operator's words, in one sentence.

## Confirmation report (compact, without dumping what was read; in the operator's language)
- 🔖 **Session:** whatever the `[R-SKILL]` subsection asks for (tab label, other active tabs, daily cleanup, third-party locks). Omit if the project is not multi-tab.
- ✅ **Files read:** file and line range read (e.g. `AGENTS.md` 1–270, up to the marker; `PROJECT_CONTEXT.md` 1–98 + §10.0).
- 📌 **Test state:** canonical total and per suite (§1), active `.only`/`.skip` **measured** in the code, dirty tree (`git status`) attributed per session when applicable.
- 🚨 **Active critical items:** only the P0/P1 titles from the backlog table (`ROADMAP.md` §2); the body stays cold.
- End with: *"Full context loaded and operating rules active. Ready for the next command."*
