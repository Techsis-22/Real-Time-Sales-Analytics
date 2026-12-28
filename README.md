# Real-Time Sales Analytics

**A live sales screen that updates itself, and spots trouble in a shop within minutes.** Sales arrive second by second, SQL Server checks and stores them, and Power BI refreshes every 3 seconds.

> **The data is simulated.** The shops and sales are made up by a Python script. That is on purpose: because I know exactly what was sent, I can prove whether the system gets it right.

**Tools:** Python, SQL Server (T-SQL), Power BI (DirectQuery)

![The live screen during a simulated day](live.gif)

## How it works

```mermaid
flowchart LR
    A[Simulator<br/>six shops] --> B[Inbox table]
    B --> C{Check each<br/>message}
    C -->|good| D[Orders]
    C -->|sent twice| E[Counted, not saved]
    C -->|broken| F[Rejected<br/>with a reason]
    D --> G[Compare each shop<br/>with a usual day]
    G --> H[Alerts]
    D --> I[Live Power BI screen]
    H --> I
```

| Part | File | What it does |
|---|---|---|
| Simulate | [`simulator.py`](simulator.py) | Sends one shop day in 3 minutes, with faults and two hidden problems |
| Process | [`processor.py`](processor.py), [`sql/02_process.sql`](sql/02_process.sql) | Handles new messages twice a second and raises alerts |
| Show | [`realtime-sales.pbix`](realtime-sales.pbix), [`sql/03_report_views.sql`](sql/03_report_views.sql) | The live screen, which reads straight from SQL Server |
| Test | [`test_live.py`](test_live.py), [`test_alerts.py`](test_alerts.py), [`test_screen.py`](test_screen.py), [`sql/04_checks.sql`](sql/04_checks.sql) | Marks the system against what was really sent |

## Does it work?

### Nothing lost, nothing counted twice

I shut the processor down without warning in the middle of the day, then started it again:

| | Really sent | System recorded |
|---|---|---|
| Orders | 4,229 | 4,229 |
| Sales | ₦34,586,800 | ₦34,586,800 |
| Messages sent twice | 83 | 83 |
| Broken messages | 17 | 17 |

### It catches trouble

Two problems are hidden in the live day: Kano stops selling at 13:00, as if its card machines failed, and Lagos triples its orders at 17:00. I tested the alert rule on 200 new simulated days:

| Test | Result |
|---|---|
| Kano going silent | Caught on 100 of 100 days, usually after 20 shop minutes |
| Lagos surge | Caught on 100 of 100 days, usually after 15 shop minutes |
| False alarms | 6 in 100 ordinary days |

My first rule gave almost one false alarm a day, because it judged shops on too few orders. It now judges a shop only when at least 20 orders would be usual in 30 minutes.

### The screen stays fast

The first version froze. The live screen and the incoming sales were blocking each other, and waiting requests piled up until the server was full. I turned on a SQL Server setting (read committed snapshot) that lets the screen read the last saved version while new sales are being written. The whole screen now usually reads in 0.03 seconds during a live day, and stayed under 0.2 seconds while a large save was still open.

## Design choices

- **The inbox comes first.** Messages wait there safely if the processor stops.
- **One order, one row.** The order number is the primary key, so a repeat cannot be saved.
- **All or nothing.** Each batch is saved completely or not at all.
- **Rejected messages are kept,** so someone can find out what went wrong.
- **Compared with a usual day.** Low sales at 09:30 are normal. The same number at 18:00 is not.

## Limits

- The sales are simulated, so the figures say nothing about real shops. Real problems would be messier than the two I planted.
- In quiet hours the smaller shops are not judged, because too few orders are expected.
- "Usual" is an average of the past 14 days. A real shop would also need to allow for weekends and holidays.
- It runs on one computer and handles about 24 messages a second in the demo. A large chain would need a message service such as Kafka or Azure Event Hubs.

## Run it yourself

1. Run `pip install -r requirements.txt`, then SQL scripts 01 to 03 in order.
2. Run `python simulator.py --history` to create the past 14 days.
3. Open `realtime-sales.pbix`. It needs the database on `localhost\SQLEXPRESS`.
4. In one window run `python processor.py`. In another run `python simulator.py --live`.
5. Watch the screen for 3 minutes.

To repeat the tests, close Power BI, then run `python test_live.py`, `python test_alerts.py` and `python test_screen.py`.
