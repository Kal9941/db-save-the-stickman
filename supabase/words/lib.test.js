// Tests for the R1-03 word library (plan docs/superpowers/plans/2026-12-12-r1-03-word-seed.md, Task 1).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const lib = require('./lib.js');

const CATEGORIES = ['Animais', 'Frutas', 'Comidas', 'Profissões', 'Objetos da casa', 'Esportes', 'Países',
  'Corpo humano', 'Natureza', 'Instrumentos musicais'];
const DIFFICULTIES = ['easy', 'medium', 'hard'];

// Synthetic valid pool: 300 unique 4-letter words starting with Q (QAAA, QAAB, ...)
function letters(n) {
  const a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  return a[Math.floor(n / 676) % 26] + a[Math.floor(n / 26) % 26] + a[n % 26];
}
function validPool() {
  const list = [];
  let n = 0;
  for (const category of CATEGORIES) {
    for (const difficulty of DIFFICULTIES) {
      for (let i = 0; i < 10; i++) {
        list.push({ category, word: 'Q' + letters(n++), difficulty,
          hints: ['Primeira dica vaga', 'Segunda dica melhor', 'Terceira dica clara'] });
      }
    }
  }
  return list;
}
function oneError(list, pattern) {
  const errors = lib.validateWords(list);
  assert.equal(errors.length, 1, `expected exactly one error, got: ${JSON.stringify(errors)}`);
  assert.match(errors[0], pattern);
}

test('normalize maps accents like the SQL translate', () => {
  assert.equal(lib.normalize('AÇAÍ'), 'ACAI');
  assert.equal(lib.normalize('PÉ-DE-MOLEQUE'), 'PE-DE-MOLEQUE');
});

test('patternOf keeps spaces and hyphens', () => {
  assert.equal(lib.patternOf('PÉ-DE-MOLEQUE'), '__-__-_______');
  assert.equal(lib.patternOf('FUTEBOL AMERICANO'), '_______ _________');
});

test('sameWord ignores accents, case and surrounding spaces', () => {
  assert.ok(lib.sameWord(' acai ', 'AÇAÍ'));
  assert.ok(lib.sameWord('Pé-de-moleque', 'PÉ-DE-MOLEQUE'));
  assert.ok(!lib.sameWord('ACAIS', 'AÇAÍ'));
});

test('validateWords accepts a valid 300-word pool', () => {
  assert.deepEqual(lib.validateWords(validPool()), []);
});

test('validateWords rejects a category with 29 words', () => {
  const list = validPool();
  list.pop(); // last of Instrumentos musicais / hard
  const errors = lib.validateWords(list);
  assert.ok(errors.some((e) => /Instrumentos musicais/.test(e)), JSON.stringify(errors));
});

test('validateWords rejects a broken 10/10/10 split', () => {
  const list = validPool();
  list[10].difficulty = 'easy'; // Animais: 11 easy, 9 medium
  const errors = lib.validateWords(list);
  assert.ok(errors.some((e) => /Animais/.test(e) && /easy/.test(e)), JSON.stringify(errors));
});

test('validateWords rejects a duplicate word', () => {
  const list = validPool();
  list[40].word = list[0].word;
  oneError(list, /duplicate/i);
});

test('validateWords rejects a word outside the schema format', () => {
  const list = validPool();
  list[0].word = 'Gato';
  oneError(list, /format/i);
});

test('validateWords rejects a word with 2 hints', () => {
  const list = validPool();
  list[0].hints = ['Primeira dica vaga', 'Segunda dica melhor'];
  oneError(list, /3 hints/i);
});

test('validateWords rejects a hint over 60 characters', () => {
  const list = validPool();
  list[0].hints[0] = 'x'.repeat(61);
  oneError(list, /60/);
});

test('validateWords rejects a hint with an inflected form of the word', () => {
  const list = validPool();
  list[0] = { ...list[0], word: 'PEIXE', hints: ['Vive na água', 'Um peixinho dourado', 'Tem escamas e nadadeiras'] };
  oneError(list, /root|contains/i);
});

test('validateWords rejects a hint about letters', () => {
  const list = validPool();
  list[0].hints[2] = 'Começa com G';
  oneError(list, /letters|length/i);
});

test('validateWords rejects two equal hints', () => {
  const list = validPool();
  list[0].hints[1] = list[0].hints[0];
  oneError(list, /distinct/i);
});

