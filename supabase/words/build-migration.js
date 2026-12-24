// Usage: node supabase/words/build-migration.js <words.json> <out.sql> [--per-difficulty N] [--exclude a.json[,b.json]]
//   [--lang pt|en|es] [--header 'line 1|line 2'] — refuses an invalid pool (same checks as validate.js).
// R1-03: `build-migration.js r1-words.json <out>`; batch 2 (2026-12-18): `--per-difficulty 20 --exclude
// r1-words.json,practice-words.json`.
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { validateWords, buildMigrationSql } = require('./lib.js');

const args = process.argv.slice(2);
const opt = (name) => (args.includes(name) ? args[args.indexOf(name) + 1] : undefined);
const load = (f) => {
  const v = JSON.parse(fs.readFileSync(path.resolve(path.dirname(args[0]), f), 'utf8'));
  return Array.isArray(v) ? v : v.words;
};
const list = JSON.parse(fs.readFileSync(args[0], 'utf8'));
const exclude = (opt('--exclude') || '').split(',').filter(Boolean).flatMap((f) => load(f).map((e) => e.word));
const errors = validateWords(list, { perDifficulty: Number(opt('--per-difficulty')) || undefined, exclude, language: opt('--lang') });
if (errors.length) {
  for (const e of errors) console.error(e);
  process.exit(1);
}
const header = opt('--header') ? opt('--header').split('|').map((l) => `-- ${l}`) : undefined;
fs.writeFileSync(args[1], buildMigrationSql(list, { header, language: opt('--lang') }), 'utf8');
console.log(`wrote ${args[1]} (${list.length} words)`);
