# AGENTS.md — Agent Operating Rules · db-save-the-stickman

> **Updated:** 2026-12-23 · **ACF template:** v2.11.0, DEV profile (database) · **Stable anchors:** `[R-*]` = rule, `[F-*]` = flow — cite the anchor, never "item N". · **Always-check list:** §0 `[R-CHECK]`.
> **One home per fact:** rules and lessons → this file · schema, RLS, RPC contracts → `PROJECT_CONTEXT.md` · status, backlog and the `F-NNN`/`S-NNN` queues → `ROADMAP.md` · what already happened → `LOGS.md`.
> **How to read:** hot up to `<!-- end-hot -->` (the `init-project-context` skill reads only that); the rest is cold, opened on demand through the **Map** below. Section numbering is preserved on both sides.
> **Purpose:** the Supabase database of the hangman game — schema, RLS, game logic in Postgres RPCs, word seed. The Android app (`app-save-the-stickman`) talks to it directly (no own backend), so **this repo is the security boundary**. Product decisions: `app-save-the-stickman/.agents/ROADMAP.md` §8 `P0-01` (single source, never copied here).

## Reading map (on demand)
> **Hot** = everything above `<!-- end-hot -->`. **Cold** = sections below the marker, original numbering; open with `Grep '^#+ <no.>'` → `Read` from that line to the next heading. The "Read when" column is the trigger: no trigger, no read.

| Section (cold) | What it answers | Read when |
|---|---|---|
| §1.2.1 Diagnostic techniques | how to measure before assuming (`EXPLAIN`, Supabase logs, `auth.uid()` in tests) | when opening any investigation; `[F-FAIL]` |
| §1.7 `[R-TOOLS]` | inspection tools and project scripts | before choosing a command/tool in a new area |
| §2.3 Failure signatures | what each recurring Postgres/Supabase error means | `[F-FAIL]`, with the error at hand |
| §3.7 `[R-ARCH]` | schema, RLS and RPC patterns and lessons | before creating a table, policy, function or migration |
| §4.x `[R-UI]` | how the game RPCs really behave | before creating or changing a game RPC |
| §5 `[R-ERR]` | where pgTAP output and the Supabase logs are | reading a test, migration or RPC failure |
| §7 `[R-README]` | public README standard | before editing `README.md`; a test count, tool version or CI change |
| §7.1 `[R-CHECKLIST]` | fixed status board format | the operator asks for "checklist", "status", "what is left" |
| §10 Queues with the app and the suite | `[R-REQRECEIVED]` (`F`/`S`), `[R-DBTOAPP]` (`B`), entry format | an `F`/`S` request arrived; a contract change affects the app; seed change affects the suite |
| §11 `[R-README]` (status) | README "Project status" sync | before **every** `git commit` |
| §12 Editing docs by tool | UTF-8/LF, mojibake, PowerShell pitfalls | editing `.agents/*.md`, `README.md` or `docs/*.md` by script |
| `PROJECT_CONTEXT.md` §6+ | business rules in SQL, RLS matrix, RPC contracts, inventory | see that file's Map |
| `ROADMAP.md` §5 / §6 | `F-NNN` and `S-NNN` queues with status | session start and whenever the monitor warns: `Grep "Status:\*\* open\|in triage\|in progress"` |
| `ROADMAP.md` §8 | body of each backlog item | when picking an item from table §3 (`Grep "#### <ID> "`) |
| §6.2–§6.4 `[R-SKILL]` | project specifics of `update-context`, `pre-commit` and `request-monitor` | when that skill runs (it opens its own subsection with `Grep '^### 6.2'`, `'^### 6.3'`, `'^### 6.4'`) |
| `LOGS.md` (Grep by date, `F-`/`S-`/`B-NNN`, migration) | what was applied, validated, discarded on purpose | (1) operator cites something done → check first; (2) a "validated" item breaks; (3) `update-context` before writing |

---

## 0. Core Guidelines — always check `[R-CHECK]`
Operational discipline checklist, valid for **every** turn, whatever was asked.

