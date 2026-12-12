#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
sh "$ROOT/scripts/run_basic.sh"
sh "$ROOT/scripts/run_evict.sh"
sh "$ROOT/scripts/run_refill.sh"
sh "$ROOT/scripts/run_maint.sh"
sh "$ROOT/scripts/run_watchdog.sh"
sh "$ROOT/scripts/run_dual.sh"
sh "$ROOT/scripts/run_midinv.sh"
echo "BATCH_PASS all_seven_suites"
