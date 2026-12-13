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


def test_absolute_targets_allow_no_deviation():
    assert measure.tolerance_for(1.0) == 0
    assert measure.tolerance_for(0.0) == 0
    assert not measure.within(0.99, 1.0, measure.tolerance_for(1.0))
    assert measure.within(1.0, 1.0, measure.tolerance_for(1.0))


def test_split_targets_keep_fifteen_points():
    assert measure.tolerance_for(0.5) == 0.15


def test_failures_use_exact_tolerance_for_full_traffic():
    shares = {"v2": 0.9, "error": 0.1}
    assert measure.failures(shares, {"v2": 1.0}) == ["v2: expected 100%, got 90%"]
    assert measure.failures({"v1": 0.4, "v2": 0.6}, {"v2": 0.5}) == []


def test_dark_headers():
    assert measure.dark_headers(False, None) == {}
    assert measure.dark_headers(True, None) == {"Dark-Release": "true"}
    assert measure.dark_headers(False, "dark.nonprod.lab.test") == {"Host": "dark.nonprod.lab.test"}
