#!/usr/bin/env node
/**
 * Lint for the `.agents/` documents — hot/cold pattern (`AGENTS.md` §0.1 `[R-DOC]`).
 *
 * Fails (exit 1) when:
 *  - one of the four files is missing;
 *  - a file that requires the marker lacks `<!-- end-hot -->` alone on a line (or has it more than once);
 *  - the effective hot part (above the marker + `[HOT]` sections below it) exceeds that file's KB ceiling;
 *  - a `[HOT]` section sits above the marker (redundant: it is already hot);
 *  - any line exceeds the character ceiling (the agent's read tool works line by line, and Grep returns whole lines:
 *    ROADMAP.md and LOGS.md, the files most searched by Grep, have a lower ceiling);
 *  - a LOGS.md §1/§2 entry does not start with a date, is older than the entry below it, or a §2 entry exceeds 3 lines;
 *  - a backlog item delivered in LOGS.md §2 is still a row of the ROADMAP.md backlog table (partial deliveries and
 *    sub-items such as `P2-08.04` are ignored);
 *  - AGENTS.md or PROJECT_CONTEXT.md lack the "## Reading map" in the hot part, a numbered cold section has no row in it
 *    (the agent opens cold sections only through the Map), or a row points to a section that does not exist;
 *  - two headings of the same level share the same number (e.g. two `### 3.3`), which makes `Grep '^### 3.3'` land on the wrong section;
 *  - a `{{...}}` placeholder is left unfilled (except with `--template`, used in the framework repository);
 *  - request queues (`[R-QUEUE]`): a closed and acknowledged request is still in this repository's ROADMAP.md
 *    (it belongs in LOGS.md §1); a request this repository opened elsewhere (results specs `"label|file|P|statuses"`
 *    in AGENTS.md §6.4, read when the sibling repository is checked out next to this one) is closed with no Ack;
 *    the queue summary in the ROADMAP.md hot part gives a status its block does not have, or (with a `**Queues**`
 *    line) leaves out a pending request;
 *  - ROADMAP.md §2/§4/§5 are not the backlog table / session rows / item details the skills cite, and AGENTS.md has
 *    no `**ROADMAP map:**` line in its hot part saying where they are;
 *  - a folder or skill path under `.agents/` or `.claude/` quoted in AGENTS.md does not exist;
 *  - drift (`[R-FRESH]`): the ACF version in the AGENTS.md header is not this linter's; the ROADMAP.md header is older than
 *    the newest LOGS.md entry; a session row (ROADMAP.md §4) has nothing left to commit (not checked on CI); the hot part
 *    of ROADMAP.md waits for a request that is already closed or archived; an anchor the skills depend on is missing;
 *    the repository has GitHub workflows and none runs this lint;
 *  - test count (`[R-COUNT]`): the PROJECT_CONTEXT.md §1 table has no anchored Total row or does not add up to it; ROADMAP.md §1
 *    or the README does not state it with its `<!-- R-COUNT -->` anchor, or repeats it without one; an anchored line of any
 *    markdown file (history excluded) says another number, or its `<!-- R-COUNT: <type> -->` is not a row of the table;
 *  - a date in a header or at the start of a LOGS.md entry is impossible or in the future; a Reading map row has no "Read when";
 *  - AGENTS.md has no `**Merge policy:**` line (§6.3), which `init-project-context` asks the operator for.
 *
 * Warns (exit 0) when an installed guard is not called by a workflow or hook, or a common rule is not in the AGENTS.md hot part.
 *
 * Legacy (pt-BR) names are accepted: `<!-- fim-quente -->`, `[QUENTE]` and "## Mapa de leitura".
 *
 * Usage: `node .agents/lint-agents.js [folder] [--template]` (via `npm run docs:lint`, called by the `pre-commit` skill).
 * Without `folder`, lints the folder this script is in (if it has AGENTS.md) or `../.agents`.
 * Adjust the ceilings here; never work around them at commit time.
 */
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const ACF_VERSION = '2.11.0'; // template version this file belongs to; the AGENTS.md header must say the same

const args = process.argv.slice(2);
const TEMPLATE_MODE = args.includes('--template');
const folderArg = args.find((a) => !a.startsWith('--'));
const DIR = folderArg
  ? path.resolve(folderArg)
  : fs.existsSync(path.join(__dirname, 'AGENTS.md'))
    ? __dirname
    : path.join(__dirname, '..', '.agents');

