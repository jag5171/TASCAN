# Data

## Primary Kaggle dataset

Use the **Brazilian E-Commerce Public Dataset by Olist** from Kaggle (`olistbr/brazilian-ecommerce`).

Run:

```bash
python scripts/download_olist.py
```

or:

```bash
make download
```

The script copies the public CSVs into `data/raw/`.

Expected core files:

- `olist_orders_dataset.csv`
- `olist_customers_dataset.csv`
- `olist_order_items_dataset.csv`
- `olist_order_payments_dataset.csv`
- `olist_products_dataset.csv`
- `olist_sellers_dataset.csv`

The original dataset also includes reviews, geolocation and category translation files. They are downloaded but not required by the starter experiments.

## Why synthetic transaction fixtures are added

Olist is historical observational data. ACID experiments require live state transitions, failure injection and concurrent writes. The loader therefore derives identifiers from Olist and creates:

- `accounts(account_id, balance, version)` — transfer/atomicity fixture;
- `oncall(_id, on_call)` — classic write-skew fixture;
- `tx_guards(_id, version)` — generated invariant guard for the strict mode.

These are not claimed to be original Olist records. They are experimental fixtures seeded with Olist identifiers.

## Recommended invariants

1. Sum of balances across a closed transfer pair is constant.
2. No committed account balance is negative.
3. At least one `oncall` document remains true.
4. For generated synthetic orders, `order_total = sum(items) + freight` and generated payment total matches that order total.
5. Primary identifiers remain unique.
