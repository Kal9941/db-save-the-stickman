#!/usr/bin/env node
/**
 * Lint for the `.agents/` documents — hot/cold pattern (`AGENTS.md` §0.1 `[R-DOC]`).
 *
 * Fails (exit 1) when:
 *  - a file that requires the marker lacks `<!-- end-hot -->` alone on a line (or has it more than once);
 *  - the effective hot part (above the marker + `[HOT]` sections below it) exceeds that file's KB ceiling;
 *  - a `[HOT]` section sits above the marker (redundant: it is already hot);
 *  - any line exceeds the character ceiling (the agent's read tool works line by line, and Grep returns whole lines:
 *    ROADMAP.md and LOGS.md, the files most searched by Grep, have a lower ceiling);
 *  - a LOGS.md §1/§2 entry does not start with a date, is older than the entry below it, or a §2 entry exceeds 3 lines;
 *  - a backlog item delivered in LOGS.md §2 is still a row of the ROADMAP.md backlog table (partial deliveries and
 *    sub-items such as `P2-08.04` are ignored);
 *  - AGENTS.md or PROJECT_CONTEXT.md lack the "## Reading map" in the hot part;
 *  - two headings of the same level share the same number (e.g. two `### 3.3`), which makes `Grep '^### 3.3'` land on the wrong section;
 *  - a `{{...}}` placeholder is left unfilled (except with `--template`, used in the framework repository).
 *
 * Legacy (pt-BR) names are accepted: `<!-- fim-quente -->`, `[QUENTE]` and "## Mapa de leitura".
 *
 * Usage: `node .agents/lint-agents.js [folder] [--template]` (via `npm run docs:lint`, called by the `pre-commit` skill).
 * Without `folder`, lints the folder this script is in (if it has AGENTS.md) or `../.agents`.
 * Adjust the ceilings here; never work around them at commit time.
 */
const fs = require('fs');
const path = require('path');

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
const NO_MARKER = ['LOGS.md'];
const REQUIRES_MAP = ['AGENTS.md', 'PROJECT_CONTEXT.md'];
const RE_MAP = /^## (Reading map|Mapa de leitura)/m;
const RE_HEADING = /^(#{1,6})\s/;
const RE_HOT_TAG = /\[(HOT|QUENTE)\]\s*$/;
const RE_NUMBER = /^(#{1,6})\s+(\d+(?:\.\d+)*)\.?\s/;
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
const delivered = []; // { id, line } from LOGS.md §2
const backlogRows = new Set(); // IDs in the ROADMAP.md backlog table (hot part)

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

for (const f of files) {
  const text = fs.readFileSync(path.join(DIR, f), 'utf8').replace(/\r\n/g, '\n');
  const lines = text.split('\n');
  const longest = Math.max(...lines.map((l) => l.length));
  const numbers = new Map();

  lines.forEach((l, i) => {
    if (l.length > maxLine(f)) errors.push(`${f}:${i + 1} — line with ${l.length} characters (max ${maxLine(f)}); split into sub-items or move the detail to LOGS.md`);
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
      if (f === 'ROADMAP.md') {
        for (const l of lines.slice(0, idx)) {
          const row = l.match(/^\|\s*([A-Z]\d-\d{2})\s*\|/);
          if (row) backlogRows.add(row[1]);
        }
      }
    }
  }
  if (f === 'LOGS.md') checkLogs(f, lines);

  console.log(
    `${f.padEnd(20)} total ${String((text.length / 1024).toFixed(0)).padStart(4)} KB · hot ${hotKb === null ? '  —  ' : String(hotKb.toFixed(0)).padStart(3) + ' KB'} · ${lines.length} lines · longest line ${longest}`,
  );
}

for (const { id, line } of delivered) {
  if (backlogRows.has(id)) errors.push(`ROADMAP.md — ${id} is delivered in LOGS.md §2 (line ${line}) but still in the backlog table; remove the row and its body`);
}

if (errors.length) {
  console.error(`\n❌ docs:lint — ${errors.length} problem(s):`);
  for (const e of errors) console.error(' - ' + e);
  process.exit(1);
}
console.log(`\n✅ docs:lint OK${TEMPLATE_MODE ? ' (template mode: placeholders allowed)' : ''}`);
