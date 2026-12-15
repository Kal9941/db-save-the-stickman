# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-14 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 and the R2 db side are done on `dev` (R1 2026-12-11/12; R2 nickname, word of the day, rankings and Google linking 2026-12-13; history in `LOGS.md` §2). Next: `R2-05` account deletion and `R4-01`, when the app asks. Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **9 migrations · 217 pgTAP assertions** (217/217 green locally and on `dev`, 2026-12-13) — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5): `F-008` done 2026-12-14, awaiting the app's Ack · `S-NNN` (§6): none open · `B-NNN` opened by me (app §6): `B-007` done by the app and acknowledged (practice pack, 2026-12-14). Closed requests: `LOGS.md` §1.
- **Repository:** branch `master`, remote `origin` = private GitHub repo (first commit 2026-12-12). **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 (down on 2026-12-14: start Docker Desktop before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync.

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| R2-05 | Account deletion | `delete_my_account` (Play policy) | §8 |
| R4-01 | Engagement | Streak, weekly ranking | §8 |

---

## 4. Open decisions
- **Q-02** (final review, 2026-12-13): the word of the day uses the 100 medium words of the shared pool, one per day, never reused → pool empty around **2027-03** (from the first daily call on `dev`/`prod`); `daily_status` then answers `unavailable`. Decide before then: a daily-only pool or adding medium words (word generation cost: `AGENTS.md` §3.7).
- ~~Q-01~~ accepted by the operator on 2026-12-12: 10 categories × 30 words (10 per difficulty), delivered as R1-03.
- ~~P-05~~ accepted by the operator on 2026-12-11: two Supabase projects, `dev` (development + Appium) and `prod`.

---

<!-- end-hot -->

# On-demand sections (cold) — original numbering preserved

## 2. Release plan
### R1 — Core
- [x] Core schema + RLS (`R1-02`) — 2026-12-11
- [x] Game RPCs (`R1-04`) — 2026-12-11
- [x] Project setup (`R1-01`) — 2026-12-12
- [x] Word seed (`R1-03`) — 300 words on `dev`, 2026-12-12 (`LOGS.md` §2)
### R2 — Launch
- [x] Nickname (`R2-02`, `F-005`) · Word of the day (`R2-03`, `F-006`) · Rankings (`R2-04`, `F-007`) — on `dev` 2026-12-13 (`LOGS.md` §2)
- [x] Google + guest linking, db side (`R2-01`, `F-004`) — `has_open_game` + Google provider on `dev` (operator) 2026-12-13; app flow in the app's R2 plan 1
- [ ] Account deletion (`R2-05`)
### R3 — Offline practice
- Nothing in the database (the offline pack is bundled in the app).
### R4 — Engagement
- [ ] Streak, weekly ranking (`R4-01`)

## 5. Queue of requests from the app (`app-jogo-forca`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them; a closed item leaves after the app's `Ack` (`AGENTS.md` `[R-QUEUE]`).

### Requests
- **ID:** `F-008`
- **Date / origin:** 2026-12-14 · app R3-01 offline practice (D-24; operator decisions 2026-12-14: pack built by the db with its word tooling, ~150 words)
- **Request:** a **practice word pack** the app bundles in the APK (offline practice: no score, no ranking, played locally).
  - Content: **150 words, 50 `easy` · 50 `medium` · 50 `hard`**, same shape as `supabase/words/r1-words.json` (`category`, `word`, `difficulty`, `hints` = exactly 3, vaguest → clearest), same writing rules (pt-BR, uppercase, accents kept, spaces/hyphens allowed, no proper names), validated by `supabase/words` (`validate.js`/`evaluate.js`).
  - **Disjoint from the online pool:** no word of the online pool (`public.words`, today 300 from `r1-words.json`, `test_only` included) — D-24: online words are never shipped in the APK. Please also keep it disjoint going forward (a rule/check for future online additions).
  - Deliver as a file in this repo (e.g. `supabase/words/practice-words.json`) as `{"version": N, "words": [...]}` with **`version` ≥ 2** (the app's temporary pack is 1; the played list is keyed by version + index, so every content change needs a new version); no migration, nothing goes into `dev`/`prod` tables. The app copies the file into its assets and reads `version` to reset its "already played" list when the pack changes.
- **Status:** done on 2026-12-14 (LOGS.md §2) — `supabase/words/practice-words.json` (`version` 1): 150 words, 10 R1 categories × 5/5/5, disjoint from `r1-words.json` and the QA words; all 150 passed the blind check (Haiku, 10 words per session). Going forward: `validate.js r1-words.json --exclude practice-words.json` for any online pool, the reverse for the pack (`AGENTS.md` §3.7). App adoption: `B-007`.
- **Ack:** 2026-12-14 (app: adopted in 0.4.0.2, `B-007` done; `version` 1 kept as delivered)

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- (none open — closed requests: `LOGS.md` §1)

## 8. Backlog item details

#### R2-05 Account deletion
- Deletes profile, games and auth user; Play account-deletion policy.

#### R4-01 Engagement
- Streak and weekly ranking (app R4).
