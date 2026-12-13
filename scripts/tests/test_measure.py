import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import measure  # noqa: E402


def test_split_counts_versions():
    responses = ['{"version":"v1"}\n'] * 100 + ['{"version":"v2"}\n'] * 100
    assert measure.split(responses) == {"v1": 0.5, "v2": 0.5}


def test_errors_are_counted():
    responses = ['{"version":"v1"}', "<html>502 Bad Gateway</html>", None, '{"no":"version"}']
    assert measure.split(responses) == {"v1": 0.25, "error": 0.75}


def test_split_of_nothing_is_empty():
    assert measure.split([]) == {}


def test_within_tolerance():
    assert measure.within(0.36, 0.5, 0.15)
    assert measure.within(0.64, 0.5, 0.15)
    assert not measure.within(0.34, 0.5, 0.15)
    assert not measure.within(0.66, 0.5, 0.15)


def test_ip_allowed():
    assert measure.ip_allowed("203.0.113.10", ["203.0.113.10/32"])
    assert not measure.ip_allowed("203.0.113.11", ["203.0.113.10/32"])
    assert measure.ip_allowed("203.0.113.11", ["198.51.100.1/32", "203.0.113.11/32"])
