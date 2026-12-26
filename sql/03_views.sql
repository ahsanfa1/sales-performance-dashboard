-- View 1: Products with English category names, NULL categories become 'Uncategorized'

CREATE OR REPLACE VIEW vw_products AS
SELECT
    p.product_id,
    COALESCE(t.product_category_name_english, 'Uncategorized') AS category,
    p.product_weight_g,
    p.product_length_cm,
    p.product_height_cm,
    p.product_width_cm
FROM products p
LEFT JOIN product_category_name_translation t
    ON p.product_category_name = t.product_category_name;

-- Confirm that no products were dropped by the join (should match products table: 32,951)

SELECT COUNT(*) FROM vw_products;

-- Check that categories show up in English, largest categories first

SELECT category, COUNT(*) AS product_count
FROM vw_products
GROUP BY category
ORDER BY product_count DESC
LIMIT 10;

-- Confirm that the 610 NULL category products now show up as 'Uncategorized'

SELECT category, COUNT(*) AS product_count
FROM vw_products
WHERE category = 'Uncategorized'
GROUP BY category;

-- Look at delivered vs. estimated dates side by side

SELECT order_delivered_customer_date, order_estimated_delivery_date
FROM orders
WHERE order_delivered_customer_date IS NOT NULL;

/* Delivered dates have real times but estimated dates are always 00:00:00.
Comparing full timestamps would mark same-day deliveries as late. Checking how many: */

-- Count orders delivered on the estimated date that a timestamp comparison would call late

SELECT COUNT(*)
FROM orders
WHERE order_delivered_customer_date > order_estimated_delivery_date
  AND order_delivered_customer_date::date = order_estimated_delivery_date::date;

/* 1292 orders would have been incorrectly counted as late. My decision: only compare dates, 
not times, so ::date */

-- View 2: one row per order, with real customer ID, location, and delivery performance

CREATE OR REPLACE VIEW vw_orders AS
SELECT
    o.order_id,
    c.customer_unique_id,
    c.customer_city,
    c.customer_state,
    o.order_status,
    o.order_purchase_timestamp,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,
    o.order_delivered_customer_date::date - o.order_purchase_timestamp::date AS delivery_days,
    CASE
        WHEN o.order_delivered_customer_date IS NULL THEN NULL
        WHEN o.order_delivered_customer_date::date <= o.order_estimated_delivery_date::date THEN 'On time'
        ELSE 'Late'
    END AS delivery_status
FROM orders o
JOIN customers c ON o.customer_id = c.customer_id;

-- Confirm that no orders were dropped by the join (should be 99,441)

SELECT COUNT(*) FROM vw_orders;

-- Check orders across delivery statuses

SELECT delivery_status, COUNT(*) AS order_count
FROM vw_orders
GROUP BY delivery_status;

-- Results: 6535 late orders, 89,941 orders on time, 2965 NULL 

-- On-time delivery rate among delivered orders 

SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE delivery_status = 'On time')
       / COUNT(delivery_status), 2) AS on_time_rate
FROM vw_orders;

-- Results: on_time_rate = 93.23%

-- View 3: one row per item sold with seller location and item value

CREATE OR REPLACE VIEW vw_order_items AS
SELECT
    items.order_id,
    items.order_item_id,
    items.product_id,
    items.seller_id,
    s.seller_city,
    s.seller_state,
    items.price,
    items.freight_value,
    items.price + items.freight_value AS total_item_value -- full amount that customer paid
FROM order_items items
JOIN sellers s ON items.seller_id = s.seller_id;

-- Confirm that no items were dropped by the join (should match order_items: 112,650)

SELECT COUNT(*) FROM vw_order_items;

-- Total product revenue and shipping across all items

SELECT SUM(price) AS total_revenue, SUM(freight_value) AS total_freight
FROM vw_order_items;

-- Results: Total revenue = 13,591,643.70, Total freight = 2,251,909.54 (includes canceled orders)

-- View 4: One row per reviewed order (multiple reviews are averaged)
CREATE OR REPLACE VIEW vw_reviews AS
SELECT
    order_id,
    ROUND(AVG(review_score), 2) AS review_score,
    COUNT(*) AS review_count
FROM order_reviews
GROUP BY order_id;

-- View 5: One row per payment (an order can be paid in more than one way)
CREATE OR REPLACE VIEW vw_payments AS
SELECT
    order_id,
    payment_sequential,
    payment_type,
    payment_installments,
    payment_value
FROM order_payments;

