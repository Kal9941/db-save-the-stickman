// R1-03 word library: validates the word pool, scores evaluator verdicts and builds the migration SQL.
// Design: docs/superpowers/specs/2026-12-12-r1-03-word-seed-design.md.
'use strict';

const CATEGORIES = ['Animais', 'Frutas', 'Comidas', 'Profissões', 'Objetos da casa', 'Esportes', 'Países',
  'Corpo humano', 'Natureza', 'Instrumentos musicais'];
const DIFFICULTIES = ['easy', 'medium', 'hard'];
const DEFAULT_PER_DIFFICULTY = 10;
const MAX_HINT = 60;
// Inserted by the pgTAP tests (fixtures); a seeded duplicate would break them.
const RESERVED = ['AÇAÍ', 'PÉ-DE-MOLEQUE', 'JABUTICABA', 'GUARDA-CHUVA', 'CAMBUCÁ', 'PITOMBA', 'JENIPAPO', 'BACABA',
  'PÃO DE AÇÚCAR', 'PÃO DOCE'];
// test_only words of the dev QA players (S-001, supabase/dev/s001_qa_players.sql): never in a seed or the practice pack.
const QA_WORDS = ['BALÃO', 'PORTA-RETRATO', 'PÃO DE MEL'];
// Same character set and map as words_word_format / words.normalized in the R1-02 migration.
const WORD_FORMAT = /^[A-ZÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ]+([ -][A-ZÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ]+)*$/;
const FROM = 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ';
const TO = 'AAAAAEEEEIIIIOOOOOUUUUCN';
const LETTER_TALK = /(^|[^\p{L}])(letra|letras|sílaba|sílabas|começa com|termina com)([^\p{L}]|$)/iu;

function normalize(word) {
  return [...String(word).toUpperCase()].map((ch) => {
    const i = FROM.indexOf(ch);
    return i >= 0 ? TO[i] : ch;
  }).join('');
}

function patternOf(word) {
  return [...word].map((ch) => (ch === ' ' || ch === '-' ? ch : '_')).join('');
}

function sameWord(guess, word) {
  return typeof guess === 'string' && normalize(guess.trim()) === normalize(word);
}

// Roots of each part with 4+ letters: the first max(4, length - 3) letters (catches "peixinho" for PEIXE).
function rootsOf(word) {
  return normalize(word).split(/[ -]/).filter((p) => p.length >= 4)
    .map((p) => p.slice(0, Math.max(4, p.length - 3)));
}

// opts.perDifficulty: words per category and difficulty (10 online pool, 5 practice pack, F-008).
// opts.exclude: words of another pool this one must not share (accents ignored), e.g. online x practice pack (D-24).
function validateWords(list, opts = {}) {
  const PER_DIFFICULTY = opts.perDifficulty || DEFAULT_PER_DIFFICULTY;
  const excluded = new Set((opts.exclude || []).map(normalize));
  const errors = [];
  const seen = new Map();

  for (const category of CATEGORIES) {
    const inCategory = list.filter((e) => e.category === category);
    if (inCategory.length !== DIFFICULTIES.length * PER_DIFFICULTY) {
      errors.push(`category ${category} has ${inCategory.length} words (expected ${DIFFICULTIES.length * PER_DIFFICULTY})`);
    }
    for (const difficulty of DIFFICULTIES) {
      const n = inCategory.filter((e) => e.difficulty === difficulty).length;
      if (n !== PER_DIFFICULTY) errors.push(`category ${category}: ${difficulty} has ${n} (expected ${PER_DIFFICULTY})`);
    }
  }

  list.forEach((e, i) => {
    const at = `#${i} ${e.word}`;
    if (!CATEGORIES.includes(e.category)) errors.push(`${at}: unknown category ${e.category}`);
    if (!DIFFICULTIES.includes(e.difficulty)) errors.push(`${at}: unknown difficulty ${e.difficulty}`);
    if (typeof e.word !== 'string' || !WORD_FORMAT.test(e.word)) {
      errors.push(`${at}: word does not match the schema format`);
      return;
    }
    if (RESERVED.includes(e.word)) errors.push(`${at}: reserved for the pgTAP fixtures`);
    const key = normalize(e.word);
    if (QA_WORDS.some((w) => normalize(w) === key)) errors.push(`${at}: dev QA word (S-001)`);
    if (excluded.has(key)) errors.push(`${at}: in the excluded pool`);
    if (seen.has(key)) errors.push(`${at}: duplicate of #${seen.get(key)}`);
    else seen.set(key, i);

    if (!Array.isArray(e.hints) || e.hints.length !== 3 || e.hints.some((h) => typeof h !== 'string' || !h.trim())) {
      errors.push(`${at}: must have 3 hints`);
      return;
    }
    if (new Set(e.hints.map((h) => h.trim().toLowerCase())).size !== 3) errors.push(`${at}: hints must be distinct`);
    const roots = rootsOf(e.word);
    e.hints.forEach((h, j) => {
      if ([...h].length > MAX_HINT) errors.push(`${at}: hint ${j + 1} is over ${MAX_HINT} characters`);
      if (roots.some((r) => normalize(h).includes(r))) errors.push(`${at}: hint ${j + 1} contains the word or its root`);
      if (LETTER_TALK.test(h)) errors.push(`${at}: hint ${j + 1} talks about letters or length`);
    });
  });
  return errors;
}

