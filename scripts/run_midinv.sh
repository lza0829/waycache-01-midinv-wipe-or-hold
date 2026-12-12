#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"
iverilog -g2005 -I rtl -o "$OUT/midinv.vvp" $RTL tb/tb_midinv_fixtures.v
vvp "$OUT/midinv.vvp" 2>&1 | tee "$OUT/midinv.log"
grep -q "SIM_PASS midinv_fixtures" "$OUT/midinv.log"
