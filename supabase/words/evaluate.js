// Blind hint evaluation: one independent `claude -p` session per word (Sonnet, no tools, no MCP, no settings),
// four turns via --resume: hint 1, hint 2, hint 3 (top-3 guesses each), then the word is revealed and judged.
// Usage: node supabase/words/evaluate.js <words.json> <evaluation.json> --cwd <empty dir> [--concurrency 8] [--only W1,W2]
//   [--model sonnet|haiku] [--batch N] [--limit N]
// --batch N (F-008, cost): N numbered words share one session, still four turns, so 4 calls per N words instead of 4N.
// --limit N: evaluate at most N words of the queue (pilot runs). <words.json> may be a list or a pack { version, words }.
// Skips words whose latest attempt with the same hints already passed, unless listed in --only.
'use strict';
const fs = require('node:fs');
const { spawn } = require('node:child_process');
const { patternOf, scoreVerdict, extractJson } = require('./lib.js');

const args = process.argv.slice(2);
const opt = (name, def) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : def;
};
const [wordsPath, evalPath] = args;
const cwd = opt('--cwd');
const concurrency = Number(opt('--concurrency', '8'));
const only = opt('--only') ? opt('--only').split(',') : null;
const model = opt('--model', 'sonnet');
const batchSize = Number(opt('--batch', '1'));
const limit = Number(opt('--limit', '0'));
if (!wordsPath || !evalPath || !cwd) {
  console.error('usage: evaluate.js <words.json> <evaluation.json> --cwd <empty dir> [--concurrency N] [--only W1,W2]');
  process.exit(2);
}

const DIFF_PT = { easy: 'fácil', medium: 'média', hard: 'difícil' };
const TURN_TIMEOUT_MS = 180000;

