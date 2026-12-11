#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
COUNT=0
for f in "$ROOT"/configs/profiles/*/profile.cfg; do
  if [ -f "$f" ]; then
    COUNT=$((COUNT + 1))
  fi
done
if [ "$COUNT" -lt 24 ]; then
  echo "PROFILE_FAIL expected_at_least_24 got=$COUNT"
  exit 1
fi
echo "PROFILE_PASS count=$COUNT"
