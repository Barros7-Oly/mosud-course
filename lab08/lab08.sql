-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Практическая работа № 8. ER-модель и расширение предметной области
-- Вариант 2: «Складские остатки» (warehouses, inventory, inventory_movements)
-- Запуск: psql -U postgres -h localhost -d olist -f lab08.sql
-- Схема olist не изменяется (только читается через внешние ключи). Все новые объекты создаются в схеме lab.
-- Скрипт можно запускать повторно: в начале старые версии таблиц удаляются.

-- ============================================================
-- 0. Очистка (только таблицы этой работы в схеме lab)
-- ============================================================
DROP TABLE IF EXISTS lab.inventory_movements CASCADE;
DROP TABLE IF EXISTS lab.inventory CASCADE;
DROP TABLE IF EXISTS lab.warehouses CASCADE;

-- ============================================================
-- 1. Склады. Связь с Olist: необязательный FK на продавца (склад может принадлежать продавцу)
-- ============================================================
CREATE TABLE lab.warehouses (
    warehouse_id  integer GENERATED ALWAYS AS IDENTITY,       -- суррогатный ключ
    code          text    NOT NULL,                           -- естественный (альтернативный) ключ склада
    name          text    NOT NULL,
    city          text    NOT NULL,
    state         char(2) NOT NULL,
    seller_id     text,                                       -- NULL = склад платформы, иначе склад продавца
    CONSTRAINT pk_warehouses        PRIMARY KEY (warehouse_id),
    CONSTRAINT uq_warehouses_code   UNIQUE (code),
    CONSTRAINT uq_warehouses_name_city UNIQUE (name, city),   -- составной UNIQUE
    CONSTRAINT ck_warehouses_state  CHECK (state ~ '^[A-Z]{2}$'),
    CONSTRAINT fk_warehouses_seller FOREIGN KEY (seller_id) REFERENCES olist.sellers (seller_id)
);

-- ============================================================
-- 2. Остатки товаров по складам (M:N между складами и товарами Olist)
--    Составной первичный ключ (warehouse_id, product_id)
-- ============================================================
CREATE TABLE lab.inventory (
    warehouse_id  integer   NOT NULL,
    product_id    text      NOT NULL,
    qty_on_hand   integer   NOT NULL DEFAULT 0,
    reorder_level integer   NOT NULL DEFAULT 5,
    updated_at    timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_inventory           PRIMARY KEY (warehouse_id, product_id),
    CONSTRAINT fk_inventory_warehouse FOREIGN KEY (warehouse_id) REFERENCES lab.warehouses (warehouse_id),
    CONSTRAINT fk_inventory_product   FOREIGN KEY (product_id)   REFERENCES olist.products (product_id),
    CONSTRAINT ck_inventory_qty       CHECK (qty_on_hand >= 0),
    CONSTRAINT ck_inventory_reorder   CHECK (reorder_level >= 0)
);

-- ============================================================
-- 3. Движения товара (журнал). Продажа ссылается на заказ Olist
-- ============================================================
CREATE TABLE lab.inventory_movements (
    movement_id    bigint GENERATED ALWAYS AS IDENTITY,
    warehouse_id   integer   NOT NULL,
    product_id     text      NOT NULL,
    movement_type  text      NOT NULL,
    qty_delta      integer   NOT NULL,                        -- со знаком: приход > 0, расход < 0
    order_id       text,                                      -- заказ Olist (обязателен для продажи)
    moved_at       timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_inventory_movements PRIMARY KEY (movement_id),
    CONSTRAINT fk_movements_inventory FOREIGN KEY (warehouse_id, product_id)
        REFERENCES lab.inventory (warehouse_id, product_id),
    CONSTRAINT fk_movements_order     FOREIGN KEY (order_id) REFERENCES olist.orders (order_id),
    CONSTRAINT ck_movements_type      CHECK (movement_type IN ('receipt','sale','return','writeoff','adjustment')),
    CONSTRAINT ck_movements_delta     CHECK (qty_delta <> 0),
    -- знак изменения должен соответствовать типу движения
    CONSTRAINT ck_movements_sign      CHECK (
        (movement_type IN ('receipt','return')  AND qty_delta > 0) OR
        (movement_type IN ('sale','writeoff')   AND qty_delta < 0) OR
         movement_type = 'adjustment'),
    -- продажа без заказа невозможна
    CONSTRAINT ck_movements_sale_order CHECK (movement_type <> 'sale' OR order_id IS NOT NULL)
);

