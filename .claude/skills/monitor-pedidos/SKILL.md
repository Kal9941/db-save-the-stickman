---
name: "monitor-pedidos"
description: "Watches in real time the requests to the database: from the app (F-NNN, .agents/ROADMAP.md §5) and from the Appium suite (S-NNN, §6), plus the app's answer to the B-NNN I opened; handles on its own those that need no operator decision and renews every 30 min until the operator stops it"
---

> **Local skill.** Rules (`[R-REQRECEIVED]`, `[R-DBTOAPP]`, `[R-SEC]`, `[R-MIGR]`, `[R-TEST]`, commit) live in `.agents/AGENTS.md` — single source.

| Prefix | Direction | Where it lives | What the watch does |
|---|---|---|---|
| `F-NNN` | app → db | `.agents/ROADMAP.md` §5 | warns about a new `open`/`in triage` item |
| `S-NNN` | Appium suite → db | `.agents/ROADMAP.md` §6 | warns about a new `open`/`in triage` item |
| `B-NNN` | db → app | `app-jogo-forca/.agents/ROADMAP.md` §6 | warns when the app closes (`done`/`refused`) a request I opened |

## 1. Arm the watch
If a request monitor is already active, do not open another. Otherwise `Monitor` with `timeout_ms: 1800000` and:

```bash
f="C:/Projetos/bd-jogo-forca/.agents/ROADMAP.md"
g="C:/Projetos/app-jogo-forca/.agents/ROADMAP.md"
opened() { awk '/^- \*\*ID:\*\* `[A-Z]-[0-9]+`/{match($0,/[A-Z]-[0-9]+/);id=substr($0,RSTART,RLENGTH)} /^- \*\*Status:\*\*[[:space:]]*(open|in triage)/{if(id~/^[FS]-/)print id}' "$f" 2>/dev/null | sort -u; }
results() { awk '/^- \*\*ID:\*\* `[A-Z]-[0-9]+`/{match($0,/[A-Z]-[0-9]+/);id=substr($0,RSTART,RLENGTH)} /^- \*\*Status:\*\*[[:space:]]*(done|refused)/{s=$3; gsub(/[:,]/,"",s); if(id~/^B-/)print id ":" s}' "$g" 2>/dev/null | sort -u; }
prev=$(opened); prevr=$(results)
echo "WATCH ACTIVE — open/in triage now: ${prev:-none} | app answers: ${prevr:-none}" | tr '\n' ' '; echo
while true; do
  sleep 10
  cur=$(opened); new=$(comm -13 <(echo "$prev") <(echo "$cur") | grep -v '^$' | tr '\n' ' ')
  [ -n "$new" ] && echo "REQUEST TO THE DB OPENED: $new"
  [ -n "$cur" ] && prev=$cur
  curr=$(results); newr=$(comm -13 <(echo "$prevr") <(echo "$curr") | grep -v '^$' | tr '\n' ' ')
  [ -n "$newr" ] && echo "APP ANSWER: $newr"
  [ -n "$curr" ] && prevr=$curr
done
```

`description`: "F/S requests to the db and B answers from the app (poll 10s)". The first line is work to triage now.

## 2. Automatic renewal (mandatory)
On `Monitor expired after 30m`, re-arm immediately without asking and say so in one line. Stop only when the operator asks
(`TaskStop`); never on my own.

## 3. Handle each request
**On its own** when all hold: new/changed RPC, policy, index, seed or test data that follows a decision already taken; no product/UX
choice; no conflict with `[R-SEC]` (a request that weakens it is `refused` with the reason); no external credential/action missing.
Steps: (1) `in triage` with the plan; (2) pgTAP test first (allowed + denied); (3) migration; (4) `supabase db reset && supabase test db`
green; (5) push to `dev` (never `prod`); (6) `PROJECT_CONTEXT.md` §7/§8/§9 updated; (7) `done on YYYY-MM-DD`; (8) if the
app must adopt something, open a `B-NNN` (`[R-DBTOAPP]`); for an `S-NNN`, list the fixed data in `PROJECT_CONTEXT.md` §9 so the suite
reads it there; (9) summarize what could not be validated.
A `B-NNN` I opened that the app closed → add `- **Ack:** YYYY-MM-DD` to its block (`[R-QUEUE]`). My closed `F`/`S` items with an `Ack` leave §5/§6 for 1 line in `LOGS.md` §1.
**Otherwise** ask the operator (`AskUserQuestion`, recommendation first), leave the item `in triage` with the question in its block.

## 4. Limits
Never commit/push on my own; never edit an item another session already triaged (comment instead); in other repositories only write
the items I open; never print or commit a secret; report red gates and skipped validations faithfully; one request at a time, by ID.
