-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2 (S = PR, SC, RS)
-- Лабораторная работа № 5. Кванторы, EXISTS и реляционное деление
-- Запуск: psql -U postgres -h localhost -d olist -f lab05.sql
-- Только чтение схемы olist; вспомогательные представления создаются в схеме lab.

-- ============================================================
-- 1. target_states — делитель (множество S) и исходное отношение «категория — штат».
-- cat_state(category, state) — пары: категория встречалась в доставленных заказах
-- покупателей этого штата (NULL-категории исключены).
-- Деление: найти категории c, для которых для КАЖДОГО штата s из S есть пара (c, s).
-- ============================================================
CREATE OR REPLACE VIEW lab.l05_cat_state AS
SELECT DISTINCT p.product_category_name AS category,
                c.customer_state        AS state
FROM olist.orders      o
JOIN olist.customers   c  ON c.customer_id = o.customer_id
JOIN olist.order_items oi ON oi.order_id   = o.order_id
JOIN olist.products    p  ON p.product_id  = oi.product_id
WHERE o.order_status = 'delivered'
  AND p.product_category_name IS NOT NULL;

-- Размеры исходных данных
SELECT count(*) AS cat_state_pairs,
       count(DISTINCT category) AS categories
FROM lab.l05_cat_state;

-- ============================================================
-- 2. Реализация 1: двойной NOT EXISTS.
-- «Для всех s из S существует пара (c, s)» =
-- «не существует s из S, для которого не существует пары (c, s)».
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS')),
     cats AS (SELECT DISTINCT category FROM lab.l05_cat_state)
SELECT c.category
FROM cats c
WHERE NOT EXISTS (
        SELECT 1
        FROM target_states t
        WHERE NOT EXISTS (
                SELECT 1
                FROM lab.l05_cat_state cs
                WHERE cs.category = c.category
                  AND cs.state    = t.state))
ORDER BY c.category;

-- ============================================================
-- 3. Реализация 2: GROUP BY / HAVING COUNT(DISTINCT state).
-- Число различных штатов из S у категории должно равняться мощности S.
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS'))
SELECT cs.category
FROM lab.l05_cat_state cs
JOIN target_states t ON t.state = cs.state
GROUP BY cs.category
HAVING count(DISTINCT cs.state) = (SELECT count(*) FROM target_states)
ORDER BY cs.category;

-- ============================================================
-- 4. Реализация 3: через EXCEPT (классическая формула деления)
-- π_cat(R) − π_cat( (π_cat(R) × S) − R )
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS')),
     cats AS (SELECT DISTINCT category FROM lab.l05_cat_state)
SELECT category FROM cats
EXCEPT
SELECT category
FROM ( SELECT c.category, t.state FROM cats c CROSS JOIN target_states t
       EXCEPT
       SELECT category, state FROM lab.l05_cat_state ) missing
ORDER BY category;

-- ============================================================
-- 5. Эквивалентность трёх реализаций: сравнение EXCEPT в обе стороны.
-- Все значения must_be_zero должны быть 0.
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS')),
     cats AS (SELECT DISTINCT category FROM lab.l05_cat_state),
     m1 AS (
       SELECT c.category FROM cats c
       WHERE NOT EXISTS (SELECT 1 FROM target_states t
                         WHERE NOT EXISTS (SELECT 1 FROM lab.l05_cat_state cs
                                           WHERE cs.category = c.category AND cs.state = t.state))),
     m2 AS (
       SELECT cs.category FROM lab.l05_cat_state cs
       JOIN target_states t ON t.state = cs.state
       GROUP BY cs.category
       HAVING count(DISTINCT cs.state) = (SELECT count(*) FROM target_states)),
     m3 AS (
       SELECT category FROM cats
       EXCEPT
       SELECT category FROM (SELECT c.category, t.state FROM cats c CROSS JOIN target_states t
                             EXCEPT
                             SELECT category, state FROM lab.l05_cat_state) x)
SELECT 'm1', (SELECT count(*) FROM m1) AS cnt, NULL::bigint AS must_be_zero
UNION ALL SELECT 'm2', (SELECT count(*) FROM m2), NULL
UNION ALL SELECT 'm3', (SELECT count(*) FROM m3), NULL
UNION ALL SELECT 'm1 - m2', NULL, (SELECT count(*) FROM (SELECT * FROM m1 EXCEPT SELECT * FROM m2) t)
UNION ALL SELECT 'm2 - m1', NULL, (SELECT count(*) FROM (SELECT * FROM m2 EXCEPT SELECT * FROM m1) t)
UNION ALL SELECT 'm1 - m3', NULL, (SELECT count(*) FROM (SELECT * FROM m1 EXCEPT SELECT * FROM m3) t)
UNION ALL SELECT 'm3 - m1', NULL, (SELECT count(*) FROM (SELECT * FROM m3 EXCEPT SELECT * FROM m1) t)
UNION ALL SELECT 'm2 - m3', NULL, (SELECT count(*) FROM (SELECT * FROM m2 EXCEPT SELECT * FROM m3) t)
UNION ALL SELECT 'm3 - m2', NULL, (SELECT count(*) FROM (SELECT * FROM m3 EXCEPT SELECT * FROM m2) t);