| When | Check |
|---|---|
| Session start | read only the hot part (`[R-SKILL]` §6.1); measure the real state (`git status`, `supabase migration list`, queues) |
| Any doubt, choice or confirmation that depends on the operator | `[R-ASK]`: always through the question tool (`AskUserQuestion`), objective options, the recommended one first with "(Recomendada)", last option free text; up to 4 per call; never ask what code, docs or disk answer. |
| Before coding | `[R-EVID]`: evidence first (error, `EXPLAIN`, real schema), never guess; `[R-CRIT]`: assess the operator's suggestion before implementing |
| Reading or updating a request queue (here or in a sibling repository) | `[R-QUEUE]`: `Grep` the open statuses only (`Status:\*\* (open\|in triage\|in progress\|blocked)`), never read a whole queue; when you handle the closing result of a request **you** opened, add `- **Ack:** YYYY-MM-DD` to its block (never on `blocked`, which is still pending); a closed **and** acknowledged request in **this** repository's queue leaves `ROADMAP.md` and becomes 1 line in `LOGS.md` §1 |
| Session start, and whenever `init-project-context`/`update-context` runs | `[R-REQRECEIVED]` (§10), `[R-QUEUE]`: `Grep` the open items of `ROADMAP.md` §5 (`F-NNN` from the app) and §6 (`S-NNN` from the Appium suite) — every `open` item is triaged in this session. |
| Operator asks for a **checklist**/status | `[R-CHECKLIST]` (§7.1): fixed format, queues re-read on disk. |
| Operator asks to **commit** (never commit otherwise, `[R-COMMITOK]`) | `[R-PUSH]`: commit on a branch, push, open the PR and merge by the policy of §6.3 in the same turn; never a commit straight on `main`. |
| Before **every** `git commit` | `[R-PRIVATE]`: the repo is going **public** (recruiters, operator 2026-12-13) — `bash .agents/check-private.sh` must print `OK` (no tracked file matching `.gitignore`, every sensitive path class ignored, no key/token/project ref in the staged diff). A new kind of sensitive file → add it to `.gitignore` **and** to the script's path list in the same commit. Never commit the project ref/URL, keys, real user ids/emails (fixtures use `example.com` and placeholder UUIDs; real dev copies end in `.local.sql`). A secret that reached any commit is **rotated**, not just removed (history stays public). |
| Before **every** `git commit` | `[R-README]` (status, §11) checked against `ROADMAP.md` §1–§2. |
| Reporting a test or gate run | `[R-RESULT]`: command + passed / failed / skipped / flaky / not run. Zero tests executed, or fewer than expected, is not a pass |
| Changing, skipping or deleting an existing test | `[R-TESTGUARD]`: only when the requirement changed or the test itself is proven wrong (`[R-CAUSE]`); name the test and the reason in the summary. Never delete, loosen, skip or special-case one to go green; if test and spec conflict, stop and ask |
| Before a destructive or irreversible operation (drop, `reset --hard`, force-push, bulk delete, resource destroy) | `[R-DESTRUCT]`: the operator's OK for that exact target, in **any** environment; look at what will be lost first. An OK for one target does not cover the next. No need to ask when nothing is lost: temporary folders, build output, throwaways this session created, a local database rebuilt from migrations and seed |
| Before writing a function, component, page object, step or helper | `[R-REUSE]`: search for an existing one and extend it; a replacement removes what it replaces in the same change |
| Adding a dependency | `[R-DEPS]`: only if the current stack cannot do it; confirm the exact name in the official registry, pin it, commit the lockfile, name it in the summary |
| Fixing a failure | `[R-DIAG]`: 2 attempts on the same cause or 3 fixes on the same target → stop and ask; `[R-CAUSE]`: real defect × test/environment error |
| Writing or changing a test count anywhere | `[R-COUNT]` (§1.1 `R-TEST`): the line ends with `<!-- R-COUNT -->`; after a change, `Grep 'R-COUNT'` and update every anchored line in the same turn |
| Closing the turn | `[R-SYNC]`: docs synced in the same turn (`PROJECT_CONTEXT.md` §8 on any RPC change); summary of what was touched (`[R-TOUCHED]`) |
| Writing a comment, commit or doc | `[R-COMMENT]`: English (seed content and user-facing error messages in pt-BR); `[R-COMMIT]`: Conventional Commits in English, no AI attribution |
| First action of every session | `[R-START]`: run `init-project-context` before reading an issue, investigating or editing, even when the operator opens with a direct request |
| Any mention of `update-context` or `pre-commit` | `[R-SKILL-MANUAL]`: they run only when the operator asks; never invoke or offer them on your own (`request-monitor` is armed at session start, §6.4) |
| Reading an issue or PR | `[R-READ]`: the body **and every comment**, plus linked PRs; decisions often live in the comments |
| Any turn that touches a `ROADMAP.md` item | `[R-BACKLOG]`: keep it true in the same turn: a delivered item leaves the table for `LOGS.md` §2, an obsolete one is removed with the reason |
| Closing a turn that changed a status, a session row or a file copied from ACF | `[R-FRESH]`: no fact outlives its source. (1) `ROADMAP.md` §1 and the backlog text match what `LOGS.md` just received, then the `Updated` date changes; (2) §1 queue lines keep only what is open or unacknowledged; (3) linter, skills and the ACF version in this header change together. The docs lint blocks on each of them |

