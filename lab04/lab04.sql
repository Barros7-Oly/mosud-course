-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: 2
-- Лабораторная работа № 4. Соединения отношений и сложные JOIN
-- Сценарий варианта 2: продажи между штатами,
--   customers → orders → order_items → sellers, пары customer_state / seller_state.
-- Запуск: psql -U postgres -h localhost -d olist -f lab04.sql
-- Только чтение схемы olist (ничего не изменяется).

-- ============================================================
-- 1-2. Основной запрос: 4 таблицы, учитываются доставленные заказы.
-- Кратность связей:
--   customers -> orders        : 1:N (клиент может иметь несколько заказов;
--                                в Olist customer_id уникален для заказа, поэтому фактически 1:1)
--   orders    -> order_items   : 1:N (в заказе несколько позиций)
--   order_items -> sellers     : N:1 (у продавца много позиций, у позиции один продавец)
-- Итого маршрут customers -> sellers — M:N через orders и order_items.
-- Все соединения ведут «вниз» по цепочке 1:N, поэтому строка результата = позиция заказа,
-- и SUM(price) считается корректно.
-- ============================================================
SELECT c.customer_state,
       s.seller_state,
       count(DISTINCT o.order_id)  AS orders_cnt,
       count(*)                    AS items_cnt,
       sum(oi.price)               AS revenue,
       round(avg(oi.freight_value), 2) AS avg_freight
FROM olist.customers   c
JOIN olist.orders      o  ON o.customer_id = c.customer_id
JOIN olist.order_items oi ON oi.order_id   = o.order_id
JOIN olist.sellers     s  ON s.seller_id   = oi.seller_id
WHERE o.order_status = 'delivered'
GROUP BY c.customer_state, s.seller_state
ORDER BY revenue DESC
LIMIT 15;

-- Контрольное значение: общая выручка по основному запросу (пригодится в п. 5-6)
SELECT sum(oi.price) AS total_revenue_delivered, count(*) AS total_items_delivered
FROM olist.customers   c
JOIN olist.orders      o  ON o.customer_id = c.customer_id
JOIN olist.order_items oi ON oi.order_id   = o.order_id
JOIN olist.sellers     s  ON s.seller_id   = oi.seller_id
WHERE o.order_status = 'delivered';

-- Доля продаж внутри своего штата и между штатами
SELECT CASE WHEN c.customer_state = s.seller_state THEN 'same state' ELSE 'other state' END AS kind,
       count(*) AS items_cnt,
       sum(oi.price) AS revenue
FROM olist.customers   c
JOIN olist.orders      o  ON o.customer_id = c.customer_id
JOIN olist.order_items oi ON oi.order_id   = o.order_id
JOIN olist.sellers     s  ON s.seller_id   = oi.seller_id
WHERE o.order_status = 'delivered'
GROUP BY 1
ORDER BY 1;

-- ============================================================
-- 3. LEFT JOIN: сохраняем клиентов, у которых нет доставленных заказов.
-- Условие order_status = 'delivered' стоит в ON, а не в WHERE — иначе внешнее
-- соединение выродилось бы во внутреннее (см. лабораторную работу № 7).
-- ============================================================
SELECT count(*)                                    AS customers_total,
       count(o.order_id)                           AS customers_with_delivered_order,
       count(*) FILTER (WHERE o.order_id IS NULL)  AS customers_without_delivered_order
FROM olist.customers c
LEFT JOIN olist.orders o
       ON o.customer_id = c.customer_id
      AND o.order_status = 'delivered';

-- ============================================================
-- 4. Антисоединение.
-- (а) Через LEFT JOIN ... IS NULL: клиенты без единого доставленного заказа
-- (б) Через NOT EXISTS: тот же результат; оба варианта должны дать одинаковое число.
-- ============================================================
SELECT count(*) AS anti_left_join
FROM olist.customers c
LEFT JOIN olist.orders o
       ON o.customer_id = c.customer_id
      AND o.order_status = 'delivered'
WHERE o.order_id IS NULL;

SELECT count(*) AS anti_not_exists
FROM olist.customers c
WHERE NOT EXISTS (SELECT 1
                  FROM olist.orders o
                  WHERE o.customer_id = c.customer_id
                    AND o.order_status = 'delivered');

