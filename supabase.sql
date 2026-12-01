-- Fælles rangliste til Juleløb.
-- Kør hele filen i Supabase: SQL Editor → New query → indsæt → Run.
-- Filen kan køres igen uden at miste data; den opdaterer en eksisterende opsætning.

-- Tjekker at listen kun indeholder tal fra 1 til 24, hver højst én gang.
create or replace function public.jkl_valid_done(d smallint[])
returns boolean language sql immutable as $$
  select coalesce(cardinality(d), 0) <= 24
     and not exists (select 1 from unnest(d) x where x < 1 or x > 24)
     and (select count(*) = count(distinct x) from unnest(d) x)
$$;

-- Lægger distancerne sammen, så km altid passer med afkrydsningerne.
create or replace function public.jkl_sum(d smallint[])
returns integer language sql immutable as $$
  select coalesce(sum(x), 0)::int from unnest(d) x
$$;

-- id er telefonens hemmelige nøgle og vises aldrig. pub er den offentlige id på ranglisten.
create table if not exists public.runners (
  id uuid primary key,
  pub uuid not null default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 24),
  done smallint[] not null default '{}' check (public.jkl_valid_done(done)),
  km integer generated always as (public.jkl_sum(done)) stored,
  updated_at timestamptz not null default now()
);
alter table public.runners add column if not exists pub uuid not null default gen_random_uuid();
create unique index if not exists runners_pub_key on public.runners (pub);

create or replace function public.jkl_touch()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists jkl_touch on public.runners;
create trigger jkl_touch before update on public.runners
for each row execute function public.jkl_touch();

-- Gem eller opdater sin egen løber. Kræver telefonens hemmelige id. Returnerer den offentlige id.
create or replace function public.jkl_save(p_id uuid, p_name text, p_done smallint[])
returns uuid language plpgsql security definer set search_path = public as $$
declare v_pub uuid;
begin
  insert into public.runners (id, name, done)
  values (p_id, btrim(p_name), coalesce(p_done, '{}'))
  on conflict (id) do update set name = excluded.name, done = excluded.done
  returning pub into v_pub;
  return v_pub;
end $$;

-- Fjern sin egen løber fra listen. Kræver telefonens hemmelige id.
create or replace function public.jkl_delete(p_id uuid)
returns void language sql security definer set search_path = public as $$
  delete from public.runners where id = p_id;
$$;

-- Adgang: alle kan læse ranglisten, men ikke den hemmelige id. Skrivning og sletning kun via funktionerne.
alter table public.runners enable row level security;

drop policy if exists "alle kan se" on public.runners;
create policy "alle kan se" on public.runners for select to anon using (true);
drop policy if exists "alle kan oprette" on public.runners;
drop policy if exists "alle kan opdatere" on public.runners;

revoke all on public.runners from anon, authenticated;
grant select (pub, name, done, km, updated_at) on public.runners to anon;

revoke all on function public.jkl_save(uuid, text, smallint[]) from public;
revoke all on function public.jkl_delete(uuid) from public;
grant execute on function public.jkl_save(uuid, text, smallint[]) to anon;
grant execute on function public.jkl_delete(uuid) to anon;

notify pgrst, 'reload schema';
