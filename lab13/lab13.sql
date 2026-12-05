-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Практическая работа № 13. Индексы и физический доступ к данным
-- Вариант 2: таблица order_items; product_id + диапазон price; сравнить порядок (product_id, price) и (price, product_id).
-- Запуск (нужен psql: используются \gset): psql -U postgres -h localhost -d olist -f lab13.sql
-- Данные olist не изменяются. Создаются и в конце удаляются только тестовые индексы idx_l13_*
-- (индексы физически лежат в схеме olist, как и таблица). Для Index Only Scan выполняется VACUUM (не меняет данные).

\pset footer off
\echo ======== 1. Удаление ранее созданных вторичных индексов (PK-индекс не трогаем) ========
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT i.indexrelid::regclass AS idx
        FROM pg_index i
        WHERE i.indrelid = 'olist.order_items'::regclass
          AND NOT i.indisprimary
          AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = i.indexrelid)   -- не индекс ограничения
    LOOP
        RAISE NOTICE 'drop secondary index %', r.idx;
        EXECUTE 'DROP INDEX ' || r.idx;
    END LOOP;
END $$;

-- Остались только индексы первичного ключа
SELECT indexrelid::regclass AS remaining_index, indisprimary AS is_pk
FROM pg_index WHERE indrelid = 'olist.order_items'::regclass;

ANALYZE olist.order_items;

-- Размер таблицы для сравнения с индексами
SELECT pg_size_pretty(pg_relation_size('olist.order_items')) AS table_size,
       (SELECT count(*) FROM olist.order_items) AS table_rows;

-- ============================================================
-- 2. Запрос варианта: самый продаваемый товар и узкий диапазон цены (~10% его строк) -> небольшой, но не пустой набор
-- ============================================================
SELECT product_id AS pid
FROM olist.order_items GROUP BY product_id ORDER BY count(*) DESC, product_id LIMIT 1 \gset

SELECT round(percentile_cont(0.40) WITHIN GROUP (ORDER BY price)::numeric, 2) AS lo,
       round(percentile_cont(0.50) WITHIN GROUP (ORDER BY price)::numeric, 2) AS hi
FROM olist.order_items WHERE product_id = :'pid' \gset

\echo product = :pid, price range = :lo .. :hi

-- Запрос варианта
SELECT order_id, order_item_id, price
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi
ORDER BY price
LIMIT 5;

SELECT count(*) AS result_rows,
       round(100.0 * count(*) / (SELECT count(*) FROM olist.order_items), 4) AS pct_of_table
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi;

-- Тексты запросов для компактной сводки (функция lab.l13_plan разбирает EXPLAIN в формате JSON)
CREATE OR REPLACE FUNCTION lab.l13_plan(q text)
RETURNS TABLE (plan_nodes text, actual_rows bigint, exec_ms numeric, shared_buffers bigint)
LANGUAGE plpgsql AS $$
DECLARE j jsonb;
BEGIN
    EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || q INTO j;
    SELECT string_agg(x #>> '{}', ' > ') INTO plan_nodes FROM jsonb_path_query(j, 'strict $.**."Node Type"') x;
    actual_rows    := (j -> 0 -> 'Plan' ->> 'Actual Rows')::bigint;
    exec_ms        := (j -> 0 ->> 'Execution Time')::numeric;
    shared_buffers := coalesce((j -> 0 -> 'Plan' ->> 'Shared Hit Blocks')::bigint, 0)
                    + coalesce((j -> 0 -> 'Plan' ->> 'Shared Read Blocks')::bigint, 0);
    RETURN NEXT;
END $$;

CREATE TEMP TABLE l13_q AS
SELECT 'main' AS name,
       format('SELECT order_id, order_item_id, price FROM olist.order_items WHERE product_id = %L AND price BETWEEN %s AND %s', :'pid', :lo, :hi) AS sql
UNION ALL
SELECT 'low_selectivity', 'SELECT order_id, order_item_id, price FROM olist.order_items WHERE price >= 10';
CREATE TEMP TABLE l13_summary (stage text, plan_nodes text, actual_rows bigint, exec_ms numeric, shared_buffers bigint, index_size text);

-- ============================================================
-- 3. EXPLAIN (ANALYZE, BUFFERS) ДО создания индекса
-- ============================================================
\echo ======== 3. План до индекса ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi;

INSERT INTO l13_summary
SELECT '1 no index', p.*, '-' FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'main')) p;

-- ============================================================
-- 4. Составной индекс (product_id, price)
--    Порядок столбцов: сначала столбец с равенством (product_id), затем столбец с диапазоном (price).
--    Тогда все подходящие записи лежат в индексе одним непрерывным отрезком.
-- ============================================================
CREATE INDEX idx_l13_prod_price ON olist.order_items (product_id, price);
-- ============================================================
-- 5. ANALYZE и повторный план
-- ============================================================
ANALYZE olist.order_items;

\echo ======== 5. План с индексом (product_id, price) ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi;

