-- F-021 (app R6-10): the words of the guided first game are bundled in the app (D-24), so they leave the draw of normal
-- games and of the word of the day. Open games with them end normally; past games, points and history stay.
-- ARAÑA is not in the pool: listed so that it stays out. A word batch applied after this one repeats the update.
update public.words set active = false
where active and not test_only and (language, word) in (('pt', 'MAÇÃ'), ('en', 'APPLE'), ('es', 'ARAÑA'));