-- ============================================================
-- 4. Тестовые данные (реальные seller_id / product_id / order_id из Olist)
-- ============================================================
-- 4.1 Пять складов: три принадлежат реальным продавцам, два — платформе
INSERT INTO lab.warehouses (code, name, city, state, seller_id)
SELECT 'WH-' || lpad(rn::text, 2, '0'), 'Sklad ' || rn, city, state, seller_id
FROM (
    SELECT row_number() OVER (ORDER BY n_items DESC, seller_id) AS rn, seller_id, city, state
    FROM (
        SELECT s.seller_id, s.seller_city AS city, s.seller_state AS state, count(*) AS n_items
        FROM olist.sellers s JOIN olist.order_items oi ON oi.seller_id = s.seller_id
        GROUP BY s.seller_id, s.seller_city, s.seller_state
        ORDER BY n_items DESC, s.seller_id
        LIMIT 3
    ) t
) top3
UNION ALL
SELECT 'WH-04', 'Sklad 4', 'campinas', 'SP', NULL
UNION ALL
SELECT 'WH-05', 'Sklad 5', 'curitiba', 'PR', NULL;

-- 4.2 Остатки: 10 самых продаваемых товаров на каждом из первых двух складов
--     и по 3 товара на остальных складах (итого > 5 строк)
INSERT INTO lab.inventory (warehouse_id, product_id, qty_on_hand, reorder_level)
SELECT w.warehouse_id, p.product_id, 20 + p.rn, 5
FROM lab.warehouses w
JOIN (SELECT product_id, row_number() OVER (ORDER BY count(*) DESC, product_id) AS rn
      FROM olist.order_items GROUP BY product_id ORDER BY count(*) DESC, product_id LIMIT 10) p
  ON (w.code IN ('WH-01','WH-02') AND p.rn <= 10) OR (w.code NOT IN ('WH-01','WH-02') AND p.rn <= 3);

-- 4.3 Движения: поступление, продажа (с реальным order_id), возврат, списание, корректировка
INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta, order_id)
SELECT i.warehouse_id, i.product_id, 'receipt', 50, NULL
FROM lab.inventory i
WHERE i.warehouse_id = (SELECT warehouse_id FROM lab.warehouses WHERE code = 'WH-01');

INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta, order_id)
SELECT i.warehouse_id, i.product_id, 'sale', -1, x.order_id
FROM lab.inventory i
JOIN LATERAL (SELECT oi.order_id FROM olist.order_items oi
              WHERE oi.product_id = i.product_id ORDER BY oi.order_id LIMIT 1) x ON true
WHERE i.warehouse_id = (SELECT warehouse_id FROM lab.warehouses WHERE code = 'WH-02');

INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta, order_id)
SELECT warehouse_id, product_id, 'writeoff', -2, NULL
FROM lab.inventory WHERE warehouse_id = (SELECT warehouse_id FROM lab.warehouses WHERE code = 'WH-04') LIMIT 1;

INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta, order_id)
SELECT warehouse_id, product_id, 'return', 1, NULL
FROM lab.inventory WHERE warehouse_id = (SELECT warehouse_id FROM lab.warehouses WHERE code = 'WH-05') LIMIT 1;

INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta, order_id)
SELECT warehouse_id, product_id, 'adjustment', -3, NULL
FROM lab.inventory WHERE warehouse_id = (SELECT warehouse_id FROM lab.warehouses WHERE code = 'WH-03') LIMIT 1;

-- Количество строк в новых таблицах (требование: >= 5 в каждой)
SELECT 'warehouses' AS table_name, count(*) AS rows_cnt FROM lab.warehouses
UNION ALL SELECT 'inventory', count(*) FROM lab.inventory
UNION ALL SELECT 'inventory_movements', count(*) FROM lab.inventory_movements;

-- Остатки с названием склада (читабельный просмотр)
SELECT w.code, w.city, i.product_id, i.qty_on_hand, i.reorder_level
FROM lab.inventory i JOIN lab.warehouses w USING (warehouse_id)
ORDER BY w.code, i.product_id
LIMIT 12;

-- ============================================================
-- 5. Ошибочные операции (оставлены в комментариях; ниже они же выполняются безопасно)
-- ============================================================
-- (1) INSERT INTO lab.inventory (warehouse_id, product_id, qty_on_hand) VALUES (1, 'no_such_product', 5);
--     -> отклоняет fk_inventory_product: товара нет в olist.products.
-- (2) UPDATE lab.inventory SET qty_on_hand = -1 WHERE warehouse_id = 1;
--     -> отклоняет ck_inventory_qty: остаток не может быть отрицательным.
-- (3) INSERT INTO lab.warehouses (code, name, city, state) VALUES ('WH-01', 'X', 'Y', 'SP');
--     -> отклоняет uq_warehouses_code: код склада уже занят.
-- (4) INSERT INTO lab.warehouses (code, name, city, state) VALUES ('WH-99', 'X', 'Y', 'sp');
--     -> отклоняет ck_warehouses_state: код штата должен состоять из двух заглавных букв.
-- (5) INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta)
--     SELECT warehouse_id, product_id, 'sale', -1 FROM lab.inventory LIMIT 1;
--     -> отклоняет ck_movements_sale_order: продажа без order_id.
-- (6) INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta)
--     SELECT warehouse_id, product_id, 'receipt', -5 FROM lab.inventory LIMIT 1;
--     -> отклоняет ck_movements_sign: поступление с отрицательным количеством.
-- (7) INSERT INTO lab.warehouses (code, name, city, state) VALUES (NULL, 'X', 'Y', 'SP');
--     -> отклоняет NOT NULL на code.

