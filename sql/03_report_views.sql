-- What the live Power BI screen reads. "Usual" is an average day from the past two weeks.
USE Realtime_Sales;
GO
CREATE OR ALTER VIEW report.clock AS
SELECT CAST(s.live_day AS DATETIME2(0)) AS day_start, ISNULL((SELECT MAX(shop_time) FROM sales.orders WHERE shop_time >= s.live_day), DATEADD(HOUR, 9, CAST(s.live_day AS DATETIME2(0)))) AS shop_now FROM stream.state s;
GO
CREATE OR ALTER VIEW report.headline AS
SELECT CONVERT(CHAR(5), c.shop_now, 108) AS shop_clock, CAST(ISNULL(o.amount, 0) AS FLOAT) AS sales_today, o.orders AS orders_today, u.amount AS usual_sales,
       (SELECT COUNT(*) FROM sales.alerts WHERE ended IS NULL) AS open_alerts, CAST(ISNULL(o.delay_ms, 0) / 1000.0 AS FLOAT) AS delay_seconds,
       (SELECT ISNULL(SUM(repeated), 0) FROM stream.batch_log) AS repeated_messages, (SELECT COUNT(*) FROM stream.rejected) AS rejected_messages
FROM report.clock c
CROSS APPLY (SELECT SUM(amount) AS amount, COUNT(*) AS orders, AVG(CAST(delay_ms AS FLOAT)) AS delay_ms FROM sales.orders WHERE shop_time >= c.day_start) o
CROSS APPLY (SELECT SUM(amount) AS amount FROM sales.usual WHERE minute_of_day < DATEDIFF(MINUTE, c.day_start, c.shop_now)) u;
GO
CREATE OR ALTER VIEW report.half_hours AS
SELECT u.slot, CONVERT(CHAR(5), DATEADD(MINUTE, u.slot * 30, CAST('00:00' AS TIME)), 108) AS half_hour, u.amount AS usual_sales, CAST(ISNULL(o.amount, 0) AS FLOAT) AS sales_today
FROM (SELECT minute_of_day / 30 AS slot, SUM(amount) AS amount FROM sales.usual GROUP BY minute_of_day / 30) u
LEFT JOIN (SELECT DATEDIFF(MINUTE, c.day_start, o.shop_time) / 30 AS slot, SUM(o.amount) AS amount FROM report.clock c JOIN sales.orders o ON o.shop_time >= c.day_start
           GROUP BY DATEDIFF(MINUTE, c.day_start, o.shop_time) / 30) o ON o.slot = u.slot;
GO
CREATE OR ALTER VIEW report.stores AS
SELECT s.store, CAST(ISNULL(o.amount, 0) AS FLOAT) AS sales_today, ISNULL(u.amount, 0) AS usual_sales
FROM sales.stores s CROSS JOIN report.clock c
OUTER APPLY (SELECT SUM(amount) AS amount FROM sales.orders o WHERE o.store_id = s.store_id AND o.shop_time >= c.day_start) o
OUTER APPLY (SELECT SUM(amount) AS amount FROM sales.usual u WHERE u.store_id = s.store_id AND u.minute_of_day < DATEDIFF(MINUTE, c.day_start, c.shop_now)) u;
GO
CREATE OR ALTER VIEW report.products AS
SELECT p.product, CAST(ISNULL(SUM(o.amount), 0) AS FLOAT) AS sales_today
FROM sales.products p CROSS JOIN report.clock c LEFT JOIN sales.orders o ON o.product_id = p.product_id AND o.shop_time >= c.day_start GROUP BY p.product;
GO
CREATE OR ALTER VIEW report.alerts AS
SELECT a.alert_id, CONVERT(CHAR(5), a.started, 108) AS started, s.store,
       CASE a.kind WHEN 'Quiet' THEN 'Much quieter than usual' ELSE 'Much busier than usual' END AS what_happened,
       CAST(a.orders AS VARCHAR(10)) + ' orders, usually ' + CAST(CAST(ROUND(a.usual_orders, 0) AS INT) AS VARCHAR(10)) AS last_30_minutes,
       CASE WHEN a.ended IS NULL THEN 'Happening now' ELSE 'Ended ' + CONVERT(CHAR(5), a.ended, 108) END AS status
FROM sales.alerts a JOIN sales.stores s ON s.store_id = a.store_id;
GO
