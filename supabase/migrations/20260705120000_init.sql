-- Lunar Pass — Fase 1: fundação (catálogo de viagens + reservas)
-- Bases lunares permanecem no código do app; aqui ficam apenas viagens e reservas.

-- Catálogo de missões (leitura pública).
create table if not exists public.trips (
  id text primary key,
  rocket text not null,
  base_id text not null,
  departure_date date not null,
  return_date date not null,
  price numeric(12, 2) not null
);

-- Reserva (pedido). user_id fica reservado e nulo nesta fase; vinculado à conta na fase de autenticação.
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete set null,
  trip_id text not null references public.trips (id),
  reservation_code text not null,
  contact_email text not null,
  total_price numeric(14, 2) not null,
  status text not null default 'confirmed',
  created_at timestamptz not null default now()
);

-- Assentos/passageiros de cada reserva.
-- A unicidade (trip_id, seat) impede vender o mesmo assento duas vezes.
create table if not exists public.order_seats (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  trip_id text not null references public.trips (id),
  seat text not null,
  full_name text not null,
  email text not null,
  document text not null,
  unique (trip_id, seat)
);

create index if not exists order_seats_trip_id_idx on public.order_seats (trip_id);
create index if not exists orders_user_id_idx on public.orders (user_id);

-- Row Level Security ------------------------------------------------------
-- Fase 1 (sem autenticação): catálogo é leitura pública e as reservas são
-- anônimas. Estas políticas permissivas são SUBSTITUÍDAS por regras por
-- usuário (user_id = auth.uid()) na fase de autenticação.

alter table public.trips enable row level security;
alter table public.orders enable row level security;
alter table public.order_seats enable row level security;

create policy "trips_public_read" on public.trips
  for select using (true);

create policy "orders_anon_read" on public.orders
  for select using (true);
create policy "orders_anon_insert" on public.orders
  for insert with check (true);
create policy "orders_anon_delete" on public.orders
  for delete using (true);

create policy "order_seats_anon_read" on public.order_seats
  for select using (true);
create policy "order_seats_anon_insert" on public.order_seats
  for insert with check (true);
