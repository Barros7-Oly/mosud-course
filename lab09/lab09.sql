-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Практическая работа № 9. Функциональные зависимости и нормализация
-- Вариант 2: stock_flat(warehouse_id, warehouse_city, product_id, category_name, seller_id, seller_city, qty)
-- ФЗ: warehouse -> city; product -> category; seller -> city; (warehouse, product) -> qty
-- Ключ плоской таблицы: {warehouse_id, product_id, seller_id}  (вывод замыкания — в README.md)
-- Запуск: psql -U postgres -h localhost -d olist -f lab09.sql
-- Схема olist не изменяется. Все объекты — в схеме lab, скрипт перезапускаемый.

DROP TABLE IF EXISTS lab.nf_2_stock_seller, lab.nf_2_stock, lab.nf_2_seller, lab.nf_2_product, lab.nf_2_warehouse CASCADE;
DROP TABLE IF EXISTS lab.stock_flat_2 CASCADE;

-- ============================================================
-- 1. Исходная плоская таблица (одна широкая таблица с избыточностью)
-- ============================================================
CREATE TABLE lab.stock_flat_2 (
    warehouse_id   integer NOT NULL,
    warehouse_city text    NOT NULL,
    product_id     text    NOT NULL,
    category_name  text,
    seller_id      text    NOT NULL,
    seller_city    text,
    qty            integer NOT NULL,
    PRIMARY KEY (warehouse_id, product_id, seller_id)         -- потенциальный ключ из замыкания
);

-- Тестовые данные: 3 склада x 4 самых продаваемых товара x до 2 продавцов на товар (реальные id из Olist)
INSERT INTO lab.stock_flat_2
SELECT w.warehouse_id,
       w.city,
       p.product_id,
       coalesce(pr.product_category_name, 'unknown'),
       ps.seller_id,
       s.seller_city,
       10 * w.warehouse_id + p.rn                              -- qty зависит только от (warehouse, product)
FROM (VALUES (1, 'sao paulo'), (2, 'curitiba'), (3, 'belo horizonte')) AS w(warehouse_id, city)
CROSS JOIN (SELECT product_id, row_number() OVER (ORDER BY count(*) DESC, product_id) AS rn
            FROM olist.order_items GROUP BY product_id
            ORDER BY count(*) DESC, product_id LIMIT 4) p
JOIN olist.products pr ON pr.product_id = p.product_id
JOIN LATERAL (SELECT DISTINCT oi.seller_id FROM olist.order_items oi
              WHERE oi.product_id = p.product_id ORDER BY oi.seller_id LIMIT 2) ps ON true
JOIN olist.sellers s ON s.seller_id = ps.seller_id;

SELECT count(*) AS flat_rows FROM lab.stock_flat_2;
SELECT * FROM lab.stock_flat_2 ORDER BY warehouse_id, product_id, seller_id LIMIT 10;

-- ============================================================
-- 2. Проверка, что ФЗ действительно выполняются на данных
--    (для каждой ФЗ число «нарушителей» должно быть 0)
-- ============================================================
SELECT 'warehouse -> city'          AS fd, count(*) AS violations FROM (SELECT warehouse_id FROM lab.stock_flat_2 GROUP BY warehouse_id HAVING count(DISTINCT warehouse_city) > 1) t
UNION ALL
SELECT 'product -> category',        count(*) FROM (SELECT product_id   FROM lab.stock_flat_2 GROUP BY product_id   HAVING count(DISTINCT category_name)  > 1) t
UNION ALL
SELECT 'seller -> city',             count(*) FROM (SELECT seller_id    FROM lab.stock_flat_2 GROUP BY seller_id    HAVING count(DISTINCT seller_city)    > 1) t
UNION ALL
SELECT '(warehouse,product) -> qty', count(*) FROM (SELECT warehouse_id, product_id FROM lab.stock_flat_2 GROUP BY warehouse_id, product_id HAVING count(DISTINCT qty) > 1) t;

