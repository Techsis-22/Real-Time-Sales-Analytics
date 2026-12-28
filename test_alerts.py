"""Marks the alert rule on simulated days it was not tuned on.

100 ordinary days: every alert is a false alarm.
100 problem days: were both hidden problems caught, and how fast?
"""
import json
from datetime import date, timedelta
from multiprocessing import Pool
from pathlib import Path
import numpy as np
from database import connect
from simulator import CLOSE, INCIDENTS, OPEN, make_day

HERE = Path(__file__).parent
QUIET, BUSY, MINIMUM = 0.35, 2.0, 20  # the same rule as sql/02_process.sql


def count_orders(task):
    seed, incidents = task
    count = np.zeros((7, 24 * 60))
    for order in make_day(date(2030, 1, 1), seed, incidents):
        count[order["store_id"], order["shop_time"].hour * 60 + order["shop_time"].minute] += 1
    return count


def find_alerts(count, usual):
    alerts = []
    for store in range(1, 7):
        before = None
        for check in range(OPEN + 5, CLOSE, 5):
            expected, seen = usual[store, check - 30:check].sum(), count[store, check - 30:check].sum()
            now = None if expected < MINIMUM else "Quiet" if seen <= QUIET * expected else "Busy" if seen >= BUSY * expected else None
            if now and now != before:
                alerts.append((store, now, check))
            before = now
    return alerts


def main():
    usual = np.zeros((7, 24 * 60))
    with connect() as db:
        for store, minute, orders in db.execute("SELECT store_id, minute_of_day, orders FROM sales.usual"):
            usual[store, minute] = orders
    with Pool(3) as pool:
        ordinary = pool.map(count_orders, [(20000 + n, ()) for n in range(100)])
        problem = pool.map(count_orders, [(30000 + n, INCIDENTS) for n in range(100)])
    result = {"note": "Simulated data", "false_alarms_on_100_ordinary_days": sum(len(find_alerts(day, usual)) for day in ordinary)}
    for name, store, kind, start, end in (("kano_silent", 3, "Quiet", 13 * 60, 14 * 60 + 30), ("lagos_surge", 1, "Busy", 17 * 60, 18 * 60)):
        waits = [min((t - start for s, k, t in find_alerts(day, usual) if s == store and k == kind and start <= t <= end), default=None) for day in problem]
        found = [w for w in waits if w is not None]
        result[name] = {"caught_on_100_days": len(found), "usual_minutes_to_alert": float(np.median(found)), "slowest_minutes": int(max(found))}
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "alert_test.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