test('validateWords rejects a word reserved for the pgTAP fixtures', () => {
  const list = validPool();
  list[0] = { ...list[0], word: 'JABUTICABA', hints: ['Nasce no tronco', 'Roxa e redonda', 'Fruta típica de Minas'] };
  oneError(list, /reserved/i);
});

const entry = { category: 'Animais', word: 'GATO', difficulty: 'medium', hints: ['a', 'b', 'c'] };
const goodRevealed = { facts: true, spelling: true, order: true, antiGoals: true, category: true,
  suggestedDifficulty: 'medium', reasons: 'ok' };

test('scoreVerdict passes a good verdict', () => {
  const blind = { after1: ['CAO', 'RATO', 'LEAO'], after2: ['GATO', 'CAO', 'RATO'], after3: ['GATO', 'TIGRE', 'LINCE'] };
  const r = lib.scoreVerdict(entry, blind, goodRevealed);
  assert.equal(r.pass, true);
  assert.deepEqual(r.failures, []);
  assert.equal(r.suggestedDifficulty, 'medium');
});

test('scoreVerdict rule 1: word missing from the top 3 after 3 hints', () => {
  const blind = { after1: ['CAO', 'RATO', 'LEAO'], after2: ['GATO', 'CAO', 'RATO'], after3: ['TIGRE', 'LINCE', 'ONCA'] };
  assert.ok(lib.scoreVerdict(entry, blind, goodRevealed).failures.includes('rule1'));
});

test('scoreVerdict rule 2: word missing from the top 3 after 2 hints', () => {
  const blind = { after1: ['CAO', 'RATO', 'LEAO'], after2: ['CAO', 'RATO', 'LEAO'], after3: ['GATO', 'TIGRE', 'LINCE'] };
  assert.ok(lib.scoreVerdict(entry, blind, goodRevealed).failures.includes('rule2'));
});

test('scoreVerdict rule 3: medium word is the first guess after hint 1', () => {
  const blind = { after1: ['gato', 'RATO', 'LEAO'], after2: ['GATO', 'CAO', 'RATO'], after3: ['GATO', 'TIGRE', 'LINCE'] };
  assert.ok(lib.scoreVerdict(entry, blind, goodRevealed).failures.includes('rule3'));
});

test('scoreVerdict rule 3 does not apply to easy words', () => {
  const blind = { after1: ['GATO', 'RATO', 'LEAO'], after2: ['GATO', 'CAO', 'RATO'], after3: ['GATO', 'TIGRE', 'LINCE'] };
  assert.equal(lib.scoreVerdict({ ...entry, difficulty: 'easy' }, blind, goodRevealed).pass, true);
});

test('scoreVerdict rule 4: a failed revealed check', () => {
  const blind = { after1: ['CAO', 'RATO', 'LEAO'], after2: ['GATO', 'CAO', 'RATO'], after3: ['GATO', 'TIGRE', 'LINCE'] };
  assert.ok(lib.scoreVerdict(entry, blind, { ...goodRevealed, facts: false }).failures.includes('rule4:facts'));
});

test('scoreVerdict treats a malformed answer as a failure', () => {
  const r = lib.scoreVerdict(entry, 'oops', goodRevealed);
  assert.equal(r.pass, false);
  assert.deepEqual(r.failures, ['malformed']);
  const r2 = lib.scoreVerdict(entry, { after1: ['A', 'B', 'C'], after2: ['A', 'B', 'C'] }, goodRevealed);
  assert.deepEqual(r2.failures, ['malformed']);
});

test('buildMigrationSql escapes quotes and is idempotent', () => {
  const list = [{ category: 'Natureza', word: 'MANGUE', difficulty: 'medium',
    hints: ["Planta d'água", 'Fica no litoral', 'Ecossistema de caranguejos'] }];
  const sql = lib.buildMigrationSql(list);
  assert.ok(sql.includes("'Planta d''água'"), sql);
  assert.equal((sql.match(/on conflict/g) || []).length, 2);
});

test('extractJson reads a bare or fenced JSON object and rejects prose', () => {
  assert.deepEqual(lib.extractJson('{"guesses": ["A", "B", "C"]}'), { guesses: ['A', 'B', 'C'] });
  assert.deepEqual(lib.extractJson('```json\n{"a": 1}\n```'), { a: 1 });
  assert.deepEqual(lib.extractJson('Claro! {"a": 2} pronto'), { a: 2 });
  assert.equal(lib.extractJson('não sei'), null);
  assert.equal(lib.extractJson('{quebrado'), null);
});

