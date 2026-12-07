-- Standardize the technical domain vocabulary around missions, reservations, and tickets.

begin;

do $$
begin
  if exists (
    select 1
    from public.order_seats as ticket
    join public.orders as reservation on reservation.id = ticket.order_id
    where ticket.trip_id <> reservation.trip_id
  ) then
    raise exception 'Cannot rename the domain: a ticket references a different mission than its reservation.';
  end if;
end;
$$;

drop function if exists public.get_occupied_seats(text);
drop function if exists public.create_reservation(text, text, jsonb);

alter table public.trips rename to missions;
alter table public.orders rename to reservations;
alter table public.order_seats rename to tickets;

alter table public.reservations rename column trip_id to mission_id;
alter table public.tickets rename column order_id to reservation_id;
alter table public.tickets rename column trip_id to mission_id;

alter table public.missions rename constraint trips_pkey to missions_pkey;
alter table public.missions rename constraint trips_base_id_check to missions_base_id_check;
alter table public.missions rename constraint trips_dates_check to missions_dates_check;
alter table public.missions rename constraint trips_price_check to missions_price_check;

alter table public.reservations rename constraint orders_pkey to reservations_pkey;
alter table public.reservations rename constraint orders_user_id_fkey to reservations_user_id_fkey;
alter table public.reservations rename constraint orders_trip_id_fkey to reservations_mission_id_fkey;
alter table public.reservations rename constraint orders_status_check to reservations_status_check;
alter table public.reservations rename constraint orders_total_price_check to reservations_total_price_check;
alter table public.reservations rename constraint orders_contact_email_check to reservations_contact_email_check;

alter table public.tickets rename constraint order_seats_pkey to tickets_pkey;
alter table public.tickets rename constraint order_seats_trip_id_seat_key to tickets_mission_id_seat_key;
alter table public.tickets rename constraint order_seats_seat_check to tickets_seat_check;
alter table public.tickets rename constraint order_seats_full_name_check to tickets_full_name_check;
alter table public.tickets rename constraint order_seats_document_check to tickets_document_check;

alter table public.tickets
  drop constraint order_seats_order_id_fkey,
  drop constraint order_seats_trip_id_fkey;

alter table public.reservations
  add constraint reservations_id_mission_id_key unique (id, mission_id);

alter table public.tickets
  add constraint tickets_reservation_mission_fkey
    foreign key (reservation_id, mission_id)
    references public.reservations (id, mission_id)
    on delete cascade;

alter index public.order_seats_trip_id_idx rename to tickets_mission_id_idx;
alter index public.orders_user_id_idx rename to reservations_user_id_idx;
alter index public.orders_reservation_code_uidx rename to reservations_reservation_code_uidx;
alter index public.orders_trip_id_idx rename to reservations_mission_id_idx;
alter index public.orders_created_at_idx rename to reservations_created_at_idx;
alter index public.orders_contact_email_lower_idx rename to reservations_contact_email_lower_idx;

drop policy if exists "trips_public_read" on public.missions;
drop policy if exists "trips_admin_insert" on public.missions;
drop policy if exists "trips_admin_update" on public.missions;
drop policy if exists "trips_admin_delete" on public.missions;
drop policy if exists "orders_admin_read" on public.reservations;
drop policy if exists "orders_admin_delete" on public.reservations;
drop policy if exists "order_seats_admin_read" on public.tickets;

create policy "missions_public_read" on public.missions
  for select to anon, authenticated using (true);
create policy "missions_admin_insert" on public.missions
  for insert to authenticated with check ((select public.is_admin()));
create policy "missions_admin_update" on public.missions
  for update to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));
create policy "missions_admin_delete" on public.missions
  for delete to authenticated using ((select public.is_admin()));

create policy "reservations_admin_read" on public.reservations
  for select to authenticated using ((select public.is_admin()));
create policy "reservations_admin_delete" on public.reservations
  for delete to authenticated using ((select public.is_admin()));

create policy "tickets_admin_read" on public.tickets
  for select to authenticated using ((select public.is_admin()));

revoke all on table public.missions, public.reservations, public.tickets
  from anon, authenticated;
grant select on table public.missions to anon, authenticated;
grant insert, update, delete on table public.missions to authenticated;
grant select, delete on table public.reservations to authenticated;
grant select on table public.tickets to authenticated;

create function public.get_occupied_seats(p_mission_id text)
returns table (seat text)
language sql
stable
security definer
set search_path = ''
as $$
  select ticket.seat
  from public.tickets as ticket
  where ticket.mission_id = p_mission_id
  order by ticket.seat;
$$;

revoke all on function public.get_occupied_seats(text) from public;
grant execute on function public.get_occupied_seats(text) to anon, authenticated;

create function public.create_reservation(
  p_mission_id text,
  p_contact_email text,
  p_passengers jsonb
)
returns table (
  reservation_code text,
  mission_id text,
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
  v_reservation_id uuid := gen_random_uuid();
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

  select mission.price
  into v_price
  from public.missions as mission
  where mission.id = p_mission_id;

  if v_price is null then
    raise exception using errcode = 'P0002', message = 'Missão não encontrada.';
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

  insert into public.reservations (
    id,
    mission_id,
    reservation_code,
    contact_email,
    total_price,
    status
  ) values (
    v_reservation_id,
    p_mission_id,
    v_reservation_code,
    lower(btrim(p_contact_email)),
    v_price * v_passenger_count,
    'confirmed'
  );

  insert into public.tickets (reservation_id, mission_id, seat, full_name, document)
  select
    v_reservation_id,
    p_mission_id,
    passenger.seat,
    btrim(passenger.full_name),
    upper(btrim(passenger.passport))
  from jsonb_to_recordset(p_passengers)
    as passenger(seat text, full_name text, passport text);

  return query
  select
    reservation.reservation_code,
    reservation.mission_id,
    array_agg(ticket.seat order by ticket.seat),
    reservation.total_price,
    reservation.contact_email,
    reservation.created_at
  from public.reservations as reservation
  join public.tickets as ticket on ticket.reservation_id = reservation.id
  where reservation.id = v_reservation_id
  group by reservation.id;
exception
  when unique_violation then
    raise exception using
      errcode = '23505',
      message = 'Um dos assentos acabou de ser reservado. Escolha outro.';
end;
$$;

revoke all on function public.create_reservation(text, text, jsonb) from public;
grant execute on function public.create_reservation(text, text, jsonb) to anon, authenticated;

commit;
