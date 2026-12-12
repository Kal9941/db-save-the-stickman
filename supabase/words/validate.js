// Usage: node supabase/words/validate.js <words.json> — prints every problem; exit 1 if any.
'use strict';
const fs = require('node:fs');
const { validateWords } = require('./lib.js');

const list = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const errors = validateWords(list);
for (const e of errors) console.log(e);
console.log(errors.length ? `${errors.length} problem(s) in ${list.length} words` : `OK: ${list.length} words`);
process.exit(errors.length ? 1 : 0);