INSERT INTO l13_summary
SELECT '2 idx (product_id, price)', p.*, pg_size_pretty(pg_relation_size('olist.idx_l13_prod_price'))
FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'main')) p;

-- ============================================================
-- 5b. Обратный порядок столбцов (price, product_id).
--     Чтобы сравнение было честным (планировщик должен выбрать именно его), индекс (product_id, price)
--     перед этим удаляется; в конце скрипта он пересоздаётся командой из комментария при необходимости.
-- ============================================================
DROP INDEX olist.idx_l13_prod_price;
CREATE INDEX idx_l13_price_prod ON olist.order_items (price, product_id);
ANALYZE olist.order_items;

\echo ======== 5b. План с индексом (price, product_id) ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi;
INSERT INTO l13_summary
SELECT '3 idx (price, product_id)', p.*, pg_size_pretty(pg_relation_size('olist.idx_l13_price_prod'))
FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'main')) p;

-- ============================================================
-- 6. Сравнение — итоговая таблица ниже (раздел 11)
-- 7. Низкоселективный предикат: price >= 10 возвращает почти всю таблицу.
--    Индекс (price, product_id) существует, но Seq Scan дешевле: чтение по индексу = случайные обращения к страницам.
-- ============================================================
\echo ======== 7. Низкая селективность: индекс есть, но планировщик выбирает последовательное чтение ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price FROM olist.order_items WHERE price >= 10;

INSERT INTO l13_summary
SELECT '4 low selectivity (default)', p.*, '-' FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'low_selectivity')) p;

-- Для сравнения принудительно запрещаем Seq Scan и смотрим цену использования индекса
SET enable_seqscan = off;
\echo ======== 7b. Тот же запрос при enable_seqscan = off ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price FROM olist.order_items WHERE price >= 10;
INSERT INTO l13_summary
SELECT '5 low selectivity (seqscan off)', p.*, '-' FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'low_selectivity')) p;
RESET enable_seqscan;

-- ============================================================
-- 8. Размеры индексов и таблицы
-- ============================================================
SELECT c.relname AS index_name, pg_relation_size(c.oid) AS bytes, pg_size_pretty(pg_relation_size(c.oid)) AS size
FROM pg_class c
WHERE c.relname IN ('idx_l13_price_prod', 'order_items_pkey')
UNION ALL
SELECT 'TABLE order_items', pg_relation_size('olist.order_items'), pg_size_pretty(pg_relation_size('olist.order_items'))
ORDER BY bytes DESC;

-- ============================================================
-- 9. Второй индекс другого типа — покрывающий (INCLUDE): ключ (product_id, price),
--    остальные столбцы запроса лежат в листьях индекса -> возможен Index Only Scan без обращения к таблице.
-- ============================================================
DROP INDEX olist.idx_l13_price_prod;   -- остаётся единственный тестовый индекс
CREATE INDEX idx_l13_cover ON olist.order_items (product_id, price) INCLUDE (order_id, order_item_id);
VACUUM (ANALYZE) olist.order_items;      -- обновляет карту видимости: нужна для Index Only Scan (данные не меняются)

\echo ======== 9. План с покрывающим индексом INCLUDE ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, order_item_id, price
FROM olist.order_items
WHERE product_id = :'pid' AND price BETWEEN :lo AND :hi;
INSERT INTO l13_summary
SELECT '6 covering INCLUDE', p.*, pg_size_pretty(pg_relation_size('olist.idx_l13_cover'))
FROM lab.l13_plan((SELECT sql FROM l13_q WHERE name = 'main')) p;

-- Размеры всех трёх вариантов (для сводки в README): (product_id, price) и (price, product_id) занимают одинаково,
-- покрывающий индекс больше за счёт INCLUDE-столбцов.

-- ============================================================
-- 11. Сводная таблица (для README): сценарий, узлы плана, строки, время, shared buffers, размер индекса
-- ============================================================
\echo ======== 11. Сводка ========
SELECT stage, plan_nodes, actual_rows, exec_ms, shared_buffers, index_size
FROM l13_summary ORDER BY stage;

-- ============================================================
-- 10. Удаление тестовых индексов. Создание оставлено в комментариях для воспроизводимости.
-- ============================================================
-- CREATE INDEX idx_l13_prod_price ON olist.order_items (product_id, price);
-- CREATE INDEX idx_l13_price_prod ON olist.order_items (price, product_id);
-- CREATE INDEX idx_l13_cover      ON olist.order_items (product_id, price) INCLUDE (order_id, order_item_id);
DROP INDEX IF EXISTS olist.idx_l13_prod_price;
DROP INDEX IF EXISTS olist.idx_l13_price_prod;
DROP INDEX IF EXISTS olist.idx_l13_cover;
DROP FUNCTION IF EXISTS lab.l13_plan(text);

-- Контроль: остался только PK-индекс
SELECT indexrelid::regclass AS remaining_index FROM pg_index WHERE indrelid = 'olist.order_items'::regclass;
