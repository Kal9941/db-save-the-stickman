# LOGS.md — Validation and Delivery Changelog · bd-jogo-forca

> **Write-only:** never read at session start; look up by `Grep` of date, `F-`/`S-`/`B-NNN`, migration or RPC name. Writing rules in `AGENTS.md` §0.1 `[R-DOC]` and §6.2.
> **What goes where:** §1 = one line per event (validation, sign-off, revalidation, closed request, fix or rule change outside the backlog) · §2 = only delivered **backlog items** (≤ 3 lines; detail stays in the PR/commit) · §3 = undated or pre-ACF history. Every §1/§2 entry starts with `- YYYY-MM-DD`, newest first; lines ≤ 600 characters (the lint checks all of it).

## 1. Validations and increments
> One line per event, most recent first: `- <YYYY-MM-DD> (<session>) · <file/identifiers> · request · result`.
- 2026-12-15 (session) · `20261215031108_qa_streak_helpers.sql`, `tests/qa_streak.test.sql`, `supabase/dev/s001_qa_players.sql` · S-003 · done: `qa_seed_streak(p_days)` and `test_players.daily_word` (QA daily word `PORTA-RETRATO`, set on `dev`); pgTAP 259/259 local and `dev`; contract in the S-003 block and `PROJECT_CONTEXT.md` §8/§9.
- 2026-12-14 (session) · `app-jogo-forca` ROADMAP §6 · B-008 · done by the app (already adopted in `5c27609`, app 0.5.0.1; suite `T-013`; phone check pending on their side); Ack written.
- 2026-12-14 (session) · `app-jogo-forca` ROADMAP §6 · B-008 · opened: R4 contract (`daily_status` streak keys, `breakdown.streakDays`/`streakBonus`, `get_ranking('weekly')`) (`[R-DBTOAPP]`); F-009 done.
- 2026-12-14 (session) · `tests/daily.test.sql` · F-009 · remote run failed only on the daily position (`2` vs `1`): a real player had won today's daily on `dev`; the assertion now counts today's existing winners. 247/247 local and `dev`.
- 2026-12-14 (session) · `F-008` (app) · — · done: offline practice pack `supabase/words/practice-words.json` (`version` 1, 150 words); app adopted it in 0.4.0.2 (`B-007`) and acknowledged 2026-12-14. Archived 2026-12-14.
- 2026-12-14 (session) · `app-jogo-forca` ROADMAP §6 · B-007 · done by the app (pack copied to its assets, `version` 1, disjoint check 150 vs 300, `PracticePackAssetTest`, app 0.4.0.2); Ack written.
- 2026-12-14 (session) · `app-jogo-forca` ROADMAP §6 · B-007 · opened: offline practice pack `supabase/words/practice-words.json` (`version` 1) for the app's R3-01 (`[R-DBTOAPP]`); F-008 done.
- 2026-12-13 (session) · `S-002` (suite) · — · done: `dev` anonymous sign-ins 300/hour; suite acknowledged 2026-12-13. Archived 2026-12-14.
- 2026-12-13 (session) · `F-005`, `F-006`, `F-007` (app) · — · done: `set_nickname`, `start_daily`/`daily_status`, `get_ranking` (`JF011`–`JF016`); app adopted in `B-006`. Archived 2026-12-14.
- 2026-12-13 (session) · `F-004` (app) · — · done: `has_open_game`; operator enabled Google + manual linking on `dev`. Archived 2026-12-14.
- 2026-12-13 (suite) · `appium-jogo-forca` · S-002 · 300/hour anonymous limit confirmed: the 4 scenarios that hit 30/hour re-ran green (`A-001` closed).
- 2026-12-12 (session) · `S-001` (suite) · — · done: QA account + 3 fixed words + `qa_reset_player`; suite acknowledged 2026-12-12. Archived 2026-12-14.
- 2026-12-12 (session) · `F-003` (app) · — · done: operator enabled anonymous sign-ins on `dev`; app told in `B-003`. Archived 2026-12-14.
- 2026-12-12 (session) · `F-002` (app) · — · done: `profiles.words_solved` + `wordsSolved`; app told in `B-004`. Archived 2026-12-14.
- 2026-12-11 (session) · `F-001` (app) · — · done: game RPCs delivered as R1-04 + `get_game`; app adopted in `B-002`. Archived from `ROADMAP.md` §5 on 2026-12-14 (`[R-QUEUE]`).
- 2026-12-11 (session) · `tests/rls.test.sql`, `tests/schema.test.sql` · R1-02 · remote `test db` failed (`plan(integer) does not exist`): CLI runs as `cli_login_postgres` without USAGE on `extensions`; tests now `set local role postgres` + pin `search_path` (and `reset role` → `set local role postgres`). 43/43 local and `dev`.
- 2026-12-11 (session) · `app-jogo-forca` ROADMAP §6 · B-002 · opened: R1-04 game RPC contract (`[R-DBTOAPP]`); F-001 done.
- 2026-12-11 (session) · `20261212021800_game_rpcs.sql`, `tests/game_*.test.sql` · R1-04 · TDD per task (start → guess → hint → get_game), 130/130 local; pushed to `dev`, 130/130 remote.
- 2026-12-11 (session) · `jogo-forca-dev` auth · R1-01 · anonymous sign-ins found off on `dev` (local config on; `config diff` showed nothing) → operator enables in the dashboard. F-001 received → in triage as R1-04.
- 2026-12-11 (session) · `app-jogo-forca` ROADMAP §6 · B-001 · opened: R1-02 tables readable by the app (`[R-DBTOAPP]`).
- 2026-12-11 (session) · Docker, `supabase start`, `supabase link` · R1-01 · Docker 29.10.1 up, local stack started; repo linked to `jogo-forca-dev` (operator's OK); 43/43 green locally.
- 2026-12-11 (session) · `20261211213140_core_schema.sql`, `tests/schema.test.sql`, `tests/rls.test.sql` · R1-02 · design approved (approach A: words/games closed to clients); 43 assertions written; not run (no Docker), syntax check not run either.
- 2026-12-11 (session) · Supabase projects · R1-01 · CLI login OK; `App-jogo-forca` found in us-west-2 → operator chose to recreate in sa-east-1 (latency per letter, D-08); `dev` only now, `prod` near R2.
- 2026-12-11 (session) · `supabase/config.jsonc` · R1-01 · `npx supabase init` (CLI 3.6.0), anonymous sign-ins on; P-05 accepted (dev + prod); operator chose to start R1-02 before the app spec. Not validated: no Docker yet.
- 2026-12-11 (setup) · `.agents/`, `.claude/skills/monitor-pedidos` · — · ACF 2.1.0 installed (DEV profile, database), with the rules of `app-jogo-forca` and queues `F-NNN` (app → db, §5) and `S-NNN` (suite → db, §6); outgoing `B-NNN` to the app. Stack: Supabase CLI + pgTAP.

## 2. Executive Delivery Log (most recent first)
> A delivered item becomes ≤ 3 lines here (date, commit, result, what it covers).
- 2026-12-14 · (uncommitted) · **R4-01 / F-009 streak, milestone bonus and weekly ranking** · `20261215020317_r4_streak_weekly.sql` on `dev` (design approved by the operator): `streak_milestones`, snapshot `games.streak_days`/`streak_bonus` (backfilled), bonus after the ×2, `daily_status` `streak`/`nextMilestone`/`nextBonus`, `get_ranking('weekly')`; `streak.test.sql` (30); pgTAP 247/247 local and `dev`; app told in `B-008`.
- 2026-12-14 · `3cddda0` · **F-008 offline practice pack** · `supabase/words/practice-words.json` (`version` 1): 150 pt-BR words, 10 R1 categories × 5/5/5, no migration; disjoint from the online pool and the QA words (`validate.js --exclude`, both ways). Blind check with Haiku in batches of 10 (operator: pilot of 20, then the rest): 150/150 passed after 2 rewrite rounds, 6 words replaced; ~100 calls. `validate.js`/`evaluate.js` gained `--per-difficulty`, `--exclude`, `--model`, `--batch`, `--limit`; `node:test` 27/27. App told in `B-007`.
- 2026-12-13 · `9ba1604` · **S-002 anonymous rate limit + public-repo privacy** · operator set `dev` anonymous sign-ins to 300/hour (suite runs hit 30/hour); local config mirrors it. `.gitignore` widened and `.agents/check-private.sh` + `[R-PRIVATE]` added before making the repo public.
- 2026-12-13 · `2078990` · **R2 db: F-005 nickname · F-006 word of the day · F-007 rankings · F-004 db side** · `20261213233145_r2_nickname.sql`, `20261213233540_r2_daily.sql`, `20261213233906_r2_rankings.sql` on `dev` (plan approved by the operator; CLI `--yes`): `set_nickname`, `start_daily`, `daily_status`, `get_ranking`, `games.kind`, `has_open_game`, errors `JF011`–`JF016`; pgTAP 217/217 local and `dev`; app told in `B-006`.
  - Final review: + `20261213234454_r2_daily_unavailable.sql` (`daily_status` `unavailable` when the medium pool is empty, Q-02). F-004: operator enabled Google + manual linking on `dev` (confirmed); `/auth/v1/settings` shows `google: true`.
- 2026-12-12 · `e57d61b` · **S-001 QA players** · `20261212115304_qa_players.sql` on `dev` (operator's OK): `words.test_only`, `private.test_players` allow-list (empty in migrations), `pick_word` list path, `qa_reset_player`; dev-only script listed the operator's QA account with 3 fixed words; pgTAP 155/155 local and `dev`; data in `PROJECT_CONTEXT.md` §9.
- 2026-12-12 · `adee387` · **R1-03 word seed** · `20261212101922_r1_words.sql` on `dev` (operator's OK): 300 pt-BR words (10 categories × 10/10/10), each evaluated blind by its own `claude -p` session, 4 replaced after 2 rewrites; review `docs/words/2026-12-12-r1-word-review.md`; pgTAP 139/139 local and `dev`; app told in `B-005`.
- 2026-12-12 · `adee387` · **F-002 solved-words count** · `20261212025644_words_solved.sql` on `dev` (operator's OK): `profiles.words_solved` backfilled from won games, +1 per win in `private.finish_game`, `wordsSolved` in `profile`; pgTAP 132/132 local and `dev`; app told in `B-004`.
- 2026-12-12 · `adee387` · **R1-01 project setup / F-003** · operator enabled anonymous sign-ins on `jogo-forca-dev` (dashboard); checked `/auth/v1/settings` → `anonymous_users: true`; app told in `B-003`.
- 2026-12-11 · `adee387` · **R1-04 game RPCs / F-001** · `20261212021800_game_rpcs.sql` on `dev` (operator's OK): `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` (`jsonb`, `private` helpers, errors `JF001`–`JF008`, 250 ms per-game interval); pgTAP 130/130 local and `dev`. Design + plan in `docs/superpowers/`; final review: no critical, `get_game` added (operator), 6 minors deferred.
- 2026-12-11 · `adee387` · **R1-02 core schema + RLS** · `20261211213140_core_schema.sql` pushed to `dev` (operator's OK, CLI consent); pgTAP 43/43 green locally and on `dev` (`schema` 27, `rls` 16).

## 3. Historical notes
