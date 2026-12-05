-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2 (корневой штат RJ)
-- Практическая работа № 11. Представления, CTE и рекурсивные запросы
-- Запуск: psql -U postgres -h localhost -d olist -f lab11.sql
-- Схема olist не изменяется. Новые объекты — в схеме lab, скрипт перезапускаемый.

DROP MATERIALIZED VIEW IF EXISTS lab.mv_monthly_state_sales;
DROP VIEW IF EXISTS lab.v_order_summary;
DROP TABLE IF EXISTS lab.geo_tree_cyc;
DROP TABLE IF EXISTS lab.geo_tree;

-- ============================================================
-- 1. Обычное представление: одна строка на заказ
--    customer_state, число позиций, сумма price + freight.
--    LEFT JOIN сохраняет заказы без позиций (items_cnt = 0, total_value = 0).
-- ============================================================
CREATE VIEW lab.v_order_summary AS
SELECT o.order_id,
       c.customer_state,
       count(oi.order_item_id)                                AS items_cnt,
       coalesce(sum(oi.price + oi.freight_value), 0)          AS total_value
FROM olist.orders o
JOIN olist.customers c   ON c.customer_id = o.customer_id
LEFT JOIN olist.order_items oi ON oi.order_id = o.order_id
GROUP BY o.order_id, c.customer_state;

-- Проверка: ровно одна строка на заказ (обе разности равны числу заказов)
SELECT (SELECT count(*) FROM olist.orders)     AS orders_cnt,
       (SELECT count(*) FROM lab.v_order_summary) AS view_rows,
       (SELECT count(DISTINCT order_id) FROM lab.v_order_summary) AS view_distinct_orders;

SELECT * FROM lab.v_order_summary ORDER BY total_value DESC, order_id LIMIT 5;

-- ============================================================
-- 2. Материализованное представление: месяц, штат, число заказов, сумма
-- ============================================================
CREATE MATERIALIZED VIEW lab.mv_monthly_state_sales AS
SELECT date_trunc('month', o.order_purchase_timestamp)::date AS month,
       s.customer_state,
       count(*)                                             AS orders_cnt,
       sum(s.total_value)                                   AS sales_total
FROM lab.v_order_summary s
JOIN olist.orders o ON o.order_id = s.order_id
GROUP BY 1, 2;

-- Уникальный индекс нужен для REFRESH ... CONCURRENTLY (обновление без блокировки чтения)
CREATE UNIQUE INDEX uq_mv_monthly_state_sales ON lab.mv_monthly_state_sales (month, customer_state);

-- Команда обновления данных (требуется после изменения исходных таблиц)
REFRESH MATERIALIZED VIEW lab.mv_monthly_state_sales;
-- Вариант без блокировки читателей (возможен только при наличии уникального индекса):
REFRESH MATERIALIZED VIEW CONCURRENTLY lab.mv_monthly_state_sales;

-- Контроль: содержимое MV совпадает с запросом «на лету» (обе разности пусты)
SELECT 'mv EXCEPT live' AS check_name, count(*) AS diff_rows FROM (
    SELECT * FROM lab.mv_monthly_state_sales
    EXCEPT
    SELECT date_trunc('month', o.order_purchase_timestamp)::date, s.customer_state, count(*), sum(s.total_value)
    FROM lab.v_order_summary s JOIN olist.orders o ON o.order_id = s.order_id GROUP BY 1, 2) t
UNION ALL
SELECT 'live EXCEPT mv', count(*) FROM (
    SELECT date_trunc('month', o.order_purchase_timestamp)::date, s.customer_state, count(*), sum(s.total_value)
    FROM lab.v_order_summary s JOIN olist.orders o ON o.order_id = s.order_id GROUP BY 1, 2
    EXCEPT
    SELECT * FROM lab.mv_monthly_state_sales) t;

SELECT * FROM lab.mv_monthly_state_sales WHERE customer_state = 'RJ' ORDER BY month LIMIT 6;

