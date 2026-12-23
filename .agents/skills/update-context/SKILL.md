---
name: "update-context"
description: "Syncs .agents/ at the end of a session following the hot/cold pattern: lessons go to the topic's cold section, backlog to table + body, history to LOGS.md; cleans up leftovers and locks and runs the docs lint"
---

You are a Documentation Engineer and QA Lead. Critically review this session's history and update the `.agents/` files **incrementally**, respecting the hot/cold pattern: the hot part (above `<!-- end-hot -->`, legacy `<!-- fim-quente -->`) only grows when a rule changes the action of **every** turn; everything else goes into the topic's cold section or into `LOGS.md`.

This skill is generic. Section numbers below are the template's: when `AGENTS.md` has a `**ROADMAP map:**` line (`[R-SKILL]`, hot part), use its numbers instead (a project with no session rows skips the §4 steps). Project-specific rules (which counts, which README, which locks, which lint) are in `.agents/AGENTS.md` › "Project specifics for the skills" (`[R-SKILL]`) › this skill's subsection (`Grep '^### 6.2'`, it lives in the cold part; legacy name: `atualiza-context`) — read it first, together with `[R-DOC]` and `[R-SYNC]` from the hot part.

## Containment guidelines (zero noise)
- **No conversational history:** no attempts, wrong commands or step-by-step. Only the final consolidated rule/fact.
- **Surgical edits:** change only the blocks needed; never rewrite a whole file, duplicate a title or create a generic section.
- **Fact, not inference:** only what was actually measured, decided or handled in the session.
- **Rewrite in place:** a superseded rule is replaced; never stack "Update (date)" under the old one.
- **Short lines and one fact in one place:** respect the lint ceilings; do not repeat the same fact in two files — the second one only points (`see X §n`).
- **Before writing to `LOGS.md`:** `Grep` the issue/PR number and the `#<ctx>.<index>`; if an entry already exists, complete that line (new date/tab/result), never create a second one.

## 1. Leftover cleanup (mandatory)
Remove what does not belong in the repository: loose dumps/snapshots (`last-failure-dom.html`, `*.tmp`, `*.log`, JSON outside canonical fixtures), orphan reports, throwaway diagnostic specs/files (`zz-*`, `test-temp.*`, `draft_*`), editor backups (`*~`, `*.bak`, `.DS_Store`). Check `git status` before and after.

## 2. Where each thing goes
| What the session produced | Goes to | Format |
|---|---|---|
| Technical lesson (mock, selector, timing, app behavior, diagnostic technique) | **cold section** of the topic in `AGENTS.md` — find it through the Reading map | 1 line: symptom → cause → rule, date `YYYY-MM-DD`, issue/PR. Topic without a section → create the cold section **and** its Map row |
| New discipline rule, requested by the operator, valid for every turn | **hot part** of `AGENTS.md` (§0 checklist or governance table) | 1 line. The only thing that justifies growing the hot part |
| System fact (route contract, permission, business rule, schema) | matching cold section of `PROJECT_CONTEXT.md` | a row in the section's table; never narrative |
| Test created/changed/removed | `PROJECT_CONTEXT.md` §1 (count) + §10.x (row with `L:` checked by Grep, `[SKIP]`/`[ONLY]` tags); every other line with the count: `Grep 'R-COUNT'` in the repository's `.md` files (`ROADMAP.md` §1, README, `docs/`) | same text in both inventories |
| New backlog item | `ROADMAP.md` §2 (table) **+** §5 (body) | table: `\| <PRIO>-NN \| title \| 1-line summary \| §5 <ID> \|`; body: `#### <ID> · title` + the detail. ID = next one for that priority |
| Backlog item that changed | `ROADMAP.md` §5 (body) | table only if the title/summary changed |
| Item delivered / validated | leaves §2 and §5 → `LOGS.md` §2 | ≤ 3 lines: date, issue/PR, result, tests |
| Sign-off (`.only` removed after "ok"), revalidation, `.skip` re-enabled, fix or rule change outside the backlog | `LOGS.md` §1 | 1 line, most recent on top |
| Result of a request **this** repository opened, handled in the session | `- **Ack:** YYYY-MM-DD` in its block, in the other repository's queue | 1 line, nothing else changed there |
| Request in **this** repository's queue that is closed **and** has an `Ack` (`[R-QUEUE]`) | leaves the `ROADMAP.md` queue → `LOGS.md` §1 | 1 line: `<ID> (<origin>) · <status>: <result>`; `ROADMAP.md` §1 lists only open or unacknowledged requests |
| Current `.only`/`.skip` state | `ROADMAP.md` §1 + inventory tags | state only, no history |
| Change to a hook, skill, agent script or test architecture | cold section of the topic in `AGENTS.md` + README (agents/architecture section) | 1 line each |

