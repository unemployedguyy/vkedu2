import os
import time
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import psycopg
import pyarrow as pa
from deltalake import DeltaTable, write_deltalake

PATH = os.getenv("HISTORY_PATH", "/lake/account_history")
SCHEMA = pa.schema([
    ("event_id", pa.int64()), ("account_id", pa.int64()), ("owner_name", pa.string()),
    ("valid_from", pa.timestamp("us", tz="UTC")), ("valid_to", pa.timestamp("us", tz="UTC")),
])


def materialize(events):
    versions = {}
    if Path(PATH, "_delta_log").exists():
        versions = {r["event_id"]: r for r in DeltaTable(PATH).to_pyarrow_table().to_pylist()}
    for event, account, owner, start in events:
        versions[event] = dict(event_id=event, account_id=account, owner_name=owner,
                               valid_from=start, valid_to=None)
    groups = defaultdict(list)
    for row in versions.values():
        groups[row["account_id"]].append(row)
    for rows in groups.values():
        rows.sort(key=lambda r: r["valid_from"])
        for current, following in zip(rows, rows[1:]):
            current["valid_to"] = following["valid_from"]
        rows[-1]["valid_to"] = None
    write_deltalake(PATH, pa.Table.from_pylist(list(versions.values()), schema=SCHEMA), mode="overwrite")


def main():
    with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as db:
        while True:
            with db.transaction():
                events = db.execute("""SELECT event_id,account_id,owner_name,effective_at
                    FROM change_queue WHERE NOT delivered ORDER BY event_id LIMIT 100 FOR UPDATE""").fetchall()
                if events:
                    materialize(events)
                    db.execute("UPDATE change_queue SET delivered=true WHERE event_id=ANY(%s)",
                               ([row[0] for row in events],))
                    print("Processed events:", len(events))
            time.sleep(2)


if __name__ == "__main__":
    import sys
    if len(sys.argv) == 3:
        key, point = int(sys.argv[1]), datetime.fromisoformat(sys.argv[2])
        if point.tzinfo is None:
            point = point.replace(tzinfo=timezone.utc)
        for row in DeltaTable(PATH).to_pyarrow_table().to_pylist():
            if row["account_id"] == key and row["valid_from"] <= point and (
                    row["valid_to"] is None or point < row["valid_to"]):
                print(row["owner_name"])
    else:
        main()