-- Антисоединение по парам штатов: какие пары customer_state / seller_state
-- ни разу не встретились в доставленных заказах.
WITH cs AS (SELECT DISTINCT customer_state AS state FROM olist.customers),
     ss AS (SELECT DISTINCT seller_state   AS state FROM olist.sellers),
     pairs AS (
       SELECT DISTINCT c.customer_state, s.seller_state
       FROM olist.customers   c
       JOIN olist.orders      o  ON o.customer_id = c.customer_id
       JOIN olist.order_items oi ON oi.order_id   = o.order_id
       JOIN olist.sellers     s  ON s.seller_id   = oi.seller_id
       WHERE o.order_status = 'delivered')
SELECT cs.state AS customer_state, ss.state AS seller_state
FROM cs
CROSS JOIN ss
LEFT JOIN pairs p
       ON p.customer_state = cs.state AND p.seller_state = ss.state
WHERE p.customer_state IS NULL
ORDER BY 1, 2
LIMIT 15;

-- ============================================================
-- 5. Ошибочный JOIN, размножающий строки.
-- У заказа несколько позиций и несколько платежей. Если соединить order_items
-- и order_payments напрямую по order_id, каждая позиция повторяется для каждого платежа,
-- и SUM(price) завышается.
-- ============================================================
SELECT 'OK: order_items only' AS variant,
       count(*) AS rows_cnt,
       sum(oi.price) AS sum_price
FROM olist.order_items oi
JOIN olist.orders o ON o.order_id = oi.order_id
WHERE o.order_status = 'delivered'
UNION ALL
SELECT 'ERROR: order_items JOIN order_payments',
       count(*),
       sum(oi.price)
FROM olist.order_items oi
JOIN olist.orders o          ON o.order_id  = oi.order_id
JOIN olist.order_payments op ON op.order_id = oi.order_id
WHERE o.order_status = 'delivered';

-- Причина: заказы, у которых платежей больше одного (каждая их позиция дублируется).
SELECT count(*) AS orders_with_several_payments
FROM (SELECT order_id FROM olist.order_payments GROUP BY order_id HAVING count(*) > 1) t;

-- ============================================================
-- 6. Исправление: предварительная агрегация платежей до одной строки на заказ.
-- После этого связь orders -> payments_agg становится 1:1, и размножения нет.
-- ============================================================
WITH pay AS (
  SELECT order_id, sum(payment_value) AS paid
  FROM olist.order_payments
  GROUP BY order_id
)
SELECT 'FIXED: payments pre-aggregated' AS variant,
       count(*) AS rows_cnt,
       sum(oi.price) AS sum_price
FROM olist.order_items oi
JOIN olist.orders o ON o.order_id = oi.order_id
JOIN pay            ON pay.order_id = oi.order_id
WHERE o.order_status = 'delivered';
-- Количество строк и SUM(price) совпадают с «правильным» вариантом из п. 5.

-- ============================================================
-- 7. Реляционная алгебра основного запроса (композиция операций):
--   R = customers ⋈_{customer_id} orders ⋈_{order_id} order_items ⋈_{seller_id} sellers
--   E = γ_{customer_state, seller_state; count, sum(price), avg(freight_value)}
--         ( π_{customer_state, seller_state, order_id, price, freight_value}
--             ( σ_{order_status = 'delivered'} (R) ) )
-- Каждое соединение — это декартово произведение с последующей выборкой по условию
-- (эквисоединение), γ — группировка с агрегатами.
-- ============================================================

-- ============================================================
-- Ответы на контрольные вопросы
-- 1. Соединение order_items и order_payments по одному order_id создаёт для заказа
--    n_items x n_payments строк: каждая позиция повторяется для каждого платежа
--    (и каждый платёж для каждой позиции). SUM(price) складывает цену позиции столько раз,
--    сколько у заказа платежей, поэтому сумма завышается.
-- 2. LEFT JOIN ... WHERE right.id IS NULL и NOT EXISTS дают одинаковый результат, если
--    ключ соединения не NULL. NOT EXISTS выражает смысл напрямую и не создаёт промежуточных
--    строк; антисоединение через LEFT JOIN требует проверять именно столбец ключа правой
--    таблицы (иначе при NULL в данных результат искажается). Планировщик PostgreSQL обычно
--    сводит оба варианта к одному Anti Join.
-- 3. Эквисоединение R ⋈_{A=B} S = σ_{R.A = S.B}(R × S): сначала декартово произведение
--    отношений, затем выборка по условию равенства атрибутов.
-- ============================================================