function isGuessList(v) {
  return Array.isArray(v) && v.length >= 1 && v.every((g) => typeof g === 'string');
}

function scoreVerdict(entry, blind, revealed) {
  const checks = ['facts', 'spelling', 'order', 'antiGoals', 'category'];
  const blindOk = blind && typeof blind === 'object' && ['after1', 'after2', 'after3'].every((k) => isGuessList(blind[k]));
  const revealedOk = revealed && typeof revealed === 'object' && checks.every((k) => typeof revealed[k] === 'boolean')
    && DIFFICULTIES.includes(revealed.suggestedDifficulty);
  if (!blindOk || !revealedOk) return { pass: false, failures: ['malformed'] };

  const top3 = (k) => blind[k].slice(0, 3).some((g) => sameWord(g, entry.word));
  const failures = [];
  if (!top3('after3')) failures.push('rule1');
  if (!top3('after2')) failures.push('rule2');
  if (entry.difficulty !== 'easy' && sameWord(blind.after1[0], entry.word)) failures.push('rule3');
  for (const k of checks) if (!revealed[k]) failures.push(`rule4:${k}`);
  return { pass: failures.length === 0, failures, suggestedDifficulty: revealed.suggestedDifficulty };
}

// First JSON object in a model reply (bare, fenced or wrapped in prose); null when there is none.
function extractJson(text) {
  const s = String(text);
  const start = s.indexOf('{');
  const end = s.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    return JSON.parse(s.slice(start, end + 1));
  } catch {
    return null;
  }
}

function q(s) {
  return `'${String(s).replace(/'/g, "''")}'`;
}

// opts.header: comment lines for the top of the file (default: the R1-03 seed header).
function buildMigrationSql(list, opts = {}) {
  const header = opts.header || [
    '-- R1-03 word seed: generated by supabase/words/build-migration.js from supabase/words/r1-words.json.',
    '-- Every word was evaluated blind by its own agent (supabase/words/r1-evaluation.json). Do not edit by hand.',
  ];
  const categories = [...new Set(list.map((e) => e.category))];
  const rows = list.map((e) =>
    `  (${q(e.word)}, ${q(e.category)}, ${q(e.difficulty)}, array[${e.hints.map(q).join(', ')}])`);
  return [
    ...header,
    '',
    'insert into public.categories (name) values',
    categories.map((c) => `  (${q(c)})`).join(',\n'),
    'on conflict (name) do nothing;',
    '',
    'insert into public.words (word, category_id, difficulty, hints)',
    'select v.word, c.id, v.difficulty, v.hints',
    'from (values',
    rows.join(',\n'),
    ') as v (word, category, difficulty, hints)',
    'join public.categories c on c.name = v.category',
    'on conflict (word) do nothing;',
    '',
  ].join('\n');
}

module.exports = { CATEGORIES, DIFFICULTIES, RESERVED, QA_WORDS, extractJson, normalize, patternOf, sameWord, validateWords, scoreVerdict,
  buildMigrationSql };
