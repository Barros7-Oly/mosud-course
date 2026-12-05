-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2 (штат X = MG, штат Y = PR)
-- Лабораторная работа № 2. Множества и мультимножества в SQL
-- Запуск: psql -U postgres -h localhost -d olist -f lab02.sql
-- Работа только читает схему olist; вспомогательные представления создаются в схеме lab.

-- ============================================================
-- 0. Множества A и B
-- A — product_id товаров из доставленных заказов клиентов штата MG
-- B — product_id товаров из доставленных заказов клиентов штата PR
-- Представления намеренно БЕЗ DISTINCT: это мультимножества (один товар
-- покупали много раз), как и результат обычного SELECT.
-- ============================================================
CREATE OR REPLACE VIEW lab.l02_a AS
SELECT oi.product_id
FROM olist.order_items oi
JOIN olist.orders    o ON o.order_id    = oi.order_id
JOIN olist.customers c ON c.customer_id = o.customer_id
WHERE o.order_status = 'delivered'
  AND c.customer_state = 'MG';

CREATE OR REPLACE VIEW lab.l02_b AS
SELECT oi.product_id
FROM olist.order_items oi
JOIN olist.orders    o ON o.order_id    = oi.order_id
JOIN olist.customers c ON c.customer_id = o.customer_id
WHERE o.order_status = 'delivered'
  AND c.customer_state = 'PR';

-- ============================================================
-- 1. Мощности A и B: count(*) — строки (мультимножество),
--    count(DISTINCT product_id) — различные элементы (множество)
-- ============================================================
SELECT 'A (MG)' AS query,
       count(*) AS rows_total,
       count(DISTINCT product_id) AS rows_distinct
FROM lab.l02_a
UNION ALL
SELECT 'B (PR)', count(*), count(DISTINCT product_id)
FROM lab.l02_b;

-- ============================================================
-- 2. Объединение A ∪ B: UNION (без дубликатов) и UNION ALL (с дубликатами)
-- UNION ALL просто склеивает строки: |A| + |B| (с повторами).
-- UNION дополнительно удаляет дубликаты, поэтому строк меньше:
-- равно числу различных product_id в объединении.
-- ============================================================
SELECT 'A UNION B' AS operation, count(*) AS cnt
FROM (SELECT product_id FROM lab.l02_a
      UNION
      SELECT product_id FROM lab.l02_b) t
UNION ALL
SELECT 'A UNION ALL B', count(*)
FROM (SELECT product_id FROM lab.l02_a
      UNION ALL
      SELECT product_id FROM lab.l02_b) t;

-- ============================================================
-- 3. Пересечение A ∩ B (INTERSECT возвращает множество)
-- ============================================================
SELECT 'A INTERSECT B' AS operation, count(*) AS cnt
FROM (SELECT product_id FROM lab.l02_a
      INTERSECT
      SELECT product_id FROM lab.l02_b) t;

-- ============================================================
-- 4. Разности A − B и B − A (EXCEPT возвращает множество)
-- ============================================================
SELECT 'A EXCEPT B' AS operation, count(*) AS cnt
FROM (SELECT product_id FROM lab.l02_a
      EXCEPT
      SELECT product_id FROM lab.l02_b) t
UNION ALL
SELECT 'B EXCEPT A', count(*)
FROM (SELECT product_id FROM lab.l02_b
      EXCEPT
      SELECT product_id FROM lab.l02_a) t;

-- ============================================================
-- 5. Коммутативность объединения и пересечения.
-- Если A ∪ B = B ∪ A, то разности в обе стороны пусты (результат 0).
-- ============================================================
SELECT 'union: (A∪B) − (B∪A)' AS check_name, count(*) AS must_be_zero
FROM ((SELECT product_id FROM lab.l02_a UNION SELECT product_id FROM lab.l02_b)
      EXCEPT
      (SELECT product_id FROM lab.l02_b UNION SELECT product_id FROM lab.l02_a)) t
UNION ALL
SELECT 'union: (B∪A) − (A∪B)', count(*)
FROM ((SELECT product_id FROM lab.l02_b UNION SELECT product_id FROM lab.l02_a)
      EXCEPT
      (SELECT product_id FROM lab.l02_a UNION SELECT product_id FROM lab.l02_b)) t
UNION ALL
SELECT 'intersect: (A∩B) − (B∩A)', count(*)
FROM ((SELECT product_id FROM lab.l02_a INTERSECT SELECT product_id FROM lab.l02_b)
      EXCEPT
      (SELECT product_id FROM lab.l02_b INTERSECT SELECT product_id FROM lab.l02_a)) t
UNION ALL
SELECT 'intersect: (B∩A) − (A∩B)', count(*)
FROM ((SELECT product_id FROM lab.l02_b INTERSECT SELECT product_id FROM lab.l02_a)
      EXCEPT
      (SELECT product_id FROM lab.l02_a INTERSECT SELECT product_id FROM lab.l02_b)) t;

