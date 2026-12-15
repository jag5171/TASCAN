#!/usr/bin/env python3
"""Create a tiny synthetic Olist-shaped dataset for infrastructure smoke tests.

This data is NOT part of the Kaggle dataset and must not be used for paper results.
"""
from pathlib import Path
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "data" / "raw"
OUT.mkdir(parents=True, exist_ok=True)

customers = pd.DataFrame([
    {"customer_id":"c1","customer_unique_id":"u1","customer_zip_code_prefix":1000,"customer_city":"rajkot","customer_state":"GJ"},
    {"customer_id":"c2","customer_unique_id":"u2","customer_zip_code_prefix":1001,"customer_city":"ahmedabad","customer_state":"GJ"},
])
orders = pd.DataFrame([
    {"order_id":"o1","customer_id":"c1","order_status":"delivered","order_purchase_timestamp":"2026-01-01 10:00:00","order_approved_at":"2026-01-01 10:01:00","order_delivered_carrier_date":"2026-01-02","order_delivered_customer_date":"2026-01-03","order_estimated_delivery_date":"2026-01-05"},
    {"order_id":"o2","customer_id":"c2","order_status":"delivered","order_purchase_timestamp":"2026-01-02 10:00:00","order_approved_at":"2026-01-02 10:01:00","order_delivered_carrier_date":"2026-01-03","order_delivered_customer_date":"2026-01-04","order_estimated_delivery_date":"2026-01-06"},
])
items = pd.DataFrame([
    {"order_id":"o1","order_item_id":1,"product_id":"p1","seller_id":"s1","shipping_limit_date":"2026-01-02","price":100.0,"freight_value":10.0},
    {"order_id":"o2","order_item_id":1,"product_id":"p2","seller_id":"s1","shipping_limit_date":"2026-01-03","price":50.0,"freight_value":5.0},
])
payments = pd.DataFrame([
    {"order_id":"o1","payment_sequential":1,"payment_type":"credit_card","payment_installments":1,"payment_value":110.0},
    {"order_id":"o2","payment_sequential":1,"payment_type":"credit_card","payment_installments":1,"payment_value":55.0},
])
products = pd.DataFrame([
    {"product_id":"p1","product_category_name":"test","product_name_lenght":4,"product_description_lenght":4,"product_photos_qty":1,"product_weight_g":100,"product_length_cm":10,"product_height_cm":10,"product_width_cm":10},
    {"product_id":"p2","product_category_name":"test","product_name_lenght":4,"product_description_lenght":4,"product_photos_qty":1,"product_weight_g":120,"product_length_cm":10,"product_height_cm":10,"product_width_cm":10},
])
sellers = pd.DataFrame([
    {"seller_id":"s1","seller_zip_code_prefix":1000,"seller_city":"rajkot","seller_state":"GJ"},
])

files = {
    "olist_customers_dataset.csv": customers,
    "olist_orders_dataset.csv": orders,
    "olist_order_items_dataset.csv": items,
    "olist_order_payments_dataset.csv": payments,
    "olist_products_dataset.csv": products,
    "olist_sellers_dataset.csv": sellers,
}
for name, df in files.items():
    df.to_csv(OUT / name, index=False)
    print("wrote", OUT / name)
print("Smoke data created. Replace it with scripts/download_olist.py before collecting paper results.")
