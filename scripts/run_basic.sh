#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"
iverilog -g2005 -I rtl -o "$OUT/basic.vvp" $RTL tb/tb_basic_rw.v
vvp "$OUT/basic.vvp" 2>&1 | tee "$OUT/basic.log"
grep -q "SIM_PASS basic_rw" "$OUT/basic.log"
