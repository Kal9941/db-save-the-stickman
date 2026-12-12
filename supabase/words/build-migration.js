// Usage: node supabase/words/build-migration.js <words.json> <out.sql> — refuses an invalid pool.
'use strict';
const fs = require('node:fs');
const { validateWords, buildMigrationSql } = require('./lib.js');

const list = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const errors = validateWords(list);
if (errors.length) {
  for (const e of errors) console.error(e);
  process.exit(1);
}
fs.writeFileSync(process.argv[3], buildMigrationSql(list), 'utf8');
console.log(`wrote ${process.argv[3]} (${list.length} words)`);
