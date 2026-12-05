-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Практическая работа № 12. Транзакции, конкурентный доступ и блокировки
-- Подготовка таблиц, безопасное атомарное резервирование и возврат исходных значений.
-- Запуск: psql -U postgres -h localhost -d olist -f lab12.sql
-- Затем эксперименты выполняются вручную в двух окнах psql по файлам session_a.sql и session_b.sql.
-- Работа ведётся только в схеме lab. Схема olist не изменяется.
--
-- Примечание: в работе № 8 (вариант 2) уже есть таблицы lab.inventory и lab.inventory_movements
-- с другой структурой, поэтому здесь используются таблицы с суффиксом _l12, чтобы не затирать результаты работы № 8.

-- ============================================================
-- 1. Таблицы (структура как в задании) — безопасно для повторного запуска
-- ============================================================
CREATE TABLE IF NOT EXISTS lab.inventory_l12 (
    product_id text PRIMARY KEY REFERENCES olist.products(product_id),
    qty        integer NOT NULL CHECK (qty >= 0),
    version    integer NOT NULL DEFAULT 0
);

-- Журнал движений для демонстрации фантомных строк (эксперимент 7)
CREATE TABLE IF NOT EXISTS lab.inventory_movements_l12 (
    movement_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id  text        NOT NULL REFERENCES lab.inventory_l12(product_id),
    delta       integer     NOT NULL CHECK (delta <> 0),
    reason      text        NOT NULL,
    created_at  timestamp   NOT NULL DEFAULT now()
);

-- 100 самых продаваемых товаров, начальный остаток 10
INSERT INTO lab.inventory_l12 (product_id, qty)
SELECT product_id, 10
FROM olist.order_items
GROUP BY product_id
ORDER BY count(*) DESC
LIMIT 100
ON CONFLICT DO NOTHING;

-- ============================================================
-- 2. Исходные значения сохраняем ДО экспериментов (для восстановления в конце)
-- ============================================================
-- (если копия уже есть, повторный запуск её не перезаписывает — иначе потеряются настоящие исходные значения)
CREATE TABLE IF NOT EXISTS lab.inventory_l12_backup AS
SELECT product_id, qty, version FROM lab.inventory_l12;

-- Два товара для опытов: P1 и P2 (первые два по продажам)
DROP TABLE IF EXISTS lab.l12_pick;
CREATE TABLE lab.l12_pick AS
SELECT 'P' || rn AS name, product_id
FROM (SELECT product_id, row_number() OVER (ORDER BY count(*) DESC, product_id) AS rn
      FROM olist.order_items GROUP BY product_id ORDER BY count(*) DESC, product_id LIMIT 2) t;

SELECT * FROM lab.l12_pick ORDER BY name;

-- Функция возврата к исходному состоянию (вызывается между экспериментами и в конце занятия)
CREATE OR REPLACE FUNCTION lab.l12_reset() RETURNS text
LANGUAGE sql AS $$
    WITH del AS (DELETE FROM lab.inventory_movements_l12 RETURNING 1),
         upd AS (UPDATE lab.inventory_l12 i SET qty = b.qty, version = b.version
                 FROM lab.inventory_l12_backup b
                 WHERE b.product_id = i.product_id AND (i.qty, i.version) IS DISTINCT FROM (b.qty, b.version)
                 RETURNING 1)
    SELECT 'reset: restored ' || (SELECT count(*) FROM upd) || ' rows, deleted '
           || (SELECT count(*) FROM del) || ' movements';
$$;

-- ============================================================
-- 3. Безопасное атомарное резервирование одной единицы
--    Одна команда: проверка qty > 0 и уменьшение выполняются атомарно, строка блокируется на время UPDATE.
--    RETURNING qty возвращает новый остаток; если строк нет — товара не осталось (или нет такого товара).
-- ============================================================
-- Запрос (подставьте идентификатор товара):
--   UPDATE lab.inventory_l12 SET qty = qty - 1, version = version + 1
--   WHERE product_id = '<id>' AND qty > 0
--   RETURNING qty;

-- Обёртка: возвращает новый остаток или NULL, если резервировать нечего
CREATE OR REPLACE FUNCTION lab.reserve_one_l12(p_product_id text) RETURNS integer
LANGUAGE sql AS $$
    UPDATE lab.inventory_l12
    SET qty = qty - 1, version = version + 1
    WHERE product_id = p_product_id AND qty > 0
    RETURNING qty;
$$;

-- Проверка (в транзакции с откатом): 12 резервирований при остатке 10 -> 10 успешных и 2 отказа, остаток не уходит в минус
BEGIN;
SELECT count(*) FILTER (WHERE r IS NOT NULL) AS reserved_ok,
       count(*) FILTER (WHERE r IS NULL)     AS rejected,
       (SELECT qty FROM lab.inventory_l12 WHERE product_id = (SELECT product_id FROM lab.l12_pick WHERE name = 'P1')) AS qty_before_in_snapshot
FROM (SELECT lab.reserve_one_l12(product_id) AS r
      FROM lab.l12_pick, generate_series(1, 12) g WHERE name = 'P1') t;
SELECT qty AS qty_after FROM lab.inventory_l12 WHERE product_id = (SELECT product_id FROM lab.l12_pick WHERE name = 'P1');
ROLLBACK;

-- ============================================================
-- 4. Возврат исходных значений в конце занятия (перед сдачей выполнить)
-- ============================================================
SELECT lab.l12_reset();

-- Контроль: расхождений с резервной копией нет (ожидается 0 строк)
SELECT count(*) AS rows_differ_from_backup
FROM lab.inventory_l12 i JOIN lab.inventory_l12_backup b USING (product_id)
WHERE (i.qty, i.version) IS DISTINCT FROM (b.qty, b.version);

-- Для полного удаления учебных объектов после защиты:
--   DROP TABLE lab.inventory_movements_l12, lab.inventory_l12, lab.inventory_l12_backup, lab.l12_pick CASCADE;
--   DROP FUNCTION lab.l12_reset(); DROP FUNCTION lab.reserve_one_l12(text);
