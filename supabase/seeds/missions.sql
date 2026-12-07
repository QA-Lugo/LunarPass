-- Lunar Pass — catálogo fixo de demonstração.
-- Quatro missões, uma por base, com estadia fixa de 7 dias em 2027.

insert into public.missions (id, rocket, base_id, departure_date, return_date, price)
values ('LP-0127A', 'Starship', 'alpha', '2027-01-10', '2027-01-17', 1000.00)
on conflict (id) do update set
  rocket = excluded.rocket,
  base_id = excluded.base_id,
  departure_date = excluded.departure_date,
  return_date = excluded.return_date,
  price = excluded.price;

insert into public.missions (id, rocket, base_id, departure_date, return_date, price)
values ('LP-0127B', 'Starship', 'orion', '2027-01-24', '2027-01-31', 1000.00)
on conflict (id) do update set
  rocket = excluded.rocket,
  base_id = excluded.base_id,
  departure_date = excluded.departure_date,
  return_date = excluded.return_date,
  price = excluded.price;

insert into public.missions (id, rocket, base_id, departure_date, return_date, price)
values ('LP-0827A', 'Starship', 'aurora', '2027-08-08', '2027-08-15', 1000.00)
on conflict (id) do update set
  rocket = excluded.rocket,
  base_id = excluded.base_id,
  departure_date = excluded.departure_date,
  return_date = excluded.return_date,
  price = excluded.price;

insert into public.missions (id, rocket, base_id, departure_date, return_date, price)
values ('LP-0827B', 'Starship', 'selene', '2027-08-22', '2027-08-29', 1000.00)
on conflict (id) do update set
  rocket = excluded.rocket,
  base_id = excluded.base_id,
  departure_date = excluded.departure_date,
  return_date = excluded.return_date,
  price = excluded.price;
