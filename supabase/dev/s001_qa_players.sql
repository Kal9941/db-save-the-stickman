-- S-001 dev-only QA data. NEVER run on prod. Apply on dev with: npx supabase db query --remote --yes -f <this file>
-- after setting v_qa_user to the QA account created in the dev dashboard (email/password). Idempotent; one statement
-- (db query runs a single command). Fixed words are test_only: drawn only for players listed in private.test_players.
do $$
declare
  v_qa_user uuid := '00000000-0000-0000-0000-000000000000';
begin
  insert into public.categories (name) values ('Teste QA') on conflict (language, name) do nothing;

  insert into public.words (word, category_id, difficulty, hints, test_only)
  select v.word, c.id, v.difficulty, v.hints, true
  from (values
    ('BALÃO', 'easy', array['Objeto de festa', 'Enche-se de ar ou gás', 'Estoura se apertar demais']),
    ('PORTA-RETRATO', 'medium', array['Fica em cima da estante', 'Tem moldura e vidro', 'Guarda uma foto de família']),
    ('PÃO DE MEL', 'hard', array['Doce de padaria', 'Coberto de chocolate', 'Leva mel e especiarias na massa'])
  ) as v (word, difficulty, hints)
  cross join public.categories c
  where c.name = 'Teste QA' and c.language = 'pt'
  on conflict (language, word) do nothing;

  -- No-op until the QA account exists. daily_word (S-003, 2026-12-15): the QA account's fixed daily word.
  insert into private.test_players (user_id, words, daily_word)
  select u.id, array['BALÃO', 'PORTA-RETRATO', 'PÃO DE MEL'], 'PORTA-RETRATO' from auth.users u where u.id = v_qa_user
  on conflict (user_id) do update set words = excluded.words, daily_word = excluded.daily_word;
end;
$$;
