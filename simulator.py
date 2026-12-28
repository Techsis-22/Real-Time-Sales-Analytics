"""Makes SIMULATED sales for six shops. None of this is real data.

The live day hides problems on purpose, so the system can be marked against known answers:
  Kano sells nothing from 13:00 to 14:30, as if its card machines failed.
  Lagos has three times its usual orders from 17:00 to 18:00, as if a promotion took off.
  2 in 100 messages are sent twice, 5 in 100 arrive late, and some are broken.

  python simulator.py --history   fills in the past 14 days and resets the live day
  python simulator.py --live      sends one shop day (09:00 to 21:00) in about 3 minutes
"""
import argparse
import json
import time
from datetime import date, datetime, timedelta
from pathlib import Path
import numpy as np
from database import connect

HERE = Path(__file__).parent
OPEN, CLOSE = 9 * 60, 21 * 60  # minutes after midnight
STORE_ORDERS = {1: 1100, 2: 800, 3: 650, 4: 600, 5: 550, 6: 500}  # usual orders in a day
PRICES = {1: 9500, 2: 8200, 3: 7800, 4: 4300, 5: 1500, 6: 2400, 7: 3100, 8: 5500, 9: 42000, 10: 14500}
POPULARITY = [0.13, 0.11, 0.13, 0.10, 0.20, 0.14, 0.09, 0.05, 0.015, 0.035]
INCIDENTS = [(3, 13 * 60, 14 * 60 + 30, 0.0), (1, 17 * 60, 18 * 60, 3.0)]  # store, from, to, times usual


def make_day(day, seed, incidents=()):
    """Returns the orders of one day, sorted by time."""
    rng = np.random.default_rng(seed)
    minutes = np.arange(OPEN, CLOSE)
    curve = 0.6 + np.exp(-((minutes - 13 * 60) / 70) ** 2) + 1.3 * np.exp(-((minutes - 18 * 60) / 80) ** 2)
    curve = curve / curve.sum()
    orders = []
    for store, usual in STORE_ORDERS.items():
        rate = usual * curve * rng.normal(1, 0.08)  # every store has slightly better and worse days
        for where, start, end, times in incidents:
            if where == store:
                rate = np.where((minutes >= start) & (minutes < end), rate * times, rate)
        for minute, count in zip(minutes, rng.poisson(rate)):
            for _ in range(count):
                product = int(rng.choice(10, p=POPULARITY)) + 1
                when = datetime.combine(day, datetime.min.time()) + timedelta(minutes=int(minute), seconds=int(rng.integers(60)))
                orders.append({"store_id": store, "product_id": product, "quantity": int(rng.choice([1, 2, 3], p=[0.7, 0.2, 0.1])), "unit_price": PRICES[product], "shop_time": when})
    orders.sort(key=lambda o: o["shop_time"])
    for number, order in enumerate(orders, 1):
        order["order_id"] = f"{day:%Y%m%d}-{number:05d}"
    return orders


def fill_history(live_day):
    with connect() as db:
        for table in ("stream.batch_log", "stream.rejected", "stream.inbox", "stream.state", "sales.alerts", "sales.usual", "sales.orders"):
            db.execute(f"DELETE FROM {table}")
        cursor = db.cursor()
        cursor.fast_executemany = True
        for back in range(14, 0, -1):
            cursor.executemany("INSERT INTO sales.orders (order_id, store_id, product_id, quantity, amount, shop_time) VALUES (?, ?, ?, ?, ?, ?)",
                               [(o["order_id"], o["store_id"], o["product_id"], o["quantity"], o["quantity"] * o["unit_price"], o["shop_time"]) for o in make_day(live_day - timedelta(days=back), 100 + back)])
        # A usual day: the average of each half hour, spread evenly over its minutes
        db.execute("""
            WITH slots AS (SELECT store_id, DATEDIFF(MINUTE, CAST(shop_time AS DATE), shop_time) / 30 AS slot, COUNT(*) / 14.0 / 30 AS orders, SUM(amount) / 14.0 / 30 AS amount
                           FROM sales.orders GROUP BY store_id, DATEDIFF(MINUTE, CAST(shop_time AS DATE), shop_time) / 30)
            INSERT INTO sales.usual SELECT s.store_id, s.slot * 30 + n.value, s.orders, s.amount FROM slots s CROSS JOIN GENERATE_SERIES(0, 29) n""")
        db.execute("INSERT INTO stream.state VALUES (1, ?, DATEADD(HOUR, 9, CAST(? AS DATETIME2(0))))", live_day, live_day)
        total = db.execute("SELECT COUNT(*) FROM sales.orders").fetchval()
        db.commit()
    print(f"History ready: {total:,} simulated orders over 14 days. Live day: {live_day}")


def make_messages(orders, seed=7):
    """Turns orders into messages, adding the faults a real feed would have. Returns (send time, text)."""
    rng = np.random.default_rng(seed)
    messages, faults = [], {"sent_twice": 0, "late": 0, "broken": 0}
    for order in orders:
        text = json.dumps({**order, "shop_time": order["shop_time"].isoformat()})
        send = order["shop_time"]
        if rng.random() < 0.05:
            send += timedelta(seconds=int(rng.integers(30, 180)))
            faults["late"] += 1
        messages.append((send, text))
        if rng.random() < 0.02:
            messages.append((send + timedelta(seconds=int(rng.integers(1, 120))), text))
            faults["sent_twice"] += 1
        if rng.random() < 0.005:
            bad = json.loads(text)
            bad["order_id"] = "BROKEN-" + bad["order_id"]
            kind = rng.integers(4)
            if kind == 0:
                bad["quantity"] = -1
            elif kind == 1:
                bad["store_id"] = 99
            elif kind == 2:
                del bad["unit_price"]
            messages.append((send, json.dumps(bad)[:40] if kind == 3 else json.dumps(bad)))
            faults["broken"] += 1
    messages.sort(key=lambda m: m[0])
    return messages, faults


def send_live(minutes_per_second):
    with connect() as db:
        live_day = db.execute("SELECT live_day FROM stream.state").fetchval()
        if db.execute("SELECT COUNT(*) FROM stream.inbox").fetchval():
            print("This live day was already sent. Run --history first to start again.")
            return
        orders = make_day(live_day, 2026, INCIDENTS)
        messages, faults = make_messages(orders)
        truth = {"note": "Simulated data", "orders": len(orders), "amount": sum(o["quantity"] * o["unit_price"] for o in orders), "messages": len(messages), **faults}
        (HERE / "results").mkdir(exist_ok=True)
        (HERE / "results" / "what_was_sent.json").write_text(json.dumps(truth, indent=2))
        cursor, began, sent = db.cursor(), time.perf_counter(), 0
        opening = datetime.combine(live_day, datetime.min.time()) + timedelta(minutes=OPEN)
        while sent < len(messages):
            clock = opening + timedelta(minutes=(time.perf_counter() - began) * minutes_per_second)
            ready = []
            while sent + len(ready) < len(messages) and messages[sent + len(ready)][0] <= clock:
                ready.append((messages[sent + len(ready)][1],))
            if ready:
                cursor.executemany("INSERT INTO stream.inbox (body) VALUES (?)", ready)
                db.commit()
                sent += len(ready)
            time.sleep(0.1)
    print(f"Sent {sent:,} messages in {time.perf_counter() - began:.0f} seconds")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--history", action="store_true")
    parser.add_argument("--live", action="store_true")
    parser.add_argument("--speed", type=float, default=4, help="shop minutes per real second (default 4)")
    args = parser.parse_args()
    if args.history:
        fill_history(date.today())
    if args.live:
        send_live(args.speed)
