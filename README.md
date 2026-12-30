# supabase-cafe-ordering

A Postgres schema for one café that takes its own orders on Supabase: menu with options, pickup and delivery, loyalty points, staff access. No app here, only the database part.

```
schema.sql   tables, place_order(), points, row level security
seed.sql     a small made-up menu
test/        22 checks on a throwaway Postgres
```

## Try it

In an empty Supabase project, run `schema.sql` and then `seed.sql` in the SQL editor. From your app:

```js
const { data: orderId, error } = await supabase.rpc('place_order', {
  p_request: crypto.randomUUID(), // keep it until you get an answer
  p_kind: 'pickup',
  p_name: 'Ana',
  p_phone: '555-0101',
  p_lines: [{ item: 1, qty: 2, options: [2, 3] }]
})
```

Without Supabase: `sh test/run.sh` starts a temporary Postgres (15 or newer), runs everything and cleans up.

## Why it looks like this

**The phone never sends a price.** It sends ids and quantities. `place_order` looks up the prices, checks that a flat white has exactly one size, and refuses an option that belongs to another drink.

**A double tap gives one order.** The app makes the `p_request` id once and reuses it when it retries on bad wifi.

**Receipts keep their price.** Item names, options and prices are copied to `order_lines`. Raise the price of a croissant and last month's order still reads right.

**A delivery zone is a price rule, not a circle on a map.** Postcodes, a fee, a minimum. Where two zones overlap the customer gets the cheaper one.

**Points are a ledger.** A `points` column drifts at the first refund. Here an order earns once, a refund writes the opposite row, and "why do I have 16 points?" has an answer.

**Staff can move an order, not rewrite it.** They get update rights on `status` and nothing else in `orders`. Staff is `role: "staff"` in `app_metadata`, which only your server can write.

## What you still have to add

- **Payment.** Create the payment for `total_cents` on your server and set `status = 'paid'` from the webhook with the service key. Never from the app.
- **Tax and tips.** Rules differ too much by place to guess here.
- **Opening hours.** Right now it takes an order at 3 am.
- **A limit on guest orders.** Anyone can call `place_order`. Turn on a captcha or a rate limit before you go live.
- **Kitchen screens, table service, several branches.** Not covered. One project is one café.

## Who wrote this

I work at InspireUI, the company that makes FluxNative. We sell a finished café store on Supabase (website, iOS and Android apps, admin, with source code): [FluxNative D2C](https://fluxnative.app/d2c/agencies?utm_source=github&utm_medium=readme&utm_campaign=supabase-cafe-ordering). This repo is not that code. It is a small separate example, free to use, written with AI help and checked by the tests above.

MIT license. Found a hole in the policies? Please open an issue.
