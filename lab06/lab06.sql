-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Лабораторная работа № 6. Подзапросы и логика предикатов
-- Задача варианта 2: категории, средняя цена позиции в которых выше средней цены по всем позициям.
-- Запуск: psql -U postgres -h localhost -d olist -f lab06.sql
-- Только чтение схемы olist; вспомогательные представления создаются в схеме lab.

-- ============================================================
-- Общая средняя цена позиции (скалярный подзапрос будет использоваться ниже)
-- ============================================================
SELECT round(avg(price), 2) AS avg_price_all_items,
       count(*)             AS items_cnt
FROM olist.order_items;

-- ============================================================
-- 1-2. Основное решение.
-- (а) Скалярный подзапрос: (SELECT avg(price) FROM olist.order_items) — возвращает ровно одну
--     строку и одно значение, поэтому его можно сравнивать с числом.
-- (б) Коррелированный EXISTS: для каждой категории c внешнего запроса вложенный запрос
--     пересчитывает среднюю цену именно её позиций и проверяет условие в HAVING.
-- Категории с NULL-названием не рассматриваются.
-- ============================================================
CREATE OR REPLACE VIEW lab.l06_main AS
SELECT c.category
FROM (SELECT DISTINCT product_category_name AS category
      FROM olist.products
      WHERE product_category_name IS NOT NULL) c
WHERE EXISTS (
        SELECT 1
        FROM olist.order_items oi
        JOIN olist.products p ON p.product_id = oi.product_id
        WHERE p.product_category_name = c.category          -- корреляция с внешней строкой
        HAVING avg(oi.price) > (SELECT avg(price) FROM olist.order_items));   -- скалярный подзапрос

SELECT count(*) AS categories_above_average FROM lab.l06_main;

-- Те же категории вместе со средней ценой (коррелированный скалярный подзапрос в SELECT)
SELECT c.category,
       (SELECT round(avg(oi.price), 2)
        FROM olist.order_items oi
        JOIN olist.products p ON p.product_id = oi.product_id
        WHERE p.product_category_name = c.category) AS avg_price
FROM lab.l06_main c
ORDER BY avg_price DESC, c.category
LIMIT 15;

-- ============================================================
-- 3. Альтернативная реализация: CTE с предварительной агрегацией + JOIN.
-- Средняя цена считается один раз на категорию и один раз глобально, без коррелированных
-- подзапросов.
-- ============================================================
CREATE OR REPLACE VIEW lab.l06_alt AS
WITH cat_avg AS (
       SELECT p.product_category_name AS category,
              avg(oi.price)           AS avg_price
       FROM olist.order_items oi
       JOIN olist.products p ON p.product_id = oi.product_id
       WHERE p.product_category_name IS NOT NULL
       GROUP BY p.product_category_name),
     g AS (SELECT avg(price) AS avg_price FROM olist.order_items)
SELECT ca.category
FROM cat_avg ca
JOIN g ON ca.avg_price > g.avg_price;

SELECT count(*) AS alt_categories_above_average FROM lab.l06_alt;

-- ============================================================
-- 4. Сравнение результатов в обе стороны: оба значения должны быть 0
-- ============================================================
SELECT 'main - alt' AS check_name, count(*) AS must_be_zero
FROM (SELECT category FROM lab.l06_main EXCEPT SELECT category FROM lab.l06_alt) t
UNION ALL
SELECT 'alt - main', count(*)
FROM (SELECT category FROM lab.l06_alt EXCEPT SELECT category FROM lab.l06_main) t;

-- ============================================================
-- 5. Демонстрация ANY и ALL.
-- ALL: категории дороже ВСЕХ пяти самых дешёвых категорий (по средней цене).
-- ANY: категории, чья средняя цена равна ANY из значений подзапроса —
--      здесь максимальной средней цене (самая дорогая категория).
-- Замечание про NULL: сравнение со списком, содержащим NULL, при ALL даёт UNKNOWN,
-- поэтому в подзапросах выше фильтруется NULL-категория.
-- ============================================================
WITH cat_avg AS (
       SELECT p.product_category_name AS category,
              avg(oi.price)           AS avg_price
       FROM olist.order_items oi
       JOIN olist.products p ON p.product_id = oi.product_id
       WHERE p.product_category_name IS NOT NULL
       GROUP BY p.product_category_name)
SELECT 'ALL: above the 5 cheapest' AS demo, count(*) AS cnt
FROM cat_avg
WHERE avg_price > ALL (SELECT avg_price FROM cat_avg ORDER BY avg_price LIMIT 5)
UNION ALL
SELECT 'ANY: equals the maximum', count(*)
FROM cat_avg
WHERE avg_price = ANY (SELECT max(avg_price) FROM cat_avg);

-- ============================================================
-- Ответы на контрольные вопросы
-- 1. Независимый подзапрос не использует столбцы внешнего запроса и вычисляется один раз.
--    Коррелированный ссылается на текущую строку внешнего запроса и логически выполняется
--    для каждой строки отдельно (оптимизатор PostgreSQL может перестроить план, например
--    превратить EXISTS в полусоединение).
-- 2. EXISTS удобнее IN, когда нужно только проверить наличие связанных строк, когда условие
--    сложное или составное и когда в подзапросе возможны NULL: NOT IN при наличии NULL
--    становится UNKNOWN для всех строк, а NOT EXISTS ведёт себя предсказуемо.
-- 3. Скалярный подзапрос подставляется в выражение как одно значение. Если он вернёт больше
--    одной строки, сравнение не определено, и PostgreSQL выдаёт ошибку «more than one row
--    returned by a subquery used as an expression».
-- ============================================================
