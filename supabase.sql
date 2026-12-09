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
-- Holder også tabellen med løb ajour: nye afkrydsninger får tidspunktet nu, fjernede forsvinder (med deres ho).
create or replace function public.jkl_save(p_id uuid, p_name text, p_done smallint[])
returns uuid language plpgsql security definer set search_path = public as $$
declare v_pub uuid; v_done smallint[] := coalesce(p_done, '{}');
begin
  insert into public.runners (id, name, done)
  values (p_id, btrim(p_name), v_done)
  on conflict (id) do update set name = excluded.name, done = excluded.done
  returning pub into v_pub;
  if to_regclass('public.runs') is not null then
    delete from public.runs u where u.runner = p_id and not (u.km = any (v_done));
    insert into public.runs (runner, km, at)
    select p_id, x.km, now() from unnest(v_done) as x(km)
    on conflict do nothing;
  end if;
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

-- ---------- Seneste og Ho ----------
-- Hvert afkrydset løb med tidspunkt. Løb fra før denne opdatering har intet tidspunkt og vises ikke under Seneste.
create table if not exists public.runs (
  runner uuid not null references public.runners (id) on delete cascade,
  km smallint not null check (km between 1 and 24),
  at timestamptz,
  primary key (runner, km)
);
-- Ét ho pr. person pr. løb.
create table if not exists public.hep (
  runner uuid not null,
  km smallint not null,
  from_id uuid not null references public.runners (id) on delete cascade,
  at timestamptz not null default now(),
  primary key (runner, km, from_id),
  foreign key (runner, km) references public.runs (runner, km) on delete cascade
);
alter table public.runs enable row level security;
alter table public.hep enable row level security;
revoke all on public.runs, public.hep from anon, authenticated;

insert into public.runs (runner, km, at)
select r.id, d.km, null from public.runners r cross join lateral unnest(r.done) as d(km)
on conflict do nothing;

-- De seneste løb med navn, km før løbet (til nyt niveau), antal ho og om du selv har sagt ho.
create or replace function public.jkl_feed(p_id uuid default null, p_limit int default 100)
returns table (pub uuid, name text, km smallint, at timestamptz, km_before int, ho int, mine boolean)
language sql stable security definer set search_path = public as $$
  select r.pub, r.name, u.km, u.at,
    (select coalesce(sum(u2.km), 0)::int from public.runs u2
      where u2.runner = u.runner and (u2.at is null or u2.at < u.at)),
    (select count(*)::int from public.hep h where h.runner = u.runner and h.km = u.km),
    exists (select 1 from public.hep h where h.runner = u.runner and h.km = u.km and h.from_id = p_id)
  from public.runs u join public.runners r on r.id = u.runner
  where u.at is not null
  order by u.at desc
  limit least(greatest(coalesce(p_limit, 100), 1), 200);
$$;

-- Sig ho (eller fortryd) på en andens løb. Kræver at du selv er på listen.
create or replace function public.jkl_hep(p_id uuid, p_pub uuid, p_km smallint)
returns table (ho int, mine boolean)
language plpgsql security definer set search_path = public as $$
declare v_runner uuid;
begin
  if not exists (select 1 from public.runners x where x.id = p_id) then raise exception 'Du er ikke på listen'; end if;
  select x.id into v_runner from public.runners x where x.pub = p_pub;
  if v_runner is null or v_runner = p_id then raise exception 'Kan ikke sige ho her'; end if;
  if exists (select 1 from public.hep h where h.runner = v_runner and h.km = p_km and h.from_id = p_id) then
    delete from public.hep h where h.runner = v_runner and h.km = p_km and h.from_id = p_id;
  else
    insert into public.hep (runner, km, from_id) values (v_runner, p_km, p_id);
  end if;
  return query select count(*)::int, coalesce(bool_or(h.from_id = p_id), false)
    from public.hep h where h.runner = v_runner and h.km = p_km;
end $$;

revoke all on function public.jkl_feed(uuid, int) from public;
revoke all on function public.jkl_hep(uuid, uuid, smallint) from public;
grant execute on function public.jkl_feed(uuid, int) to anon;
grant execute on function public.jkl_hep(uuid, uuid, smallint) to anon;

-- Hvem har sagt ho til et løb: navn og tidspunkt, dig selv først.
create or replace function public.jkl_hep_list(p_pub uuid, p_km smallint, p_id uuid default null)
returns table (pub uuid, name text, at timestamptz, me boolean)
language sql stable security definer set search_path = public as $$
  select f.pub, f.name, h.at, coalesce(h.from_id = p_id, false)
  from public.runners r
  join public.hep h on h.runner = r.id and h.km = p_km
  join public.runners f on f.id = h.from_id
  where r.pub = p_pub
  order by coalesce(h.from_id = p_id, false) desc, h.at desc;
$$;
revoke all on function public.jkl_hep_list(uuid, smallint, uuid) from public;
grant execute on function public.jkl_hep_list(uuid, smallint, uuid) to anon;

notify pgrst, 'reload schema';