const MARKERS = ['<!-- end-hot -->', '<!-- fim-quente -->']; // second one = legacy pt-BR
const MAX_LINE = { default: 1000, 'ROADMAP.md': 600, 'LOGS.md': 600 }; // characters per line; Grep returns whole lines
const maxLine = (f) => MAX_LINE[f] || MAX_LINE.default;
const HOT_CEILING_KB = { 'AGENTS.md': 60, 'ROADMAP.md': 40, 'PROJECT_CONTEXT.md': 30 }; // tune per project; tighten, never loosen without a reason
const CORE_FILES = ['AGENTS.md', 'PROJECT_CONTEXT.md', 'ROADMAP.md', 'LOGS.md'];
const NO_MARKER = ['LOGS.md'];
const REQUIRES_MAP = ['AGENTS.md', 'PROJECT_CONTEXT.md'];
const RE_MAP = /^## (Reading map|Mapa de leitura)/m;
const RE_HEADING = /^(#{1,6})\s/;
const RE_HOT_TAG = /\[(HOT|QUENTE)\]`?\s*$/; // with or without backticks
const RE_NUMBER = /^(#{1,6})\s+(\d+(?:\.\d+)*)\.?\s/;
const RE_SECTION = /^#{1,6}\s+(\d+(?:\.\d+)*)[a-z]?\.?\s/; // `6.3a` counts as 6.3
const RE_MAP_REF = /§(\d+(?:\.\d+)*)(\.x\b|\+)?(?:\s*[–-]\s*§?(\d+(?:\.\d+)*))?/g; // §3.3 · §4.x · §10.1+ · §6.2–§6.4
const RE_PLACEHOLDER = /\{\{[A-Z][A-Z0-9_]*\}\}/g; // starts with a letter: `{{1}}` is content, not a placeholder
const RE_LOG_SECTION = /^## (\d+)\./;
const RE_LOG_DATE = /^- (\d{4}-\d{2}-\d{2})\b/;
const RE_ITEM_ID = /\b([A-Z]\d-\d{2})(\.\d+)?\b/; // backlog ID (P1-02, R2-05); a `.N` suffix is a sub-item
const RE_PARTIAL = /\b(partial|partially|parcial|parcialmente)\b/i;
const MAX_DELIVERY_LINES = 3;

if (!fs.existsSync(DIR)) {
  console.error(`❌ docs:lint — folder not found: ${DIR}`);
  process.exit(1);
}

const errors = [];
const warnings = [];
const delivered = []; // { id, line } from LOGS.md §2
const backlogRows = new Set(); // IDs in the ROADMAP.md backlog table (hot part)
const docs = {}; // file → { lines, marker } (marker = index of the end-hot line, -1 when absent)
const ROOT = path.dirname(DIR); // repository root: queue paths in AGENTS.md §6.4 and `.agents/…` paths are relative to it

// Request queues (`[R-QUEUE]`): same status vocabulary as `skills/request-monitor/watch-queues.sh`.
const CLOSING = ['done', 'refused', 'passed', 'passed-partially', 'failed'];
const STATUSES = ['open', 'in-triage', 'in-progress', 'running', 'blocked', ...CLOSING];
const PT_STATUS = {
  aberto: 'open', aberta: 'open', 'em-triagem': 'in-triage', 'em-andamento': 'in-progress', feito: 'done', feita: 'done',
  'concluído': 'done', 'concluída': 'done', recusado: 'refused', recusada: 'refused', passou: 'passed',
  'passou-parcialmente': 'passed-partially', falhou: 'failed', bloqueado: 'blocked', bloqueada: 'blocked',
};
const RE_QUEUE_ID = /^- \*\*ID:\*\* `([A-Z]+)-(\d+)`/;
const RE_QUEUE_STATUS = /^- \*\*(?:Status|Situação):\*\*\s*(.*)$/;
const RE_QUEUE_ACK = /^- \*\*Ack:\*\*\s*\d{4}-\d{2}-\d{2}/; // no date = not acknowledged yet
const RE_SPEC = /"([^"|]+)\|([^"|]+)\|([A-Z]+(?:,[A-Z]+)*)\|([a-z-]+(?:,[a-z-]+)*)"/g; // "label|file|PREFIXES|statuses"
const RE_QUEUE_SUMMARY = /\*\*(Queues|Filas):?\*\*/;
const RE_ROADMAP_MAP = /^\s*(?:[-*>]\s+)?\*\*(ROADMAP map|Mapa do ROADMAP):\*\*/; // a line of its own, not a mention
// Section roles the generic skills cite by number (template numbering) and how to recognize them by title.
const ROADMAP_ROLES = [
  ['2', /backlog/i, 'backlog table'],
  ['4', /session|sessão|uncommitted|não commitadas/i, 'uncommitted changes per session'],
  ['5', /detail|detalhe/i, 'backlog item details'],
];

const RE_ACF_VERSION = /\*\*(?:ACF template|Template ACF):\*\*\s*v(\d+\.\d+\.\d+)/;
const RE_UPDATED = /\*\*(?:Updated|Atualizado):\*\*\s*(\d{4}-\d{2}-\d{2})/;
const RE_WAITS = /\b(?:waits? for|waiting for|aguarda(?:ndo)?|espera(?:ndo)?)\s+`([A-Z]+)-(\d+)`/gi;
const REQUIRED_ANCHORS = ['R-DOC', 'R-SYNC', 'R-DIAG', 'R-ONLY', 'R-COUNT', 'R-SKILL']; // cited by the session skills
const RE_MERGE_POLICY = /^\s*(?:[-*]\s+)?\*\*(?:Merge policy|Política de merge):\*\*[ \t]*\S/;
const HEADER_LINES = 10;
const COMMON_RULES = ['R-ONLY', 'R-COUNT', 'R-RESULT', 'R-TESTGUARD', 'R-DESTRUCT', 'R-REUSE', 'R-DEPS', 'R-DIAG', 'R-FRESH', 'R-SYNC', 'R-COMMITOK', 'R-PRIVATE']; // §0, every project
const HOOK_GUARDS = ['ask-destructive.js', 'warn-context.js']; // the others run on CI
const RE_COUNT_ANCHOR = /<!--\s*R-COUNT\b(.*?)-->/g; // `<!-- R-COUNT -->` = the total, `<!-- R-COUNT: unit -->` = a type
const RE_COUNT_HISTORY = /(^|\/)((LOGS|CHANGELOG)\.md$|docs\/superpowers\/|node_modules\/)/i; // keeps the numbers of its day
const RE_TEST_WORD = /^[\s*`_@]*(tests?|testes?|test cases?|scenarios?|cen[áa]rios?|casos de teste|blocos de teste)(?!\p{L})/iu;
const MIN_UNANCHORED = 10; // a smaller total repeats by chance (`5 tests` of one file)

/** A `YYYY-MM-DD` that exists and is not in the future (one day of slack for time zones). */
function checkDate(where, date) {
  const d = new Date(`${date}T00:00:00Z`);
  if (Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== date) errors.push(`${where} — ${date} is not a date`);
  else if (d.getTime() > Date.now() + 864e5) errors.push(`${where} — ${date} is in the future`);
}

