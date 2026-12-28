-- Every check should show 0 problems.
USE Realtime_Sales;
GO
SELECT 'No message is still waiting' AS check_name, COUNT(*) AS problems FROM stream.inbox WHERE processed_at IS NULL
UNION ALL SELECT 'Every message is saved, repeated or rejected', ABS((SELECT COUNT(*) FROM stream.inbox WHERE processed_at IS NOT NULL) - (SELECT ISNULL(SUM(saved + repeated + rejected), 0) FROM stream.batch_log))
UNION ALL SELECT 'The log matches the orders saved today', ABS((SELECT ISNULL(SUM(saved), 0) FROM stream.batch_log) - (SELECT COUNT(*) FROM sales.orders o JOIN stream.state s ON o.shop_time >= s.live_day))
UNION ALL SELECT 'The log matches the rejected list', ABS((SELECT ISNULL(SUM(rejected), 0) FROM stream.batch_log) - (SELECT COUNT(*) FROM stream.rejected))
UNION ALL SELECT 'No store has two open alerts', COUNT(*) FROM (SELECT store_id FROM sales.alerts WHERE ended IS NULL GROUP BY store_id HAVING COUNT(*) > 1) x
UNION ALL SELECT 'Every order amount is quantity times price', COUNT(*) FROM sales.orders o JOIN sales.products p ON p.product_id = o.product_id WHERE o.amount <> o.quantity * p.unit_price;
GO
