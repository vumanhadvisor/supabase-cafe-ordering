-- Ordering for one café on Supabase: menu, delivery zones, orders, loyalty points, staff access.
-- One Supabase project per brand. Money is in cents. Run once in the SQL editor of an empty project.

create table categories (
  id bigint generated always as identity primary key,
  name text not null,
  sort integer not null default 0
);

create table items (
  id bigint generated always as identity primary key,
  category_id bigint not null references categories(id),
  name text not null,
  price_cents integer not null check (price_cents >= 0),
  available boolean not null default true,
  sort integer not null default 0
);

-- "Size", "Milk", "Extras". min_pick 1 and max_pick 1 is a required single choice.
create table option_groups (
  id bigint generated always as identity primary key,
  item_id bigint not null references items(id) on delete cascade,
  name text not null,
  min_pick integer not null default 0 check (min_pick >= 0),
  max_pick integer not null default 1,
  check (max_pick >= min_pick and max_pick > 0)
);

create table options (
  id bigint generated always as identity primary key,
  group_id bigint not null references option_groups(id) on delete cascade,
  name text not null,
  extra_cents integer not null default 0 check (extra_cents >= 0),
  available boolean not null default true
);

-- A zone is a price rule for a list of postcodes.
create table delivery_zones (
  id bigint generated always as identity primary key,
  name text not null,
  postcodes text[] not null,
  fee_cents integer not null check (fee_cents >= 0),
  min_order_cents integer not null default 0 check (min_order_cents >= 0)
);

create table orders (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references auth.users(id) on delete set null,
  request_id uuid not null unique,          -- made by the app: a double tap gives one order
  kind text not null check (kind in ('pickup', 'delivery')),
  status text not null default 'pending'
    check (status in ('pending', 'paid', 'ready', 'done', 'cancelled', 'refunded')),
  contact_name text not null,
  contact_phone text not null,
  address text,
  postcode text,
  subtotal_cents integer not null check (subtotal_cents >= 0),
  delivery_cents integer not null default 0 check (delivery_cents >= 0),
  total_cents integer generated always as (subtotal_cents + delivery_cents) stored,
  created_at timestamptz not null default now(),
  check (kind = 'pickup' or (address is not null and postcode is not null))
);

-- Names and prices are copied, so last month's receipt survives today's price change.
create table order_lines (
  id bigint generated always as identity primary key,
  order_id uuid not null references orders(id) on delete cascade,
  item_id bigint references items(id) on delete set null,
  item_name text not null,
  options jsonb not null default '[]',
  unit_cents integer not null,
  qty integer not null check (qty between 1 and 50)
);

create table point_ledger (
  id bigint generated always as identity primary key,
  customer_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid references orders(id) on delete set null,
  delta integer not null,
  reason text not null,
  created_at timestamptz not null default now()
);

-- An order earns once and is taken back once.
create unique index point_ledger_once on point_ledger (order_id, reason) where order_id is not null;
create index on items (category_id);
create index on option_groups (item_id);
create index on options (group_id);
create index on orders (customer_id, created_at desc);
create index on orders (status, created_at);
create index on order_lines (order_id);
create index on point_ledger (customer_id);

-- app_metadata can only be written from the server, so nobody can make themselves staff.
create function is_staff() returns boolean
language sql stable set search_path = ''
as $$ select coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') = 'staff' $$;

