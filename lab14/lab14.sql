-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Практическая работа № 14. EXPLAIN ANALYZE и оптимизация запросов
-- Вариант 2: «Коррелированная агрегация» — выручка каждого продавца считается отдельным коррелированным
-- подзапросом; заменить общей агрегацией и JOIN.
-- Запуск: psql -U postgres -h localhost -d olist -f lab14.sql
-- ВНИМАНИЕ: исходная («неудачная») форма выполняется долго (для каждого продавца — отдельный проход по order_items),
--           на всём наборе Olist это может занять десятки секунд. Данные не изменяются (только SELECT, временные таблицы и один тестовый индекс).

\pset footer off

-- Вспомогательная функция: разбор EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) в компактную строку:
-- время, буферы и «ключевой» узел — лист плана с наибольшим суммарным временем (время на цикл x число циклов)
CREATE OR REPLACE FUNCTION lab.l14_plan(q text)
RETURNS TABLE (exec_ms numeric, shared_buffers bigint, key_node text, est_rows_per_loop numeric,
               actual_rows_per_loop numeric, loops bigint, rows_touched bigint)
LANGUAGE plpgsql AS $$
DECLARE j jsonb; n jsonb;
BEGIN
    EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || q INTO j;
    exec_ms := (j -> 0 ->> 'Execution Time')::numeric;
    shared_buffers := coalesce((j -> 0 -> 'Plan' ->> 'Shared Hit Blocks')::bigint, 0)
                    + coalesce((j -> 0 -> 'Plan' ->> 'Shared Read Blocks')::bigint, 0);
    SELECT x INTO n
    FROM jsonb_path_query(j, 'strict $.** ? (@.type() == "object" && exists(@."Node Type") && !exists(@."Plans"))') x
    ORDER BY (x ->> 'Actual Total Time')::numeric * (x ->> 'Actual Loops')::numeric DESC
    LIMIT 1;
    key_node := (n ->> 'Node Type') || coalesce(' on ' || (n ->> 'Relation Name'), '');
    est_rows_per_loop    := (n ->> 'Plan Rows')::numeric;
    actual_rows_per_loop := (n ->> 'Actual Rows')::numeric;
    loops                := (n ->> 'Actual Loops')::bigint;
    rows_touched         := (((n ->> 'Actual Rows')::numeric + coalesce((n ->> 'Rows Removed by Filter')::numeric, 0))
                              * (n ->> 'Actual Loops')::numeric)::bigint;
    RETURN NEXT;
END $$;

-- Для чистоты эксперимента: на order_items нет вторичных индексов (удалены в работе № 13); PK-индекс не мешает
ANALYZE olist.order_items;
ANALYZE olist.sellers;

CREATE TEMP TABLE l14_summary (stage text, exec_ms numeric, shared_buffers bigint, key_node text,
                               est_rows_per_loop numeric, actual_rows_per_loop numeric, loops bigint, rows_touched bigint);

-- ============================================================
-- 1. Исходная «неудачная» форма: коррелированный подзапрос на каждого продавца
--    Для каждой строки sellers подзапрос заново сканирует order_items (вложенный цикл, сложность O(S * N)).
--    Продавцы без позиций получают revenue = NULL.
-- ============================================================
\echo ======== 2. Исходный запрос: EXPLAIN (ANALYZE, BUFFERS) ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.seller_id,
       s.seller_state,
       (SELECT sum(oi.price)
        FROM olist.order_items oi
        WHERE oi.seller_id = s.seller_id) AS revenue
FROM olist.sellers s;
-- Как читать план: самый дорогой участок — Seq Scan on order_items внутри SubPlan; у него loops = число продавцов,
-- т.е. таблица order_items читается столько раз, сколько продавцов. У узла Seq Scan estimated rows (rows= в cost)
-- — на один цикл, actual rows — тоже на один цикл (среднее); итого строк просмотрено ≈ rows_touched в сводке.

