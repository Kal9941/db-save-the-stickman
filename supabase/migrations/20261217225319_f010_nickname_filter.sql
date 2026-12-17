-- F-010 stronger nickname filter (app R5-01, D-40). Contract unchanged: set_nickname still raises JF014.
-- Matching key: lowercase, no accents, '.'/'_' removed, leet digits mapped (0→o 1→i 3→e 4→a 5→s 7→t).
-- Repeated letters: each term becomes a pattern where every letter may repeat ('porra' → 'p+o+r+r+a+'), so 'porrrra'
-- is refused while the term is never reduced to 'pora' (which would hit 'temporada', 'corporal').
-- whole_only terms (short or common inside ordinary words) match only the whole nickname with non-letters removed.
-- Existing nicknames are not re-checked (F-010).

alter table private.blocked_terms drop constraint blocked_terms_term_check;
alter table private.blocked_terms add column whole_only boolean not null default false;
alter table private.blocked_terms
  add constraint blocked_terms_term_check check (term ~ '^[a-z]+$' and (whole_only or length(term) >= 4));
comment on table private.blocked_terms is
  'Nickname filter terms (D-23, F-010): letters only; substring match on the nickname key, or whole-nickname match when whole_only.';

insert into private.blocked_terms (term) values
  -- pt-BR insults and sexual terms
  ('babaca'), ('boiola'), ('boquete'), ('bosta'), ('cuzao'), ('desgracado'), ('escroto'), ('fodido'), ('otario'),
  ('pedofilo'), ('punheta'), ('putaria'), ('putinha'), ('siririca'), ('vadia'), ('vagabunda'), ('xereca'), ('xoxota'),
  ('estupra'), ('estupro'), ('prostituta'), ('corno'), ('baitola'),
  -- slurs and prejudice (race, gender, sexuality, religion, disability)
  ('crioulo'), ('sapatao'), ('traveco'), ('macumbeiro'), ('retardado'), ('mongoloide'), ('aleijado'),
  -- common English profanity and slurs
  ('fuck'), ('shit'), ('bitch'), ('cunt'), ('pussy'), ('asshole'), ('bastard'), ('whore'), ('slut'), ('wanker'),
  ('dildo'), ('porno'), ('nigger'), ('nigga'), ('faggot'), ('retard'), ('tranny')
on conflict (term) do nothing;

insert into private.blocked_terms (term, whole_only) values
  ('cu', true), ('fdp', true), ('pqp', true), ('krl', true), ('tnc', true), ('vsf', true), ('vtnc', true),
  ('puta', true), ('bicha', true), ('nazi', true), ('fag', true), ('dick', true), ('cock', true)
on conflict (term) do nothing;

-- Nickname matching key (see header).
create function private.nickname_key(p_nickname text)
returns text
language sql
immutable
set search_path = ''
as $$
  select translate(replace(replace(private.normalize_text(p_nickname), '.', ''), '_', ''), '013457', 'oieast')
$$;

-- True when the nickname matches a blocked term (substring, or whole nickname for whole_only terms).
create function private.is_blocked_nickname(p_nickname text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from private.blocked_terms bt,
         lateral (select private.nickname_key(p_nickname) as k,
                         regexp_replace(bt.term, '(.)', '\1+', 'g') as pattern) m
    where case when bt.whole_only then regexp_replace(m.k, '[^a-z]', '', 'g') ~ ('^' || m.pattern || '$')
               else m.k ~ m.pattern end
  )
$$;

revoke execute on function private.nickname_key(text), private.is_blocked_nickname(text) from public, anon, authenticated;

-- Same as 20261213233145_r2_nickname.sql, filter moved to private.is_blocked_nickname.
create or replace function public.set_nickname(p_nickname text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_nick text := btrim(p_nickname);
  v_profile public.profiles;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if v_nick is null or v_nick !~ '^[A-Za-z0-9._]{3,16}$' then
    raise exception using errcode = 'JF012', message = 'invalid nickname';
  end if;
  if private.is_blocked_nickname(v_nick) then
    raise exception using errcode = 'JF014', message = 'nickname not allowed';
  end if;

  begin
    update public.profiles p set nickname = v_nick where p.user_id = v_uid returning * into v_profile;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;
  if v_profile.user_id is null then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;

  return jsonb_build_object('totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'wordsSolved', v_profile.words_solved, 'nickname', v_profile.nickname);
end;
$$;
