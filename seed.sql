-- A small made-up menu to try it with.
insert into categories (name, sort) values ('Coffee', 1), ('Bakery', 2);
insert into items (category_id, name, price_cents) values (1, 'Flat white', 450), (1, 'Filter', 350), (2, 'Almond croissant', 420);
insert into option_groups (item_id, name, min_pick, max_pick) values (1, 'Size', 1, 1), (1, 'Extras', 0, 2);
insert into options (group_id, name, extra_cents) values
  (1, 'Regular', 0), (1, 'Large', 80), (2, 'Oat milk', 60), (2, 'Extra shot', 90), (2, 'Vanilla', 50);
insert into delivery_zones (name, postcodes, fee_cents, min_order_cents) values
  ('Around the corner', '{97201,97204}', 200, 1000),
  ('Across the river', '{97204,97214}', 450, 2000);