-- ============================================================
-- 3. Сложный аналитический запрос из именованных CTE (4 штуки):
--    доля каждого штата в выручке доставленных заказов и ранг штата
-- ============================================================
WITH delivered AS (                      -- 1) только доставленные заказы со штатом и суммой
    SELECT s.order_id, s.customer_state, s.total_value
    FROM lab.v_order_summary s
    JOIN olist.orders o ON o.order_id = s.order_id
    WHERE o.order_status = 'delivered'
),
per_state AS (                           -- 2) агрегат по штатам
    SELECT customer_state, count(*) AS orders_cnt, sum(total_value) AS revenue,
           round(avg(total_value), 2) AS avg_order
    FROM delivered
    GROUP BY customer_state
),
grand_total AS (                         -- 3) общий итог для расчёта доли
    SELECT sum(revenue) AS total_revenue FROM per_state
),
ranked AS (                              -- 4) доля и ранг
    SELECT p.*, round(100 * p.revenue / g.total_revenue, 2) AS share_pct,
           rank() OVER (ORDER BY p.revenue DESC) AS rnk
    FROM per_state p CROSS JOIN grand_total g
)
SELECT rnk, customer_state, orders_cnt, revenue, avg_order, share_pct
FROM ranked
WHERE rnk <= 10
ORDER BY rnk;

-- ============================================================
-- 4. Иерархия lab.geo_tree: BR -> штат -> город (до 20 городов с наибольшим числом клиентов)
-- ============================================================
CREATE TABLE lab.geo_tree (
    node_id   text PRIMARY KEY,
    parent_id text REFERENCES lab.geo_tree(node_id),
    node_type text NOT NULL CHECK (node_type IN ('country','state','city')),
    node_name text NOT NULL
);

INSERT INTO lab.geo_tree VALUES ('BR', NULL, 'country', 'Brazil');

INSERT INTO lab.geo_tree(node_id, parent_id, node_type, node_name)
SELECT 'ST:' || customer_state, 'BR', 'state', customer_state
FROM olist.customers
GROUP BY customer_state;

-- Города: ROW_NUMBER() по убыванию числа клиентов внутри штата, берём первые 20.
-- Идентификатор города включает штат, т.к. одно название города может встречаться в разных штатах.
INSERT INTO lab.geo_tree(node_id, parent_id, node_type, node_name)
SELECT 'CT:' || customer_state || ':' || customer_city, 'ST:' || customer_state, 'city', customer_city
FROM (SELECT customer_state, customer_city,
             row_number() OVER (PARTITION BY customer_state ORDER BY count(*) DESC, customer_city) AS rn
      FROM olist.customers
      GROUP BY customer_state, customer_city) t
WHERE rn <= 20;

SELECT node_type, count(*) AS nodes_cnt FROM lab.geo_tree GROUP BY node_type ORDER BY node_type;

-- ============================================================
-- 5. Рекурсивный запрос вниз: всё поддерево штата RJ (вариант 2)
--    depth, node_id, path, node_name
-- ============================================================
WITH RECURSIVE subtree AS (
    -- базовая часть: стартовый узел (штат RJ), глубина 0
    SELECT 0 AS depth, node_id, node_name, node_name::text AS path
    FROM lab.geo_tree
    WHERE node_id = 'ST:RJ'
    UNION ALL
    -- рекурсивная часть: дети уже найденных узлов, глубина +1, путь дополняется
    SELECT st.depth + 1, t.node_id, t.node_name, st.path || ' > ' || t.node_name
    FROM subtree st
    JOIN lab.geo_tree t ON t.parent_id = st.node_id
)
SELECT depth, node_id, path, node_name
FROM subtree
ORDER BY path
LIMIT 25;

-- ============================================================
-- 6. Обратный рекурсивный запрос: цепочка предков выбранного города до BR
--    Выбран город штата RJ с наибольшим числом клиентов.
-- ============================================================
WITH RECURSIVE start_node AS (
    SELECT 'CT:' || customer_state || ':' || customer_city AS node_id
    FROM olist.customers
    WHERE customer_state = 'RJ'
    GROUP BY customer_state, customer_city
    ORDER BY count(*) DESC, customer_city
    LIMIT 1
),
ancestors AS (
    -- базовая часть: сам город
    SELECT 0 AS step, t.node_id, t.parent_id, t.node_type, t.node_name
    FROM lab.geo_tree t JOIN start_node s ON s.node_id = t.node_id
    UNION ALL
    -- рекурсивная часть: родитель текущего узла; заканчивается на BR (parent_id IS NULL)
    SELECT a.step + 1, t.node_id, t.parent_id, t.node_type, t.node_name
    FROM ancestors a
    JOIN lab.geo_tree t ON t.node_id = a.parent_id
)
SELECT step, node_id, node_type, node_name
FROM ancestors
ORDER BY step;