-- Живая демонстрация: каждая ошибка перехватывается, транзакция не ломается, данные не меняются.
CREATE TEMP TABLE err_demo (n int, rejected_by text, sqlstate text);

DO $$
DECLARE
    stmts text[] := ARRAY[
        $s$INSERT INTO lab.inventory (warehouse_id, product_id, qty_on_hand) VALUES (1, 'no_such_product', 5)$s$,
        $s$UPDATE lab.inventory SET qty_on_hand = -1 WHERE warehouse_id = (SELECT min(warehouse_id) FROM lab.warehouses)$s$,
        $s$INSERT INTO lab.warehouses (code, name, city, state) VALUES ('WH-01', 'X', 'Y', 'SP')$s$,
        $s$INSERT INTO lab.warehouses (code, name, city, state) VALUES ('WH-99', 'X', 'Y', 'sp')$s$,
        $s$INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta) SELECT warehouse_id, product_id, 'sale', -1 FROM lab.inventory LIMIT 1$s$,
        $s$INSERT INTO lab.inventory_movements (warehouse_id, product_id, movement_type, qty_delta) SELECT warehouse_id, product_id, 'receipt', -5 FROM lab.inventory LIMIT 1$s$,
        $s$INSERT INTO lab.warehouses (code, name, city, state) VALUES (NULL, 'X', 'Y', 'SP')$s$
    ];
    i int;
    cname text;
    sqls text;
BEGIN
    FOR i IN 1 .. array_length(stmts, 1) LOOP
        BEGIN
            EXECUTE stmts[i];
            INSERT INTO err_demo VALUES (i, 'NOT REJECTED', '-');
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS cname = CONSTRAINT_NAME;
            sqls := SQLSTATE;
            INSERT INTO err_demo VALUES (i, coalesce(nullif(cname, ''), 'NOT NULL on column (' || SQLERRM || ')'), sqls);
        END;
    END LOOP;
END $$;

SELECT n AS stmt_no, rejected_by, sqlstate FROM err_demo ORDER BY n;

-- ============================================================
-- 6. Проверка схемы через information_schema / pg_catalog
-- ============================================================
-- 6.1 Столбцы и обязательность (NOT NULL)
SELECT table_name, column_name, data_type, is_nullable
FROM information_schema.columns
WHERE table_schema = 'lab' AND table_name IN ('warehouses','inventory','inventory_movements')
ORDER BY table_name, ordinal_position;

-- 6.2 Ограничения: имя, тип, определение
SELECT conrelid::regclass AS table_name,
       conname,
       CASE contype WHEN 'p' THEN 'PRIMARY KEY' WHEN 'f' THEN 'FOREIGN KEY'
                    WHEN 'u' THEN 'UNIQUE' WHEN 'c' THEN 'CHECK' END AS constraint_type,
       pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE conrelid IN ('lab.warehouses'::regclass, 'lab.inventory'::regclass, 'lab.inventory_movements'::regclass)
ORDER BY conrelid::regclass::text, contype, conname;

-- 6.3 Внешние ключи, ведущие в исходную схему olist (должно быть >= 2 таблицы)
SELECT tc.table_name, tc.constraint_name, ccu.table_schema || '.' || ccu.table_name AS references_table
FROM information_schema.table_constraints tc
JOIN information_schema.constraint_column_usage ccu ON ccu.constraint_name = tc.constraint_name
WHERE tc.table_schema = 'lab' AND tc.constraint_type = 'FOREIGN KEY' AND ccu.table_schema = 'olist'
ORDER BY tc.table_name, tc.constraint_name;

-- 6.4 Проверка, что имена ограничений соответствуют соглашению pk_/fk_/ck_/uq_ (ожидается 0 нарушений)
SELECT count(*) AS bad_names
FROM pg_constraint
WHERE conrelid IN ('lab.warehouses'::regclass, 'lab.inventory'::regclass, 'lab.inventory_movements'::regclass)
  AND conname !~ '^(pk|fk|ck|uq)_';
