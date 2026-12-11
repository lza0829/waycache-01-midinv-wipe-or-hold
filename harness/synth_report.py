"""综合报告解析：提取锁存器检查结论、触发器与逻辑单元统计，杜绝原始文本直出。"""

from __future__ import annotations

import re

CELL_CN_MAP = {
    "$dff": "边沿触发器",
    "$adff": "异步复位触发器",
    "$sdff": "同步复位触发器",
    "$dffe": "带使能触发器",
    "$adffe": "异步复位使能触发器",
    "$mux": "二选一多路器",
    "$pmux": "多路并行选择器",
    "$eq": "等值比较器",
    "$ne": "不等比较器",
    "$add": "加法器",
    "$sub": "减法器",
    "$ge": "大于等于比较器",
    "$lt": "小于比较器",
    "$and": "按位与门",
    "$or": "按位或门",
    "$xor": "按位异或门",
    "$not": "按位非门",
    "$logic_and": "逻辑与",
    "$logic_or": "逻辑或",
    "$logic_not": "逻辑非",
    "$reduce_xor": "归约异或校验",
    "$reduce_or": "归约或",
    "$mem_v2": "片上存储阵列",
    "$mem": "片上存储阵列",
    "$dlatch": "隐含锁存器（禁止）",
    "$_DLATCH_P_": "隐含锁存器（禁止）",
    "$_DLATCH_N_": "隐含锁存器（禁止）",
}


def parse_synth_log(log: str) -> dict:
    text = log or ""
    sections = text.split("=== design hierarchy ===")
    tail = sections[-1] if len(sections) > 1 else text

    # 精确检查最终综合网表中的锁存器单元与综合告警（排除 "No latch inferred"）
    netlist_latches = sum(
        int(m.group(2))
        for m in re.finditer(r"^\s+(\$_?DLATCH[A-Za-z0-9_]*|\$dlatch)\s+(\d+)\s*$", tail, re.M | re.I)
    )
    warn_latches = len(re.findall(r"(?<!No )latch inferred|latches were inferred|inferred latch", text, re.I))
    latch_hits = netlist_latches + warn_latches
    loop_hits = len(re.findall(r"combinational loop", text, re.I))
    passed = ("SYNTH_PASS" in text) and (latch_hits == 0) and (loop_hits == 0)

    total_cells = 0
    total_wires = 0
    cell_counts: dict[str, int] = {}

    m_cells = re.search(r"Number of cells:\s+(\d+)", tail)
    if m_cells:
        total_cells = int(m_cells.group(1))
    m_wires = re.search(r"Number of wires:\s+(\d+)", tail)
    if m_wires:
        total_wires = int(m_wires.group(1))

    for m in re.finditer(r"^\s+(\$[A-Za-z0-9_]+)\s+(\d+)\s*$", tail, re.M):
        cname = m.group(1)
        cnt = int(m.group(2))
        cell_counts[cname] = cnt

    rows: list[list[str]] = []
    for cname, cnt in sorted(cell_counts.items(), key=lambda x: (-x[1], x[0])):
        cn_label = CELL_CN_MAP.get(cname, "标准组合逻辑单元")
        category = "存储与时序" if any(k in cname for k in ("dff", "mem", "latch")) else "组合与算术"
        rows.append([cn_label, category, str(cnt), "异常" if "latch" in cname.lower() else "合规"])

    ff_total = sum(v for k, v in cell_counts.items() if "dff" in k.lower())
    mem_total = sum(v for k, v in cell_counts.items() if "mem" in k.lower())

    return {
        "passed": passed,
        "latch_hits": latch_hits,
        "loop_hits": loop_hits,
        "total_cells": total_cells,
        "total_wires": total_wires,
        "ff_total": ff_total,
        "mem_total": mem_total,
        "rows": rows,
    }
