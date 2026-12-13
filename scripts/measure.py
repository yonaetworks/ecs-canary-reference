#!/usr/bin/env python3
"""Measure how traffic is split between versions.

Usage:
  measure.py --host ALB_DNS [--requests 200] [--dark | --dark-host HOST]
             [--allowed-cidrs 203.0.113.10/32 ...]
             [--expect v2=0.5 ...]

Sends N requests to http://ALB_DNS/ (with the header "Dark-Release: true"
when --dark is given), reads the version each answer reports and prints the
share of each version. Failed or unreadable answers count as "error".

Exit codes:
  0  measured, and every --expect holds: exactly for 0 and 1 (0% / 100%),
     within +/-15 points for any share in between
  1  an --expect is outside the tolerance
  3  your current public IP is not in --allowed-cidrs, so the load balancer
     would refuse you: an IP change, not an ECS problem
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import sys
import urllib.request
from collections import Counter

TOLERANCE = 0.15
DARK_HEADER = ("Dark-Release", "true")
CHECKIP_URL = "https://checkip.amazonaws.com"


def version_of(body: str | None) -> str:
    try:
        return str(json.loads(body)["version"])
    except (TypeError, ValueError, KeyError):
        return "error"


def split(responses: list[str | None]) -> dict[str, float]:
    """Share of each version among the responses (None = failed request)."""
    if not responses:
        return {}
    counts = Counter(version_of(r) for r in responses)
    return {v: n / len(responses) for v, n in counts.items()}


def within(share: float, target: float, tolerance: float) -> bool:
    return abs(share - target) <= tolerance


def tolerance_for(target: float) -> float:
    """0% and 100% are exact claims (no request may go elsewhere); a split
    step is a sample, so it gets +/-15 points."""
    return 0 if target in (0.0, 1.0) else TOLERANCE


def ip_allowed(ip: str, cidrs: list[str]) -> bool:
    address = ipaddress.ip_address(ip)
    return any(address in ipaddress.ip_network(c, strict=False) for c in cidrs)


def dark_headers(dark: bool, dark_host: str | None) -> dict[str, str]:
    """Headers that select the dark route: by host name or by header."""
    if dark_host:
        return {"Host": dark_host}
    return dict([DARK_HEADER]) if dark else {}


def fetch(url: str, headers: dict[str, str] | None = None) -> str | None:
    request = urllib.request.Request(url, headers=headers or {})
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.read().decode("utf-8")
    except Exception:  # any failure is one "error" sample
        return None


def failures(shares: dict[str, float], expected: dict[str, float]) -> list[str]:
    return [
        f"{v}: expected {t:.0%}, got {shares.get(v, 0.0):.0%}"
        for v, t in expected.items()
        if not within(shares.get(v, 0.0), t, tolerance_for(t))
    ]


def parse_expect(items: list[str]) -> dict[str, float]:
    expected = {}
    for item in items:
        version, _, share = item.partition("=")
        expected[version] = float(share)
    return expected


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--host", required=True)
    p.add_argument("--requests", type=int, default=200)
    p.add_argument("--dark", action="store_true", help="dark route by the Dark-Release header")
    p.add_argument("--dark-host", help="dark route by host name (sends this Host header)")
    p.add_argument("--allowed-cidrs", nargs="*", default=[])
    p.add_argument("--expect", nargs="*", default=[])
    a = p.parse_args(argv)

    if a.allowed_cidrs:
        ip = (fetch(CHECKIP_URL) or "").strip()
        if not ip or not ip_allowed(ip, a.allowed_cidrs):
            print(f"your public IP ({ip or 'unknown'}) is not in {a.allowed_cidrs}; update alb_ingress_cidrs", file=sys.stderr)
            return 3

    headers = dark_headers(a.dark, a.dark_host)
    shares = split([fetch(f"http://{a.host}/", headers) for _ in range(a.requests)])
    route = "dark" if (a.dark or a.dark_host) else "production"
    print(json.dumps({"route": route, "requests": a.requests, "shares": shares}, sort_keys=True))

    failed = failures(shares, parse_expect(a.expect))
    for line in failed:
        print(line, file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
