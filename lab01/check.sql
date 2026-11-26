-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: общая работа
-- Lab 01: integrity checks for the Olist dataset

-- 1. Row counts per table
SELECT 'customers' AS table_name, count(*) FROM olist.customers
UNION ALL SELECT 'geolocation', count(*) FROM olist.geolocation
UNION ALL SELECT 'orders', count(*) FROM olist.orders
UNION ALL SELECT 'order_items', count(*) FROM olist.order_items
UNION ALL SELECT 'order_payments', count(*) FROM olist.order_payments
UNION ALL SELECT 'order_reviews', count(*) FROM olist.order_reviews
UNION ALL SELECT 'products', count(*) FROM olist.products
UNION ALL SELECT 'sellers', count(*) FROM olist.sellers
UNION ALL SELECT 'category_translation', count(*) FROM olist.product_category_name_translation;

-- 2. NULLs in key columns (all should be 0)
SELECT
  (SELECT count(*) FROM olist.customers WHERE customer_id IS NULL) AS customers_null_id,
  (SELECT count(*) FROM olist.orders WHERE order_id IS NULL OR customer_id IS NULL) AS orders_null_keys,
  (SELECT count(*) FROM olist.order_items WHERE order_id IS NULL OR product_id IS NULL OR seller_id IS NULL) AS items_null_keys,
  (SELECT count(*) FROM olist.products WHERE product_id IS NULL) AS products_null_id,
  (SELECT count(*) FROM olist.sellers WHERE seller_id IS NULL) AS sellers_null_id;

-- 3. Orphan references (all should be 0)
SELECT 'orders -> customers' AS fk, count(*) AS orphans
FROM olist.orders o LEFT JOIN olist.customers c ON c.customer_id = o.customer_id WHERE c.customer_id IS NULL
UNION ALL
SELECT 'order_items -> orders', count(*)
FROM olist.order_items oi LEFT JOIN olist.orders o ON o.order_id = oi.order_id WHERE o.order_id IS NULL
UNION ALL
SELECT 'order_items -> products', count(*)
FROM olist.order_items oi LEFT JOIN olist.products p ON p.product_id = oi.product_id WHERE p.product_id IS NULL
UNION ALL
SELECT 'order_items -> sellers', count(*)
FROM olist.order_items oi LEFT JOIN olist.sellers s ON s.seller_id = oi.seller_id WHERE s.seller_id IS NULL
UNION ALL
SELECT 'order_payments -> orders', count(*)
FROM olist.order_payments op LEFT JOIN olist.orders o ON o.order_id = op.order_id WHERE o.order_id IS NULL
UNION ALL
SELECT 'order_reviews -> orders', count(*)
FROM olist.order_reviews r LEFT JOIN olist.orders o ON o.order_id = r.order_id WHERE o.order_id IS NULL;

-- 4. Refresh planner statistics
ANALYZE;
