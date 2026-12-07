-- Lunar Pass — admin portal, data invariants and least-privilege access.

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.admin_users enable row level security;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.admin_users
    where user_id = (select auth.uid())
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

-- Harden the existing model. Named constraints keep API errors predictable.
alter table public.trips
  drop constraint if exists trips_base_id_check,
  drop constraint if exists trips_dates_check,
  drop constraint if exists trips_price_check,
  add constraint trips_base_id_check
    check (base_id in ('alpha', 'orion', 'aurora')),
  add constraint trips_dates_check
    check (return_date = departure_date + 7),
  add constraint trips_price_check
    check (price > 0);

alter table public.orders
  drop constraint if exists orders_status_check,
  drop constraint if exists orders_total_price_check,
  drop constraint if exists orders_contact_email_check,
  add constraint orders_status_check
    check (status in ('confirmed', 'cancelled')),
  add constraint orders_total_price_check
    check (total_price > 0),
  add constraint orders_contact_email_check
    check (contact_email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$');

alter table public.order_seats
  drop constraint if exists order_seats_seat_check,
  drop constraint if exists order_seats_full_name_check,
  drop constraint if exists order_seats_document_check,
  add constraint order_seats_seat_check
    check (seat in ('A1', 'A2', 'B1', 'B2')),
  add constraint order_seats_full_name_check
    check (char_length(btrim(full_name)) between 3 and 120),
  add constraint order_seats_document_check
    check (char_length(btrim(document)) between 5 and 30);

create unique index if not exists orders_reservation_code_uidx
  on public.orders (reservation_code);
create index if not exists orders_trip_id_idx
  on public.orders (trip_id);
create index if not exists orders_created_at_idx
  on public.orders (created_at desc);
create index if not exists orders_contact_email_lower_idx
  on public.orders (lower(contact_email));

alter table public.orders
  drop constraint if exists orders_trip_id_fkey,
  add constraint orders_trip_id_fkey
    foreign key (trip_id) references public.trips (id) on delete restrict;

alter table public.order_seats
  drop constraint if exists order_seats_trip_id_fkey,
  add constraint order_seats_trip_id_fkey
    foreign key (trip_id) references public.trips (id) on delete restrict;

create or replace function public.get_occupied_seats(p_trip_id text)
returns table (seat text)
language sql
stable
security definer
set search_path = ''
as $$
  select os.seat
  from public.order_seats as os
  where os.trip_id = p_trip_id
  order by os.seat;
$$;

revoke all on function public.get_occupied_seats(text) from public;
grant execute on function public.get_occupied_seats(text) to anon, authenticated;

create or replace function public.create_reservation(
  p_trip_id text,
  p_contact_email text,
  p_passengers jsonb
)
returns table (
  reservation_code text,
  trip_id text,
  seats text[],
  total_price numeric(14, 2),
  contact_email text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order_id uuid := gen_random_uuid();
  v_reservation_code text;
  v_price numeric(12, 2);
  v_passenger_count integer;
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
begin
  if jsonb_typeof(p_passengers) <> 'array' then
    raise exception using errcode = '22023', message = 'Passageiros inválidos.';
  end if;

  v_passenger_count := jsonb_array_length(p_passengers);
  if v_passenger_count < 1 or v_passenger_count > 4 then
    raise exception using errcode = '22023', message = 'Selecione entre um e quatro assentos.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_passengers)
      as passenger(seat text, full_name text, passport text)
    where passenger.seat not in ('A1', 'A2', 'B1', 'B2')
      or char_length(btrim(passenger.full_name)) not between 3 and 120
      or char_length(btrim(passenger.passport)) not between 5 and 30
  ) then
    raise exception using errcode = '22023', message = 'Dados de passageiro inválidos.';
  end if;

  if (
    select count(distinct passenger.seat)
    from jsonb_to_recordset(p_passengers)
      as passenger(seat text, full_name text, passport text)
  ) <> v_passenger_count then
    raise exception using errcode = '22023', message = 'Não é permitido repetir assentos.';
  end if;

  select t.price
  into v_price
  from public.trips as t
  where t.id = p_trip_id;

  if v_price is null then
    raise exception using errcode = 'P0002', message = 'Viagem não encontrada.';
  end if;

  if p_contact_email is null
    or p_contact_email !~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception using errcode = '22023', message = 'E-mail de contato inválido.';
  end if;

  v_reservation_code := '';
  for i in 1..6 loop
    v_reservation_code := v_reservation_code || substr(
      v_alphabet,
      1 + floor(random() * char_length(v_alphabet))::integer,
      1
    );
  end loop;

  insert into public.orders (
    id,
    trip_id,
    reservation_code,
    contact_email,
    total_price,
    status
  ) values (
    v_order_id,
    p_trip_id,
    v_reservation_code,
    lower(btrim(p_contact_email)),
    v_price * v_passenger_count,
    'confirmed'
  );

  insert into public.order_seats (order_id, trip_id, seat, full_name, document)
  select
    v_order_id,
    p_trip_id,
    passenger.seat,
    btrim(passenger.full_name),
    upper(btrim(passenger.passport))
  from jsonb_to_recordset(p_passengers)
    as passenger(seat text, full_name text, passport text);

  return query
  select
    o.reservation_code,
    o.trip_id,
    array_agg(os.seat order by os.seat),
    o.total_price,
    o.contact_email,
    o.created_at
  from public.orders as o
  join public.order_seats as os on os.order_id = o.id
  where o.id = v_order_id
  group by o.id;
exception
  when unique_violation then
    raise exception using
      errcode = '23505',
      message = 'Um dos assentos acabou de ser reservado. Escolha outro.';
end;
$$;

revoke all on function public.create_reservation(text, text, jsonb) from public;
grant execute on function public.create_reservation(text, text, jsonb) to anon, authenticated;

-- Replace the permissive phase-one policies.
drop policy if exists "trips_public_read" on public.trips;
drop policy if exists "orders_anon_read" on public.orders;
drop policy if exists "orders_anon_insert" on public.orders;
drop policy if exists "orders_anon_delete" on public.orders;
drop policy if exists "order_seats_anon_read" on public.order_seats;
drop policy if exists "order_seats_anon_insert" on public.order_seats;

create policy "trips_public_read" on public.trips
  for select to anon, authenticated using (true);
create policy "trips_admin_insert" on public.trips
  for insert to authenticated with check ((select public.is_admin()));
create policy "trips_admin_update" on public.trips
  for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));
create policy "trips_admin_delete" on public.trips
  for delete to authenticated using ((select public.is_admin()));

create policy "orders_admin_read" on public.orders
  for select to authenticated using ((select public.is_admin()));
create policy "orders_admin_delete" on public.orders
  for delete to authenticated using ((select public.is_admin()));

create policy "order_seats_admin_read" on public.order_seats
  for select to authenticated using ((select public.is_admin()));

revoke all on table public.trips, public.orders, public.order_seats, public.admin_users
  from anon, authenticated;
grant select on table public.trips to anon, authenticated;
grant insert, update, delete on table public.trips to authenticated;
grant select, delete on table public.orders to authenticated;
grant select on table public.order_seats to authenticated;
