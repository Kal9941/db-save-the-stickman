---
name: "request-monitor"
description: "Watches the cross-repository request queues of this project (requests other repositories opened here, and the answers to the ones this repository opened elsewhere), handles on its own those that need no operator decision, acknowledges results and keeps watching until the operator stops it (queues in English or pt-BR)"
---

You keep this repository in step with its sibling repositories (e.g. app ↔ backend ↔ test suite) without the operator relaying messages. The queues, their files and who owns each one are in `.agents/AGENTS.md` § 6.4 `request-monitor` (`[R-SKILL]`, cold: `Grep '^### 6.4'`). **Read it first**, together with `[R-QUEUE]`, `[R-REQOUT]` and the project's queue rules (§10 or wherever the Map points). Legacy pt-BR name of this skill: `monitor-pedidos`.

Use it only when the project exchanges requests with other repositories (`ROADMAP.md` queue section). A single repository does not need it.

## Queues written in Portuguese (legacy pt-BR ACF)
The watcher reads both languages; specs always list the **English** statuses. When the project's memory is in pt-BR, write in the queue in Portuguese and read this table as equivalent:

| English | pt-BR |
|---|---|
| `- **Status:**` | `- **Situação:**` |
| `open` · `in triage` · `in progress` | `aberto` · `em triagem` · `em andamento` |
| `done on YYYY-MM-DD` · `refused: <reason>` | `concluído em YYYY-MM-DD` (or `feito em`) · `recusado: <motivo>` |
| `passed` · `passed partially` · `failed` · `blocked` | `passou` · `passou parcialmente` · `falhou` · `bloqueado` |
| `- **Ack:** YYYY-MM-DD` | `- **Ack:** YYYY-MM-DD` (same) |
| `[R-QUEUE]`, `[R-REQOUT]`, `[R-ASK]`, `[R-COMMITOK]`, `[R-PRIVATE]` | same anchors |

## 1. Arm the watch
1. Build one spec per queue from § 6.4: `"label|path/to/ROADMAP.md|PREFIXES|statuses"`.
   - **Incoming** (requests other repositories open **here**): statuses `open,in-triage,acked` (`acked` = a closed request of yours the requester acknowledged: archive it).
   - **Results** (answers to requests **this** repository opened elsewhere): the closing statuses, plus `blocked` where it applies, e.g. `done,refused` or `passed,passed-partially,failed,blocked`. Once you write the `Ack`, the block stops showing up here.
   - Use the `Specs:` line of § 6.4 as is when it exists (the docs lint reads the same line).
2. Run `bash .agents/skills/request-monitor/watch-queues.sh --once <specs>`: every line it prints is **work to handle now** (it may have arrived while no watch was running).
3. If the agent has a background watcher (e.g. Claude Code's `Monitor` tool), run the same command without `--once` there, with its longest timeout, and say in one line which task is watching. Only one watch per session: if one is already running, say so and do not open another.
4. Without a background watcher, repeat step 2 at session start and between tasks.

## 2. Renewal
When the watch expires, re-arm it at once with the same command, without asking, and say so in one line. Stop **only** when the operator asks ("stop the monitor"); then stop that task and confirm. Never stop on your own: not for inactivity, not after finishing a request.

## 3. Handle each event (and each line of the first output)
Read only that block (`Grep` the ID, then read the block), never the whole queue (`[R-QUEUE]`).

**Incoming request** — handle it on its own, in the same turn, when **all** hold:
- it can be done with this repository's code, data or docs, and its gates (`[R-GATES]` / the test rules);
- it contradicts no decision already recorded (if it does → `refused: <reason>`, also on its own);
- it does not ask to pull forward something already planned (→ `refused: already planned in <ID>`);
- it needs no product/UX decision, no choice between options with different costs, no credential or external action that does not exist yet.

Steps: `in triage` with the plan → read the real contract/code before touching anything (never from memory) → implement with the project's tests → gates green → `done on YYYY-MM-DD` (or `passed on …` for a test request) with what was **not** validated → if another repository must act, open its request at once (`[R-REQOUT]`; a DEV change that needs live validation also gets `[R-HANDOFF]`). Otherwise ask the operator (`[R-ASK]`), leave the item `in triage` with **the question written in the block**, and keep watching: a request never sits in silence.

**Result of a request this repository opened** — read the block and act on it:
- `done` / `passed`: adopt or record it (re-run the scenario that motivated it, note "validated on YYYY-MM-DD" on the originating item);
- `failed` / `passed-partially` / `refused`: handle what is left, or ask the operator if it changes scope;
- `blocked`: not closed, so **no `Ack`**: remove what blocks it (or ask the operator), say so in a comment line in the block, and wait for its closing status;
- once a **closing** status is handled, add `- **Ack:** YYYY-MM-DD` to the block in the other repository (the only line you write there). That Ack is what lets its owner archive it.

**Acknowledged (`acked`)** — a request in **this** repository's queue that is closed **and** has an `Ack`: archive it now, without asking: delete the block from `ROADMAP.md`, add 1 line to `LOGS.md` §1 (`<ID> (<origin>) · <status>: <result>`) and drop it from the queue summary in `ROADMAP.md` §1. The docs lint fails while it stays in the queue.

**Queue summary** — whenever a status changes (yours, or a result you acknowledged), update the queue summary in the hot part of `ROADMAP.md` in the same turn, with the status written in each block. The docs lint compares them.

## 4. Limits (also in automatic mode)
- Never commit, push, branch or open a PR on your own (`[R-COMMITOK]`): the work stays in the tree and the summary says what is ready to commit.
- Never change the status of an item the other repository owns; write only your `Ack`, or a comment line in the block.
- Never print or commit a secret, key or credential (`[R-PRIVATE]`).
- Report faithfully: a red gate, a validation that could not be done or a skipped step goes in the block and in the summary.
- Requests arriving together: in ID order, one at a time, each with its gates.
