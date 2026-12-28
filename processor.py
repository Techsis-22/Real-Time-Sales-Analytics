"""Processes new messages twice a second and checks the stores. Stop it with Ctrl+C.

It can be stopped at any moment and started again: waiting messages stay in the inbox,
and no order can be counted twice.
"""
import argparse
import time
from database import connect


def main(stop_when_idle):
    db = connect()
    quiet_since, total = time.perf_counter(), 0
    print("Waiting for sales...", flush=True)
    while True:
        count = db.execute("SET NOCOUNT ON; EXEC stream.process_inbox").fetchval()
        db.commit()
        if count:
            db.execute("EXEC stream.check_stores")
            db.commit()
            total += count
            quiet_since = time.perf_counter()
        elif stop_when_idle and time.perf_counter() - quiet_since > stop_when_idle:
            print(f"No new messages for {stop_when_idle} seconds. Processed {total:,}.")
            return
        time.sleep(0.5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--stop-when-idle", type=float, default=0, help="stop after this many quiet seconds (default: never)")
    try:
        main(parser.parse_args().stop_when_idle)
    except KeyboardInterrupt:
        print("Stopped.")
