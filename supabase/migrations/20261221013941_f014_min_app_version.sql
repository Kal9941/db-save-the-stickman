-- F-014 minimum app version (app R6-06, D-37/D-48): the lowest Android versionCode allowed to play. The app reads it
-- at start (existing select grant on game_rules to anon/authenticated) and shows a blocking update screen below it.
-- Changing it is an operator/db action (a migration or the SQL editor); clients cannot write game_rules.
alter table public.game_rules
  add column min_version_code integer not null default 1 check (min_version_code >= 1);

comment on column public.game_rules.min_version_code is
  'Minimum Android versionCode allowed to play (F-014); below it the app blocks with an update screen.';
