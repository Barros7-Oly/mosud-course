-- ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: общая работа (варианты не используются)
-- Лабораторная работа № 7. NULL, трёхзначная логика и качество данных
-- Запуск: psql -U postgres -h localhost -d olist -f lab07.sql
-- Схема olist не изменяется. Временная таблица temp_ids существует только в этом сеансе.

-- ============================================================
-- 1. Число NULL по необязательным столбцам orders, products, order_reviews
-- ============================================================
SELECT 'orders' AS table_name,
       count(*) AS total_rows,
       count(*) FILTER (WHERE order_approved_at IS NULL)             AS approved_at_null,
       count(*) FILTER (WHERE order_delivered_carrier_date IS NULL)  AS carrier_date_null,
       count(*) FILTER (WHERE order_delivered_customer_date IS NULL) AS delivered_date_null
FROM olist.orders;

SELECT 'products' AS table_name,
       count(*) AS total_rows,
       count(*) FILTER (WHERE product_category_name IS NULL)      AS category_null,
       count(*) FILTER (WHERE product_name_lenght IS NULL)        AS name_len_null,
       count(*) FILTER (WHERE product_description_lenght IS NULL) AS descr_len_null,
       count(*) FILTER (WHERE product_photos_qty IS NULL)         AS photos_null,
       count(*) FILTER (WHERE product_weight_g IS NULL)           AS weight_null,
       count(*) FILTER (WHERE product_length_cm IS NULL)          AS length_null,
       count(*) FILTER (WHERE product_height_cm IS NULL)          AS height_null,
       count(*) FILTER (WHERE product_width_cm IS NULL)           AS width_null
FROM olist.products;

SELECT 'order_reviews' AS table_name,
       count(*) AS total_rows,
       count(*) FILTER (WHERE review_comment_title IS NULL)   AS comment_title_null,
       count(*) FILTER (WHERE review_comment_message IS NULL) AS comment_message_null
FROM olist.order_reviews;

-- ============================================================
-- 2. COUNT(*) и COUNT(столбец): COUNT(*) считает все строки, COUNT(col) — только
-- строки, где значение НЕ NULL. Разница равна числу NULL в столбце
-- (заказы без фактической даты доставки: отменённые, в пути и т.д.).
-- ============================================================
SELECT count(*)                              AS count_star,
       count(order_delivered_customer_date)  AS count_delivered_date,
       count(*) - count(order_delivered_customer_date) AS difference
FROM olist.orders;

-- ============================================================
-- 3. = NULL и <> NULL не работают: сравнение с NULL даёт UNKNOWN, а WHERE оставляет
-- только TRUE. Правильная проверка — IS NULL / IS NOT NULL.
-- ============================================================
SELECT
  (SELECT count(*) FROM olist.orders WHERE order_delivered_customer_date =  NULL) AS eq_null,
  (SELECT count(*) FROM olist.orders WHERE order_delivered_customer_date <> NULL) AS neq_null,
  (SELECT count(*) FROM olist.orders WHERE order_delivered_customer_date IS NULL)     AS is_null,
  (SELECT count(*) FROM olist.orders WHERE order_delivered_customer_date IS NOT NULL) AS is_not_null;

-- ============================================================
-- 4. IS DISTINCT FROM — сравнение, для которого NULL считается обычным значением
-- ============================================================
SELECT NULL = NULL                        AS null_eq_null,            -- NULL (UNKNOWN)
       NULL IS NOT DISTINCT FROM NULL     AS null_not_distinct_null,  -- true
       NULL IS DISTINCT FROM 1            AS null_distinct_from_1,    -- true
       1    IS DISTINCT FROM 1            AS one_distinct_from_one,   -- false
       1    IS DISTINCT FROM 2            AS one_distinct_from_two;   -- true

-- На данных: заказы, у которых фактическая дата доставки отличается от плановой
-- (NULL фактической даты считается отличием).
SELECT count(*) AS delivered_date_distinct_from_estimated
FROM olist.orders
WHERE order_delivered_customer_date IS DISTINCT FROM order_estimated_delivery_date;

-- ============================================================
-- 5. NOT IN и NOT EXISTS при NULL в подзапросе.
-- Временная таблица содержит один существующий order_id и один NULL.
-- ============================================================
CREATE TEMP TABLE temp_ids (id text);
INSERT INTO temp_ids SELECT order_id FROM olist.orders ORDER BY order_id LIMIT 1;
INSERT INTO temp_ids VALUES (NULL);

SELECT
  (SELECT count(*) FROM olist.orders)                                                   AS orders_total,
  (SELECT count(*) FROM olist.orders o
    WHERE o.order_id NOT IN (SELECT id FROM temp_ids))                                  AS not_in_result,
  (SELECT count(*) FROM olist.orders o
    WHERE NOT EXISTS (SELECT 1 FROM temp_ids t WHERE t.id = o.order_id))                AS not_exists_result;
