"""Tests for the probe loop logic, with the network probes replaced by fakes."""

import asyncio

import pytest

import netprobe.__main__ as cli
from netprobe.probes import PingResult, Status


@pytest.fixture
def args(tmp_path):
    return cli.parse_args(["--db", str(tmp_path / "n.db"), "--once"])


@pytest.fixture
def fake_network(monkeypatch):
    """Replace the real probes; set .ping to choose the next result."""

    class Fake:
        ping = PingResult(loss_pct=0.0, avg_rtt_ms=0.1)

    async def fake_ping(namespace, target, count):
        return Fake.ping

    async def fake_handshake(namespace, interface, now):
        return 3

    monkeypatch.setattr(cli, "probe_ping", fake_ping)
    monkeypatch.setattr(cli, "probe_handshake", fake_handshake)
    return Fake


def run(args, storage):
    return asyncio.run(cli.run_once(args, storage))


def test_status_changes_create_events(args, fake_network):
    storage = cli.Storage(args.db)
    assert run(args, storage) is Status.ONLINE  # UNKNOWN -> ONLINE
    assert run(args, storage) is Status.ONLINE  # no change
    fake_network.ping = PingResult(loss_pct=100.0, avg_rtt_ms=None)
    assert run(args, storage) is Status.OFFLINE  # ONLINE -> OFFLINE

    assert storage.count("samples") == 3
    events = storage._conn.execute("SELECT old_status, new_status FROM events").fetchall()
    assert events == [(None, "ONLINE"), ("ONLINE", "OFFLINE")]
    storage.close()


@pytest.mark.parametrize(
    ("loss", "code"), [(0.0, 0), (33.3, 1), (100.0, 2)], ids=["online", "degraded", "offline"]
)
def test_once_exit_code_reflects_health(args, fake_network, loss, code):
    fake_network.ping = PingResult(loss_pct=loss, avg_rtt_ms=None)
    assert cli.main(["--db", str(args.db), "--once"]) == code


def test_env_variables_provide_defaults(monkeypatch):
    monkeypatch.setenv("NETPROBE_TARGET", "192.0.2.1")
    monkeypatch.setenv("NETPROBE_INTERVAL", "30")
    args = cli.parse_args([])
    assert args.target == "192.0.2.1"
    assert args.interval == 30


def test_rejects_non_positive_interval():
    with pytest.raises(SystemExit):
        cli.parse_args(["--interval", "0"])
