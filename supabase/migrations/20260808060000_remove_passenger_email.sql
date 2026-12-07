-- Passenger registration now contains only name and passport.
alter table public.order_seats
  drop column if exists email;