-- NOT IN возвращает 0 строк: для остальных заказов предикат  x <> id1 AND x <> NULL
-- равен UNKNOWN (из-за сравнения с NULL), а WHERE отбрасывает UNKNOWN.
-- NOT EXISTS даёт ожидаемое orders_total - 1.

-- ============================================================
-- 6. LEFT JOIN: фильтр review_score >= 4 в ON и в WHERE
-- ============================================================
SELECT 'filter in ON' AS variant,
       count(*)                  AS rows_cnt,
       count(DISTINCT o.order_id) AS orders_cnt
FROM olist.orders o
LEFT JOIN olist.order_reviews r
       ON r.order_id = o.order_id
      AND r.review_score >= 4
UNION ALL
SELECT 'filter in WHERE',
       count(*),
       count(DISTINCT o.order_id)
FROM olist.orders o
LEFT JOIN olist.order_reviews r
       ON r.order_id = o.order_id
WHERE r.review_score >= 4;
-- В ON условие ограничивает только присоединяемые отзывы: все заказы сохраняются,
-- у заказов без подходящего отзыва поля r.* равны NULL (внешнее соединение работает).
-- В WHERE условие применяется уже к результату соединения: строки с r.review_score = NULL
-- дают UNKNOWN и отбрасываются, поэтому LEFT JOIN превращается в фактический INNER JOIN.

-- ============================================================
-- 7. COALESCE для текстового комментария и NULLIF для безопасного деления
-- ============================================================
SELECT review_id,
       review_score,
       COALESCE(review_comment_message, '<no comment>') AS comment_text
FROM olist.order_reviews
ORDER BY review_id
LIMIT 5;

-- NULLIF(x, 0) превращает деление на ноль в NULL вместо ошибки:
-- отношение цены к стоимости доставки (у части позиций freight_value = 0)
SELECT count(*) AS items_total,
       count(*) FILTER (WHERE freight_value = 0) AS freight_zero,
       round(avg(price / NULLIF(freight_value, 0)), 2) AS avg_price_to_freight
FROM olist.order_items;

-- ============================================================
-- 8. Мини-профиль качества данных (доли в процентах)
-- ============================================================
SELECT
  (SELECT round(100.0 * count(*) FILTER (WHERE order_delivered_customer_date IS NULL) / count(*), 2)
     FROM olist.orders)                                  AS pct_orders_no_delivery_date,
  (SELECT round(100.0 * count(*) FILTER (WHERE product_category_name IS NULL) / count(*), 2)
     FROM olist.products)                                AS pct_products_no_category,
  (SELECT round(100.0 * count(*) FILTER (WHERE review_comment_message IS NULL) / count(*), 2)
     FROM olist.order_reviews)                           AS pct_reviews_no_text;

-- ============================================================
-- 9. Естественный NULL и NULL как проблема качества.
-- order_delivered_customer_date: NULL естественен для заказов, которые ещё не доставлены
-- или отменены (статус не delivered); проблема — NULL у доставленных заказов.
-- ============================================================
SELECT order_status,
       count(*) AS orders_cnt,
       count(*) FILTER (WHERE order_delivered_customer_date IS NULL) AS no_delivery_date
FROM olist.orders
GROUP BY order_status
ORDER BY orders_cnt DESC;

-- review_comment_message: NULL естественен — клиент может не писать текст отзыва.
-- product_category_name: у товара категория должна быть, поэтому NULL — скорее
-- проблема качества данных (пропуск при заполнении каталога).
SELECT count(*) AS delivered_orders_without_delivery_date
FROM olist.orders
WHERE order_status = 'delivered' AND order_delivered_customer_date IS NULL;

-- ============================================================
-- Ответы на контрольные вопросы
-- 1. NULL означает «значение неизвестно», а не конкретное значение. Сравнение двух неизвестных
--    значений даёт UNKNOWN, а не TRUE: мы не знаем, равны ли они. Для проверки пропуска
--    используется IS NULL, для сравнения «как значений» — IS NOT DISTINCT FROM.
-- 2. WHERE оставляет только строки с TRUE. Строки, добавленные LEFT JOIN с NULL в правой
--    таблице, при условии на правый столбец в WHERE дают UNKNOWN и отбрасываются, поэтому
--    внешнее соединение вырождается во внутреннее. Условие, которое должно ограничивать
--    только присоединяемые строки, нужно писать в ON.
-- 3. Если подзапрос NOT IN содержит NULL, условие x <> ALL (...) для любого x включает
--    сравнение с NULL и превращается в UNKNOWN, поэтому строк не возвращается.
--    NOT EXISTS проверяет только наличие строки с совпадающим ключом и на NULL не реагирует.
-- ============================================================
