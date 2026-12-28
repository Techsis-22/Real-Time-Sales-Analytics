-- Creates the database. All sales in this project are SIMULATED.
IF DB_ID('Realtime_Sales') IS NULL CREATE DATABASE Realtime_Sales;
GO
-- Lets the live screen read while new sales are being saved. Without this, they block each other.
ALTER DATABASE Realtime_Sales SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO
USE Realtime_Sales;
GO
IF SCHEMA_ID('stream') IS NULL EXEC('CREATE SCHEMA stream');
IF SCHEMA_ID('sales') IS NULL EXEC('CREATE SCHEMA sales');
IF SCHEMA_ID('report') IS NULL EXEC('CREATE SCHEMA report');
GO
DROP TABLE IF EXISTS sales.alerts, sales.usual, sales.orders, sales.stores, sales.products, stream.rejected, stream.batch_log, stream.inbox, stream.state;

CREATE TABLE sales.stores (store_id INT PRIMARY KEY, store NVARCHAR(40) NOT NULL);
CREATE TABLE sales.products (product_id INT PRIMARY KEY, product NVARCHAR(40) NOT NULL, unit_price DECIMAL(12,2) NOT NULL);

-- Every message lands here first, exactly as it was sent
CREATE TABLE stream.inbox (
    message_id BIGINT IDENTITY PRIMARY KEY, body NVARCHAR(1000) NOT NULL,
    received_at DATETIME2(3) NOT NULL DEFAULT SYSUTCDATETIME(), processed_at DATETIME2(3) NULL);
CREATE INDEX ix_waiting ON stream.inbox (message_id) WHERE processed_at IS NULL;

-- Messages that could not be trusted, with the reason
CREATE TABLE stream.rejected (message_id BIGINT PRIMARY KEY, reason VARCHAR(60) NOT NULL, body NVARCHAR(1000) NOT NULL);

CREATE TABLE stream.batch_log (
    batch_id INT IDENTITY PRIMARY KEY, finished_at DATETIME2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
    messages INT NOT NULL, saved INT NOT NULL, repeated INT NOT NULL, rejected INT NOT NULL, delay_ms INT NOT NULL);

-- One row per order. The primary key makes it impossible to count an order twice.
CREATE TABLE sales.orders (
    order_id VARCHAR(40) PRIMARY KEY, store_id INT NOT NULL REFERENCES sales.stores, product_id INT NOT NULL REFERENCES sales.products,
    quantity INT NOT NULL CHECK (quantity > 0), amount DECIMAL(14,2) NOT NULL CHECK (amount > 0),
    shop_time DATETIME2(0) NOT NULL, delay_ms INT NULL);
CREATE INDEX ix_time ON sales.orders (shop_time, store_id) INCLUDE (amount, product_id);

-- What a normal day looks like, learned from the past two weeks
CREATE TABLE sales.usual (store_id INT NOT NULL, minute_of_day INT NOT NULL, orders FLOAT NOT NULL, amount FLOAT NOT NULL, PRIMARY KEY (store_id, minute_of_day));

CREATE TABLE sales.alerts (
    alert_id INT IDENTITY PRIMARY KEY, store_id INT NOT NULL REFERENCES sales.stores, kind VARCHAR(20) NOT NULL,
    started DATETIME2(0) NOT NULL, ended DATETIME2(0) NULL, orders INT NOT NULL, usual_orders FLOAT NOT NULL);

-- Where the live day has got to
CREATE TABLE stream.state (id INT PRIMARY KEY CHECK (id = 1), live_day DATE NOT NULL, last_check DATETIME2(0) NOT NULL);
GO
INSERT INTO sales.stores VALUES (1, 'Lagos'), (2, 'Abuja'), (3, 'Kano'), (4, 'Port Harcourt'), (5, 'Ibadan'), (6, 'Enugu');
INSERT INTO sales.products VALUES (1, 'Rice 5 kg', 9500), (2, 'Cooking oil 3 L', 8200), (3, 'Noodles carton', 7800), (4, 'Milk powder', 4300), (5, 'Bread', 1500),
    (6, 'Bottled water pack', 2400), (7, 'Soap pack', 3100), (8, 'Phone charger', 5500), (9, 'Rechargeable fan', 42000), (10, 'School bag', 14500);
GO