-- ============================================================
-- 3. Аномалии плоской таблицы (демонстрация внутри транзакции, затем ROLLBACK)
-- ============================================================
-- 3.1 Аномалия UPDATE: город склада 1 хранится в каждой строке этого склада.
--     Если обновить только одну строку, данные противоречат ФЗ warehouse -> city.
BEGIN;
UPDATE lab.stock_flat_2 SET warehouse_city = 'campinas'
WHERE ctid = (SELECT ctid FROM lab.stock_flat_2 WHERE warehouse_id = 1 LIMIT 1);
SELECT warehouse_id, count(DISTINCT warehouse_city) AS different_cities
FROM lab.stock_flat_2 GROUP BY warehouse_id HAVING count(DISTINCT warehouse_city) > 1;   -- склад 1 теперь с двумя городами
ROLLBACK;

-- 3.2 Аномалия INSERT: нельзя записать новый склад (или нового продавца), пока на нём нет товара:
--     ключ содержит product_id и seller_id, поэтому в них нельзя поставить NULL.
-- INSERT INTO lab.stock_flat_2 (warehouse_id, warehouse_city, qty) VALUES (4, 'recife', 0);   -- ошибка NOT NULL (product_id)
DO $$
BEGIN
    INSERT INTO lab.stock_flat_2 (warehouse_id, warehouse_city, qty) VALUES (4, 'recife', 0);
EXCEPTION WHEN not_null_violation THEN
    RAISE NOTICE 'INSERT anomaly: склад без товара добавить нельзя (%)', SQLERRM;
END $$;

-- 3.3 Аномалия DELETE: удаление последней строки товара стирает и сведения о категории товара,
--     а удаление всех строк склада 3 стирает единственное упоминание его города.
BEGIN;
DELETE FROM lab.stock_flat_2 WHERE warehouse_id = 3;
SELECT count(*) AS rows_with_city_belo_horizonte FROM lab.stock_flat_2 WHERE warehouse_city = 'belo horizonte';  -- 0: город «потерян»
ROLLBACK;

-- ============================================================
-- 4. Нормализованная схема (3НФ = НФБК), имена lab.nf_2_*
-- ============================================================
-- Шаг 1 (ФЗ warehouse -> city): справочник складов
CREATE TABLE lab.nf_2_warehouse (
    warehouse_id   integer PRIMARY KEY,
    warehouse_city text    NOT NULL
);
-- Шаг 2 (ФЗ product -> category): справочник товаров
CREATE TABLE lab.nf_2_product (
    product_id    text PRIMARY KEY REFERENCES olist.products (product_id),
    category_name text
);
-- Шаг 3 (ФЗ seller -> city): справочник продавцов
CREATE TABLE lab.nf_2_seller (
    seller_id   text PRIMARY KEY REFERENCES olist.sellers (seller_id),
    seller_city text
);
-- Шаг 4 (ФЗ (warehouse, product) -> qty): остаток зависит от части ключа, выделяем в отдельное отношение
CREATE TABLE lab.nf_2_stock (
    warehouse_id integer NOT NULL REFERENCES lab.nf_2_warehouse (warehouse_id),
    product_id   text    NOT NULL REFERENCES lab.nf_2_product (product_id),
    qty          integer NOT NULL CONSTRAINT ck_nf_2_stock_qty CHECK (qty >= 0),
    PRIMARY KEY (warehouse_id, product_id)
);
-- Остаток: связь «кто поставляет товар на склад» — полностью ключевое отношение (M:N)
CREATE TABLE lab.nf_2_stock_seller (
    warehouse_id integer NOT NULL,
    product_id   text    NOT NULL,
    seller_id    text    NOT NULL REFERENCES lab.nf_2_seller (seller_id),
    PRIMARY KEY (warehouse_id, product_id, seller_id),
    FOREIGN KEY (warehouse_id, product_id) REFERENCES lab.nf_2_stock (warehouse_id, product_id)
);

-- ============================================================
-- 5. Перенос данных: справочные значения теперь хранятся один раз
-- ============================================================
INSERT INTO lab.nf_2_warehouse SELECT DISTINCT warehouse_id, warehouse_city FROM lab.stock_flat_2;
INSERT INTO lab.nf_2_product   SELECT DISTINCT product_id, category_name     FROM lab.stock_flat_2;
INSERT INTO lab.nf_2_seller    SELECT DISTINCT seller_id, seller_city        FROM lab.stock_flat_2;
INSERT INTO lab.nf_2_stock     SELECT DISTINCT warehouse_id, product_id, qty FROM lab.stock_flat_2;
INSERT INTO lab.nf_2_stock_seller SELECT DISTINCT warehouse_id, product_id, seller_id FROM lab.stock_flat_2;