-- The phone sends ids and quantities, never prices.
-- p_lines: [{"item": 1, "qty": 2, "options": [3, 7]}]
create function place_order(
  p_request uuid, p_kind text, p_name text, p_phone text, p_lines jsonb,
  p_address text default null, p_postcode text default null
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_order uuid;
  v_owner uuid;
  v_line jsonb;
  v_item public.items;
  v_picked bigint[];
  v_found integer;
  v_extra integer;
  v_names jsonb;
  v_qty integer;
  v_subtotal integer := 0;
  v_zone public.delivery_zones;
begin
  if jsonb_typeof(p_lines) is distinct from 'array'
     or jsonb_array_length(p_lines) not between 1 and 50 then
    raise exception 'An order needs between 1 and 50 lines';
  end if;

  insert into public.orders (customer_id, request_id, kind, contact_name, contact_phone, address, postcode, subtotal_cents)
  values (auth.uid(), p_request, p_kind, p_name, p_phone, p_address, upper(trim(p_postcode)), 0)
  on conflict (request_id) do nothing
  returning id into v_order;

  if v_order is null then
    select id, customer_id into v_order, v_owner from public.orders where request_id = p_request;
    if v_owner is distinct from auth.uid() then
      raise exception 'This request belongs to somebody else';
    end if;
    return v_order;
  end if;

  for v_line in select * from jsonb_array_elements(p_lines) loop
    v_qty := (v_line ->> 'qty')::integer;
    if v_qty is null or v_qty not between 1 and 50 then
      raise exception 'Quantity must be between 1 and 50';
    end if;

    select * into v_item from public.items where id = (v_line ->> 'item')::bigint and available;
    if not found then
      raise exception 'Item % is not on the menu right now', v_line ->> 'item';
    end if;

    select coalesce(array_agg(distinct o::bigint), '{}') into v_picked
      from jsonb_array_elements_text(coalesce(v_line -> 'options', '[]')) o;

    select count(*), coalesce(sum(o.extra_cents), 0),
           coalesce(jsonb_agg(jsonb_build_object('group', g.name, 'name', o.name, 'extra_cents', o.extra_cents) order by g.id, o.id), '[]')
      into v_found, v_extra, v_names
      from public.options o
      join public.option_groups g on g.id = o.group_id
     where o.id = any (v_picked) and g.item_id = v_item.id and o.available;
    if v_found <> cardinality(v_picked) then
      raise exception 'An option does not belong to % or is sold out', v_item.name;
    end if;

    if exists (
      select 1
        from public.option_groups g
        left join public.options o on o.group_id = g.id and o.id = any (v_picked)
       where g.item_id = v_item.id
       group by g.id
      having count(o.id) not between g.min_pick and g.max_pick
    ) then
      raise exception 'Choose the options for %', v_item.name;
    end if;

    insert into public.order_lines (order_id, item_id, item_name, options, unit_cents, qty)
    values (v_order, v_item.id, v_item.name, v_names, v_item.price_cents + v_extra, v_qty);
    v_subtotal := v_subtotal + (v_item.price_cents + v_extra) * v_qty;
  end loop;

  if p_kind = 'delivery' then
    -- Overlapping zones: the customer gets the cheaper one.
    select * into v_zone from public.delivery_zones
     where upper(trim(p_postcode)) = any (postcodes) order by fee_cents limit 1;
    if not found then
      raise exception 'We do not deliver to %', p_postcode;
    end if;
    if v_subtotal < v_zone.min_order_cents then
      raise exception 'Delivery to % starts at % cents', v_zone.name, v_zone.min_order_cents;
    end if;
  end if;

  update public.orders
     set subtotal_cents = v_subtotal, delivery_cents = coalesce(v_zone.fee_cents, 0)
   where id = v_order;
  return v_order;
end $$;

-- One point per whole unit spent on food and drink. A refund takes them back.
create function order_points() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.customer_id is null then
    return new;
  end if;
  if new.status = 'paid' and old.status = 'pending' and new.subtotal_cents >= 100 then
    insert into public.point_ledger (customer_id, order_id, delta, reason)
    values (new.customer_id, new.id, new.subtotal_cents / 100, 'earned')
    on conflict do nothing;
  elsif new.status = 'refunded' and old.status <> 'refunded' then
    insert into public.point_ledger (customer_id, order_id, delta, reason)
    select customer_id, order_id, -delta, 'refund'
      from public.point_ledger where order_id = new.id and reason = 'earned'
    on conflict do nothing;
  end if;
  return new;
end $$;

create trigger order_points after update of status on orders
  for each row execute function order_points();

-- What the counter needs on one row. Joining orders and points directly would multiply both sums.
create view customer_summary with (security_invoker = true) as
select
  o.customer_id,
  max(o.contact_name) as name,
  max(o.contact_phone) as phone,
  count(*) filter (where o.status in ('paid', 'ready', 'done')) as paid_orders,
  coalesce(sum(o.total_cents) filter (where o.status in ('paid', 'ready', 'done')), 0) as spent_cents,
  max(o.created_at) as last_order_at,
  (select coalesce(sum(p.delta), 0) from point_ledger p where p.customer_id = o.customer_id) as points
from orders o
where o.customer_id is not null
group by o.customer_id;

alter table categories enable row level security;
alter table items enable row level security;
alter table option_groups enable row level security;
alter table options enable row level security;
alter table delivery_zones enable row level security;
alter table orders enable row level security;
alter table order_lines enable row level security;
alter table point_ledger enable row level security;

create policy "anyone reads" on categories for select using (true);
create policy "anyone reads" on items for select using (true);
create policy "anyone reads" on option_groups for select using (true);
create policy "anyone reads" on options for select using (true);
create policy "anyone reads" on delivery_zones for select using (true);

create policy "staff" on categories for all to authenticated using ((select is_staff())) with check ((select is_staff()));
create policy "staff" on items for all to authenticated using ((select is_staff())) with check ((select is_staff()));
create policy "staff" on option_groups for all to authenticated using ((select is_staff())) with check ((select is_staff()));
create policy "staff" on options for all to authenticated using ((select is_staff())) with check ((select is_staff()));
create policy "staff" on delivery_zones for all to authenticated using ((select is_staff())) with check ((select is_staff()));

-- Customers read their own. There is no insert policy: orders only come in through place_order.
create policy "own or staff" on orders for select to authenticated
  using (customer_id = (select auth.uid()) or (select is_staff()));
create policy "staff moves orders" on orders for update to authenticated
  using ((select is_staff())) with check ((select is_staff()));
create policy "own or staff" on order_lines for select to authenticated
  using (exists (select 1 from orders o where o.id = order_id));
create policy "own or staff" on point_ledger for select to authenticated
  using (customer_id = (select auth.uid()) or (select is_staff()));

-- Staff move an order along. They do not rewrite its price.
grant select on categories, items, option_groups, options, delivery_zones to anon, authenticated;
grant insert, update, delete on categories, items, option_groups, options, delivery_zones to authenticated;
grant select on orders, order_lines, point_ledger, customer_summary to authenticated;
revoke insert, update, delete on orders, order_lines, point_ledger from anon, authenticated;
grant update (status) on orders to authenticated;
revoke execute on function place_order(uuid, text, text, text, jsonb, text, text) from public;
grant execute on function place_order(uuid, text, text, text, jsonb, text, text) to anon, authenticated;