-- Check: row count of all 5 views
SELECT 'vw_products' AS view_name, COUNT(*) AS row_count FROM vw_products
UNION ALL SELECT 'vw_orders', COUNT(*) FROM vw_orders
UNION ALL SELECT 'vw_order_items', COUNT(*) FROM vw_order_items
UNION ALL SELECT 'vw_reviews', COUNT(*) FROM vw_reviews
UNION ALL SELECT 'vw_payments', COUNT(*) FROM vw_payments;

-- Revenue excluding canceled and unavailable orders (to check the Power BI measure)
SELECT SUM(i.price) AS revenue
FROM vw_order_items i
JOIN vw_orders o ON i.order_id = o.order_id
WHERE o.order_status NOT IN ('canceled', 'unavailable');

-- Result: R$13494400.74 -- matches the Total Revenue measure in Power BI

-- Total orders excluding canceled and unavailable (to check the Power BI measure)
SELECT COUNT(*) AS total_orders
FROM vw_orders
WHERE order_status NOT IN ('canceled', 'unavailable');

-- Result: 98207 -- matches the Total Orders measure in Power BI

-- Average review score (to check the Power BI measure)
SELECT ROUND(AVG(review_score), 2) FROM vw_reviews;

-- Result: 4.09 -- matches the Average Review Score measure in Power BI

/* Power BI measures checked against SQL:
Total Revenue: R$13.49M 
Total Orders: 98,207 
On-Time Delivery Rate: 93.23% (from the on_time_rate query under View 2 in this file)
Average Review Score: 4.09 
Repeat Customer Rate: 3.12% (from the repeat-purchase rate query in 02_data_cleaning.sql) */

-- Orders per year (to check the Dates table in Power BI)
SELECT EXTRACT(YEAR FROM order_purchase_timestamp) AS order_year, COUNT(*) AS total_orders
FROM vw_orders
WHERE order_status NOT IN ('canceled', 'unavailable')
GROUP BY order_year
ORDER BY order_year;

-- Results match the Dates table created in Power BI:
2016	296
2017	44379
2018	53532

-- Check the edge months in Total Revenue chart in Power BI: how many orders and which days 
-- does each month cover?
SELECT TO_CHAR(order_purchase_timestamp, 'YYYY-MM') AS order_month,
       COUNT(*) AS total_orders,
       MIN(order_purchase_timestamp::date) AS first_day,
       MAX(order_purchase_timestamp::date) AS last_day
FROM vw_orders
WHERE order_status NOT IN ('canceled', 'unavailable')
GROUP BY order_month
ORDER BY order_month;

/* Edge months have sparse data. Excluding canceled/unavailable: Sep 2016 has 2 orders,
Oct 2016 has 293 but only covers one week (Oct 3-10), Nov 2016 has 0, Dec 2016 has 1,
Sep 2018 has 1. Revenue chart in Power BI shows Jan 2017 - Aug 2018 only. 

Left these months out of the chart because so few orders (or only one week of data) can't be 
fairly compared with full months and would distort the trend. Cards still include all data. */

-- Edge months, including every order status
SELECT TO_CHAR(order_purchase_timestamp, 'YYYY-MM') AS order_month,
       COUNT(*) AS all_orders,
       COUNT(*) FILTER (WHERE order_status IN ('canceled', 'unavailable')) AS not_completed
FROM vw_orders
WHERE order_purchase_timestamp < '2017-01-01'
   OR order_purchase_timestamp >= '2018-09-01'
GROUP BY order_month
ORDER BY order_month;

/* Checked all statuses: Still low number of orders. E.g. Sep-Oct 2018 has only 20 orders, 
19 canceled or unavailable. Cause not confirmed. */

-- Top 10 categories by revenue (to check the chart in Power BI)
SELECT p.category, SUM(i.price) AS revenue
FROM vw_order_items i
JOIN vw_orders o ON i.order_id = o.order_id
JOIN vw_products p ON i.product_id = p.product_id
WHERE o.order_status NOT IN ('canceled', 'unavailable')
GROUP BY p.category
ORDER BY revenue DESC
LIMIT 10;

-- Results match

-- Top 10 customer states by revenue (to check the chart in Power BI)
SELECT o.customer_state, SUM(i.price) AS revenue
FROM vw_order_items i
JOIN vw_orders o ON i.order_id = o.order_id
WHERE o.order_status NOT IN ('canceled', 'unavailable')
GROUP BY o.customer_state
ORDER BY revenue DESC
LIMIT 10;

-- Results match