INSERT INTO l14_summary
SELECT '1 original (correlated subquery)', p.*
FROM lab.l14_plan($q$
    SELECT s.seller_id, s.seller_state,
           (SELECT sum(oi.price) FROM olist.order_items oi WHERE oi.seller_id = s.seller_id) AS revenue
    FROM olist.sellers s$q$) p;

-- Результат исходного запроса запоминаем во временную таблицу (для проверки эквивалентности)
CREATE TEMP TABLE l14_orig AS
SELECT s.seller_id,
       s.seller_state,
       (SELECT sum(oi.price) FROM olist.order_items oi WHERE oi.seller_id = s.seller_id) AS revenue
FROM olist.sellers s;

-- ============================================================
-- 2. Оптимизированная форма: предварительная агрегация (γ по seller_id за ОДИН проход) + LEFT JOIN
--    LEFT JOIN сохраняет продавцов без позиций (revenue = NULL, как у исходного запроса).
-- ============================================================
\echo ======== 6. Оптимизированный запрос: EXPLAIN (ANALYZE, BUFFERS) ========
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.seller_id, s.seller_state, r.revenue
FROM olist.sellers s
LEFT JOIN (SELECT seller_id, sum(price) AS revenue
           FROM olist.order_items
           GROUP BY seller_id) r ON r.seller_id = s.seller_id;

INSERT INTO l14_summary
SELECT '2 rewritten (pre-aggregate + LEFT JOIN)', p.*
FROM lab.l14_plan($q$
    SELECT s.seller_id, s.seller_state, r.revenue
    FROM olist.sellers s
    LEFT JOIN (SELECT seller_id, sum(price) AS revenue FROM olist.order_items GROUP BY seller_id) r
           ON r.seller_id = s.seller_id$q$) p;

CREATE TEMP TABLE l14_new AS
SELECT s.seller_id, s.seller_state, r.revenue
FROM olist.sellers s
LEFT JOIN (SELECT seller_id, sum(price) AS revenue FROM olist.order_items GROUP BY seller_id) r
       ON r.seller_id = s.seller_id;

-- ============================================================
-- 3. Доказательство равенства результатов: EXCEPT в обе стороны (обе разности должны быть 0)
--    Заодно сравниваем число строк и число продавцов с revenue IS NULL.
-- ============================================================
SELECT 'orig EXCEPT new' AS check_name, count(*) AS diff_rows FROM (SELECT * FROM l14_orig EXCEPT SELECT * FROM l14_new) t
UNION ALL
SELECT 'new EXCEPT orig', count(*) FROM (SELECT * FROM l14_new EXCEPT SELECT * FROM l14_orig) t
UNION ALL
SELECT 'rows in orig', count(*) FROM l14_orig
UNION ALL
SELECT 'rows in new', count(*) FROM l14_new
UNION ALL
SELECT 'sellers with NULL revenue (orig)', count(*) FROM l14_orig WHERE revenue IS NULL
UNION ALL
SELECT 'sellers with NULL revenue (new)', count(*) FROM l14_new WHERE revenue IS NULL;

-- ============================================================
-- 4. (необязательно) Один обоснованный индекс: (seller_id) INCLUDE (price).
--    Он ускоряет и исходный запрос (каждый подзапрос — короткое чтение индекса), но подход с предварительной
--    агрегацией всё равно читает данные один раз и индекса не требует.
-- ============================================================
CREATE INDEX idx_l14_seller_price ON olist.order_items (seller_id) INCLUDE (price);
ANALYZE olist.order_items;

INSERT INTO l14_summary
SELECT '3 original + index (seller_id) INCLUDE (price)', p.*
FROM lab.l14_plan($q$
    SELECT s.seller_id, s.seller_state,
           (SELECT sum(oi.price) FROM olist.order_items oi WHERE oi.seller_id = s.seller_id) AS revenue
    FROM olist.sellers s$q$) p;

INSERT INTO l14_summary
SELECT '4 rewritten + same index', p.*
FROM lab.l14_plan($q$
    SELECT s.seller_id, s.seller_state, r.revenue
    FROM olist.sellers s
    LEFT JOIN (SELECT seller_id, sum(price) AS revenue FROM olist.order_items GROUP BY seller_id) r
           ON r.seller_id = s.seller_id$q$) p;

