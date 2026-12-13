"""SQLite storage for probe samples and status-change events.

Timestamps are stored as ISO 8601 strings in UTC, produced by Python, so the
whole program uses a single clock and time zone.
"""

from __future__ import annotations

import sqlite3
from datetime import UTC, datetime, timedelta
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS samples (
    id               INTEGER PRIMARY KEY,
    ts               TEXT    NOT NULL,
    target           TEXT    NOT NULL,
    status           TEXT    NOT NULL CHECK (status IN ('ONLINE', 'DEGRADED', 'OFFLINE')),
    loss_pct         REAL    NOT NULL,
    avg_rtt_ms       REAL,
    handshake_age_s  INTEGER
);
CREATE INDEX IF NOT EXISTS samples_ts_idx ON samples (ts);

CREATE TABLE IF NOT EXISTS events (
    id          INTEGER PRIMARY KEY,
    ts          TEXT NOT NULL,
    target      TEXT NOT NULL,
    old_status  TEXT,
    new_status  TEXT NOT NULL
);
"""


def utc_now() -> datetime:
    return datetime.now(UTC)


class Storage:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(path)
        self._conn.executescript(SCHEMA)

    def close(self) -> None:
        self._conn.close()

    def record_sample(
        self,
        ts: datetime,
        target: str,
        status: str,
        loss_pct: float,
        avg_rtt_ms: float | None,
        handshake_age_s: int | None,
    ) -> None:
        # "with conn" wraps the statement in a transaction (commit/rollback).
        with self._conn:
            self._conn.execute(
                "INSERT INTO samples (ts, target, status, loss_pct, avg_rtt_ms, handshake_age_s)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (ts.isoformat(), target, status, loss_pct, avg_rtt_ms, handshake_age_s),
            )

    def record_event(self, ts: datetime, target: str, old: str | None, new: str) -> None:
        with self._conn:
            self._conn.execute(
                "INSERT INTO events (ts, target, old_status, new_status) VALUES (?, ?, ?, ?)",
                (ts.isoformat(), target, old, new),
            )

    def last_status(self, target: str) -> str | None:
        row = self._conn.execute(
            "SELECT status FROM samples WHERE target = ? ORDER BY id DESC LIMIT 1", (target,)
        ).fetchone()
        return row[0] if row else None

    def purge_older_than(self, days: int, now: datetime) -> int:
        """Delete samples older than `days`; events are kept as history."""
        cutoff = (now - timedelta(days=days)).isoformat()
        with self._conn:
            cursor = self._conn.execute("DELETE FROM samples WHERE ts < ?", (cutoff,))
        return cursor.rowcount

    def count(self, table: str) -> int:
        if table not in {"samples", "events"}:
            raise ValueError(f"unknown table: {table}")
        return self._conn.execute(f"SELECT count(*) FROM {table}").fetchone()[0]
