// Usage: node supabase/words/validate.js <words.json> [--per-difficulty N] [--exclude other.json[,more.json]]
//   [--lang pt|en|es] [--partial]   (F-018; --partial: pilot or draft, no counts per category)
// Prints every problem; exit 1 if any. A file is either a list of words or a pack `{ version, words }` (F-008).
// Online pool: `validate.js r1-words.json --exclude practice-words.json`; practice pack:
// `validate.js practice-words.json --per-difficulty 5 --exclude r1-words.json` — the two never share a word (D-24).
'use strict';
const fs = require('node:fs');
const { validateWords } = require('./lib.js');

const args = process.argv.slice(2);
const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const load = (file) => {
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  return Array.isArray(data) ? data : data.words;
};

const errors = [];
const data = JSON.parse(fs.readFileSync(args[0], 'utf8'));
if (!Array.isArray(data) && !(Number.isInteger(data.version) && data.version > 0)) {
  errors.push('pack: version must be a positive integer');
}
const list = load(args[0]);
const exclude = (opt('--exclude') || '').split(',').filter(Boolean).flatMap((f) => load(f).map((e) => e.word));
errors.push(...validateWords(list, { perDifficulty: Number(opt('--per-difficulty')) || undefined, exclude,
  language: opt('--lang'), partial: args.includes('--partial') }));
for (const e of errors) console.log(e);
console.log(errors.length ? `${errors.length} problem(s) in ${list.length} words` : `OK: ${list.length} words`);
process.exit(errors.length ? 1 : 0);