### 0.1 Maintaining this knowledge base `[R-DOC]`
- **Single source of truth = `.agents/`.** On conflict with other agent files, `.agents/` wins. Product decisions live in the app repo; never copy them here, cite `D-xx`.
- **Hot × cold:** each file has the `<!-- end-hot -->` marker; a new lesson goes to the cold section of its topic; backlog item = 1 row in `ROADMAP.md` §3 + body in §8; history in `LOGS.md`. Every numbered cold section has its row in the Map, with a "Read when": write or delete both together.
- New lesson = 1 line (symptom → cause → rule), dated, with `F`/`S`/item ID. A superseded rule is rewritten in place.
- `node .agents/lint-agents.js` (called by `pre-commit`) must be green; never work around it.
- **Profiles (ACF 2.2.0):** §0 holds the rules of every turn; the `<!-- QA -->` blocks (§0.2, §3.3–§3.6) are for test suites, the `<!-- DEV -->` blocks (§0.3, §3.7) for code that ships. This project is DEV.
- **`LOGS.md`:** §1 = one dated line per event (validation, sign-off, closed request, fix or rule change outside the backlog); §2 = only delivered backlog items, ≤ 3 lines each; §3 = undated or pre-ACF history. Newest first; the lint checks dates, order, size and that a delivered item left the backlog table.

<!-- DEV -->
### 0.3 DEV profile — always check `[R-CHECK-DEV]`
| When | Check |
|---|---|
| Any schema/RLS/RPC change | `[R-SEC]` (§1.1): the client is untrusted; RLS on every table; game state and scoring only through `security definer` RPCs with `search_path` pinned; never a service-role key in the repo. **Every change is a new migration** (`[R-MIGR]`); a pgTAP test proves grant **and** denial (`[R-TEST]`). |
| Applying to a remote project | `[R-ENV]`: `dev` only, by me, after `supabase test db` green locally, then `supabase test db --remote --yes` there (authorized by the operator, 2026-12-23); **`prod` only when the operator asks**, never on my own. |
| A change alters a contract the app uses (RPC signature/return, table the app reads, error code) or the app must adopt something | `[R-DBTOAPP]` (`[R-REQOUT]`, §10): open a `B-NNN` in `app-save-the-stickman/.agents/ROADMAP.md` §6 **at once, without asking**; never break a contract silently. Prefer additive changes; a breaking change needs the operator's OK (`[R-ASK]`). |
| Implementing a migration, RPC or fix | `[R-TDD]`: a fix carries a pgTAP test **seen failing** before it; a new migration or RPC has tests for its acceptance criteria, one error path and the **denied** path (`[R-TEST]`). Run the tests that cover the touched objects, not only the new one |
| Writing or changing error handling | `[R-ERRPATH]`: never swallow an error or return a default, mock or placeholder in its place unless the contract says so; a changed handler has a test of its error path |
| Before applying to `dev` or proposing a commit | `[R-GATES]`: `supabase test db` green locally **on the final diff**, reported as `[R-RESULT]` (and on `dev` after the push, `[R-ENV]`); a red gate is reported, never hidden |
<!-- /DEV -->

---

## 1. Agent governance

### 1.1 Conduct `[R-GOV]`
| Anchor | Rule |
|---|---|
| `R-EVID` | Before coding: real error, real schema (`supabase db diff`, `\d`), never guess. |
| `R-CRIT` | Critically assess every suggestion; raise a more robust approach before implementing. |
| `R-PLAN` | Schema design changes only with explicit approval. Pre-authorized: docs sync, opening `B-NNN` (`[R-DBTOAPP]`). |
| `R-DELTA` | A fix = the smallest migration; refactoring is a separate proposal. |
| `R-CAUSE` | Separate database defects from test/environment defects; never force green. |
| `R-COMMIT` | Conventional Commits (`feat`/`fix`/`refactor`/`chore`/`docs`/`test`) in English; single quotes inside; **never** an AI attribution. |
| `R-COMMENT` | SQL comments, docs and commits in English; seed words, hints, categories and user-facing error text in pt-BR. |
| `R-TOUCHED` | Every turn summary lists what was created/changed (migration, function, policy, test). |
| `R-SEC` | RLS enabled on every table in `public`; default deny. Clients never `insert`/`update`/`delete` game, score or profile-points rows: only `security definer` functions with `set search_path = ''` and fully qualified names, which check `auth.uid()`. A function never returns the hidden word before the game ends. No secret (service-role key, DB password) in the repo or in logs. |
| `R-MIGR` | Schema changes only through `supabase migration new <name>`; an applied migration is never edited (fix = new migration). The seed (`supabase/seed.sql`) is idempotent; production word changes ship as migrations (`D-11`). |
| `R-TEST` | Every table policy and RPC has pgTAP tests in `supabase/tests/` proving the allowed **and** the denied path (anon, other user, guest vs. logged-in). `[R-COUNT]`: canonical count = static pgTAP assertions per file (`plan(n)`) + `node:test` tests of the word tooling (details in §1.5). `[R-ONLY]`: no isolation or skip mark (`.only`, `skip`, `todo`) is ever committed. |