-- CREATE INDEX idx_l14_seller_price ON olist.order_items (seller_id) INCLUDE (price);   -- для воспроизведения
DROP INDEX IF EXISTS olist.idx_l14_seller_price;

-- ============================================================
-- 5. Сводка для сравнения (время, буферы, ключевой узел, оценки и фактические строки, просмотренные строки)
-- ============================================================
\echo ======== Сводка ========
SELECT stage, exec_ms, shared_buffers, key_node,
       est_rows_per_loop AS est_rows, actual_rows_per_loop AS actual_rows, loops, rows_touched
FROM l14_summary ORDER BY stage;

DROP FUNCTION IF EXISTS lab.l14_plan(text);

-- ============================================================
-- ВЫВОДЫ (числа — в сводке выше; здесь — что именно изменилось и почему)
-- ============================================================
-- 1. Самый дорогой участок исходного плана: Seq Scan on order_items внутри SubPlan с loops = числу продавцов.
--    Таблица order_items читается заново для каждого продавца; число просмотренных строк (rows_touched) ≈ S * N,
--    т.е. во много раз больше размера самой таблицы. Оценка планировщика на один цикл (est_rows) близка к факту
--    (actual_rows) — значит, дело не в ошибке статистики, а в самой форме запроса: оптимизатор не умеет
--    раскручивать такой коррелированный скалярный подзапрос в соединение и вынужден выполнять вложенный цикл.
-- 2. Реляционная алгебра: исходный запрос — зависимое соединение (apply): для каждого кортежа s из sellers
--    вычисляется γ_sum(price)(σ_{seller_id = s.seller_id}(order_items)). Переписанный запрос использует идею
--    ПРЕДВАРИТЕЛЬНОЙ АГРЕГАЦИИ: γ_{seller_id; sum(price)}(order_items) вычисляется один раз (один проход по таблице,
--    промежуточное отношение — по одной строке на продавца), после чего выполняется левое внешнее соединение
--    sellers ⟕ γ(...). Левое соединение нужно, чтобы продавцы без позиций остались в результате (revenue = NULL),
--    как и в исходной форме. Асимптотика падает с O(S * N) до O(S + N).
-- 3. Что именно улучшилось: число прочитанных страниц (shared buffers) и число просмотренных строк уменьшились с
--    порядка S * N до порядка N; поэтому время выполнения упало не «просто так», а за счёт того, что
--    повторное чтение одних и тех же данных заменено единственным проходом и хеш-соединением.
-- 4. Индекс (seller_id) INCLUDE (price) тоже ускоряет исходную форму (каждый подзапрос становится коротким
--    чтением индекса), но это лечит последствия, а не причину: переписанный запрос не зависит от индекса и
--    не удорожает вставки в order_items. Корректность подтверждена EXCEPT в обе стороны (разности пусты).
--
-- КОНТРОЛЬНЫЕ ВОПРОСЫ
-- 1. Почему уменьшение промежуточного отношения может ускорить JOIN?
--    Стоимость соединения зависит от размеров входов: чем меньше строк подаётся на вход соединения, тем меньше хеш-таблица /
--    меньше итераций вложенного цикла / меньше сортировка. Выбор и агрегация до соединения сокращают вход.
-- 2. Что означает большое расхождение estimated rows и actual rows?
--    Статистика устарела или не описывает данные (корреляция столбцов, неравномерность значений): планировщик ошибся в
--    оценке селективности и мог выбрать неудачный алгоритм соединения или порядок соединений. Лечение: ANALYZE,
--    расширенная статистика, переписывание запроса.
-- 3. Почему оптимизированный запрос необходимо проверять на эквивалентность результата?
--    Переписывание должно сохранять множество строк и значения: легко потерять строки (внутреннее соединение вместо
--    внешнего), размножить их (соединение по неуникальному ключу) или изменить трактовку NULL. Проверка EXCEPT в обе
--    стороны (и сравнение числа строк) выявляет такие потери.
-- ============================================================
