# Лабораторная работа № 1. Развёртывание PostgreSQL и загрузка Olist
ФИО: Баррош Мариу, группа ИНБО-22-23, вариант: общая работа (варианты не используются).
Развёртывание: PostgreSQL 17.11, локальная установка на Windows (служба postgresql-x64-17), без Docker; БД `olist`, схемы `olist` и `lab`, localhost:5432, пользователь postgres (пароль в репозиторий не включён).
Клиенты: psql 17.11, DBeaver Community, Git 2.55.
Импорт: `psql \copy ... WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')`, затем PK/FK и ANALYZE (`schema.sql`, полный сценарий — `lab01.sql`).
Число строк: customers 99441, geolocation 1000163, orders 99441, order_items 112650, order_payments 103886, order_reviews 99224, products 32951, sellers 3095, product_category_name_translation 71.
Проверки (`check.sql`): NULL в ключевых полях — 0, «осиротевших» ссылок — 0 по всем 6 внешним ключам.
Ответы на контрольные вопросы — в `questions.md`.