### 1.2 Diagnostic budget `[R-DIAG]`
| Trigger | Limit | Action when reached |
|---|---|---|
| Same presumed root cause | 2 attempts in a row | stop and escalate |
| Fix attempts on the same target | 3 | ask the operator |
| Reading/searching without a hypothesis | 5 to 8 calls per turn | stop, report and align |

### 1.3 Execution `[R-RUN]`
- Local: `supabase start` (Docker), `supabase db reset` (migrations + seed), `supabase test db` (pgTAP). Remote dev: `supabase db push --linked` after local green (`[R-ENV]`).
- Never edit the operator's config (`supabase/.env`, `.env`, linked project refs); never print keys.

### 1.4 Multi-session `[R-MULTI]`
- Not applicable: single session. Before committing, `git status`/`git diff` only.

### 1.5 Documentation sync `[R-SYNC]`
- **Test count `[R-COUNT]`:** source = the Total row of `PROJECT_CONTEXT.md` §1 (tests only, one row per type). A line that states the total, in any `.md`, ends with `<!-- R-COUNT -->`; one that states a type, with `<!-- R-COUNT: pgTAP -->` or `<!-- R-COUNT: node:test -->` (in a table, inside the last cell). New mention = its anchor in the same edit; never in a code block. After adding or removing tests: recount, then update every line `Grep 'R-COUNT'` finds; the lint compares them. `LOGS.md` keeps the number of its day.
- New/changed RPC, table or policy → `PROJECT_CONTEXT.md` §7 (RLS matrix) / §8 (RPC contract) in the same commit — the app and the suite read the contract **there**.
- Delivered item → `[x]` in `ROADMAP.md` §2, ≤ 3 lines in `LOGS.md` §2; `F`/`S` handled → `done on YYYY-MM-DD`.
- Closed request (`[R-QUEUE]`) → stays in the queue until the requester adds `- **Ack:** YYYY-MM-DD` (its monitor must see the closing status); then it leaves `ROADMAP.md` as 1 line in `LOGS.md` §1 (`<ID> (<origin>) · <status>: <result>`). `ROADMAP.md` §1 lists only open or unacknowledged requests.

---

## 2. Canonical flows

### 2.1 Create or change a table/RPC `[F-CREATE]`
0. Check the Map; read the product decision (`D-xx`) in the app repo.
1. Already exists or discarded on purpose? Grep `PROJECT_CONTEXT.md` §8 and `LOGS.md`.
2. Write the pgTAP test first (allowed + denied), then the migration.
3. `supabase db reset && supabase test db` green → push to `dev` (`[R-ENV]`) → `PROJECT_CONTEXT.md` §8 → `B-NNN` to the app if the contract is new/changed (`[R-DBTOAPP]`).

### 2.2 Fix a failure `[F-FAIL]`
0. Read the evidence (error code, Supabase logs, failing pgTAP output). 1. Classify: environment · migration · RLS · function logic · seed. 2. Minimal fix `[R-DELTA]` → validate → report `[R-REPORT]`.

### 2.4 Failure report `[R-REPORT]`
(1) category; (2) evidence; (3) 1–3 ranked hypotheses; (4) proposed action; (5) collateral impact (app/suite contracts).

---

## 3. Writing standards

### 3.1 Structure `[R-POM]`
- `supabase/migrations/<timestamp>_<name>.sql` · `supabase/seed.sql` (dev/test data, idempotent) · `supabase/tests/<area>.test.sql` (pgTAP) · `supabase/config.jsonc` (CLI 3.x; no longer `config.toml`). Supabase CLI runs through `npx supabase` (no global install). Function names `snake_case` verbs (`start_or_resume_game`, `guess_letter`); errors raised with a stable `errcode`/hint the app maps to pt-BR messages.

---

## 6. Project specifics for the skills `[R-SKILL]`
> Generic skills in `.agents/skills/`; `request-monitor` watches the queues (§6.4). `[R-SYNC]` = §1.5 · `[R-DOC]` = §0.1 · `[R-MULTI]` not applicable.

**ROADMAP map:** backlog table §3 · item details §8 · session rows: none (single session; §4 = open decisions) · queues §5 (`F`), §6 (`S`) · release plan §2.

