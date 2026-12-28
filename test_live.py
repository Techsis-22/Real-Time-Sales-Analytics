"""Runs a fast live day (30 seconds), kills the processor halfway, restarts it, and marks the result.

Because the sales are simulated, the right answers are known exactly.
"""
import json
import subprocess
import sys
import time
from datetime import date
from pathlib import Path
from database import connect
from simulator import INCIDENTS, fill_history

HERE = Path(__file__).parent


def run(*args):
    return subprocess.Popen([sys.executable, *args], cwd=HERE)


def main():
    fill_history(date.today())
    sender, worker = run("simulator.py", "--live", "--speed", "24"), run("processor.py")
    time.sleep(14)
    worker.kill()
    worker.wait()
    print("Processor killed halfway through the day", flush=True)
    time.sleep(3)
    with connect() as db:
        print(f"Messages waiting while it was down: {db.execute('SELECT COUNT(*) FROM stream.inbox WHERE processed_at IS NULL').fetchval():,}", flush=True)
    worker = run("processor.py", "--stop-when-idle", "4")
    sender.wait()
    worker.wait()

    sent = json.loads((HERE / "results" / "what_was_sent.json").read_text())
    with connect() as db:
        orders, amount = db.execute("SELECT COUNT(*), SUM(amount) FROM sales.orders WHERE shop_time >= (SELECT live_day FROM stream.state)").fetchone()
        repeated, rejected = db.execute("SELECT SUM(repeated), SUM(rejected) FROM stream.batch_log").fetchone()
        alerts = db.execute("SELECT store, started, what_happened, last_30_minutes, status FROM report.alerts ORDER BY alert_id").fetchall()
    tests = [("Orders", orders, sent["orders"]), ("Sales in naira", int(amount), sent["amount"]), ("Repeated messages", repeated, sent["sent_twice"]), ("Broken messages", rejected, sent["broken"])]
    for name, found, expected in tests:
        print(f"{'PASS' if found == expected else 'FAIL'}  {name}: system {found:,}, sent {expected:,}")
    print(f"Hidden problems: {len(INCIDENTS)}. Alerts:")
    for alert in alerts:
        print("  ", *alert, sep=" | ")


if __name__ == "__main__":
    main()
