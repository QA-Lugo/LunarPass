-- Standardize public reservation identification and decimal USD prices.

begin;

drop function if exists public.create_reservation(text, text, jsonb);

do $$
declare
  legacy_mission_price_column constant text := 'price_' || 'cents';
  legacy_reservation_total_column constant text := 'total_' || 'cents';
  legacy_reservation_identifier_column constant text := 'reservation_' || 'number';
  legacy_reservation_sequence constant text := 'reservation_' || 'number_seq';
  legacy_order_sequence constant text := 'order_' || 'number_seq';
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'missions'
      and column_name = legacy_mission_price_column
  ) then
    alter table public.missions add column if not exists price numeric(12, 2);
    execute format(
      'update public.missions set price = %I::numeric / 100.0 where price is null',
      legacy_mission_price_column
    );
    alter table public.missions alter column price set not null;
    execute format('alter table public.missions drop column %I', legacy_mission_price_column);
  else
    alter table public.missions alter column price type numeric(12, 2) using price::numeric;
  end if;

  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'reservations'
      and column_name = legacy_reservation_total_column
  ) then
    alter table public.reservations add column if not exists total_price numeric(14, 2);
    execute format(
      'update public.reservations set total_price = %I::numeric / 100.0 where total_price is null',
      legacy_reservation_total_column
    );
    alter table public.reservations alter column total_price set not null;
    execute format(
      'alter table public.reservations drop column %I',
      legacy_reservation_total_column
    );
  else
    alter table public.reservations
      alter column total_price type numeric(14, 2) using total_price::numeric;
  end if;

  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'reservations'
      and column_name = legacy_reservation_identifier_column
  ) then
    execute format(
      'alter table public.reservations drop column %I',
      legacy_reservation_identifier_column
    );
  end if;

  execute format('drop sequence if exists public.%I', legacy_reservation_sequence);
  execute format('drop sequence if exists public.%I', legacy_order_sequence);
end;
$$;

alter table public.missions
  drop constraint if exists missions_price_check,
  add constraint missions_price_check check (price > 0);

alter table public.reservations
  drop constraint if exists reservations_total_price_check,
  add constraint reservations_total_price_check check (total_price > 0);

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
