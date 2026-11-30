create table public.trip_expenses (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 1 and 120),
  expense_date date not null,
  amount_original numeric(14,2) not null check (amount_original > 0),
  currency text not null check (currency in ('TWD', 'KRW')),
  exchange_rate numeric(14,8) not null check (exchange_rate > 0),
  amount_twd numeric(14,2) not null check (amount_twd > 0),
  payer_name text check (payer_name is null or payer_name in ('FISH', '承愉', '佳芳', '以捷', 'Nikki')),
  shares jsonb not null check (jsonb_typeof(shares) = 'object' and shares <> '{}'::jsonb),
  created_by uuid references auth.users(id),
  created_by_email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.trip_expenses enable row level security;

create policy "allowlisted members can read expenses"
  on public.trip_expenses for select to authenticated
  using ((select public.is_allowed_user()));

create policy "allowlisted members can create expenses"
  on public.trip_expenses for insert to authenticated
  with check ((select public.is_allowed_user()));

create policy "allowlisted members can edit expenses"
  on public.trip_expenses for update to authenticated
  using ((select public.is_allowed_user()))
  with check ((select public.is_allowed_user()));

create policy "allowlisted members can delete expenses"
  on public.trip_expenses for delete to authenticated
  using ((select public.is_allowed_user()));

grant select, insert, update, delete on public.trip_expenses to authenticated;

create or replace function public.set_trip_expense_metadata()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  total_shares numeric;
begin
  if auth.uid() is not null and not public.is_allowed_user() then
    raise exception 'Not allowlisted';
  end if;

  if tg_op = 'INSERT' then
    new.created_by := auth.uid();
    new.created_by_email := lower(coalesce(auth.jwt() ->> 'email', ''));
  else
    new.created_by := old.created_by;
    new.created_by_email := old.created_by_email;
  end if;

  select sum(value::numeric)
    into total_shares
    from jsonb_each_text(new.shares);

  if total_shares is null or abs(total_shares - new.amount_twd) > 0.02 then
    raise exception 'Split allocations must equal total TWD amount';
  end if;

  if exists (
    select 1
      from jsonb_object_keys(new.shares) as traveler(name)
     where name not in ('FISH', '承愉', '佳芳', '以捷', 'Nikki')
  ) then
    raise exception 'Unknown traveler in split';
  end if;

  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;

  return new;
end;
$$;

create trigger trip_expense_metadata
  before insert or update on public.trip_expenses
  for each row execute function public.set_trip_expense_metadata();

insert into public.trip_expenses
  (title, expense_date, amount_original, currency, exchange_rate, amount_twd, payer_name, shares)
values
  ('Klook 送機', '2026-12-03', 1041, 'TWD', 1, 1041, null,
   '{"FISH":260.25,"承愉":260.25,"佳芳":260.25,"以捷":260.25}'::jsonb),
  ('Klook 接機', '2026-12-03', 1375, 'TWD', 1, 1375, null,
   '{"FISH":275,"承愉":275,"佳芳":275,"以捷":275,"Nikki":275}'::jsonb),
  ('BrownSuites 住宿', '2026-12-03', 11381, 'TWD', 1, 11381, null,
   '{"FISH":2465.88,"承愉":2465.88,"佳芳":2465.88,"以捷":2465.88,"Nikki":1517.48}'::jsonb),
  ('天空膠囊列車', '2026-12-06', 1492, 'TWD', 1, 1492, null,
   '{"FISH":373,"承愉":373,"佳芳":373,"以捷":373}'::jsonb);

alter publication supabase_realtime add table public.trip_expenses;