### 6.1 `init-project-context`
1. Single session, no tab label.
2. Besides the hot part, read `PROJECT_CONTEXT.md` §10.0 (`[HOT]`).
3. **Queues on disk:** `Grep "Status:\*\* open\|in triage\|in progress"` in `ROADMAP.md` §5 (`F`) and §6 (`S`) — every `open` is triaged now; `B-NNN` I opened in `app-save-the-stickman/.agents/ROADMAP.md` §6 (status belongs to the app). **Always arm `request-monitor`** (invoke the skill) before the report, even with every queue empty — never skip it on my own judgment (usage cost included); only the operator can waive it.
4. **Environment, check only:** `docker ps` (local stack up?), `supabase status`, `supabase migration list --linked` (dev in sync with the repo?).
5. **Report:** ✅ files read · 📌 current release and what is left · 🚨 §3 titles · 📬 `F`/`S` open, `B` pending · 🗄️ local stack and dev sync. Close with *"Full context loaded and operating rules active. Ready for the next command."*
- §6.2–§6.4 live in the cold part: only their skill reads them.

---

<!-- end-hot -->

# On-demand sections (cold) — open through the Map; original numbering preserved

### 6.2 `update-context` (cold: read by the skill itself)
- Residues: dumps (`*.dump`, `*.sql` outside `supabase/`), `*.tmp`/`*.bak`. Stop containers only if I started them.
- `[x]` only with `supabase test db` green and the migration applied to `dev` in the session.
- Before closing: `supabase test db`; `node .agents/lint-agents.js`.

### 6.3 `pre-commit` (cold: read by the skill itself)
- Environment flags: none. `[R-PRIVATE]`: after `git add`, `bash .agents/check-private.sh` must print `OK` (replaces the manual secret grep).
- Docs: lint green; `[R-README]` status; `PROJECT_CONTEXT.md` §8 in the same commit as any RPC change; no `F`/`S` `done` without its `LOGS.md` entry.
- Message `[R-COMMIT]`; `git add` by named file.
- **Branches:** the main branch is `main` and changes only through a pull request. A large feature (several items or sessions) gets one feature branch that collects the work; everything else is a short branch and its PR at once. Names: `<type>/<short-name>`.
- **Merge policy:** `auto-on-green` (operator, 2026-12-22): the agent merges when CI is green; a PR with no CI check waits for the operator.
- **Merge:** squash, with the PR title as the commit title, and the branch is deleted. Never merge a red PR, one in conflict or one with a pending review or question.
- Blocking checks: docs lint green; `supabase test db` green; `bash .agents/check-private.sh` OK.

### 1.2.1 Measurement and diagnostic techniques `[R-DIAG]` (cold)
- Auth 500 `unexpected_failure` reported by the app (2026-12-20, F-016) → the real cause is only in the Auth logs → `npx supabase logs --remote --service auth --since 6h --search <request_id/error_id> --output-format json` (read-only) shows the upstream error (there: Gmail SMTP `535 BadCredentials`, account cancelled).

