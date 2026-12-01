-- Fælles rangliste til Juleløb.
-- Kør hele filen én gang i Supabase: SQL Editor → New query → indsæt → Run.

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

create table if not exists public.runners (
  id uuid primary key,
  name text not null check (char_length(btrim(name)) between 1 and 24),
  done smallint[] not null default '{}' check (public.jkl_valid_done(done)),
  km integer generated always as (public.jkl_sum(done)) stored,
  updated_at timestamptz not null default now()
);

create or replace function public.jkl_touch()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists jkl_touch on public.runners;
create trigger jkl_touch before update on public.runners
for each row execute function public.jkl_touch();

-- Alle med appen må se listen og oprette eller opdatere en løber. Ingen kan slette.
alter table public.runners enable row level security;

drop policy if exists "alle kan se" on public.runners;
create policy "alle kan se" on public.runners for select to anon using (true);

drop policy if exists "alle kan oprette" on public.runners;
create policy "alle kan oprette" on public.runners for insert to anon with check (true);

drop policy if exists "alle kan opdatere" on public.runners;
create policy "alle kan opdatere" on public.runners for update to anon using (true) with check (true);

grant select, insert, update on public.runners to anon;