// F-008 practice pack: 5 per difficulty, disjoint from the online pool and the QA words
function validPack() {
  return validPool().filter((e, i) => i % 10 < 5);
}

test('validateWords accepts a 150-word pack with perDifficulty 5', () => {
  assert.deepEqual(lib.validateWords(validPack(), { perDifficulty: 5 }), []);
});

test('validateWords rejects a 150-word pack at the default 10 per difficulty', () => {
  assert.ok(lib.validateWords(validPack()).some((e) => /expected 10/.test(e)));
});

test('validateWords rejects a word of the excluded pool, ignoring accents', () => {
  const list = validPack();
  list[0] = { ...list[0], word: 'LIMAO', hints: ['Fruta azeda', 'Verde por fora', 'Vira suco com açúcar'] };
  const errors = lib.validateWords(list, { perDifficulty: 5, exclude: ['LIMÃO'] });
  assert.equal(errors.length, 1, JSON.stringify(errors));
  assert.match(errors[0], /excluded pool/i);
});

test('validateWords rejects a dev QA word in any pool', () => {
  const list = validPool();
  list[0] = { ...list[0], word: 'BALÃO', hints: ['Objeto de festa', 'Enche-se de ar', 'Estoura se apertar'] };
  oneError(list, /QA/);
});

test('validateWords rejects the words of the guided first game (F-021)', () => {
  const words = { pt: ['MAÇÃ', 'Frutas'], en: ['APPLE', 'Fruits'], es: ['ARAÑA', 'Animales'] };
  for (const [language, [word, category]] of Object.entries(words)) {
    const entry = { word, category, difficulty: 'easy', hints: ['x1', 'x2', 'x3'] };
    assert.match(lib.validateWords([entry], { language, partial: true }).join(), /guided first game/, language);
  }
});

// F-018: English and Spanish pools
const badger = (o) => ({ word: 'BADGER', category: 'Animals', difficulty: 'easy',
  hints: ['Lives in the woods', 'Digs large burrows', 'Has a striped face'], ...o });

test('each language has its own 10 categories', () => {
  for (const l of ['pt', 'en', 'es']) assert.strictEqual(new Set(lib.CATEGORIES_BY_LANGUAGE[l]).size, 10);
});

test('validateWords checks a partial list in its language', () => {
  assert.deepStrictEqual(lib.validateWords([badger()], { language: 'en', partial: true }), []);
  assert.match(lib.validateWords([badger()], { language: 'es', partial: true }).join(), /unknown category Animals/);
  assert.match(lib.validateWords([badger()], { language: 'en' }).join(), /category Animals has 1 words/);
});

test('validateWords refuses hints about letters in each language', () => {
  const en = badger({ hints: ['Starts with B', 'Digs', 'Has a striped face'] });
  assert.match(lib.validateWords([en], { language: 'en', partial: true }).join(), /talks about letters/);
  const es = badger({ word: 'TEJÓN', category: 'Animales', hints: ['Empieza con T', 'Cava', 'Cara con rayas'] });
  assert.match(lib.validateWords([es], { language: 'es', partial: true }).join(), /talks about letters/);
});

test('scoreVerdict fails a regional term outside Portuguese and needs the verdict', () => {
  const blind = { after1: ['CAT'], after2: ['BADGER'], after3: ['BADGER'] };
  const ok = { facts: true, spelling: true, order: true, antiGoals: true, category: true, suggestedDifficulty: 'easy' };
  assert.strictEqual(lib.scoreVerdict(badger(), blind, { ...ok, universal: true }, 'en').pass, true);
  assert.deepStrictEqual(lib.scoreVerdict(badger(), blind, { ...ok, universal: false }, 'en').failures, ['rule4:universal']);
  assert.deepStrictEqual(lib.scoreVerdict(badger(), blind, ok, 'en').failures, ['malformed']);
  assert.strictEqual(lib.scoreVerdict(badger(), blind, ok).pass, true);
});

test('buildMigrationSql writes the language of the pool on categories and words', () => {
  const sql = lib.buildMigrationSql([badger()], { language: 'en' });
  assert.match(sql, /insert into public\.categories \(language, name\) values\n {2}\('en', 'Animals'\)/);
  assert.match(sql, /insert into public\.words \(language, word, category_id, difficulty, hints\)\nselect 'en', v\.word/);
  assert.match(sql, /c\.name = v\.category and c\.language = 'en'/);
  assert.match(sql, /on conflict \(language, word\) do nothing/);
  assert.match(lib.buildMigrationSql([badger()]), /\('pt', 'Animals'\)/);
});