-- 5.1 Сколько раз значение хранилось раньше (в плоской таблице) и сколько теперь
SELECT 'warehouse_city' AS value_kind,
       (SELECT count(warehouse_city) FROM lab.stock_flat_2)      AS stored_before,
       (SELECT count(warehouse_city) FROM lab.nf_2_warehouse)    AS stored_now
UNION ALL
SELECT 'category_name',
       (SELECT count(category_name) FROM lab.stock_flat_2),
       (SELECT count(category_name) FROM lab.nf_2_product)
UNION ALL
SELECT 'seller_city',
       (SELECT count(seller_city) FROM lab.stock_flat_2),
       (SELECT count(seller_city) FROM lab.nf_2_seller)
UNION ALL
SELECT 'qty',
       (SELECT count(qty) FROM lab.stock_flat_2),
       (SELECT count(qty) FROM lab.nf_2_stock);

-- 5.2 Содержимое справочников
SELECT * FROM lab.nf_2_warehouse ORDER BY warehouse_id;
SELECT * FROM lab.nf_2_product ORDER BY product_id;
SELECT * FROM lab.nf_2_seller ORDER BY seller_id;
SELECT * FROM lab.nf_2_stock ORDER BY warehouse_id, product_id LIMIT 12;

-- ============================================================
-- 6. Соединение без потерь: естественное соединение частей восстанавливает исходную таблицу
--    (EXCEPT в обе стороны, обе разности должны быть пустыми)
-- ============================================================
CREATE TEMP VIEW restored AS
SELECT ss.warehouse_id, w.warehouse_city, ss.product_id, p.category_name, ss.seller_id, s.seller_city, st.qty
FROM lab.nf_2_stock_seller ss
JOIN lab.nf_2_stock     st ON st.warehouse_id = ss.warehouse_id AND st.product_id = ss.product_id
JOIN lab.nf_2_warehouse w  ON w.warehouse_id  = ss.warehouse_id
JOIN lab.nf_2_product   p  ON p.product_id    = ss.product_id
JOIN lab.nf_2_seller    s  ON s.seller_id     = ss.seller_id;

SELECT 'flat EXCEPT restored' AS check_name, count(*) AS diff_rows
FROM (SELECT * FROM lab.stock_flat_2 EXCEPT SELECT * FROM restored) t
UNION ALL
SELECT 'restored EXCEPT flat', count(*)
FROM (SELECT * FROM restored EXCEPT SELECT * FROM lab.stock_flat_2) t;

-- ============================================================
-- 7. Та же операция UPDATE в нормализованной схеме: одна строка вместо нескольких, противоречие невозможно
-- ============================================================
BEGIN;
UPDATE lab.nf_2_warehouse SET warehouse_city = 'campinas' WHERE warehouse_id = 1;
SELECT count(*) AS rows_changed_for_warehouse_1_in_flat_equivalent
FROM lab.stock_flat_2 WHERE warehouse_id = 1;             -- столько строк пришлось бы менять в плоской таблице
SELECT * FROM lab.nf_2_warehouse WHERE warehouse_id = 1;
ROLLBACK;

-- Новый склад теперь добавляется без товаров (устранена аномалия INSERT)
BEGIN;
INSERT INTO lab.nf_2_warehouse VALUES (4, 'recife');
SELECT * FROM lab.nf_2_warehouse ORDER BY warehouse_id;
ROLLBACK;

-- ============================================================
-- 8. Проверка ключей схемы
-- ============================================================
SELECT conrelid::regclass AS table_name, conname,
       CASE contype WHEN 'p' THEN 'PRIMARY KEY' WHEN 'f' THEN 'FOREIGN KEY' WHEN 'c' THEN 'CHECK' END AS constraint_type
FROM pg_constraint
WHERE conrelid::regclass::text LIKE 'lab.nf\_2\_%'
ORDER BY conrelid::regclass::text, contype;
