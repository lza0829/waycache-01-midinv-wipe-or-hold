#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"
yosys -Q -p "
  read_verilog -I rtl $RTL
  hierarchy -check -top waycache_top
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth.log"

if grep -E '\\$_DLATCH|\\$dlatch' "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL latch_detected" | tee -a "$OUT/synth.log"
  exit 1
fi
if grep -Ei "inferred latch|latches were inferred|combinational loop" "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL synthesis_rule_violation" | tee -a "$OUT/synth.log"
  exit 1
fi
echo "SYNTH_PASS zero_latch_verified" | tee -a "$OUT/synth.log"
