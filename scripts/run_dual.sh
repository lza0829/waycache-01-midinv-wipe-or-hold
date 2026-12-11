#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v rtl/dual_bank_guard.v"
iverilog -g2005 -I rtl -o "$OUT/dual.vvp" $RTL tb/tb_dual_isolation.v
vvp "$OUT/dual.vvp" 2>&1 | tee "$OUT/dual.log"
grep -q "SIM_PASS dual_isolation" "$OUT/dual.log"
