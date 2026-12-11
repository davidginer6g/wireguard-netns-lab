"""Parsing tests with real iputils ping / wg output captured in the lab."""

import pytest

from netprobe.probes import PingResult, Status, parse_handshake_age, parse_ping

PING_OK = """\
PING 10.200.0.2 (10.200.0.2) 56(84) bytes of data.

--- 10.200.0.2 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 405ms
rtt min/avg/max/mdev = 0.056/0.082/0.094/0.015 ms
"""

# The original agent parsed this with r"(\d+)% packet loss", which matches
# "3333" and reported 3333 % loss (OFFLINE) instead of DEGRADED.
PING_PARTIAL = """\
6 packets transmitted, 4 received, 33.3333% packet loss, time 1035ms
rtt min/avg/max/mdev = 0.056/0.082/0.094/0.015 ms
"""

PING_ALL_LOST = """\
PING 10.200.0.2 (10.200.0.2) 56(84) bytes of data.

--- 10.200.0.2 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 202ms
"""


def test_parse_ping_all_replies():
    result = parse_ping(PING_OK)
    assert result == PingResult(loss_pct=0.0, avg_rtt_ms=0.082)
    assert result.status is Status.ONLINE


def test_parse_ping_partial_loss_is_degraded():
    result = parse_ping(PING_PARTIAL)
    assert result.loss_pct == pytest.approx(33.3333)
    assert result.status is Status.DEGRADED


def test_parse_ping_no_replies_has_no_rtt():
    result = parse_ping(PING_ALL_LOST)
    assert result == PingResult(loss_pct=100.0, avg_rtt_ms=None)
    assert result.status is Status.OFFLINE


@pytest.mark.parametrize("output", ["", "ping: connect: Network is unreachable\n"])
def test_parse_ping_unexpected_output_is_offline(output):
    assert parse_ping(output).status is Status.OFFLINE


def test_handshake_age_from_latest_handshake():
    output = "kc3pB8vGZm1wqJx0E5o0nH8uHf5aQe1C0b2bqv3wSHo=\t1765400000\n"
    assert parse_handshake_age(output, now=1765400042.7) == 42


def test_handshake_zero_means_never():
    output = "kc3pB8vGZm1wqJx0E5o0nH8uHf5aQe1C0b2bqv3wSHo=\t0\n"
    assert parse_handshake_age(output, now=1765400000) is None


def test_handshake_uses_most_recent_peer():
    output = "peerA=\t1765400000\npeerB=\t1765400030\n"
    assert parse_handshake_age(output, now=1765400040) == 10


def test_handshake_empty_output():
    assert parse_handshake_age("", now=0) is None


def test_handshake_clock_skew_never_negative():
    assert parse_handshake_age("peer=\t2000\n", now=1000) == 0
