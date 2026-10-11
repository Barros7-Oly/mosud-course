# Lab 01: PostgreSQL deployment and Olist load

## Environment
- PostgreSQL 17.11 (installed on Windows, service postgresql-x64-17)
- psql 17.11, DBeaver Community, Git 2.55
- Dataset: Brazilian E-Commerce Public Dataset by Olist (Kaggle, CC BY-NC-SA 4.0)

## How to reproduce
1. Put the 9 CSV files in `C:/data/olist`.
2. Create the database: `CREATE DATABASE olist;`
3. Run `psql -U postgres -h localhost -d olist -f lab01.sql`
4. Run `psql -U postgres -h localhost -d olist -f check.sql`

## Result
Row counts: customers 99441, geolocation 1000163, orders 99441, order_items 112650,
order_payments 103886, order_reviews 99224, products 32951, sellers 3095,
category_translation 71. No NULLs in key columns and no orphan references.

## Control questions
1. **Database vs schema.** A database is the top-level container with its own catalog
   and connections; a schema is a namespace inside one database that groups tables,
   views and functions. One database can hold many schemas (here: olist and lab).
2. **Why add foreign keys after the bulk load.** The server does not have to check
   every row against the referenced table during the load, so the load is faster, and
   the tables can be loaded in any order. The keys are validated once at the end.
3. **COPY vs \copy.** COPY runs on the server and reads the file from the server's
   file system (needs elevated privileges). \copy is a psql command: it reads the file
   on the client machine and sends the data to the server.