-- ============================================================
-- 6. Разность некоммутативна: A − B ≠ B − A.
-- Элементы из (A − B), которых нет в (B − A), и наоборот. Если оба
-- результата > 0, то множества A − B и B − A различны.
-- ============================================================
SELECT '(A−B) − (B−A)' AS check_name, count(*) AS cnt
FROM ((SELECT product_id FROM lab.l02_a EXCEPT SELECT product_id FROM lab.l02_b)
      EXCEPT
      (SELECT product_id FROM lab.l02_b EXCEPT SELECT product_id FROM lab.l02_a)) t
UNION ALL
SELECT '(B−A) − (A−B)', count(*)
FROM ((SELECT product_id FROM lab.l02_b EXCEPT SELECT product_id FROM lab.l02_a)
      EXCEPT
      (SELECT product_id FROM lab.l02_a EXCEPT SELECT product_id FROM lab.l02_b)) t;

-- ============================================================
-- 7. Пересечение без INTERSECT — через EXISTS.
-- DISTINCT нужен, чтобы получить множество, как у INTERSECT.
-- ============================================================
SELECT 'A ∩ B через EXISTS' AS operation, count(*) AS cnt
FROM (SELECT DISTINCT a.product_id
      FROM lab.l02_a a
      WHERE EXISTS (SELECT 1 FROM lab.l02_b b WHERE b.product_id = a.product_id)) t;

-- Проверка эквивалентности с INTERSECT (симметрическая разность должна быть пуста)
SELECT 'EXISTS vs INTERSECT: различий' AS check_name, count(*) AS must_be_zero
FROM (
  (SELECT DISTINCT a.product_id
   FROM lab.l02_a a
   WHERE EXISTS (SELECT 1 FROM lab.l02_b b WHERE b.product_id = a.product_id)
   EXCEPT
   SELECT product_id FROM lab.l02_a INTERSECT SELECT product_id FROM lab.l02_b)
  UNION ALL
  (SELECT product_id FROM lab.l02_a INTERSECT SELECT product_id FROM lab.l02_b
   EXCEPT
   SELECT DISTINCT a.product_id
   FROM lab.l02_a a
   WHERE EXISTS (SELECT 1 FROM lab.l02_b b WHERE b.product_id = a.product_id))
) t;

-- ============================================================
-- 8. Появление дубликатов: убираем DISTINCT / UNION.
-- UNION ALL сохраняет повторы — смотрим товары, встречающиеся > 1 раза.
-- ============================================================
SELECT product_id, count(*) AS times
FROM (SELECT product_id FROM lab.l02_a
      UNION ALL
      SELECT product_id FROM lab.l02_b) t
GROUP BY product_id
HAVING count(*) > 1
ORDER BY times DESC, product_id
LIMIT 10;

-- Для сравнения: тот же запрос с UNION — каждый product_id ровно один раз.
SELECT product_id, count(*) AS times
FROM (SELECT product_id FROM lab.l02_a
      UNION
      SELECT product_id FROM lab.l02_b) t
GROUP BY product_id
HAVING count(*) > 1;   -- 0 строк: дубликатов нет

-- Варианты ALL (мультимножества): INTERSECT ALL берёт минимум кратностей,
-- EXCEPT ALL вычитает кратности.
SELECT 'A INTERSECT ALL B' AS operation, count(*) AS cnt
FROM (SELECT product_id FROM lab.l02_a
      INTERSECT ALL
      SELECT product_id FROM lab.l02_b) t
UNION ALL
SELECT 'A EXCEPT ALL B', count(*)
FROM (SELECT product_id FROM lab.l02_a
      EXCEPT ALL
      SELECT product_id FROM lab.l02_b) t;

-- ============================================================
-- 9. Какие операции возвращают множество, а какие — мультимножество
-- Всегда множество (дубликаты удаляются): UNION, INTERSECT, EXCEPT,
--   SELECT DISTINCT.
-- Могут вернуть мультимножество (дубликаты сохраняются): UNION ALL,
--   INTERSECT ALL, EXCEPT ALL и обычный SELECT без DISTINCT
--   (в том числе запросы A и B).
-- Порядок строк результата без ORDER BY не определён и не является
-- свойством отношения.
-- ============================================================

-- Сводная таблица мощностей для README.md
SELECT
  (SELECT count(DISTINCT product_id) FROM lab.l02_a) AS card_a,
  (SELECT count(DISTINCT product_id) FROM lab.l02_b) AS card_b,
  (SELECT count(*) FROM (SELECT product_id FROM lab.l02_a UNION SELECT product_id FROM lab.l02_b) t) AS card_union,
  (SELECT count(*) FROM (SELECT product_id FROM lab.l02_a INTERSECT SELECT product_id FROM lab.l02_b) t) AS card_intersect,
  (SELECT count(*) FROM (SELECT product_id FROM lab.l02_a EXCEPT SELECT product_id FROM lab.l02_b) t) AS card_a_minus_b,
  (SELECT count(*) FROM (SELECT product_id FROM lab.l02_b EXCEPT SELECT product_id FROM lab.l02_a) t) AS card_b_minus_a,
  (SELECT count(*) FROM (SELECT product_id FROM lab.l02_a UNION ALL SELECT product_id FROM lab.l02_b) t) AS rows_union_all;