-- ============================================================
-- 7. Количество потомков каждого state-узла (рекурсивно) и контроль простым подсчётом детей
-- ============================================================
WITH RECURSIVE sub AS (
    SELECT node_id AS root_id, node_id FROM lab.geo_tree WHERE node_type = 'state'
    UNION ALL
    SELECT s.root_id, t.node_id
    FROM sub s JOIN lab.geo_tree t ON t.parent_id = s.node_id
),
desc_cnt AS (
    SELECT root_id, count(*) - 1 AS descendants     -- -1: сам корень не считаем потомком
    FROM sub GROUP BY root_id
)
SELECT d.root_id AS state_node, d.descendants,
       (SELECT count(*) FROM lab.geo_tree c WHERE c.parent_id = d.root_id) AS direct_children,
       d.descendants = (SELECT count(*) FROM lab.geo_tree c WHERE c.parent_id = d.root_id) AS same_for_3_levels
FROM desc_cnt d
ORDER BY d.descendants DESC, d.root_id
LIMIT 10;

-- ============================================================
-- 8*. Цикл в иерархии и защита рекурсии
--     Делаем копию таблицы и замыкаем BR на город RJ: BR -> город -> штат -> BR -> ...
-- ============================================================
CREATE TABLE lab.geo_tree_cyc AS TABLE lab.geo_tree;
ALTER TABLE lab.geo_tree_cyc ADD PRIMARY KEY (node_id);   -- FK в копию не переносим, чтобы можно было замкнуть цикл

UPDATE lab.geo_tree_cyc
SET parent_id = (SELECT node_id FROM lab.geo_tree_cyc WHERE node_type = 'city' AND parent_id = 'ST:RJ' ORDER BY node_id LIMIT 1)
WHERE node_id = 'BR';

-- 8.1 Без защиты рекурсия не завершилась бы (ни одна ветка не «кончается»). Чтобы показать эффект,
--     искусственно ограничиваем глубину: узел BR встречается много раз.
WITH RECURSIVE walk AS (
    SELECT 0 AS depth, node_id FROM lab.geo_tree_cyc WHERE node_id = 'BR'
    UNION ALL
    SELECT w.depth + 1, t.node_id
    FROM walk w JOIN lab.geo_tree_cyc t ON t.parent_id = w.node_id
    WHERE w.depth < 12                                       -- аварийный предел глубины
)
SELECT count(*) AS rows_without_protection,
       count(*) FILTER (WHERE node_id = 'BR') AS visits_of_BR
FROM walk;

-- 8.2 Защита №1: накапливаем массив посещённых узлов и не заходим в узел повторно
WITH RECURSIVE walk AS (
    SELECT 0 AS depth, node_id, ARRAY[node_id] AS visited
    FROM lab.geo_tree_cyc WHERE node_id = 'BR'
    UNION ALL
    SELECT w.depth + 1, t.node_id, w.visited || t.node_id
    FROM walk w JOIN lab.geo_tree_cyc t ON t.parent_id = w.node_id
    WHERE NOT t.node_id = ANY (w.visited)
)
SELECT count(*) AS rows_protected, max(depth) AS max_depth FROM walk;

-- 8.3 Защита №2: встроенное предложение CYCLE (PostgreSQL 14+) помечает строку, замкнувшую цикл
WITH RECURSIVE walk AS (
    SELECT 0 AS depth, node_id FROM lab.geo_tree_cyc WHERE node_id = 'BR'
    UNION ALL
    SELECT w.depth + 1, t.node_id
    FROM walk w JOIN lab.geo_tree_cyc t ON t.parent_id = w.node_id
) CYCLE node_id SET is_cycle USING cycle_path
SELECT count(*) AS rows_total,
       count(*) FILTER (WHERE is_cycle) AS cycle_rows,
       max(depth) AS max_depth
FROM walk;

-- Уборка копии с циклом (основная geo_tree и представления остаются для проверки)
DROP TABLE lab.geo_tree_cyc;
