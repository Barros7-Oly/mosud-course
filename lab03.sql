-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Лабораторная работа № 3. Выборка, проекция, переименование и реляционная алгебра
-- Запуск: psql -U postgres -h localhost -d olist -f lab03.sql
-- Только чтение схемы olist.

-- ============================================================
-- 1-2. Исходное отношение и выражение реляционной алгебры
-- Отношение: order_items(order_id, order_item_id, product_id, seller_id,
--                        shipping_limit_date, price, freight_value)
-- Используемые атрибуты: price, freight_value (предикат);
--                        order_id, product_id, seller_id, price (проекция).
--
-- E = π_{order_id, product_id, seller_id, price}
--       ( σ_{100 ≤ price ≤ 500 ∧ freight_value < 50} (order_items) )
-- ============================================================

-- ============================================================
-- 3. Прямая реализация: WHERE = σ, список SELECT = π
-- ============================================================
-- (выводим первые 20 строк; полное количество — в запросе ниже)
SELECT order_id, product_id, seller_id, price
FROM olist.order_items
WHERE price BETWEEN 100 AND 500
  AND freight_value < 50
ORDER BY order_id, product_id, price
LIMIT 20;

-- Количество строк результата
SELECT count(*) AS rows_q1
FROM (SELECT order_id, product_id, seller_id, price
      FROM olist.order_items
      WHERE price BETWEEN 100 AND 500
        AND freight_value < 50) q1;

-- ============================================================
-- 4. Две последовательные выборки:
-- σ_{freight_value<50}( σ_{100≤price≤500}(order_items) )
-- ============================================================
SELECT order_id, product_id, seller_id, price
FROM (SELECT * FROM olist.order_items WHERE price BETWEEN 100 AND 500) s1
WHERE freight_value < 50
ORDER BY order_id, product_id, price
LIMIT 20;

-- Проверка эквивалентности: сравниваем как мультимножества (EXCEPT ALL в обе стороны).
-- Обе разности должны быть пусты (0 строк).
WITH q1 AS (
  SELECT order_id, product_id, seller_id, price
  FROM olist.order_items
  WHERE price BETWEEN 100 AND 500 AND freight_value < 50
),
q2 AS (
  SELECT order_id, product_id, seller_id, price
  FROM (SELECT * FROM olist.order_items WHERE price BETWEEN 100 AND 500) s1
  WHERE freight_value < 50
),
q2_swapped AS (   -- порядок выборок меняем местами: сначала freight, затем price
  SELECT order_id, product_id, seller_id, price
  FROM (SELECT * FROM olist.order_items WHERE freight_value < 50) s1
  WHERE price BETWEEN 100 AND 500
)
SELECT 'q1 − q2' AS check_name, count(*) AS must_be_zero
FROM (SELECT * FROM q1 EXCEPT ALL SELECT * FROM q2) t
UNION ALL
SELECT 'q2 − q1', count(*)
FROM (SELECT * FROM q2 EXCEPT ALL SELECT * FROM q1) t
UNION ALL
SELECT 'q1 − q2_swapped', count(*)
FROM (SELECT * FROM q1 EXCEPT ALL SELECT * FROM q2_swapped) t
UNION ALL
SELECT 'q2_swapped − q1', count(*)
FROM (SELECT * FROM q2_swapped EXCEPT ALL SELECT * FROM q1) t;

-- ============================================================
-- 5. Второй вариант: ненужные столбцы исключаются раньше
-- Сначала проекция на нужные атрибуты + freight_value (он нужен для предиката),
-- затем выборки, затем итоговая проекция:
-- π_{order_id,product_id,seller_id,price}
--   ( σ_{freight_value<50}( σ_{100≤price≤500}(
--       π_{order_id,product_id,seller_id,price,freight_value}(order_items) )))
-- ============================================================
WITH narrow AS (
  SELECT order_id, product_id, seller_id, price, freight_value
  FROM olist.order_items
),
filtered AS (
  SELECT * FROM narrow WHERE price BETWEEN 100 AND 500
),
filtered2 AS (
  SELECT * FROM filtered WHERE freight_value < 50
)
SELECT order_id, product_id, seller_id, price
FROM filtered2
ORDER BY order_id, product_id, price
LIMIT 20;

-- Проверка эквивалентности второго варианта с исходным (должно быть 0 и 0)
WITH q1 AS (
  SELECT order_id, product_id, seller_id, price
  FROM olist.order_items
  WHERE price BETWEEN 100 AND 500 AND freight_value < 50
),
q3 AS (
  SELECT order_id, product_id, seller_id, price
  FROM (SELECT order_id, product_id, seller_id, price, freight_value
        FROM olist.order_items) narrow
  WHERE price BETWEEN 100 AND 500
    AND freight_value < 50
)
SELECT 'q1 − q3' AS check_name, count(*) AS must_be_zero
FROM (SELECT * FROM q1 EXCEPT ALL SELECT * FROM q3) t
UNION ALL
SELECT 'q3 − q1', count(*)
FROM (SELECT * FROM q3 EXCEPT ALL SELECT * FROM q1) t;

-- ============================================================
-- 6. Дубликаты в проекции.
-- order_item_id не входит в проекцию, поэтому несколько позиций одного заказа
-- с одним товаром, продавцом и ценой дают одинаковые строки.
-- SELECT сохраняет их (мультимножество), SELECT DISTINCT — нет (множество).
-- ============================================================
SELECT
  count(*) AS rows_select,
  (SELECT count(*) FROM (SELECT DISTINCT order_id, product_id, seller_id, price
                         FROM olist.order_items
                         WHERE price BETWEEN 100 AND 500
                           AND freight_value < 50) d) AS rows_distinct
FROM olist.order_items
WHERE price BETWEEN 100 AND 500
  AND freight_value < 50;

-- Примеры дубликатов (кортежи, встречающиеся более одного раза)
SELECT order_id, product_id, seller_id, price, count(*) AS times
FROM olist.order_items
WHERE price BETWEEN 100 AND 500
  AND freight_value < 50
GROUP BY order_id, product_id, seller_id, price
HAVING count(*) > 1
ORDER BY times DESC, order_id
LIMIT 10;

-- Переименование ρ: пример с AS
SELECT order_id AS ord, product_id AS prod, seller_id AS seller, price AS item_price
FROM olist.order_items
WHERE price BETWEEN 100 AND 500
  AND freight_value < 50
LIMIT 5;
