"""Checks that the live screen stays fast while sales are being saved.

First with an unfinished save holding locks, then during a fast live day.
"""
import threading
import time
from datetime import date
from database import connect
from processor import main as process
from simulator import fill_history, send_live

VIEWS = ["headline", "half_hours", "stores", "products", "alerts"]


def read_screen(times, stop, pause):
    db = connect()
    db.timeout = 10
    while not stop.is_set():
        began = time.perf_counter()
        for view in VIEWS:
            db.execute(f"SELECT * FROM report.{view}").fetchall()
        db.commit()
        times.append(time.perf_counter() - began)
        stop.wait(pause)


def main():
    fill_history(date.today())
    writer = connect()
    writer.execute("UPDATE sales.orders SET quantity = quantity")  # a big save that has not finished
    times, stop = [], threading.Event()
    reader = threading.Thread(target=read_screen, args=(times, stop, 0.5))
    reader.start()
    time.sleep(6)
    stop.set()
    reader.join()
    writer.rollback()
    print(f"{'PASS' if len(times) > 3 else 'FAIL'}  Screen read {len(times)} times during an unfinished save, slowest {max(times, default=99):.2f} seconds")

    times, stop = [], threading.Event()
    reader = threading.Thread(target=read_screen, args=(times, stop, 1))
    worker = threading.Thread(target=process, args=(4,))
    worker.start()
    reader.start()
    send_live(24)
    worker.join()
    stop.set()
    reader.join()
    print(f"{'PASS' if max(times) < 3 else 'FAIL'}  Screen read {len(times)} times during a live day, usually {sorted(times)[len(times) // 2]:.2f} seconds, slowest {max(times):.2f}")


if __name__ == "__main__":
    main()
