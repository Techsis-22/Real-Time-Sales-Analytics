-- The live part: reads waiting messages, keeps the good ones and watches for trouble.
USE Realtime_Sales;
GO
-- Takes up to 2,000 waiting messages. Either everything in the batch is saved, or nothing is.
CREATE OR ALTER PROCEDURE stream.process_inbox AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRANSACTION;

    SELECT TOP (2000) message_id, body, received_at, CASE WHEN ISJSON(body) = 1 THEN body END AS good_json
    INTO #batch FROM stream.inbox WITH (UPDLOCK, READPAST) WHERE processed_at IS NULL ORDER BY message_id;

    SELECT b.message_id, b.body, b.received_at, j.order_id, j.shop_time, j.quantity, j.unit_price, s.store_id, p.product_id,
           CASE WHEN b.good_json IS NULL THEN 'Message is damaged'
                WHEN j.order_id IS NULL OR j.shop_time IS NULL THEN 'Order number or time is missing'
                WHEN s.store_id IS NULL THEN 'Unknown store'
                WHEN p.product_id IS NULL THEN 'Unknown product'
                WHEN j.quantity IS NULL OR j.quantity <= 0 THEN 'Quantity is missing or not above zero'
                WHEN j.unit_price IS NULL OR j.unit_price <= 0 THEN 'Price is missing or not above zero' END AS reason
    INTO #checked
    FROM #batch b
    CROSS APPLY (SELECT NULLIF(JSON_VALUE(good_json, '$.order_id'), '') AS order_id, TRY_CONVERT(DATETIME2(0), JSON_VALUE(good_json, '$.shop_time')) AS shop_time,
                        TRY_CONVERT(INT, JSON_VALUE(good_json, '$.store_id')) AS store_id, TRY_CONVERT(INT, JSON_VALUE(good_json, '$.product_id')) AS product_id,
                        TRY_CONVERT(INT, JSON_VALUE(good_json, '$.quantity')) AS quantity, TRY_CONVERT(DECIMAL(12,2), JSON_VALUE(good_json, '$.unit_price')) AS unit_price) j
    LEFT JOIN sales.stores s ON s.store_id = j.store_id
    LEFT JOIN sales.products p ON p.product_id = j.product_id;

    INSERT INTO stream.rejected (message_id, reason, body) SELECT message_id, reason, body FROM #checked WHERE reason IS NOT NULL;
    DECLARE @rejected INT = @@ROWCOUNT;

    -- The same order can be sent twice: keep the first copy only
    INSERT INTO sales.orders (order_id, store_id, product_id, quantity, amount, shop_time, delay_ms)
    SELECT order_id, store_id, product_id, quantity, quantity * unit_price, shop_time, DATEDIFF(MILLISECOND, received_at, SYSUTCDATETIME())
    FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY message_id) AS copy_no FROM #checked WHERE reason IS NULL) c
    WHERE copy_no = 1 AND NOT EXISTS (SELECT 1 FROM sales.orders o WHERE o.order_id = c.order_id);
    DECLARE @saved INT = @@ROWCOUNT, @messages INT = (SELECT COUNT(*) FROM #batch);

    UPDATE i SET processed_at = SYSUTCDATETIME() FROM stream.inbox i JOIN #batch b ON b.message_id = i.message_id;
    IF @messages > 0
        INSERT INTO stream.batch_log (messages, saved, repeated, rejected, delay_ms)
        SELECT @messages, @saved, @messages - @saved - @rejected, @rejected, DATEDIFF(MILLISECOND, MIN(received_at), SYSUTCDATETIME()) FROM #batch;
    COMMIT;
    SELECT @messages AS messages;
END;
GO
-- Every 5 shop minutes, compares each store's last 30 minutes with a usual day.
--   Quiet: 35% of usual orders or fewer.  Busy: twice the usual orders or more.
--   Stores are only judged when at least 20 orders would be usual.
CREATE OR ALTER PROCEDURE stream.check_stores AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @day DATETIME2(0), @check DATETIME2(0), @now DATETIME2(0);
    SELECT @day = live_day, @check = DATEADD(MINUTE, 5, last_check) FROM stream.state;
    SELECT @now = MAX(shop_time) FROM sales.orders WHERE shop_time >= @day;
    WHILE @check <= @now
    BEGIN
        BEGIN TRANSACTION;
        SELECT s.store_id, x.orders, u.usual_orders,
               CASE WHEN u.usual_orders < 20 THEN NULL WHEN x.orders <= 0.35 * u.usual_orders THEN 'Quiet' WHEN x.orders >= 2.0 * u.usual_orders THEN 'Busy' END AS kind
        INTO #look
        FROM sales.stores s
        CROSS APPLY (SELECT COUNT(*) AS orders FROM sales.orders o WHERE o.store_id = s.store_id AND o.shop_time >= DATEADD(MINUTE, -30, @check) AND o.shop_time < @check) x
        CROSS APPLY (SELECT ISNULL(SUM(orders), 0) AS usual_orders FROM sales.usual u WHERE u.store_id = s.store_id
                     AND u.minute_of_day >= DATEDIFF(MINUTE, @day, @check) - 30 AND u.minute_of_day < DATEDIFF(MINUTE, @day, @check)) u;

        UPDATE a SET ended = @check FROM sales.alerts a JOIN #look l ON l.store_id = a.store_id WHERE a.ended IS NULL AND (l.kind IS NULL OR l.kind <> a.kind);
        INSERT INTO sales.alerts (store_id, kind, started, orders, usual_orders)
        SELECT store_id, kind, @check, orders, usual_orders FROM #look l
        WHERE kind IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sales.alerts a WHERE a.store_id = l.store_id AND a.ended IS NULL);
        UPDATE stream.state SET last_check = @check;
        COMMIT;
        DROP TABLE #look;
        SET @check = DATEADD(MINUTE, 5, @check);
    END;
END;
GO