-- ============================================================
-- 6. Диагностическая таблица для одной найденной категории:
-- категория -> штат -> число доставленных заказов.
-- Берётся первая по алфавиту категория из результата деления.
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS')),
     cats AS (SELECT DISTINCT category FROM lab.l05_cat_state),
     found AS (
       SELECT c.category FROM cats c
       WHERE NOT EXISTS (SELECT 1 FROM target_states t
                         WHERE NOT EXISTS (SELECT 1 FROM lab.l05_cat_state cs
                                           WHERE cs.category = c.category AND cs.state = t.state))
       ORDER BY c.category
       LIMIT 1)
SELECT p.product_category_name AS category,
       c.customer_state        AS state,
       count(DISTINCT o.order_id) AS orders_cnt
FROM found f
JOIN olist.products    p  ON p.product_category_name = f.category
JOIN olist.order_items oi ON oi.product_id = p.product_id
JOIN olist.orders      o  ON o.order_id    = oi.order_id
JOIN olist.customers   c  ON c.customer_id = o.customer_id
WHERE o.order_status = 'delivered'
  AND c.customer_state IN (SELECT state FROM (VALUES ('PR'), ('SC'), ('RS')) v(state))
GROUP BY p.product_category_name, c.customer_state
ORDER BY c.customer_state;

-- ============================================================
-- 7. Пустой target_states. Три реализации ведут себя по-разному:
--  * двойной NOT EXISTS и EXCEPT возвращают ВСЕ категории: условие «для всех s из ∅»
--    истинно всегда (вакуумная истинность), нет ни одного s, который нарушил бы его;
--  * GROUP BY/HAVING возвращает 0 строк: JOIN с пустым делителем не оставляет строк,
--    и сравнение с count = 0 не выполняется ни для одной категории.
-- Это показывает, что семантика пустого делителя в реализациях не совпадает.
-- ============================================================
WITH target_states(state) AS (SELECT ''::text WHERE false),
     cats AS (SELECT DISTINCT category FROM lab.l05_cat_state),
     r1 AS (
       SELECT c.category FROM cats c
       WHERE NOT EXISTS (SELECT 1 FROM target_states t
                         WHERE NOT EXISTS (SELECT 1 FROM lab.l05_cat_state cs
                                           WHERE cs.category = c.category AND cs.state = t.state))),
     r2 AS (
       SELECT cs.category FROM lab.l05_cat_state cs
       JOIN target_states t ON t.state = cs.state
       GROUP BY cs.category
       HAVING count(DISTINCT cs.state) = (SELECT count(*) FROM target_states)),
     r3 AS (
       SELECT category FROM cats
       EXCEPT
       SELECT category FROM (SELECT c.category, t.state FROM cats c CROSS JOIN target_states t
                             EXCEPT
                             SELECT category, state FROM lab.l05_cat_state) x)
SELECT (SELECT count(*) FROM cats) AS all_categories,
       (SELECT count(*) FROM r1)   AS double_not_exists,
       (SELECT count(*) FROM r2)   AS group_having,
       (SELECT count(*) FROM r3)   AS except_division;

-- ============================================================
-- 8*. Дополнительно: продавцы, которые продавали (доставленные заказы) покупателям
-- каждого из трёх штатов S. Тот же шаблон двойного NOT EXISTS.
-- ============================================================
WITH target_states(state) AS (VALUES ('PR'), ('SC'), ('RS')),
     seller_state AS (
       SELECT DISTINCT oi.seller_id, c.customer_state AS state
       FROM olist.order_items oi
       JOIN olist.orders    o ON o.order_id    = oi.order_id
       JOIN olist.customers c ON c.customer_id = o.customer_id
       WHERE o.order_status = 'delivered')
SELECT count(*) AS sellers_selling_to_all_S
FROM (SELECT DISTINCT seller_id FROM seller_state) s
WHERE NOT EXISTS (
        SELECT 1 FROM target_states t
        WHERE NOT EXISTS (
                SELECT 1 FROM seller_state ss
                WHERE ss.seller_id = s.seller_id AND ss.state = t.state));

-- ============================================================
-- Ответы на контрольные вопросы
-- 1. ∀x P(x) ≡ ¬∃x ¬P(x): «для всех x выполняется P(x)» равносильно «не существует такого x,
--    для которого P(x) ложно». В SQL: NOT EXISTS (... WHERE NOT P(x)); для деления —
--    двойной NOT EXISTS.
-- 2. COUNT(DISTINCT state) считает, сколько разных штатов из S встретилось у категории.
--    Категория подходит, только если встретились ВСЕ штаты делителя, то есть это число равно
--    мощности S. Если сравнивать с чем-то другим, получим категории, покрывающие лишь часть S.
--    DISTINCT нужен, чтобы повторяющиеся строки не завышали счётчик.
-- 3. Если множество обязательных элементов пусто, универсальное условие истинно для любого
--    объекта (вакуумная истинность), поэтому двойной NOT EXISTS возвращает все категории.
--    Решение через HAVING COUNT ведёт себя иначе (0 строк), см. п. 7.
-- ============================================================
