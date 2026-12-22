#!/usr/bin/env bash
# Watches cross-repository request queues (`ROADMAP.md`, `AGENTS.md` `[R-QUEUE]`) and prints one line per
# new `<label> <ID>:<status>` pair. Used by the `request-monitor` skill; the queues come from `AGENTS.md` §6.4.
#
# Usage: watch-queues.sh [--once] [--interval SECONDS] SPEC...
#   SPEC = "label|path/to/ROADMAP.md|ID prefixes|statuses", e.g.
#          "incoming|.agents/ROADMAP.md|B,Q|open,in-triage,acked"
#          "results|../suite/.agents/ROADMAP.md|T|passed,passed-partially,failed,blocked"
#   A status is the longest known one (two words, then one) right after `- **Status:**`; case, hyphens and what follows do
#   not matter: "in triage (…)" → in-triage · "done in PR 12" → done · "passed-partially (2 of 3)" → passed-partially.
#   pt-BR queues are read too: `- **Situação:**` and Portuguese statuses ("em triagem", "concluído em …", "recusado:",
#   "passou parcialmente", "bloqueado"…) are reported as their English names, so a spec always lists English statuses.
#   A closed block (done, refused, passed, passed-partially, failed) with a dated `- **Ack:** YYYY-MM-DD` is reported as
#   `acked`; `blocked` is not closed, so an Ack there changes nothing. List `acked` in the incoming spec
#   (the owner archives it to LOGS.md §1); the requester's results spec stops seeing it once it has acknowledged.
#   --once      print the current matches and exit (session start, or agents without a background watcher).
#   --interval  seconds between polls (default 10).
# Output: first a `WATCH ACTIVE — …` line with what already matches (work to handle now), then one line per
# new pair. A file that had content and is now empty or gone (another session is rewriting it) never resets the baseline.
set -u

once=0
interval=10
specs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --once) once=1 ;;
    --interval) shift; interval="${1:-10}" ;;
    *) specs+=("$1") ;;
  esac
  shift
done

if [ ${#specs[@]} -eq 0 ]; then
  echo "usage: watch-queues.sh [--once] [--interval SECONDS] 'label|file|PREFIXES|statuses' ..." >&2
  exit 2
fi
for s in "${specs[@]}"; do
  n=$(printf '%s' "$s" | awk -F'|' '{print NF}')
  if [ "$n" -ne 4 ]; then
    echo "watch-queues: spec must be 'label|file|PREFIXES|statuses' (got '$s')" >&2
    exit 2
  fi
done

# All matching `<label> <ID>:<status>` pairs of one spec.
scan() {
  local label file prefixes statuses
  IFS='|' read -r label file prefixes statuses <<<"$1"
  [ -f "$file" ] || return 0
  awk -v label="$label" -v prefixes="$prefixes" -v statuses="$statuses" '
    BEGIN {
      np = split(prefixes, p, ","); for (i = 1; i <= np; i++) want_prefix[p[i]] = 1
      ns = split(statuses, s, ","); for (i = 1; i <= ns; i++) want_status[s[i]] = 1
      # pt-BR queues (legacy ACF): statuses are always reported in English.
      n = split("aberto:open aberta:open em-triagem:in-triage em-andamento:in-progress " \
                "feito:done feita:done concluído:done concluída:done recusado:refused recusada:refused " \
                "passou:passed passou-parcialmente:passed-partially falhou:failed bloqueado:blocked bloqueada:blocked", m, " ")
      for (i = 1; i <= n; i++) { split(m[i], kv, ":"); name[kv[1]] = kv[2] }
      n = split("open in-triage in-progress running blocked done refused passed passed-partially failed", m, " ")
      for (i = 1; i <= n; i++) name[m[i]] = m[i]
    }
    # A block runs from its ID line to the next ID line or heading; it is reported when it ends, so an `Ack`
    # written below the status counts: an acknowledged block is reported as `acked` (owner: archive it), never
    # again as its closing status (the requester already handled it).
    function closed(s) { return s ~ /^(done|refused|passed|passed-partially|failed)$/ }
    function flush() {
      if (id != "" && (pre in want_prefix) && st != "") {
        out = (acked && closed(st)) ? "acked" : st
        if (out in want_status) print label " " id ":" out
      }
      id = ""; st = ""; acked = 0
    }
    /^- \*\*ID:\*\* `[A-Z]+-[0-9]+`/ {
      flush()
      match($0, /`[A-Z]+-[0-9]+`/); id = substr($0, RSTART + 1, RLENGTH - 2)
      split(id, parts, "-"); pre = parts[1]
      next
    }
    /^#/ { flush(); next }
    /^- \*\*Ack:\*\*[ \t]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ { if (id != "") acked = 1; next }
    /^- \*\*(Status|Situação):\*\*/ {
      if (id == "") next
      st = $0; sub(/^- \*\*(Status|Situação):\*\*[ \t]*/, "", st)
      gsub(/-/, " ", st); match(st, /^([A-Za-z ]|á|à|â|ã|é|ê|í|ó|ô|õ|ú|ç|Á|É|Í|Ó|Ú|Ç)+/); st = tolower(substr(st, 1, RLENGTH))
      gsub(/Á/, "á", st); gsub(/É/, "é", st); gsub(/Í/, "í", st); gsub(/Ó/, "ó", st); gsub(/Ú/, "ú", st); gsub(/Ç/, "ç", st)
      n = split(st, w, " "); two = w[1] "-" w[2]
      if (n > 1 && (two in name)) st = name[two]
      else if (w[1] in name) st = name[w[1]]
      else st = "" # unknown: the docs lint of that repository reports it
    }
    END { flush() }
  ' "$file"
}

snapshot() {
  local s
  for s in "${specs[@]}"; do scan "$s"; done | sort -u
}

current=$(snapshot)
if [ "$once" -eq 1 ]; then
  [ -n "$current" ] && printf '%s\n' "$current"
  exit 0
fi

echo "WATCH ACTIVE — already matching: $(printf '%s' "${current:-none}" | tr '\n' ';')"
# Files being rewritten: seen with content before, empty or missing now.
seen=" "
rewriting() {
  local s label file rest
  for s in "${specs[@]}"; do
    IFS='|' read -r label file rest <<<"$s"
    if [ -s "$file" ]; then case "$seen" in *"|$file|"*) ;; *) seen="$seen|$file|" ;; esac
    else case "$seen" in *"|$file|"*) return 0 ;; esac; fi
  done
  return 1
}
rewriting

previous=$current
while true; do
  sleep "$interval"
  rewriting && continue
  current=$(snapshot)
  rewriting && continue
  new=$(comm -13 <(printf '%s\n' "$previous") <(printf '%s\n' "$current") | grep -v '^$')
  [ -n "$new" ] && printf 'NEW: %s\n' "$new"
  previous=$current
done
