#!/usr/bin/env bash
# Show how production traffic is split between versions, and what the dark
# route serves. Usage: scripts/measure-traffic.sh <alb-dns-name> [requests]
set -uo pipefail
host="${1:?load balancer DNS name}"
n="${2:-100}"

echo "production ($n requests):"
for _ in $(seq "$n"); do
  curl -s -o - -w ' %{http_code}\n' "http://$host/" || echo "error"
done | sort | uniq -c | sort -rn

echo "dark route (Dark-Release: true, 10 requests):"
for _ in $(seq 10); do
  curl -s -o - -w ' %{http_code}\n' -H 'Dark-Release: true' "http://$host/" || echo "error"
done | sort | uniq -c | sort -rn