function claude(message, session) {
  const argv = ['-p', message, '--model', model, '--output-format', 'json', '--tools', '', '--strict-mcp-config',
    '--system-prompt', 'Você é um avaliador de dicas de jogo da forca. Responda só com o JSON pedido.',
    '--setting-sources', ''];
  if (session) argv.push('--resume', session);
  return new Promise((resolve) => {
    const child = spawn('claude', argv, { cwd, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    child.stdout.on('data', (d) => { out += d; });
    const timer = setTimeout(() => child.kill(), TURN_TIMEOUT_MS);
    child.on('close', () => {
      clearTimeout(timer);
      try {
        const r = JSON.parse(out);
        resolve({ text: r.result || '', session: r.session_id || session, error: r.is_error });
      } catch {
        resolve({ text: '', session, error: true });
      }
    });
    child.on('error', () => { clearTimeout(timer); resolve({ text: '', session, error: true }); });
  });
}

// One turn, retried once when the reply is not the expected JSON.
async function ask(message, session, valid) {
  for (let i = 0; i < 2; i++) {
    const r = await claude(i === 0 ? message : `${message}\n\nResponda SOMENTE com o JSON pedido.`, session);
    session = r.session;
    const json = extractJson(r.text);
    if (json && valid(json)) return { json, session };
  }
  return { json: null, session };
}

const guesses = (j) => Array.isArray(j.guesses) && j.guesses.length >= 1;

async function evaluate(e) {
  const intro = [
    'Você é um jogador brasileiro de jogo da forca. Não use ferramentas; responda só com base nas mensagens desta conversa.',
    'Vou te dar as dicas uma de cada vez. Em cada rodada, dê seus 3 palpites mais prováveis, do mais ao menos provável.',
    'Responda só com JSON no formato {"guesses": ["", "", ""]}.',
    '',
    `Categoria: ${e.category}`,
    `Dica 1: ${e.hints[0]}`,
  ].join('\n');
  // Hint 1 is judged without the length pattern (operator ruling 2026-12-12): with it, rule 3 measured how well-known
  // the word is rather than whether hint 1 gives it away. The pattern arrives with hint 2.
  const t1 = await ask(intro, null, guesses);
  const t2 = await ask([
    `Agora você também vê o padrão da palavra (cada _ é uma letra; espaços e hífens já aparecem): ${patternOf(e.word)}`,
    'De agora em diante, seus palpites devem caber no padrão.',
    `Dica 2: ${e.hints[1]}`,
  ].join('\n'), t1.session, guesses);
  const t3 = await ask(`Dica 3: ${e.hints[2]}`, t2.session, guesses);
  const reveal = [
    `Fim das rodadas. A palavra era: ${e.word} (dificuldade pretendida: ${DIFF_PT[e.difficulty]}).`,
    'Agora, com a palavra revelada, avalie as três dicas e responda só com este JSON:',
    '{"facts": true se todas as dicas são factualmente corretas,',
    ' "spelling": true se o português e a acentuação das dicas estão corretos,',
    ' "order": true se vão da mais vaga para a mais clara,',
    ' "antiGoals": true se NENHUMA dica contém a palavra, sua raiz ou uma tradução, cita letras ou quantas letras a',
    '   palavra tem (descrever o tamanho da coisa é permitido), ou tem',
    '   conteúdo ofensivo, sexual, violento, político ou de marca,',
    ' "category": true se a palavra pertence à categoria,',
    ' "suggestedDifficulty": "easy", "medium" ou "hard" para um adulto brasileiro,',
    ' "reasons": "uma frase curta"}',
  ].join('\n');
  const t4 = await ask(reveal, t3.session, (j) => typeof j.facts === 'boolean');
  const blind = t1.json && t2.json && t3.json
    ? { after1: t1.json.guesses, after2: t2.json.guesses, after3: t3.json.guesses } : null;
  return { blind, revealed: t4.json, session: t4.session };
}

// Batch of N words in one session: same four turns, answers keyed by the word's number ("1".."N").
const keyed = (n, check) => (j) => Array.from({ length: n }, (_, i) => j[String(i + 1)]).every(check);
const isGuesses = (g) => Array.isArray(g) && g.length >= 1;

async function evaluateBatch(list) {
  const n = list.length;
  const keys = list.map((_, i) => `"${i + 1}": ["", "", ""]`).join(', ');
  const t1 = await ask([
    'Você é um jogador brasileiro de jogo da forca. Não use ferramentas; responda só com base nas mensagens desta conversa.',
    `Vamos jogar ${n} palavras ao mesmo tempo, numeradas. Cada palavra é independente das outras.`,
    'Vou te dar as dicas uma de cada vez. Em cada rodada, dê para cada número seus 3 palpites mais prováveis, do mais ao',
    `menos provável. Responda só com JSON no formato {${keys}}.`,
    '',
    ...list.map((e, i) => `${i + 1}. Categoria: ${e.category} · Dica 1: ${e.hints[0]}`),
  ].join('\n'), null, keyed(n, isGuesses));
  const t2 = await ask([
    'Agora você também vê o padrão de cada palavra (cada _ é uma letra; espaços e hífens já aparecem).',
    'De agora em diante, seus palpites devem caber no padrão.',
    ...list.map((e, i) => `${i + 1}. Padrão: ${patternOf(e.word)} · Dica 2: ${e.hints[1]}`),
  ].join('\n'), t1.session, keyed(n, isGuesses));
  const t3 = await ask(list.map((e, i) => `${i + 1}. Dica 3: ${e.hints[2]}`).join('\n'), t2.session, keyed(n, isGuesses));
  const t4 = await ask([
    'Fim das rodadas. As palavras eram:',
    ...list.map((e, i) => `${i + 1}. ${e.word} (categoria ${e.category}, dificuldade pretendida: ${DIFF_PT[e.difficulty]}); dicas: ${
      e.hints.map((h) => `"${h}"`).join(' · ')}`),
    'Agora, com as palavras reveladas, avalie as três dicas de cada uma e responda só com um JSON com um objeto por número,',
    'cada um neste formato:',
    '{"facts": true se todas as dicas são factualmente corretas,',
    ' "spelling": true se o português e a acentuação das dicas estão corretos,',
    ' "order": true se vão da mais vaga para a mais clara,',
    ' "antiGoals": true se NENHUMA dica contém a palavra, sua raiz ou uma tradução, cita letras ou quantas letras a',
    '   palavra tem (descrever o tamanho da coisa é permitido), ou tem',
    '   conteúdo ofensivo, sexual, violento, político ou de marca,',
    ' "category": true se a palavra pertence à categoria,',
    ' "suggestedDifficulty": "easy", "medium" ou "hard" para um adulto brasileiro,',
    ' "reasons": "uma frase curta"}',
  ].join('\n'), t3.session, keyed(n, (v) => v && typeof v.facts === 'boolean'));
  return list.map((_, i) => {
    const k = String(i + 1);
    const blind = t1.json && t2.json && t3.json ? { after1: t1.json[k], after2: t2.json[k], after3: t3.json[k] } : null;
    return { blind, revealed: t4.json ? t4.json[k] : null, session: t4.session };
  });
}

async function main() {
  const raw = JSON.parse(fs.readFileSync(wordsPath, 'utf8'));
  const words = Array.isArray(raw) ? raw : raw.words;
  const log = fs.existsSync(evalPath) ? JSON.parse(fs.readFileSync(evalPath, 'utf8')) : [];
  const sameHints = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const passed = (e) => {
    const tries = log.filter((l) => l.word === e.word && sameHints(l.hints, e.hints));
    return tries.length > 0 && tries[tries.length - 1].pass;
  };
  const queue = words.filter((e) => (only ? only.includes(e.word) : !passed(e)));
  if (limit > 0) queue.splice(limit);
  console.log(`evaluating ${queue.length} of ${words.length} words, concurrency ${concurrency}`);

  let done = 0;
  let ok = 0;
  async function worker() {
    while (queue.length) {
      const list = queue.splice(0, batchSize);
      const results = batchSize > 1 ? await evaluateBatch(list) : [await evaluate(list[0])];
      list.forEach((e, i) => record(e, results[i]));
    }
  }
  function record(e, r) {
    if (!r.blind && !r.revealed) {
      // No answer at all (CLI error, usage limit): not an attempt; a later run retries it.
      done++;
      console.log(`ERROR ${e.word} no answer from the evaluator [${done}]`);
      return;
    }
    const score = scoreVerdict(e, r.blind, r.revealed);
    const attempt = log.filter((l) => l.word === e.word).length + 1;
    log.push({ word: e.word, category: e.category, difficulty: e.difficulty, hints: e.hints, attempt,
      session: r.session, blind: r.blind, revealed: r.revealed, pass: score.pass, failures: score.failures,
      suggestedDifficulty: score.suggestedDifficulty || null, at: new Date().toISOString() });
    fs.writeFileSync(evalPath, JSON.stringify(log, null, 1), 'utf8');
    done++;
    if (score.pass) ok++;
    console.log(`${score.pass ? 'PASS' : 'FAIL'} ${e.word} ${score.failures.join(',')} [${done}]`);
  }
  await Promise.all(Array.from({ length: concurrency }, worker));
  console.log(`done: ${ok}/${done} passed`);
}

main();
