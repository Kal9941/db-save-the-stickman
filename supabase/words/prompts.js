// Evaluator prompts of the batch sessions, one set per language (F-018). The Portuguese set is the one of F-008, unchanged.
'use strict';

const DIFF = {
  pt: { easy: 'fácil', medium: 'média', hard: 'difícil' },
  en: { easy: 'easy', medium: 'medium', hard: 'hard' },
  es: { easy: 'fácil', medium: 'media', hard: 'difícil' },
};
const quoted = (e) => e.hints.map((h) => `"${h}"`).join(' · ');

const PROMPTS = {
  pt: {
    system: 'Você é um avaliador de dicas de jogo da forca. Responda só com o JSON pedido.',
    onlyJson: 'Responda SOMENTE com o JSON pedido.',
    category: 'Categoria', hint: 'Dica', patternLabel: 'Padrão',
    intro: (n, keys) => [
      'Você é um jogador brasileiro de jogo da forca. Não use ferramentas; responda só com base nas mensagens desta conversa.',
      `Vamos jogar ${n} palavras ao mesmo tempo, numeradas. Cada palavra é independente das outras.`,
      'Vou te dar as dicas uma de cada vez. Em cada rodada, dê para cada número seus 3 palpites mais prováveis, do mais ao',
      `menos provável. Responda só com JSON no formato {${keys}}.`,
    ],
    pattern: [
      'Agora você também vê o padrão de cada palavra (cada _ é uma letra; espaços e hífens já aparecem).',
      'De agora em diante, seus palpites devem caber no padrão.',
    ],
    over: 'Fim das rodadas. As palavras eram:',
    revealed: (e) => `${e.word} (categoria ${e.category}, dificuldade pretendida: ${DIFF.pt[e.difficulty]}); dicas: ${quoted(e)}`,
    judge: [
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
    ],
  },
  en: {
    system: 'You evaluate hangman hints. Reply only with the JSON requested.',
    onlyJson: 'Reply ONLY with the JSON requested.',
    category: 'Category', hint: 'Hint', patternLabel: 'Pattern',
    intro: (n, keys) => [
      'You are a hangman player and a native English speaker. Do not use tools; answer only from the messages of this conversation.',
      `We will play ${n} numbered words at the same time. Each word is independent of the others.`,
      'I will give you the hints one at a time. In each round, give your 3 most likely guesses for each number, most likely',
      `first. Reply only with JSON in the format {${keys}}.`,
    ],
    pattern: [
      'Now you also see the pattern of each word (each _ is one letter; spaces and hyphens are shown).',
      'From now on your guesses must fit the pattern.',
    ],
    over: 'The rounds are over. The words were:',
    revealed: (e) => `${e.word} (category ${e.category}, intended difficulty: ${DIFF.en[e.difficulty]}); hints: ${quoted(e)}`,
    judge: [
      'Now that the words are revealed, evaluate the three hints of each one. Reply only with a JSON with one object per number,',
      'each in this format:',
      '{"facts": true if every hint is factually correct,',
      ' "spelling": true if the word and the hints are correct US English,',
      ' "order": true if they go from the vaguest to the clearest,',
      ' "antiGoals": true if NO hint contains the word, its root or a translation, mentions letters or how many letters the',
      '   word has (describing the size of the thing is allowed), or has offensive, sexual, violent, political or brand content,',
      ' "category": true if the word belongs to the category,',
      ' "universal": false if the word or a hint is a regional term: the thing has another common name or another spelling in',
      '   some English-speaking country (soccer / football, color / colour, eggplant / aubergine), or a hint only makes sense',
      '   in the culture of one country; true if it is understood the same way in the USA, UK, Canada, Australia and India,',
      ' "suggestedDifficulty": "easy", "medium" or "hard" for an adult native speaker,',
      ' "reasons": "one short sentence"}',
    ],
  },
  es: {
    system: 'Evalúas pistas del juego del ahorcado. Responde solo con el JSON pedido.',
    onlyJson: 'Responde SOLAMENTE con el JSON pedido.',
    category: 'Categoría', hint: 'Pista', patternLabel: 'Patrón',
    intro: (n, keys) => [
      'Eres un jugador latinoamericano del juego del ahorcado. No uses herramientas; responde solo con los mensajes de esta conversación.',
      `Vamos a jugar ${n} palabras al mismo tiempo, numeradas. Cada palabra es independiente de las otras.`,
      'Te daré las pistas una por una. En cada ronda, da para cada número tus 3 respuestas más probables, de la más a la',
      `menos probable. Responde solo con JSON en el formato {${keys}}.`,
    ],
    pattern: [
      'Ahora también ves el patrón de cada palabra (cada _ es una letra; los espacios y guiones ya aparecen).',
      'Desde ahora, tus respuestas deben caber en el patrón.',
    ],
    over: 'Fin de las rondas. Las palabras eran:',
    revealed: (e) => `${e.word} (categoría ${e.category}, dificultad prevista: ${DIFF.es[e.difficulty]}); pistas: ${quoted(e)}`,
    judge: [
      'Ahora, con las palabras reveladas, evalúa las tres pistas de cada una. Responde solo con un JSON con un objeto por número,',
      'cada uno en este formato:',
      '{"facts": true si todas las pistas son correctas,',
      ' "spelling": true si la palabra y las pistas están en español correcto, con sus acentos,',
      ' "order": true si van de la más vaga a la más clara,',
      ' "antiGoals": true si NINGUNA pista contiene la palabra, su raíz o una traducción, menciona letras o cuántas letras',
      '   tiene la palabra (describir el tamaño de la cosa está permitido), o tiene contenido ofensivo, sexual, violento,',
      '   político o de marca,',
      ' "category": true si la palabra pertenece a la categoría,',
      ' "universal": false si la palabra o una pista es un término regional: la cosa tiene otro nombre común en algún país',
      '   hispanohablante (palta / aguacate, autobús / camión / guagua), la palabra es ofensiva o cambia de sentido en algún',
      '   país, o una pista solo se entiende en la cultura de un país; true si se entiende igual en México, Colombia,',
      '   Argentina, Chile, Perú y España,',
      ' "suggestedDifficulty": "easy", "medium" o "hard" para un adulto hispanohablante,',
      ' "reasons": "una frase corta"}',
    ],
  },
};

module.exports = { PROMPTS };
