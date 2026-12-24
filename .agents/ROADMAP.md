# ROADMAP.md — Status, Release Plan, Backlog and Queues · db-save-the-stickman

> **Updated:** 2026-12-24 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 and the R2 db side are done on `dev` (R1 2026-12-11/12; R2 nickname, word of the day, rankings and Google linking 2026-12-13; history in `LOGS.md` §2). R4 db side (streak, milestone bonus, weekly ranking) on `dev` 2026-12-14 (`F-009`). R6 db side 2026-12-20: `F-014` minimum app version, `F-015`/`R2-05` account deletion on `dev`; 2026-12-23: `F-017` report and hide nicknames on `dev` and `prod`. Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **31 migrations (3 private) · 615 tests**: 583 pgTAP assertions (583/583 green locally and on `dev`, 2026-12-24) + 32 `node:test` <!-- R-COUNT --> <!-- R-COUNT: pgTAP --> <!-- R-COUNT: node:test -->
- Public hardening (operator 2026-12-18, before the repo goes public): red-team review (mine + an independent subagent) → anti-farm migration `20261218193000_sec_public_hardening.sql` on `dev` and `prod`, QA email helpers for signed-in QA accounts only, word pool private (git-ignored: 2 migrations, `words.test.sql`, `supabase/words/*.json`, `docs/words/`), history rewritten without it, commits re-authored to the GitHub noreply address, published as the new public repo `Kal9941/db-save-the-stickman`; `B-013` done by the app (0.7.6.1), acknowledged.
  - Not done (low): `guess_letter`/`use_hint` lock the row by id before checking the owner; daily-word sharing between two accounts is inherent. — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5): `F-018` in progress 2026-12-24 (three languages), `F-019` done 2026-12-24, waiting for the app's Ack
  - `S-NNN` (§6): none open (F-009…F-013, S-003…S-006 archived 2026-12-18; F-014…F-016 archived 2026-12-20; F-017 archived 2026-12-23; S-007, S-008 archived 2026-12-21; S-009 archived 2026-12-23; S-010, S-011 archived 2026-12-24)
  - `B-NNN` opened by me (app §6): `B-016` (language in the contract, `F-018`) in triage, `B-017` (weekly report limit, `JF027`) done and acknowledged 2026-12-24, not validated live (Google sign-in on `prod` still open in the app's `R6-01`). Closed requests: `LOGS.md` §1.
- **Repository:** branch `main`, remote `origin` = public GitHub repo `Kal9941/db-save-the-stickman` (history rewritten 2026-12-18 without the private word pool; the old private repo was deleted).
  - **Environment:** Supabase CLI via `npx supabase` (3.8.0); Docker 29.10.1 (Docker Desktop must be running before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync (31, 2026-12-24), `prod` has 30 (all but the F-018 words). `prod` (`jogo-forca-prod`) created 2026-12-17: 30 migrations applied (the last 4 on 2026-12-24, `F-019`; next ones only when the operator asks) (read-only check: 900 words, empty QA allow-lists, ranking baseline only at that check; the app's `prod` smoke ran on 2026-12-21, `B-009`).

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| — | (empty: next items come from the app's requests) | | |

---

## 4. Open decisions
- ~~Q-03~~ done on 2026-12-20 (operator OK): S-004 QA email helpers removed by `20261221021951_q03_drop_qa_email_helpers.sql` on `dev` (2026-12-20) and `prod` (2026-12-21); `JF018` retired.
- **Q-02** (final review, 2026-12-13): the word of the day uses the 300 medium words of the shared pool (word batch 2, 2026-12-18), one per day, never reused → pool empty around **2027-10** (from the first daily call on `dev`/`prod`); `daily_status` then answers `unavailable`. Decide before then: a daily-only pool or adding medium words (word generation cost: `AGENTS.md` §3.7).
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
- [x] Account deletion (`R2-05`, `F-015`, 2026-12-20)
### R3 — Offline practice
- Nothing in the database (the offline pack is bundled in the app).
### R4 — Engagement
- [x] Streak, milestone bonus, weekly ranking (`R4-01`, `F-009`) — on `dev` 2026-12-14 (`LOGS.md` §2)

## 5. Queue of requests from the app (`app-save-the-stickman`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them; a closed item leaves after the app's `Ack` (`AGENTS.md` `[R-QUEUE]`).

### Requests
- **ID:** `F-018`
- **Date / origin:** 2026-12-24 · app `R6-09`, D-61..D-66; design approved by the operator: `app-save-the-stickman/docs/superpowers/specs/2026-12-24-r6-languages-design.md`
- **Type:** contract · new content (words)
- **Request:** play in Portuguese, English and Spanish. Two deliveries; the first unblocks the app.
  - **1. Language in the contract:** `language` (`pt` / `en` / `es`, default `pt`) on categories, words and word of the day; category name and word unique per language; one word of the day per language and day. Optional `p_language` (default `pt`) on `start_or_resume_game`, `start_daily`, `daily_status`, one function each (no overload): installed versions send nothing and must keep playing in Portuguese (D-38). The game state returns `language`. An unknown language gets its own error code.
  - **Rules:** an open game is returned in the language it started in, whatever is asked. One daily attempt per player and day in total, never one per language. No repeated word until that language's pool ends (D-17). Points, level, streak and rankings stay single and worldwide. `N` reveals `Ñ` (as `normalized` does today). QA players' words are looked up by language too.
  - **2. Words:** 900 online (10 categories × 3 difficulties × 30, in 3 batches of 300) + 150 for the offline practice pack (separate from the online ones, same file format as `F-008`), in English and in Spanish. Written natively, never translated from the Portuguese list; US English and neutral Latin American Spanish ("tú"); same blind evaluation; online words stay out of public git.
  - **No regional terms (operator, acceptance criterion): same rule as the Portuguese words.** Word, hints and category must be understood in every country of that language; the blind evaluation rejects what fails. Out, for example: PALTA / AGUACATE, AUTOBÚS / CAMIÓN / GUAGUA; SOCCER / FOOTBALL, COLOR / COLOUR. Hints do not depend on one country's culture. Also out: brands, offensive or ambiguous words, and Spanish words whose meaning changes with N instead of `Ñ` (AÑO / ANO).
  - **Nickname filter:** Spanish terms and more English ones (D-40).
  - **Environment:** `dev` first; `prod` only when the operator asks.
- **Status:** in progress (2026-12-24)
  - Delivery 1 done: `20261224182724_f018_languages.sql` on `dev` and `prod`; pgTAP 564/564 locally and on `dev`; contract in `PROJECT_CONTEXT.md` §8, adopted through `B-016`. On `prod`, English and Spanish answer `JF008` / `unavailable` until their words arrive.
  - Delivery 2, first batch done on `dev`, not on `prod` (operator, 2026-12-24): `20261224191646_f018_words_en_es.sql` (private), 300 words in English and 300 in Spanish, 10 per category and difficulty, all passed the blind evaluation, 18 of 18 regional controls refused; pgTAP 583/583 locally and on `dev`. Not validated: no native reader yet (needed before `prod`, reader still to be chosen by the operator).
  - Left: 2 more batches of 300 per language, the 150-word practice pack per language. The QA account has only Portuguese words, so it answers `JF008` in the other two.
  - 100 medium words per language = 100 days of word of the day.

#### F-019 Bring `prod` level with `dev`
- **ID:** `F-019`
- **Date / origin:** 2026-12-24 · operator's order, given in the app's session ("peça pro banco migrar o que está em dev para prod"), after app 0.11.0.1 (code 32) was checked on the phone against `dev`.
- **Type:** environment · migrations only
- **Request:** apply to `prod`, in order, the four migrations it is missing: `S-009`, `S-010`, `F-018` delivery 1 (`20261224182724`), `S-011` (`20261224184120`).
  - No words with it: English and Spanish keep answering `JF008` / `unavailable` on `prod` until delivery 2 of `F-018`; that delivery to `prod` stays a separate request.
  - The QA allow-lists stay empty on `prod`: the seeds of `S-009`/`S-010` must be refused there.
  - Installed versions (up to 0.10.0.1, closed test) send no `p_language` and must keep playing in Portuguese. 0.10.0.1 does not know `JF027` and shows its generic error; accepted.
- **Validate:** migration list equal on `dev` and `prod`; read-only checks on `prod`: every category, word and word of the day is `pt`, counts unchanged (900 words), one function each for `start_or_resume_game`, `start_daily`, `daily_status`; report limits 3 a day and 7 a week.
- **Status:** done on 2026-12-24 — confirmed by the operator in this session; the four migrations applied to `prod` in order. Read-only checks: 30 migrations, last `20261224184120`; 900 words, 10 categories and 2 words of the day, all `pt`; 15 profiles and 34 games as before; one function each, `authenticated` only; limits 3 and 7 in `report_nickname`; QA allow-lists empty, so `qa_seed_reports` answers `JF009`. `dev` has one more migration, the words of `F-018` delivery 2. Not validated: no pgTAP and no call through the API on `prod`.
- **Ack:** 2026-12-24

## 6. Queue of requests from the Appium suite (`appium-save-the-stickman`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- (none open; closed and acknowledged requests are in `LOGS.md` §1)

## 8. Backlog item details


