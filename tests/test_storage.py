from datetime import UTC, datetime, timedelta

import pytest

from netprobe.storage import Storage

NOW = datetime(2026, 12, 11, 12, 0, tzinfo=UTC)


@pytest.fixture
def storage(tmp_path):
    db = Storage(tmp_path / "sub" / "netprobe.db")  # parent dir is created
    yield db
    db.close()


def test_schema_creation_is_idempotent(tmp_path):
    Storage(tmp_path / "x.db").close()
    Storage(tmp_path / "x.db").close()  # second run must not fail


def test_last_status_tracks_latest_sample(storage):
    assert storage.last_status("10.200.0.2") is None
    storage.record_sample(NOW, "10.200.0.2", "ONLINE", 0.0, 0.1, 5)
    storage.record_sample(NOW, "10.200.0.2", "OFFLINE", 100.0, None, None)
    assert storage.last_status("10.200.0.2") == "OFFLINE"


def test_invalid_status_is_rejected(storage):
    with pytest.raises(Exception, match="CHECK constraint"):
        storage.record_sample(NOW, "10.200.0.2", "BROKEN", 0.0, None, None)


def test_purge_deletes_only_old_samples(storage):
    storage.record_sample(NOW - timedelta(days=8), "t", "ONLINE", 0.0, 1.0, 1)
    storage.record_sample(NOW - timedelta(days=6), "t", "ONLINE", 0.0, 1.0, 1)
    storage.record_event(NOW - timedelta(days=30), "t", None, "ONLINE")

    assert storage.purge_older_than(7, NOW) == 1
    assert storage.count("samples") == 1
    assert storage.count("events") == 1  # events are kept as history


def test_timestamps_are_utc_iso8601(storage, tmp_path):
    storage.record_sample(NOW, "t", "ONLINE", 0.0, 1.0, 1)
    ts = storage._conn.execute("SELECT ts FROM samples").fetchone()[0]
    assert ts == "2026-12-11T12:00:00+00:00"