### 1.7 Inspection tools `[R-TOOLS]`
| Tool | Use |
|---|---|
| `supabase` CLI | local stack, migrations, `db diff`, `test db`, push to dev |
| `supabase db query --remote --read-only` | read-only SQL on `dev` (runs as `supabase_read_only_user`). In agent mode `db push --linked` and `test db --linked` stop with `HostedMutationConsentRequiredError`: rerun with `--yes` only under `[R-ENV]` (operator's OK or an approved plan that pushes to `dev`) |
| Auth config on `dev` (2026-12-13, F-004/S-002) | dashboard only, by the operator: `supabase config push` would overwrite remote auth (Google provider, rate limits) with `config.jsonc`; mirror dashboard values in `config.jsonc` by hand. `/auth/v1/settings` shows providers and `anonymous_users`, not manual linking or rate limits |
| Supabase dashboard (dev) | logs, auth users, RLS inspection |
| `psql` on the local stack | `\d`, `EXPLAIN ANALYZE`, `set role authenticated` + `request.jwt.claims` to impersonate |
| `supabase/words/*.js` | `validate.js <pool.json> [--per-difficulty N] [--exclude other.json]` (no AI; a pack `{version, words}` also accepted) · `build-migration.js <pool.json> <migration.sql>` · `evaluate.js` (blind hint check; `--model haiku --batch 10` = 4 calls per 10 words, `--limit N` for pilots; costly: see `[R-ARCH]` word pool) · tests `node --test supabase/words/lib.test.js` |
| Supabase CLI in agent shells | always `< /dev/null`: `migration new` reads the SQL from stdin when it is not a TTY and hangs inside `$( )` or a pipe (2026-12-12, again 2026-12-20, Q-03) |
| `.agents/check-private.sh` | `[R-PRIVATE]` pre-commit privacy check (tracked-but-ignored files, ignore coverage, secrets in the staged diff); exit 1 on any finding |
| `supabase db query -f` | runs ONE command: wrap multi-statement scripts in a `do $$ … $$` block (S-001 dev script, 2026-12-12) |

### 2.3 Failure signatures
| Symptom | Probable cause |
|---|---|
| `function plan(integer) does not exist` on `supabase test db --remote` (2026-12-11, R1-02) | CLI connects as `cli_login_postgres`: no USAGE on `extensions`, `search_path` without it. Every test file starts with `set local role postgres` + `set local search_path = public, extensions`, and returns from a client role with `set local role postgres`, never `reset role`. |

### 3.7 Architecture and implementation lessons `[R-ARCH]`
| Layer / topic | Rule | Why |
|---|---|---|
| Grants (2026-12-11, R1-02) | Supabase grants ALL on new `public` tables/sequences/functions to `anon`/`authenticated`; the core migration revokes that by default privileges for role `postgres`, so **every new table/function must grant explicitly** what clients need. `PUBLIC` keeps the global EXECUTE default on functions → each new function also needs `revoke execute ... from public`. | a per-schema default-privilege revoke cannot remove a global default; RLS alone is not relied on |
| Word pool (2026-12-12, R1-03) | Hints are checked against the word as a **whole word** (`PÉ` inside "perna" is fine); blind rule 3 shows hint 1 **without** the length pattern (operator); seed words never reuse test fixtures (`AÇAÍ`, `PÉ-DE-MOLEQUE`, `JABUTICABA`). Evaluation cost: generate + `validate.js` with no AI, pilot ~20 words before a full run, batch words per session, concurrency ≤ 4, ask the operator before any full re-run. | R1-03 used ~3,000 `claude -p` calls (limit hits, mid-run rule change, full system prompt per call) |
| Practice pack (2026-12-14, F-008) | Online pool and offline pack never share a word (D-24): `validate.js` with `--exclude` both ways on any change to either; dev QA words are refused in both. Blind check with `--model haiku --batch 10`: 150 words in ~100 calls; first pass ~60% (hint 1 gives away famous medium words; translations such as `pipa` for KITESURFE; spelling variants like RÚGBI/Rugby, CUSCUZ/cuzcuz → replace the word). Haiku answers are noisy: read the guesses before rewriting. | R1-03 cost (~3,000 calls) vs. ~100 here |
| Lazy state change (2026-12-13, F-006) | A `raise` rolls back every write of the same call: an RPC cannot both persist a state change and fail. Persist it in non-raising paths (`start_daily`, `daily_status`, `get_game` → `expire_stale_daily`) and only raise in the moving ones (`guess_letter`/`use_hint` → `JF011`). | first draft finished the stale daily game and raised in the same call |
| Guest vs. logged-in (2026-12-13, F-005) | Login-only RPCs check `private.is_anonymous(auth.uid())` (`auth.users.is_anonymous`; unknown id = anonymous), never the JWT claim; pgTAP fixtures set `is_anonymous` on `auth.users`. | the table is the source of truth and survives a guest → Google link |
| Additive JSON (2026-12-13, F-006) | The app decodes RPC JSON with `ignoreUnknownKeys` (`app-save-the-stickman` `GameRepository`/`ConfigJson`), so new keys are additive; `game_start.test.sql` pins the exact state keys and must gain each new one. | `kind` broke only that test |
| Derived scores (2026-12-14, F-009) | A value that depends on other games at finish time (streak, its bonus) is stored on the finished game as a snapshot, never recomputed on read: `private.game_state` rebuilds `breakdown` on every read, only `total` comes from the row. | a computed streak would change old breakdowns the next day |
| Shared `dev` data (2026-12-14, F-009; 2026-12-18) | Remote pgTAP runs see real players' games of today: an assertion on a daily/weekly position counts only the existing rows that rank ahead under the same tie-break (`daily.test.sql` `pos_base`: perfect winners), or compares positions relatively. | `daily.test.sql` failed on `dev` twice |
| Before/after comparisons on `dev` (2026-12-23, S-009) | A pgTAP file that compares all other players before and after runs in `begin transaction isolation level repeatable read;`: guests created meanwhile by the suite are not seen. | `qa_reports.test.sql` failed on `dev` on and off |
| Daily word in tests (2026-12-25, F-021) | A query on `daily_words` by day also filters by language: `dev` has one row per language as soon as somebody opens the daily game in it. | `daily`, `qa_streak` and `streak` tests failed on `dev` only |
| Remote CLI commands (2026-12-21, S-008) | Never run two `supabase ... --linked`/`--remote` commands at the same time: one of them failed with `28P01` for `cli_login_postgres` after ~3 min of retries; alone it passed. Likely cause: each command resets that temporary role's password. | `test db` and `migration list` in parallel on `dev` |
| English and Spanish words (2026-12-24, F-018) | `evaluate.js --lang en\|es --model haiku --batch 10` and `validate.js --lang en\|es` (`--partial` for a draft); prompts in `prompts.js`. The verdict `universal` refuses regional terms: check it with a few known ones (SOCCER, AGUACATE) after any prompt change. Hint 1 of a medium or hard word must fit many things of its category ("Country in Asia", "We have two"), never what is typical of it ("Happens without warning" = earthquake); hint 2 carries the strong clue. Skip words with another common name in some country. | first pass 61% before this hint style, 75% after it (379 words); ~376 haiku calls for 600 words; 18 of 18 controls refused |
| Spanish words with a second name (2026-12-25, F-018, operator) | A word of any category refused only for `universal` is accepted when every country understands it and it does not change meaning; add `waived` with the reason to its last entry in the evaluation file. | 12 of 15 fruits of the practice pack were refused, almost all for a second name |
| Spanish word choice (2026-12-24, F-018) | Fruits are the hardest category: most common ones change name by country (FRESA, PIÑA, SANDÍA, PALTA) or have a second meaning (COCO). Prefer imported names; replace a word refused for `universal` instead of rewriting its hints. | 21 of the 60 Spanish refusals were `universal` |
| Limits by day and week in tests (2026-12-24, S-011) | Fix "today" by replacing `private.brt_today()` inside the test transaction (a Wednesday of last week): on a Monday the week holds only today, so the daily limit would hide the weekly one. | `nickname_reports.test.sql` |
| `prod` without one pending migration (2026-12-24, F-019) | `db push` sends every pending file: copy `supabase/migrations` to a temporary folder without the file to hold back, then `db push --workdir <copy> --remote=<ref>`, dry run first. The held file must be newer than the ones sent. | English and Spanish words kept out of `prod` |
| Ack during a commit (2026-12-24, F-019) | Another session may write an `Ack` in this tree between the lint and the commit: run the docs lint again after `git add`, right before committing. | PR #7 first CI run red on `[R-QUEUE]` |
| SQL given to `db query` on Windows (2026-12-25) | Pass the query in one line (`tr '\n' ' '`), without `--` comments: a query with line breaks reaches the server empty. | `syntax error at end of input`, `LINE 0` |
| `dev` × `prod` comparison (2026-12-25) | Compare hashes per function, column, policy, index and word group with a read-only query on both. Expected differences: 3 `test_only` words, player data and `rls_auto_enable()`, which exists only on `dev` and is not from this repo. | Avoids reading a normal difference as a missing migration |
| Hosted runs need consent (2026-12-23, F-017) | Supabase CLI 3.8.0 refuses `test db --remote` in agent mode without `--yes` and says to ask the user first: the operator authorized it for `dev` for good (2026-12-23), always after local green; `prod` still needs a request each time. `--linked` is deprecated, use `--remote`; `db query --read-only --remote=<ref>` checks a project without changing it. | `HostedMutationConsentRequiredError` |
| Private word pool (2026-12-18) | Word migrations and `supabase/words/*.json` are git-ignored (public repo): a new word batch gets its paths in `.gitignore` and in the `check-private.sh` list before the first commit; tests build their own fixture words, never rely on the pool. | public hardening |
| Account deletion (2026-12-20, F-015) | `delete_my_account()` deletes only the `auth.users` row and relies on cascades: every table holding a user's rows references `auth.users (id)` or `public.profiles (user_id)` `on delete cascade`, and `account_deletion.test.sql` counts the rows per table (`pg_temp.rows_of`) — a new user table is added there in the same migration | a table without the cascade would keep a deleted player's data (Play policy, D-50) |
| QA data on `dev` (2026-12-12, S-001) | Pool tests count only `not test_only` words; pgTAP fixtures never reuse dev QA names (`Teste QA`, `BALÃO`, `PORTA-RETRATO`, `PÃO DE MEL`) because `test db --remote` runs against that data. QA powers are gated by `private.test_players`, empty in every migration; dev rows come only from `supabase/dev/*.sql`, real UUIDs never committed. | the first QA script run broke `words.test.sql` and collided with `schema.test.sql`'s `GUARDA-CHUVA` |

## 4. System heuristics `[R-UI]`
### 4.1 Game RPCs
- (no heuristics recorded yet)

## 5. Reports and diagnostics `[R-ERR]`
- CI: `supabase test db --debug` prints every assertion (`pg_prove --verbose`); `scripts/junit.js` turns it into JUnit (artifact `junit`, 90 days) and into the Allure report on GitHub Pages (branch `gh-pages`, never delete it: it holds the trend). The report is **public** and has no `words.test.sql`.
- pgTAP output from `supabase test db`; Supabase logs (Postgres, Auth) on the dev project.

---

### 6.4 `request-monitor` (cold: read by the skill itself)
| Label | Direction | File (`ROADMAP.md` of…) | Prefixes | Statuses watched |
|---|---|---|---|---|
| incoming | app → here | `.agents/ROADMAP.md` §5 | `F` | `open,in-triage,acked` |
| incoming | suite → here | `.agents/ROADMAP.md` §6 | `S` | `open,in-triage,acked` |
| results | here → app | `../app-save-the-stickman/.agents/ROADMAP.md` §6 | `B` | `done,refused` |
- Specs: `"incoming|.agents/ROADMAP.md|F,S|open,in-triage,acked" "results|../app-save-the-stickman/.agents/ROADMAP.md|B|done,refused"`.
- Handled on its own: a new/changed RPC, policy, index, seed or test data that follows a decision already taken, with no product/UX choice, no conflict with `[R-SEC]` (a request that weakens it is `refused` with the reason) and no external credential missing. Steps: `in triage` with the plan → pgTAP test first (allowed + denied) → migration → `supabase db reset && supabase test db` green → push to `dev`, never `prod` (`[R-ENV]`) → `PROJECT_CONTEXT.md` §7/§8/§9 → `done on YYYY-MM-DD` → if the app must adopt something, open a `B-NNN` (`[R-DBTOAPP]`); for an `S-NNN`, list the fixed data in `PROJECT_CONTEXT.md` §9.
- Always asks the operator: everything else; never edit an item another session already triaged (comment instead).

## 7. Public README standard `[R-README]`
- Same standard as the other repositories of Kal9941 (`app-save-the-stickman/.agents/AGENTS.md` §7 is the copy to follow); the "Project status" block lives in the `🔮 Roadmap` section (§11 here). Never the project URL, keys or real user data.

### 7.1 Status board `[R-CHECKLIST]`
One monospaced code block, read on the spot: blocks `RELEASES` (`ROADMAP.md` §2) · `REQUESTS FROM THE APP (F)` (§5) · `REQUESTS FROM THE SUITE (S)` (§6) · `REQUESTS TO THE APP (B)` (status from `app-save-the-stickman/.agents/ROADMAP.md` §6) · `REPOSITORY`. Two columns `✅ DONE` / `⏳ PENDING` per release; request blocks with one `✅` and one `⏳` line, items `ID name` separated by ` · `; title `CHECKLIST · YYYY-MM-DD`; fits one screen.

## 10. Queues with the app and the Appium suite
- **Pairs (prefix = origin → receiver; the queue lives in the receiver; IDs never reused):** `F-NNN` app → db (`ROADMAP.md` §5 here) · `S-NNN` suite → db (`ROADMAP.md` §6 here, test data and seeds) · `B-NNN` db → app (`app-save-the-stickman/.agents/ROADMAP.md` §6) · `Q-NNN` suite → app and `T-NNN` app → suite do not involve this repo.
- **`[R-REQRECEIVED]`:** every `open` `F`/`S` is triaged at session start and on monitor warnings: `in triage` with the plan → implement (test first) → `done on YYYY-MM-DD`, or `refused: reason` when it contradicts a product decision or `[R-SEC]` (e.g. "return the word to the client"). A request needing a product decision → `[R-ASK]` and the question recorded in the block.
- **`[R-DBTOAPP]`:** a new or changed contract the app must adopt → `B-NNN` in the app's §6, citing the RPC and the `PROJECT_CONTEXT.md` §8 row. An `F-NNN` done that only needs the app to adopt it also gets a `B-NNN`. In other repositories I only write the items **I** open, always additive.
- **Seeds for the suite (`S-NNN`):** test data (fixed words, test accounts) lives in `supabase/seed.sql` or a dedicated test-seed migration applied only to `dev`; never in `prod`. Fixed test words are listed in `PROJECT_CONTEXT.md` §9 — the suite reads them there.
- **Entry format (§5/§6 here):** `- **ID:** \`F-001\`` · `- **Date / origin:**` (app item/screen, or suite scenario/`A-NNN`) · `- **Type:**` (new RPC · contract · RLS · bug · seed · performance) · `- **Request:**` · `- **Status:** open | in triage | in progress | done on YYYY-MM-DD (…) | refused: reason` · `- **Ack:** YYYY-MM-DD` (by the requester, `[R-QUEUE]`). The `request-monitor` skill parses these lines.

## 11. `README.md` — project status sync `[R-README]` (status)
- The README "Project status" (`### ✅ Implemented` / `### ⬜ Pending`) is summarized from `ROADMAP.md` §1–§2 and checked before every commit; a finished item never stays in "Pending".

## 12. Editing `.agents/*.md`, `README.md` and `docs/*.md` by tool
- UTF-8 with LF; never `perl -0pi` with `:encoding` on an insertion block; PowerShell `WriteAllText` with `UTF8Encoding($false)`, backtick text only in single quotes; after any automated edit `grep -c 'Ã'` and a plausible `git diff --stat`; `rm` never with a raw `"$VAR"/...`.