/** LOGS.md §1/§2: dated entries, newest first; §2 entries of at most 3 lines. */
function checkLogs(f, lines) {
  let section = null;
  let prev = null;
  let entry = null; // { start, count } of the current §2 entry
  const closeEntry = () => {
    if (entry && entry.count > MAX_DELIVERY_LINES) errors.push(`${f}:${entry.start} — §2 entry with ${entry.count} lines (max ${MAX_DELIVERY_LINES}); keep the detail in the PR/commit`);
    entry = null;
  };
  lines.forEach((l, i) => {
    const sec = l.match(RE_LOG_SECTION);
    if (sec) {
      closeEntry();
      section = sec[1];
      prev = null;
      return;
    }
    if (section !== '1' && section !== '2') return;
    if (l.startsWith('- ')) {
      closeEntry();
      const d = l.match(RE_LOG_DATE);
      if (!d) {
        errors.push(`${f}:${i + 1} — entry in §${section} does not start with a date (\`- YYYY-MM-DD\`); undated history goes to §3`);
        return;
      }
      checkDate(`${f}:${i + 1}`, d[1]);
      if (prev && d[1] > prev) errors.push(`${f}:${i + 1} — §${section} entry dated ${d[1]} below an older one (${prev}); newest first`);
      prev = d[1];
      if (section === '2') {
        entry = { start: i + 1, count: 1 };
        const id = l.match(RE_ITEM_ID);
        if (id && !id[2] && !RE_PARTIAL.test(l)) delivered.push({ id: id[1], line: i + 1 });
      }
    } else if (entry && /^\s+\S/.test(l)) entry.count++;
    else closeEntry();
  });
  closeEntry();
}
/** The lines with headings and markers inside code fences indented by one space, so that no check takes them for real ones. */
function maskFences(lines) {
  const fenced = fencedLines(lines);
  return lines.map((l, i) => (fenced[i] && /^(#|<!--)/.test(l) ? ` ${l}` : l));
}

/** For each line, whether it is text inside a code fence. */
function fencedLines(lines) {
  let fence = null;
  return lines.map((l) => {
    const m = l.match(/^\s*(`{3,}(?!.*`)|~{3,})\s*(.*)$/);
    if (!fence && m) fence = m[1];
    else if (fence && m && !m[2] && m[1].startsWith(fence)) fence = null;
    else return fence !== null;
    return false;
  });
}

const files = fs.readdirSync(DIR).filter((f) => f.endsWith('.md')).sort();

/** Lines of the `[HOT]` sections from `start` on: from the heading to the next one of equal or higher level. */
function hotSections(lines, start) {
  const chunks = [];
  for (let i = start; i < lines.length; i++) {
    const m = lines[i].match(RE_HEADING);
    if (!m || !RE_HOT_TAG.test(lines[i])) continue;
    const level = m[1].length;
    let end = i + 1;
    while (end < lines.length) {
      const n = lines[end].match(RE_HEADING);
      if (n && n[1].length <= level) break;
      end++;
    }
    chunks.push(lines.slice(i, end).join('\n'));
    i = end - 1;
  }
  return chunks;
}

/** Order of two section numbers (`3.10` comes after `3.9`). */
function compareSections(a, b) {
  const [x, y] = [a, b].map((n) => n.split('.').map(Number));
  for (let i = 0; i < Math.max(x.length, y.length); i++) if (x[i] !== y[i]) return (x[i] ?? -1) - (y[i] ?? -1);
  return 0;
}

/** Every numbered cold section has a row in the Reading map, and every row points to an existing section. */
function checkReadingMap(f, lines, marker) {
  const start = lines.findIndex((l) => RE_MAP.test(l));
  if (start < 0 || start > marker) return; // already reported
  const refs = []; // { line, from, to, open, any }
  let when = -1; // column of the "Read when"
  for (let i = start + 1; i < marker && !/^(#{1,2}\s|---\s*$)/.test(lines[i]); i++) {
    const cells = lines[i].startsWith('|') ? lines[i].split(/(?<!\\)\|/).map((c) => c.trim()) : [];
    const cell = cells[1] || '';
    if (when < 0) when = cells.findIndex((c) => /^(read when|quando ler|ler quando|abrir quando|quando abrir)/i.test(c));
    else if (cell.includes('§') && /^[-—–]?$/.test(cells[when] || '')) errors.push(`${f}:${i + 1} — the Reading map row of ${cell.match(/§[\d.x+]+/)?.[0] || cell} has no "Read when"; without the trigger no session opens it`);
    if (/\.md\b/.test(cell)) continue; // a section of another file
    for (const [, from, mark, to] of cell.matchAll(RE_MAP_REF)) refs.push({ line: i + 1, from, to, open: mark === '+', any: mark === '.x' });
  }

  const sections = []; // { line, number, cold, body }
  let hotLevel = 0; // level of the `[HOT]` section being read, 0 = none
  lines.forEach((l, i) => {
    const heading = l.match(RE_HEADING);
    if (!heading) {
      if (sections.length && l.trim() && !/^(>|---\s*$|<!--.*-->\s*$)/.test(l)) sections[sections.length - 1].body = true;
      return;
    }
    const level = heading[1].length;
    if (hotLevel && level <= hotLevel) hotLevel = 0;
    if (!hotLevel && RE_HOT_TAG.test(l)) hotLevel = level;
    const number = l.match(RE_SECTION);
    if (number) sections.push({ line: i + 1, number: number[1], cold: i > marker && !hotLevel, body: false });
  });

  const under = (n, parent) => n === parent || n.startsWith(`${parent}.`);
  const covers = (r, n) => {
    if (under(n, r.from) || (r.to && under(n, r.to))) return true;
    if (r.to) return compareSections(n, r.from) > 0 && compareSections(n, r.to) < 0;
    const parent = r.from.replace(/\.\d+$/, ''); // `§10.1+` = 10.1 and the ones after it in §10; `§6+` = 6 and later
    return r.open && compareSections(n, r.from) > 0 && (parent === r.from || under(n, parent));
  };
  for (const s of sections) {
    if (!s.cold || refs.some((r) => covers(r, s.number))) continue;
    if (!s.body && sections.some((c) => c !== s && under(c.number, s.number))) continue; // only a title over its subsections
    errors.push(`${f}:${s.line} — cold section §${s.number} has no row in the Reading map; add one with its "Read when", or no session will open it`);
  }
  for (const r of refs) {
    for (const n of r.any || r.open ? [] : [r.from, r.to].filter(Boolean)) {
      if (!sections.some((s) => s.number === n)) errors.push(`${f}:${r.line} — the Reading map points to §${n}, which does not exist; fix or delete the row`);
    }
  }
}

/** Known status at the start of `text` (`in triage (…)` → in-triage, `done in PR 3` → done, `: open` → open), or null. */
function statusOf(text) {
  const m = text.toLowerCase().replace(/^[\s:(*—–-]+/, '').replace(/-/g, ' ').match(/^[\p{L} ]+/u);
  const words = m ? m[0].trim().split(/\s+/) : [];
  for (let n = Math.min(2, words.length); n >= 1; n--) {
    const key = words.slice(0, n).join('-');
    const st = PT_STATUS[key] || key;
    if (STATUSES.includes(st)) return st;
  }
  return null;
}

/** Request blocks of a queue file: from a `- **ID:**` line to the next ID line or heading. */
function queueBlocks(lines) {
  const blocks = [];
  let cur = null;
  lines.forEach((l, i) => {
    const id = l.match(RE_QUEUE_ID);
    if (id) {
      cur = { id: `${id[1]}-${id[2]}`, prefix: id[1], line: i + 1, status: null, ack: false };
      blocks.push(cur);
    } else if (RE_HEADING.test(l)) cur = null;
    else if (cur) {
      const st = l.match(RE_QUEUE_STATUS);
      if (st && !cur.status) cur.status = statusOf(st[1]);
      if (RE_QUEUE_ACK.test(l)) cur.ack = true;
    }
  });
  return blocks;
}

/**
 * `[R-QUEUE]`: (1) a closed and acknowledged request in this repository's queue must already be in LOGS.md §1;
 * (2) a closed answer to a request this repository opened elsewhere (results spec in AGENTS.md §6.4) needs its Ack;
 * (3) the queue summary in the ROADMAP.md hot part must match the blocks and name every pending one.
 */
function checkQueues() {
  const roadmap = docs['ROADMAP.md'];
  const agents = docs['AGENTS.md'];
  if (!roadmap) return;
  const known = new Map(); // ID → { block, where }
  const readPrefixes = new Set(); // prefixes whose queue file was actually read
  const pending = []; // { id, where } every request the summary must name
  for (const b of queueBlocks(roadmap.lines)) {
    known.set(b.id, { block: b, where: `ROADMAP.md:${b.line}`, own: true });
    readPrefixes.add(b.prefix);
    if (!b.ack) pending.push({ id: b.id, where: `ROADMAP.md:${b.line}` });
    if (!b.status && !b.ack) errors.push(`ROADMAP.md:${b.line} — \`${b.id}\` has no known status, so no session will see it; use one of: ${STATUSES.join(', ').replace(/-/g, ' ')}`);
    if (b.ack && CLOSING.includes(b.status)) errors.push(`ROADMAP.md:${b.line} — \`${b.id}\` is closed (${b.status}) and acknowledged: move it to LOGS.md §1 as 1 line and delete the block ([R-QUEUE])`);
    else if (b.ack) errors.push(`ROADMAP.md:${b.line} — \`${b.id}\` has an Ack but is not closed (${b.status || 'no known status'}); the requester acknowledges only a closing status`);
  }
  if (agents && !TEMPLATE_MODE) {
    const seen = new Set();
    for (const m of agents.lines.join('\n').matchAll(RE_SPEC)) {
      const [, , file, prefixes, statuses] = m;
      const rel = file.trim().replace(/\\/g, '/');
      if (rel === '.agents/ROADMAP.md') prefixes.split(',').forEach((p) => readPrefixes.add(p)); // known even when the queue is empty
      if (rel === '.agents/ROADMAP.md' || seen.has(rel + prefixes)) continue; // own queue: checked above
      seen.add(rel + prefixes);
      const abs = path.resolve(ROOT, rel);
      if (!fs.existsSync(abs)) continue; // sibling repository not checked out here (e.g. CI)
      const wanted = prefixes.split(',');
      const closing = statuses.split(',').filter((s) => CLOSING.includes(s));
      const lines = fs.readFileSync(abs, 'utf8').replace(/\r\n/g, '\n').split('\n');
      wanted.forEach((p) => readPrefixes.add(p));
      for (const b of queueBlocks(lines)) {
        if (!wanted.includes(b.prefix)) continue;
        const where = `${rel}:${b.line}`;
        known.set(b.id, { block: b, where });
        if (!b.ack) pending.push({ id: b.id, where });
        if (!b.ack && closing.includes(b.status)) errors.push(`${where} — \`${b.id}\` (opened by this repository) is closed (${b.status}) with no Ack: handle the result and add \`- **Ack:** YYYY-MM-DD\` to its block ([R-QUEUE])`);
      }
    }
  }
  if (roadmap.marker < 0) return;
  const hot = roadmap.lines.slice(0, roadmap.marker);
  const hotText = hot.join('\n');
  hot.forEach((l, i) => {
    for (const m of l.matchAll(/`([A-Z]+)-(\d+)`/g)) {
      const id = `${m[1]}-${m[2]}`;
      if (!readPrefixes.has(m[1])) continue;
      const said = statusOf(l.slice(m.index + m[0].length).replace(/^\s+/, ''));
      if (!said) continue;
      const k = known.get(id);
      // Another repository moves its own queue (open → in triage…): only the outcome (closed, blocked) must match.
      const outcome = (st) => (CLOSING.includes(st) || st === 'blocked' ? st : 'pending');
      const same = k && (k.own ? said === k.block.status : outcome(said) === outcome(k.block.status));
      if (k && k.block.status && !same) errors.push(`ROADMAP.md:${i + 1} — the summary says \`${id}\` is ${said}, but its block (${k.where}) says ${k.block.status}; update the summary`);
      else if (!k && !CLOSING.includes(said)) errors.push(`ROADMAP.md:${i + 1} — the summary says \`${id}\` is ${said}, but it is in no queue any more; update the summary`);
    }
  });
  hot.forEach((l, i) => {
    for (const [, prefix, n] of l.matchAll(RE_WAITS)) {
      if (!readPrefixes.has(prefix)) continue;
      const k = known.get(`${prefix}-${n}`);
      if (!k) errors.push(`ROADMAP.md:${i + 1} — waits for \`${prefix}-${n}\`, which is in no queue any more; look up its result (LOGS.md) and update the line`);
      else if (CLOSING.includes(k.block.status)) errors.push(`ROADMAP.md:${i + 1} — waits for \`${prefix}-${n}\`, which is already closed (${k.block.status}); update the line`);
    }
  });
  if (!RE_QUEUE_SUMMARY.test(hotText)) return;
  for (const { id, where } of pending) {
    if (!hotText.includes(`\`${id}\``)) errors.push(`ROADMAP.md — \`${id}\` (${where}) is pending but missing from the queue summary in the hot part (**Queues**)`);
  }
}

/** The skills cite ROADMAP.md sections by the template's numbers; a project numbered otherwise declares its map. */
function checkRoadmapMap() {
  const roadmap = docs['ROADMAP.md'];
  const agents = docs['AGENTS.md'];
  if (!roadmap || !agents) return;
  const titles = new Map();
  for (const l of roadmap.lines) {
    const m = l.match(/^## (\d+)\.\s+(.*)$/);
    if (m && !titles.has(m[1])) titles.set(m[1], m[2]);
  }
  const off = ROADMAP_ROLES.filter(([n, re]) => !re.test(titles.get(n) || '')).map(([n, , role]) => `§${n} is not the ${role}`);
  if (!off.length) return;
  const hot = agents.marker < 0 ? agents.lines : agents.lines.slice(0, agents.marker);
  if (!hot.some((l) => RE_ROADMAP_MAP.test(l))) errors.push(`AGENTS.md — ROADMAP.md is numbered differently from the template (${off.join('; ')}): declare a \`**ROADMAP map:**\` line in the hot part of [R-SKILL] (§6) so the generic skills use the right sections`);
}

/**
 * Folders and skill paths under `.agents/` or `.claude/` quoted in AGENTS.md must exist (where a skill lives).
 * Plain files and lock folders are not checked: they are created at run time and often quoted as "no `x.json`".
 */
function checkPaths() {
  const agents = docs['AGENTS.md'];
  if (!agents) return;
  agents.lines.forEach((l, i) => {
    for (const m of l.matchAll(/`(\.(?:agents|claude)\/[^`\s*<>{}|]*)`/g)) {
      if (!m[1].endsWith('/') && !m[1].includes('/skills/')) continue;
      if (/\/locks\/$/.test(m[1])) continue;
      if (!fs.existsSync(path.join(ROOT, m[1]))) errors.push(`AGENTS.md:${i + 1} — path \`${m[1]}\` does not exist in the repository; fix the path or remove the mention`);
    }
  });
}

/** `[R-FRESH]`: version header × linter, anchors the skills cite, ROADMAP.md header × newest LOGS.md entry. */
function checkFreshness() {
  const agents = docs['AGENTS.md'];
  const roadmap = docs['ROADMAP.md'];
  const logs = docs['LOGS.md'];
  if (agents) {
    const i = agents.lines.slice(0, HEADER_LINES).findIndex((l) => RE_ACF_VERSION.test(l));
    if (i < 0) errors.push(`AGENTS.md — no \`**ACF template:** vX.Y.Z\` in the header; declare the version (this linter is v${ACF_VERSION})`);
    else {
      const v = agents.lines[i].match(RE_ACF_VERSION)[1];
      if (v !== ACF_VERSION) errors.push(`AGENTS.md:${i + 1} — the header says ACF v${v}, but this linter is v${ACF_VERSION}; follow the CHANGELOG between them and update linter, skills and header together`);
    }
    if (!agents.lines.some((l) => RE_MERGE_POLICY.test(l))) errors.push('AGENTS.md — no `**Merge policy:**` line in §6.3; ask the operator (`auto-on-green`, `manual` or their own rule) and record it');
    const text = agents.lines.join('\n');
    for (const a of REQUIRED_ANCHORS) {
      if (!new RegExp(`\\b${a}(?![A-Z-])`).test(text)) errors.push(`AGENTS.md — rule \`[${a}]\` is missing; the session skills cite it (copy it from the template or name the equivalent rule next to it)`);
    }
  }
  if (!roadmap || !logs) return;
  const i = roadmap.lines.slice(0, HEADER_LINES).findIndex((l) => RE_UPDATED.test(l));
  const dates = logs.lines.map((l) => (l.match(RE_LOG_DATE) || [])[1]).filter(Boolean).sort();
  const newest = dates[dates.length - 1];
  if (i < 0 || !newest) return;
  const date = roadmap.lines[i].match(RE_UPDATED)[1];
  if (date < newest) errors.push(`ROADMAP.md:${i + 1} — updated ${date}, but LOGS.md has an entry of ${newest}: re-read the status and the backlog table, fix what is outdated, then change the date`);
}

/** ROADMAP.md session rows describe uncommitted work: a row whose files are committed in every worktree is a leftover. */
function checkSessionRows() {
  const roadmap = docs['ROADMAP.md'];
  if (!roadmap || process.env.CI) return; // a CI checkout is always clean
  const start = roadmap.lines.findIndex((l) => /^## /.test(l) && ROADMAP_ROLES[1][1].test(l));
  if (start < 0) return;
  const rows = [];
  for (let i = start + 1; i < roadmap.lines.length && !RE_HEADING.test(roadmap.lines[i]); i++) {
    const l = roadmap.lines[i];
    if (l.startsWith('|')) rows.push({ line: i + 1, cells: l.split('|').slice(1, -1).map((c) => c.trim()) });
  }
  const [head, , ...body] = rows;
  const filled = body.filter((r) => r.cells.some(Boolean));
  if (!filled.length) return;
  const changed = (cwd) => {
    const st = spawnSync('git', ['-c', 'core.quotepath=off', 'status', '--porcelain', '--no-renames', '--untracked-files=all'], { cwd, encoding: 'utf8' });
    return st.status === 0 ? st.stdout.split('\n').filter(Boolean).map((l) => l.slice(3).replace(/^"|"$/g, '')) : null;
  };
  const here = changed(ROOT);
  if (!here) return; // not a git repository
  const list = spawnSync('git', ['worktree', 'list', '--porcelain'], { cwd: ROOT, encoding: 'utf8' }).stdout || '';
  const trees = [...list.matchAll(/^worktree (.+)$/gm)].map((m) => m[1].trim());
  const dirty = trees.length > 1 ? [...new Set(trees.flatMap((t) => changed(t) || []))] : here; // another session may work in a linked worktree
  const col = head.cells.findIndex((c) => /files|arquivos/i.test(c));
  for (const { line, cells } of filled) {
    const quoted = [...(cells[col] || '').matchAll(/`([^`]+)`/g)].map((m) => m[1].replace(/\\/g, '/'));
    if (dirty.length && (!quoted.length || quoted.some((q) => /[*{<]|…|\.\.\./.test(q)))) continue; // cannot be matched to paths
    const pending = quoted.some((q) => dirty.some((d) => d === q || d.startsWith(q.replace(/\/?$/, '/')) || d.endsWith('/' + q)));
    if (!pending) errors.push(`ROADMAP.md:${line} — session row \`${cells[0]}\` lists files with nothing left to commit in any worktree here; delete the row (if another computer has that work, ask first)`);
  }
}

/** Text of the GitHub workflows without comments, or null when there is none. */
function workflows() {
  const dir = path.join(ROOT, '.github', 'workflows');
  const flows = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => /\.ya?ml$/.test(f)) : [];
  return flows.length ? flows.map((f) => fs.readFileSync(path.join(dir, f), 'utf8').replace(/(^|\s)#.*$/gm, '$1')).join('\n') : null;
}

/** An installed guard that nothing calls protects nothing. */
function checkGuards() {
  const dir = path.join(DIR, 'guards');
  if (!fs.existsSync(dir)) return;
  const readIf = (...p) => (fs.existsSync(path.join(ROOT, ...p)) ? fs.readFileSync(path.join(ROOT, ...p), 'utf8') : '');
  const settings = readIf('.claude', 'settings.json') + readIf('.claude', 'settings.local.json');
  const ci = workflows();
  let scripts = {};
  try {
    scripts = JSON.parse(readIf('package.json') || '{}').scripts || {};
  } catch {
    // not this lint's business
  }
  for (const g of fs.readdirSync(dir).filter((f) => f.endsWith('.js'))) {
    if (HOOK_GUARDS.includes(g)) {
      if (fs.existsSync(path.join(ROOT, '.claude')) && !settings.includes(g)) warnings.push(`.agents/guards/${g} is installed but .claude/settings.json does not call it; add the hook in its header, or delete the file`);
    } else if (ci !== null && !ci.includes(g) && !Object.entries(scripts).some(([name, cmd]) => String(cmd).includes(g) && ci.includes(name))) {
      warnings.push(`.agents/guards/${g} is installed but no workflow calls it; add the step, or delete the file`);
    }
  }
}

/** The rules of every turn are read at startup only from the hot part. */
function checkCommonRules() {
  const agents = docs['AGENTS.md'];
  if (!agents || agents.marker < 0) return;
  const hot = agents.lines.slice(0, agents.marker).join('\n');
  for (const a of COMMON_RULES) {
    // Defined: `[R-X]`: …, in the "When" cell, in a heading, or next to the project's own name (`[R-Y]` (`[R-X]`)). A citation is not enough.
    const defined = new RegExp(`\\b${a}\\]?[\`*]*(?:\\s*\\([^)\\n]*\\))?[*\`]*\\s*:|^\\|\\s*\`?\\[?${a}\\]?\`?\\s*\\||^#+ .*\\[${a}\\]|^\\|[^|\\n]*\\b${a}\\b|\\]\` \\(\`\\[${a}\\]`, 'm');
    const renamed = new RegExp(`^\\|.*\\|\\s*\`?\\[?${a}\\]?\`?\\s*\\|`, 'm'); // table of equivalent names, anywhere
    if (!defined.test(hot) && !renamed.test(agents.lines.join('\n'))) warnings.push(`AGENTS.md — rule \`[${a}]\` is not in the hot part; copy it from the template, or name it next to the project's own rule`);
  }
}

/** A repository with GitHub workflows runs this lint in one of them, so a skipped local run does not hide the drift. */
function checkCi() {
  const ci = workflows();
  if (ci !== null && !/docs:lint|lint-agents/.test(ci)) errors.push('.github/workflows — no workflow runs the docs lint; add a step with this script (it needs only Node)');
}

/** Number written in a table cell and nothing else (`**1,190**` → 1190), or null. */
function cellNumber(cell) {
  const t = cell.replace(/<!--.*?-->/g, '').replace(/[*`\s]/g, '');
  return /^(\d+|\d{1,3}([.,]\d{3})+)$/.test(t) ? Number(t.replace(/[.,]/g, '')) : null;
}
const tableCells = (l) => l.trim().replace(/^\||\|$/g, '').split(/(?<!\\)\|/).map((c) => c.trim());
const cellLabel = (cells) => (cells.find((c) => c.replace(/<!--.*?-->/g, '').trim()) || '').replace(/<!--.*?-->|[*`]/g, '').trim();

/** Count anchors of a line: null = the total, a string = a type. Quoted ones (inline code) are text. */
function countAnchors(line) {
  return [...line.replace(/(`+).*?\1/g, '').matchAll(RE_COUNT_ANCHOR)].map((m) => (m[1].trim() ? m[1].trim() : null));
}

/** Integers of a line with the text after each one; `%20` of a badge URL is a space. */
function numbersIn(line) {
  const text = line.replace(/<!--.*?-->/g, '').replace(/%20/g, ' ');
  return [...text.matchAll(/(?<![\w.,])(\d{1,3}(?:[.,]\d{3})+|\d+)(?!\w|[.,]\d)/g)].map((m) => ({
    value: Number(m[1].replace(/[.,]/g, '')),
    after: text.slice(m.index + m[1].length),
  }));
}

/** Does the line state `value`? In a table row, a cell that is only a number decides. */
function states(line, value) {
  const cells = line.trim().startsWith('|') ? tableCells(line).map(cellNumber).filter((n) => n !== null) : [];
  return cells.length ? cells.includes(value) : numbersIn(line).some((n) => n.value === value);
}

/** Markdown files that may repeat the count: the repository's (git, ignored ones out) or, without git, the four and the README. */
function countFiles() {
  const found = new Map(['README.md', ...CORE_FILES].map((f) => [f === 'README.md' ? path.join(ROOT, f) : path.join(DIR, f), f]));
  const git = spawnSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', '*.md'], { cwd: ROOT, encoding: 'utf8' });
  for (const rel of git.status === 0 ? git.stdout.split('\0').filter(Boolean) : []) {
    const abs = path.join(ROOT, rel);
    if (!found.has(abs)) found.set(abs, rel);
  }
  return [...found].filter(([abs, name]) => !RE_COUNT_HISTORY.test(name) && fs.existsSync(abs)).map(([abs, name]) => {
    const lines = fs.readFileSync(abs, 'utf8').replace(/\r\n/g, '\n').split('\n');
    const fenced = fencedLines(lines);
    return { name, lines: lines.map((l, i) => (fenced[i] ? '' : l)) };
  });
}

/** [start, end) of the `## 1.` section. */
function firstSection(lines) {
  const start = lines.findIndex((l) => /^## 1\.\s/.test(l));
  if (start < 0) return [0, 0];
  const end = lines.findIndex((l, i) => i > start && /^##?\s/.test(l));
  return [start, end < 0 ? lines.length : end];
}

/**
 * `[R-COUNT]`: the anchored Total row of the PROJECT_CONTEXT.md §1 table is the source; its rows add up to it, ROADMAP.md §1
 * and the README state it, and every anchored line of the repository says the same number. The code is not counted here.
 */
function checkCounts() {
  const all = countFiles();
  const context = all.find((f) => f.name === 'PROJECT_CONTEXT.md');
  if (!context) return; // already reported
  const [from, to] = firstSection(context.lines);
  const isRow = (i) => i >= from && i < to && context.lines[i].trim().startsWith('|');
  const totals = [];
  for (let i = from; i < to; i++) if (isRow(i) && countAnchors(context.lines[i]).includes(null)) totals.push(i);
  if (totals.length !== 1) {
    errors.push(totals.length
      ? `PROJECT_CONTEXT.md — §1 has ${totals.length} rows with the \`<!-- R-COUNT -->\` anchor (lines ${totals.map((i) => i + 1).join(', ')}); only the Total row has it ([R-COUNT])`
      : 'PROJECT_CONTEXT.md — §1 has no `Total` row with the `<!-- R-COUNT -->` anchor; it is the source of the test count ([R-COUNT])');
    return;
  }
  const at = totals[0];
  const totalCells = tableCells(context.lines[at]);
  const col = totalCells.findIndex((c) => cellNumber(c) !== null);
  if (col < 0) {
    errors.push(`PROJECT_CONTEXT.md:${at + 1} — the anchored total row has no number in a cell of its own`);
    return;
  }
  const total = cellNumber(totalCells[col]);

  let first = at;
  while (isRow(first - 1)) first--;
  const types = new Map(); // label of a row or subtotal, lower case → number
  const sums = { rows: null, subtotals: null };
  for (let i = first; isRow(i); i++) {
    if (i === at) continue;
    const cells = tableCells(context.lines[i]);
    const n = cellNumber(cells[col] || '');
    if (n === null) continue;
    const label = cellLabel(cells).toLowerCase();
    if (/^total\b/.test(label)) continue;
    const sub = label.match(/^subtotal\b[\s:·—-]*(.*)$/);
    types.set(sub ? sub[1] : label, n);
    const kind = sub ? 'subtotals' : 'rows';
    sums[kind] = (sums[kind] || 0) + n;
  }
  for (const [kind, sum] of Object.entries(sums)) {
    if (sum !== null && sum !== total) errors.push(`PROJECT_CONTEXT.md:${at + 1} — the ${kind} add up to ${sum}, but the total says ${total}; recount (what is not a test stays out of this table)`);
  }

  for (const { name, lines } of all) {
    const own = name === 'ROADMAP.md' || name === 'PROJECT_CONTEXT.md';
    const [start, end] = own ? firstSection(lines) : [0, lines.length];
    let stated = false;
    lines.forEach((l, i) => {
      const anchors = countAnchors(l);
      const inside = i >= start && i < end;
      for (const key of anchors) {
        if (key === null) {
          if (inside) stated = true;
          if (!states(l, total)) errors.push(`${name}:${i + 1} — the count is ${total} (PROJECT_CONTEXT.md §1), but this anchored line does not say it; update the line`);
          continue;
        }
        const type = key.startsWith(':') ? key.slice(1).trim() : null;
        const n = type === null ? undefined : types.get(type.toLowerCase());
        if (n === undefined) errors.push(`${name}:${i + 1} — anchor \`R-COUNT${type === null ? ' ' : ''}${key}\` matches no row of the PROJECT_CONTEXT.md §1 table; use \`<!-- R-COUNT: <row label> -->\``);
        else if (!states(l, n)) errors.push(`${name}:${i + 1} — the count of \`${type}\` is ${n} (PROJECT_CONTEXT.md §1), but this anchored line does not say it; update the line`);
      }
      if (anchors.length || !inside || total < MIN_UNANCHORED || !(own || name === 'README.md')) return;
      const cells = l.trim().startsWith('|') ? tableCells(l) : [];
      const totalRow = /^total\b/i.test(cellLabel(cells)) && cells.some((c) => cellNumber(c) === total);
      if (totalRow || numbersIn(l).some((n) => n.value === total && RE_TEST_WORD.test(n.after))) {
        errors.push(`${name}:${i + 1} — repeats the test count without an anchor; add \`<!-- R-COUNT -->\` at the end of the line ([R-COUNT])`);
      }
    });
    if (!stated && total > 0 && (name === 'ROADMAP.md' || name === 'README.md')) {
      errors.push(`${name} — ${own ? '§1 ' : ''}does not state the test count with its \`<!-- R-COUNT -->\` anchor (${total} in PROJECT_CONTEXT.md §1)`);
    }
  }
}

for (const f of CORE_FILES) if (!files.includes(f)) errors.push(`${f} — file missing; copy it from the ACF templates`);

for (const f of files) {
  const text = fs.readFileSync(path.join(DIR, f), 'utf8').replace(/\r\n/g, '\n');
  const raw = text.split('\n');
  const lines = maskFences(raw);
  const longest = raw.reduce((max, l) => Math.max(max, l.length), 0);
  const numbers = new Map();

  lines.forEach((l, i) => {
    if (raw[i].length > maxLine(f)) errors.push(`${f}:${i + 1} — line with ${raw[i].length} characters (max ${maxLine(f)}); split into sub-items or move the detail to LOGS.md`);
    const num = l.match(RE_NUMBER);
    if (num) {
      // key = level + number: `## 1.` and `### 1.` do not collide for `Grep '^### 1'`
      const key = `${num[1]} ${num[2]}`;
      if (numbers.has(key)) errors.push(`${f}:${i + 1} — section ${num[1]} ${num[2]} duplicated (already on line ${numbers.get(key)}); renumber`);
      else numbers.set(key, i + 1);
    }
    if (!TEMPLATE_MODE) {
      const ph = l.match(RE_PLACEHOLDER);
      if (ph) errors.push(`${f}:${i + 1} — unfilled placeholder: ${[...new Set(ph)].join(', ')}`);
    }
  });

  let hotKb = null;
  if (!NO_MARKER.includes(f)) {
    const hits = lines.map((l, i) => (MARKERS.includes(l) ? i : -1)).filter((i) => i >= 0);
    if (hits.length === 0) errors.push(`${f} — marker ${MARKERS[0]} missing (must be alone on a line)`);
    else {
      if (hits.length > 1) errors.push(`${f} — marker found ${hits.length} times (lines ${hits.map((i) => i + 1).join(', ')}); keep only one`);
      const idx = hits[0];
      lines.slice(0, idx).forEach((l, i) => {
        if (RE_HEADING.test(l) && RE_HOT_TAG.test(l)) errors.push(`${f}:${i + 1} — [HOT] section above the marker (already hot); remove the tag`);
      });
      const hot = lines.slice(0, idx).join('\n');
      const extras = hotSections(lines, idx + 1);
      hotKb = (Buffer.byteLength(hot) + extras.reduce((s, t) => s + Buffer.byteLength(t), 0)) / 1024;
      const ceiling = HOT_CEILING_KB[f];
      if (ceiling && hotKb > ceiling) errors.push(`${f} — hot part (above the marker + [HOT]) is ${hotKb.toFixed(0)} KB (ceiling ${ceiling} KB); move a section below the marker and point to it in the Map`);
      if (REQUIRES_MAP.includes(f) && !RE_MAP.test(hot)) errors.push(`${f} — no "## Reading map (on demand)" in the hot part`);
      if (REQUIRES_MAP.includes(f)) checkReadingMap(f, lines, idx);
      if (f === 'ROADMAP.md') {
        for (const l of lines.slice(0, idx)) {
          const row = l.match(/^\|\s*\**([A-Z]\d-\d{2})\**\s*\|/);
          if (row) backlogRows.add(row[1]);
        }
      }
    }
  }
  if (f === 'LOGS.md') checkLogs(f, lines);
  const header = lines.slice(0, HEADER_LINES).findIndex((l) => RE_UPDATED.test(l));
  if (header >= 0) checkDate(`${f}:${header + 1}`, lines[header].match(RE_UPDATED)[1]);
  docs[f] = { lines, marker: lines.findIndex((l) => MARKERS.includes(l)) };

  console.log(
    `${f.padEnd(20)} total ${String((Buffer.byteLength(text) / 1024).toFixed(0)).padStart(4)} KB · hot ${hotKb === null ? '  —  ' : String(hotKb.toFixed(0)).padStart(3) + ' KB'} · ${lines.length} lines · longest line ${longest}`,
  );
}

for (const { id, line } of delivered) {
  if (backlogRows.has(id)) errors.push(`ROADMAP.md — ${id} is delivered in LOGS.md §2 (line ${line}) but still in the backlog table; remove the row and its body`);
}

checkRoadmapMap();
checkQueues();
checkFreshness();
if (!TEMPLATE_MODE) {
  checkPaths();
  checkCounts();
  checkSessionRows();
  checkCi();
  checkGuards();
  checkCommonRules();
}

if (warnings.length) {
  console.log(`\n⚠️ docs:lint — ${warnings.length} warning(s):`);
  for (const w of warnings) console.log(' - ' + w);
}

if (errors.length) {
  console.error(`\n❌ docs:lint — ${errors.length} problem(s):`);
  for (const e of errors) console.error(' - ' + e);
  process.exit(1);
}
console.log(`\n✅ docs:lint OK${TEMPLATE_MODE ? ' (template mode: placeholders allowed)' : ''}`);