## 3. Closing the session (this skill usually runs before closing the tab)
1. `grep -n "it\.only\|context\.only"` in the files touched by **this** session — an `.only` already signed off goes; an `.only` pending "ok" stays and is mentioned in the report. Never touch `.only`/`.skip` from another session or from the operator.
2. Own row in `ROADMAP.md` §4 (session, ISO timestamp, files, 1-line summary) covering everything this run touched.
2a. **Queues** (projects with `[R-QUEUE]`): run `bash .agents/skills/request-monitor/watch-queues.sh --once <specs of AGENTS.md §6.4>` and settle every line: `acked` → archive it (`LOGS.md` §1, block deleted); a result of yours → handle it and write the `Ack`, or say in the report why it waits; then rewrite the queue summary in `ROADMAP.md` §1 from the blocks.
2b. **Freshness** (`[R-FRESH]`): re-read `ROADMAP.md` §1 (current release, resume here, last commit) and the backlog table against what this session wrote to `LOGS.md`; fix what became false ("waits for `T-NNN`" already answered, a finished phase), then set the `Updated` date. Never change only the date to turn the lint green.
3. If `[R-SKILL]` defines a lock mechanism, clear this session's locks **after** step 2. Without a lock mechanism, §4 is the coordination.
4. Run the docs lint (`npm run docs:lint` or the project's equivalent); it also checks `LOGS.md` (dated entries, newest first, §2 ≤ 3 lines, delivered items out of the backlog table) and the queues (acknowledged requests archived, your results acknowledged, summary true) and drift (`[R-FRESH]`). If it fails, fix it before finishing — never leave it for the commit.

### 3.1 Session closing without a guaranteed commit
The commit may come right after, much later or from **another** tab, and this tab will not be there to explain. Before finishing, leave in the working tree everything the committer needs, without relying on this conversation's memory:
1. **Complete §4 row:** every file the session touched (new, changed, removed, deleted diagnostic specs), 1-line summary and the **state**: `ready to commit` or `DO NOT COMMIT yet: <reason>` (awaiting sign-off, active `.only`, intentionally red test, depends on another tab). This tab does not delete the row: whoever commits does.
2. **`Suggested commit:` on the same row:** title and bullets in the project's format and language, covering only what this tab did; whoever commits merges the messages when the commit carries more than one tab's work and checks everything against `git diff`.
3. **Docs consistent with the code:** counts, inventory (`L:` and tags via Grep) and README checked and the lint green. No "I'll update after the commit".
4. **No `.only` already signed off and, if the project uses locks, no lock from this session** (archive in §4 before releasing), so the other tab does not bump into them.
5. **Dependencies:** if the commit depends on another tab (shared file, summed count, branch in use), say so in the row.
6. **Final report** states that the commit is pending, which §4 row holds the information and what blocks it, if anything.

## Output
Summarized diff, per file, separating **hot** from **cold** touched (in the operator's language):
- **Leftovers removed:** list or "none".
- **AGENTS.md:** rules (hot) and lessons (cold, with the section) added/rewritten.
- **PROJECT_CONTEXT.md:** counts, inventory rows, system facts.
- **ROADMAP.md:** new/changed items (IDs), delivered (moved), §1 and §4.
- **LOGS.md:** entries added.
- **Lint:** result.
