-- Stops at the first thing that is wrong.
\set ON_ERROR_STOP on
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');

create function as_user(id text, role text default null) returns void language sql as $$
  select set_config('request.jwt.claims', case when id is null then '' else
    jsonb_build_object('sub', id, 'app_metadata', jsonb_build_object('role', role))::text end, false) $$;
create function ok(cond boolean, what text) returns void language plpgsql as $$
  begin if cond is not true then raise exception 'FAILED: %', what; end if; raise notice 'ok  %', what; end $$;
create function refused(q text, what text) returns void language plpgsql as $$
  begin
    begin execute q; exception when others then raise notice 'ok  % (%)', what, sqlerrm; return; end;
    raise exception 'FAILED, went through: %', what;
  end $$;

set role authenticated;
select as_user('00000000-0000-0000-0000-00000000000a');

-- 2 large oat flat whites (590 each) and a croissant (420)
select place_order('11111111-0000-0000-0000-000000000001', 'pickup', 'Ana', '555-0101',
  '[{"item":1,"qty":2,"options":[2,3]},{"item":3,"qty":1}]') as first \gset
select ok((select subtotal_cents = 1600 and total_cents = 1600 from orders where id = :'first'), 'the database works out the price');
select ok(place_order('11111111-0000-0000-0000-000000000001', 'pickup', 'Ana', '555-0101', '[{"item":3,"qty":9}]') = :'first'
  and (select count(*) = 1 from orders), 'a double tap gives one order');

select refused($$select place_order(gen_random_uuid(),'pickup','Ana','1','[{"item":1,"qty":1}]')$$, 'a flat white needs a size');
select refused($$select place_order(gen_random_uuid(),'pickup','Ana','1','[{"item":1,"qty":1,"options":[1,2]}]')$$, 'one size, not two');
select refused($$select place_order(gen_random_uuid(),'pickup','Ana','1','[{"item":3,"qty":1,"options":[2]}]')$$, 'an option of another item');
select refused($$select place_order(gen_random_uuid(),'pickup','Ana','1','[{"item":3,"qty":-2}]')$$, 'a negative quantity');
select refused($$select place_order(gen_random_uuid(),'pickup','Ana','1','[]')$$, 'an empty order');

select place_order(gen_random_uuid(), 'delivery', 'Ana', '555-0101', '[{"item":3,"qty":3}]', '12 Pine St', '97204') as near \gset
select ok((select delivery_cents = 200 and total_cents = 1460 from orders where id = :'near'), 'two zones overlap: the cheaper fee');
select refused($$select place_order(gen_random_uuid(),'delivery','Ana','1','[{"item":3,"qty":3}]','9 Oak St','97214')$$, 'under the minimum across the river');
select refused($$select place_order(gen_random_uuid(),'delivery','Ana','1','[{"item":3,"qty":9}]','9 Oak St','10001')$$, 'outside every zone');
select ok((select count(*) = 2 from orders), 'a refused order leaves nothing behind');

select refused($$insert into orders (request_id,kind,contact_name,contact_phone,subtotal_cents) values (gen_random_uuid(),'pickup','x','1',1)$$, 'no order past the function');
select refused($$insert into point_ledger (customer_id,delta,reason) values ('00000000-0000-0000-0000-00000000000a',999,'gift')$$, 'no points for yourself');
update orders set status = 'paid';
select ok((select count(*) = 0 from orders where status = 'paid'), 'a customer cannot mark an order paid');

select as_user('00000000-0000-0000-0000-00000000000b');
select ok((select count(*) = 0 from orders) and (select count(*) = 0 from order_lines) and (select count(*) = 0 from customer_summary), 'another customer sees nothing');
select refused($$select place_order('11111111-0000-0000-0000-000000000001','pickup','Bo','1','[{"item":3,"qty":1}]')$$, 'somebody else''s request id');

select as_user('00000000-0000-0000-0000-0000000000ff', 'staff');
select refused($$update orders set subtotal_cents = 1$$, 'staff cannot rewrite a price');
update orders set status = 'paid' where id = :'first';
update orders set status = 'ready' where id = :'first';
select ok((select paid_orders = 1 and spent_cents = 1600 and points = 16 from customer_summary), 'paid: 16 points, once');
update items set price_cents = 900 where name = 'Flat white';
select ok((select unit_cents = 590 from order_lines where order_id = :'first' and item_id = 1), 'an old receipt keeps its price');
update orders set status = 'refunded' where id = :'first';
select ok((select paid_orders = 0 and spent_cents = 0 and points = 0 from customer_summary), 'refunded: the points are gone');

reset role; set role anon; select as_user(null);
select ok((select count(*) = 3 from items) and (select count(*) = 0 from orders), 'a guest sees the menu and no orders');
select ok(place_order(gen_random_uuid(), 'pickup', 'Guest', '555-0109', '[{"item":2,"qty":1}]') is not null, 'a guest can order');
