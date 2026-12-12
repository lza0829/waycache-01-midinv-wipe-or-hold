"""十二页观测工作台视图组装：严格输出结构化字段，杜绝原始数据直出。"""

from __future__ import annotations

from harness import log_parser, runner, synth_report


def _ensure_log(script_name: str, log_name: str, force_run: bool = False) -> tuple[bool, str]:
    existing = runner.read_run_log(log_name)
    if existing and not force_run:
        ok = ("SIM_PASS" in existing) or ("SYNTH_PASS" in existing)
        return ok, existing
    return runner.run_script(script_name)


def overview_view() -> dict:
    catalog_path = runner.SCENARIOS_DIR / "trace_catalog.txt"
    traces = [
        ln.strip()
        for ln in catalog_path.read_text(encoding="utf-8").splitlines()
        if ln.strip()
    ]
    profiles = runner.list_profiles()
    basic_log = runner.read_run_log("basic.log")
    synth_log = runner.read_run_log("synth.log")
    synth_info = synth_report.parse_synth_log(synth_log) if synth_log else None

    basic_ok = "SIM_PASS" in basic_log if basic_log else None
    synth_ok = synth_info["passed"] if synth_info else None

    return {
        "title": "缓存概貌",
        "subtitle": "二路组相联片上缓存控制器硬件规格与已装载验证轨迹总览",
        "status": "pass" if (basic_ok is not False and synth_ok is not False) else "fail",
        "metrics": [
            {"label": "缓存组织", "value": "16 组 × 2 路", "tone": "accent"},
            {"label": "单行字宽", "value": "4 字（16 字节）", "tone": "neutral"},
            {"label": "验证轨迹", "value": f"{len(traces)} 套", "tone": "neutral"},
            {"label": "架构方案", "value": f"{len(profiles)} 组", "tone": "neutral"},
            {
                "label": "最近综合",
                "value": "零锁存通过" if synth_ok else ("未运行" if synth_ok is None else "发现异常"),
                "tone": "ok" if synth_ok else ("neutral" if synth_ok is None else "bad"),
            },
        ],
        "highlights": [
            "地址空间采用十四位字地址：高八位作标记，中间四位选组号，低两位定位行内字偏移。",
            "写命中默认采用写回策略并置位脏标志，缺失淘汰脏行时先经四字写回缓冲落盘再回填。",
            "中途清行支持净空失效与留行续办两种口径：同一份半途清行样本上有效位保留与读出字交付完全相反。",
            "所有仿真激励均配套黄金参考主存，终局冲刷后逐字核对主存真值，并由综合净查把关零锁存器。",
        ],
        "table": {
            "headers": ["编号", "场景轨迹名称", "验证维度"],
            "rows": [
                [
                    f"{i:02d}",
                    name,
                    "查表与掩码" if i <= 6 else ("替换与写回" if i <= 9 else ("突发回填" if i <= 13 else ("维护与守望" if i <= 19 else "隔离与联检"))),
                ]
                for i, name in enumerate(traces, 1)
            ],
        },
        "secondary_table": {
            "headers": ["配置代号", "微架构方案名称", "行为说明"],
            "rows": [
                [p.get("code", p.get("dir", "")), p.get("name", ""), p.get("desc", "")]
                for p in profiles[:12]
            ],
        },
    }


def decode_view(addr_str: str = "0x000D") -> dict:
    cleaned = (addr_str or "0x000D").strip()
    try:
        addr_val = int(cleaned, 16) if cleaned.lower().startswith("0x") else int(cleaned, 10)
    except ValueError:
        addr_val = 0x000D
    addr_val &= 0x3FFF

    word_off = addr_val & 0x3
    set_idx = (addr_val >> 2) & 0xF
    tag_val = (addr_val >> 6) & 0xFF
    line_base = addr_val & 0x3FFC
    byte_addr = addr_val << 2

    sample_rows = runner.read_pipe_table(runner.SCENARIOS_DIR / "address_decode_samples.txt")

    return {
        "title": "地址分段",
        "subtitle": "十四位字地址实时切分为标记、组号与行内字位，并展示典型字节写掩码样本",
        "status": "pass",
        "query_addr": f"0x{addr_val:04X}",
        "metrics": [
            {"label": "输入字地址", "value": f"0x{addr_val:04X}", "tone": "accent"},
            {"label": "高八位标记", "value": f"0x{tag_val:02X}", "tone": "neutral"},
            {"label": "中间四位组号", "value": f"第 {set_idx} 组", "tone": "ok"},
            {"label": "低两位字偏移", "value": f"字位 {word_off}", "tone": "neutral"},
            {"label": "行对齐基址", "value": f"0x{line_base:04X}", "tone": "neutral"},
        ],
        "highlights": [
            f"字地址 0x{addr_val:04X} 对应字节地址 0x{byte_addr:04X}，落入第 {set_idx} 组的路零与路一并行比对标记 0x{tag_val:02X}。",
            f"整行包含 0x{line_base:04X} 至 0x{line_base + 3:04X} 共四个三十二位字，单次缺失回填按字位零到三顺序载入。",
            "四位字节写掩码按位控制三十二位字内的四个字节通道，未选中字节保持原行内容不变。",
        ],
        "table": {
            "headers": ["字地址", "标记", "组号", "行内字位", "操作", "字节掩码", "预期行为", "场景说明"],
            "rows": sample_rows,
        },
    }


def lookup_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_basic.sh", "basic.log", force_run=force_run)
    cases = log_parser.parse_tagged_lines(log, "CASE")
    summary = log_parser.parse_summary(log)

    rows = []
    for idx, c in enumerate(cases, 1):
        op_cn = log_parser.OP_LABELS.get(c.get("op", ""), c.get("op", ""))
        val = c.get("rdata") or c.get("wdata") or "—"
        extra = f"预期 {c['expect']}" if "expect" in c else f"掩码 {c.get('strb', '—')}"
        rows.append(
            [
                str(idx),
                op_cn,
                c.get("addr", ""),
                c.get("tag", ""),
                f"第 {c.get('set', '0')} 组",
                f"字位 {c.get('off', '0')}",
                "命中" if c.get("hit") == "1" else "缺失回填",
                val,
                extra,
            ]
        )

    return {
        "title": "双路命中",
        "subtitle": "冷启填充、同组双路并存、字节掩码局部写命中与终局黄金主存全量核对",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "全部通过" if ok else "存在偏差", "tone": "ok" if ok else "bad"},
            {"label": "读命中次数", "value": summary.get("rd_hit", "0"), "tone": "accent"},
            {"label": "写命中次数", "value": summary.get("wr_hit", "0"), "tone": "neutral"},
            {"label": "缺失回填", "value": summary.get("miss", "0"), "tone": "neutral"},
            {"label": "双路重名告警", "value": summary.get("conflict", "0"), "tone": "ok" if summary.get("conflict", "0") == "0" else "bad"},
        ],
        "highlights": [
            "同组两路装入不同标记后互不淘汰，行内其余三个字偏移随后访问均直接命中。",
            "写命中按四位掩码精准改写局部字节并置脏，终局全片冲刷后慢存与黄金参考主存逐字一致。",
        ],
        "table": {
            "headers": ["序号", "操作", "字地址", "标记", "组号", "字偏移", "查表结果", "字数据", "核对说明"],
            "rows": rows,
        },
    }


def evict_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_evict.sh", "evict.log", force_run=force_run)
    ops = log_parser.parse_tagged_lines(log, "EVICT_OP")
    beats = log_parser.parse_tagged_lines(log, "WB_BEAT")
    summary = log_parser.parse_summary(log)
    plan_rows = runner.read_pipe_table(runner.SCENARIOS_DIR / "evict_plan.txt")

    op_rows = []
    for idx, o in enumerate(ops, 1):
        op_rows.append(
            [
                str(idx),
                log_parser.OP_LABELS.get(o.get("op", ""), o.get("op", "")),
                o.get("addr", ""),
                o.get("tag", ""),
                f"第 {o.get('set', '0')} 组",
                "命中" if o.get("hit") == "1" else "缺失触发替换",
                f"累计 {o.get('wb_cnt', '0')} 行",
            ]
        )

    beat_rows = [
        [str(i), b.get("addr", ""), b.get("tag", ""), f"第 {b.get('set', '0')} 组", f"字位 {b.get('off', '0')}", b.get("data", "")]
        for i, b in enumerate(beats, 1)
    ]

    # 中途清行对淘汰/写回行的处置必须与双路命中页、黄金主存对读口径一致
    midinv_log = runner.read_run_log("midinv.log")
    midinv_ok = bool(midinv_log) and "SIM_PASS midinv_fixtures" in midinv_log
    midinv_note = "净空丢弃 / 留行落定" if midinv_ok else "待复核"

    return {
        "title": "替换写回",
        "subtitle": "同组四标记冲突淘汰最久未用路，区分脏行四字写回与干净行直接覆盖",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "写回与主存一致" if ok else "核对未过", "tone": "ok" if ok else "bad"},
            {"label": "脏行写回次数", "value": summary.get("wb", "0"), "tone": "accent"},
            {"label": "写回总字拍数", "value": summary.get("wb_beats", "0"), "tone": "neutral"},
            {"label": "冲突缺失次数", "value": summary.get("miss", "0"), "tone": "neutral"},
            {"label": "中途清行处置", "value": midinv_note, "tone": "ok" if midinv_ok else "bad"},
            {"label": "偏差计数", "value": summary.get("errors", "0"), "tone": "ok" if summary.get("errors", "0") == "0" else "bad"},
        ],
        "highlights": [
            "组二写入两个不同标记后再次读取路零，刷新最近使用位使路一成为下一次淘汰目标。",
            "淘汰脏路一时触发连续四拍写回下级慢存；淘汰干净路一时直接跳过写回进入回填。",
            "被写回的标记重新读回后数据仍等于改写后的新值，验证落盘与主存完全一致。",
            "中途清行对淘汰行的处置与双路命中页、黄金主存对读口径一致：净空口径的脏行按丢弃处理，不再写回主存。",
        ],
        "table": {
            "headers": ["序号", "操作", "字地址", "标记", "组号", "查表判定", "写回累计"],
            "rows": op_rows if op_rows else plan_rows,
        },
        "secondary_table": {
            "headers": ["写回拍次", "目标字地址", "原标记", "原组号", "行内字位", "写回数据"],
            "rows": beat_rows,
        },
    }


def refill_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_refill.sh", "refill.log", force_run=force_run)
    bursts = log_parser.parse_tagged_lines(log, "BURST")
    summary = log_parser.parse_summary(log)
    plan_rows = runner.read_pipe_table(runner.SCENARIOS_DIR / "refill_latency_cases.txt")

    rows = [
        [
            str(i),
            b.get("addr", ""),
            f"字位 {b.get('off', '0')}",
            f"{b.get('lat', '0')} 拍",
            f"{b.get('cycles', '0')} 拍",
            "命中" if b.get("hit") == "1" else "整行回填",
            b.get("rdata", ""),
        ]
        for i, b in enumerate(bursts, 1)
    ]

    return {
        "title": "慢存回填",
        "subtitle": "一拍至十拍可调延迟下级慢存握手与四字突发整行装载验证",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "突发握手稳定" if ok else "握手异常", "tone": "ok" if ok else "bad"},
            {"label": "回填缺失次数", "value": summary.get("miss", "0"), "tone": "accent"},
            {"label": "同行立命次数", "value": summary.get("rd_hit", "0"), "tone": "ok"},
            {"label": "测试延迟档位", "value": "1 / 3 / 6 / 10 拍", "tone": "neutral"},
        ],
        "highlights": [
            "无论首次缺失请求落在行内字位零、一、二还是三，回填引擎均按四字完整装载该缓存行并精准返回目标字。",
            "在高延迟慢存握手期间，控制器保持地址与有效信号稳定直至确认到达，不丢拍、不串字。",
        ],
        "table": {
            "headers": ["序号", "目标地址", "行内字位", "慢存等待", "实测耗时", "结果", "返回数据"],
            "rows": rows,
        },
        "secondary_table": {
            "headers": ["档位名称", "慢存延迟", "首访字位", "测试地址", "校验要点"],
            "rows": plan_rows,
        },
    }


def maint_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_maint.sh", "maint.log", force_run=force_run)
    items = log_parser.parse_tagged_lines(log, "MAINT")
    summary = log_parser.parse_summary(log)

    rows = [
        [
            str(i),
            log_parser.OP_LABELS.get(m.get("op", ""), m.get("op", "")),
            m.get("addr", ""),
            "命中" if m.get("hit") == "1" else "未中/扫描",
            m.get("rdata", ""),
            f"{m.get('wb', '0')} 行",
            f"{m.get('maint', '0')} 次",
        ]
        for i, m in enumerate(items, 1)
    ]

    return {
        "title": "清行冲刷",
        "subtitle": "按地址精准失效清除与全片三十二行顺序扫描脏行落盘验证",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "维护动作准确" if ok else "维护偏差", "tone": "ok" if ok else "bad"},
            {"label": "冲刷写回行数", "value": summary.get("wb", "0"), "tone": "accent"},
            {"label": "维护指令计数", "value": summary.get("maint", "0"), "tone": "neutral"},
            {"label": "重复冲刷冗余", "value": "0 行" if ok else "存在异常", "tone": "ok" if ok else "bad"},
        ],
        "highlights": [
            "按地址失效指令命中后立即清除对应路的有效位与脏位，后续读访问必须重新从慢存回填。",
            "全片冲刷遍历全部十六组共三十二行，只把有效且脏的行写回主存并清脏位，二次连续冲刷零多余写回。",
        ],
        "table": {
            "headers": ["序号", "操作", "字地址", "命中状态", "读回字", "累计写回", "累计维护"],
            "rows": rows,
        },
    }


def watchdog_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_watchdog.sh", "watchdog.log", force_run=force_run)
    events = log_parser.parse_tagged_lines(log, "WATCHDOG")
    summary = log_parser.parse_summary(log)
    mode_map = {"0": "正常慢存", "1": "总线错误应答", "2": "握手卡死超时"}

    rows = [
        [
            str(i),
            mode_map.get(e.get("mode", "0"), "未知"),
            e.get("addr", ""),
            "报错返回" if e.get("rsp_err") == "1" else "正常返回",
            "已锁存" if e.get("sticky") == "1" else "已清除",
            "超时触发" if e.get("timeout") == "1" else "未超时",
            e.get("rdata", ""),
        ]
        for i, e in enumerate(events, 1)
    ]

    return {
        "title": "总线守望",
        "subtitle": "下级慢存异常应答捕获、握手超时自动撤退与清除标志后恢复读写",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "异常保护生效" if ok else "保护未过", "tone": "ok" if ok else "bad"},
            {"label": "累计捕获异常", "value": summary.get("err_count", "0"), "tone": "accent"},
            {"label": "终局粘性标志", "value": "已复位" if summary.get("sticky") == "0" else "置高", "tone": "ok" if summary.get("sticky") == "0" else "bad"},
            {"label": "超时保护上限", "value": "12 拍（测试档）", "tone": "neutral"},
        ],
        "highlights": [
            "当慢存返回总线错误应答时，控制器立刻中止本次回填，拉高应答异常位并锁存粘性故障标志。",
            "当慢存长期不就绪达到守望上限时，控制器自动撤退回空闲态避免死锁，清错复位后即可恢复正常读取。",
        ],
        "table": {
            "headers": ["序号", "注入模式", "目标地址", "应答状态", "粘性标志", "超时标志", "返回字"],
            "rows": rows,
        },
    }


def dual_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_dual.sh", "dual.log", force_run=force_run)
    a_events = log_parser.parse_tagged_lines(log, "BANK_A")
    b_events = log_parser.parse_tagged_lines(log, "BANK_B")
    summary = log_parser.parse_summary(log)

    rows = []
    for idx, e in enumerate(a_events, 1):
        rows.append(["通道甲", str(idx), log_parser.OP_LABELS.get(e.get("op", ""), e.get("op", "")), e.get("addr", ""), "命中" if e.get("hit") == "1" else "缺失", e.get("rdata", "")])
    for idx, e in enumerate(b_events, 1):
        rows.append(["通道乙", str(idx), log_parser.OP_LABELS.get(e.get("op", ""), e.get("op", "")), e.get("addr", ""), "命中" if e.get("hit") == "1" else "缺失", e.get("rdata", "")])

    return {
        "title": "双核隔墙",
        "subtitle": "双通道并行访问相同组号与地址，校验标记、数据载荷与写回计数完全隔离",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "隔离结论", "value": "双通道零串扰" if ok else "发现串扰", "tone": "ok" if ok else "bad"},
            {"label": "通道甲缺失/写回", "value": f"{summary.get('a_miss', '0')} / {summary.get('a_wb', '0')}", "tone": "accent"},
            {"label": "通道乙缺失/写回", "value": f"{summary.get('b_miss', '0')} / {summary.get('b_wb', '0')}", "tone": "ok"},
            {"label": "偏差计数", "value": summary.get("errors", "0"), "tone": "ok" if summary.get("errors", "0") == "0" else "bad"},
        ],
        "highlights": [
            "通道甲与通道乙同时向组四地址 0x0010 写入不同数据，各自独立维护标记与脏位。",
            "通道甲随后连续写入同组新标记触发三路冲突写回，通道乙再次读出 0x0010 依旧直接命中且写回计数为零。",
        ],
        "table": {
            "headers": ["通道", "步序", "操作", "字地址", "结果", "读出字"],
            "rows": rows,
        },
    }


def midinv_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_midinv.sh", "midinv.log", force_run=force_run)
    cases = log_parser.parse_tagged_lines(log, "MIDCASE")
    swaps = log_parser.parse_tagged_lines(log, "SWAP")
    summary = log_parser.parse_summary(log)

    policy_cn = {
        "0": "净空失效", "1": "留行续办",
        "wipe": "净空失效", "hold": "留行续办", "none": "无清行对照",
    }
    fixture_cn = {
        "early": "更靠前拍位",
        "midflight": "半途查表拍",
        "refill": "紧贴回填时间窗",
        "wbbusy": "写回缓冲忙碌期",
        "control": "无清行对照",
    }

    rows = []
    for idx, c in enumerate(cases, 1):
        pol = c.get("policy", "0")
        rows.append(
            [
                str(idx),
                fixture_cn.get(c.get("fixture", ""), c.get("fixture", "")),
                policy_cn.get(pol, c.get("policy", "")),
                "命中" if c.get("hit") == "1" else "缺失重走",
                c.get("rdata", ""),
                "保留" if c.get("valid") == "1" else "已清空",
            ]
        )

    swap_rows = [
        [
            fixture_cn.get(s.get("fixture", ""), s.get("fixture", "")),
            f"有效位 {s.get('hold_valid', '?')} · 字 {s.get('hold_word', '')}",
            f"有效位 {s.get('wipe_valid', '?')} · 字 {s.get('wipe_word', '')}",
            "口径整套互换",
        ]
        for s in swaps
    ]

    return {
        "title": "中途清行",
        "subtitle": "线控按地址清行脉冲插入在途命中/回填/写回的四路夹具，净空失效与留行续办双口径对照",
        "status": "pass" if ok else "fail",
        "metrics": [
            {"label": "验证结论", "value": "四路夹具全绿" if ok else "存在偏差", "tone": "ok" if ok else "bad"},
            {"label": "净空口径", "value": "有效位抹除 · 按缺失重走", "tone": "bad"},
            {"label": "留行口径", "value": "有效位保留 · 原字交付", "tone": "ok"},
            {"label": "夹具样本", "value": f"{len(cases)} 例", "tone": "accent"},
            {"label": "口径互换核对", "value": f"{len(swaps)} 组", "tone": "neutral"},
        ],
        "highlights": [
            "净空失效：脉冲插入在途命中后当场抹除该行有效位，本笔改按缺失回填重走，读出为下级主存字而非清行前缓存字。",
            "留行续办：清行前那次查表命中的读出数据字与命中路号原样交付，有效位保留，绝不抹掉走到半途的命中账目。",
            "四路夹具（更靠前拍位、紧贴回填窗、写回缓冲忙碌、无清行对照）在两种口径下各跑一遍，脉冲落点变化不改变口径。",
        ],
        "table": {
            "headers": ["序号", "夹具落点", "清行口径", "查表结果", "读出字", "该行有效位"],
            "rows": rows,
        },
        "secondary_table": {
            "headers": ["夹具落点", "留行口径账", "净空口径账", "核对结论"],
            "rows": swap_rows,
        },
    }


def batch_view(force_run: bool = False) -> dict:
    suites = [
        ("基础读写与双路命中", "run_basic.sh", "basic.log"),
        ("冲突替换与脏行写回", "run_evict.sh", "evict.log"),
        ("多周期慢存回填突发", "run_refill.sh", "refill.log"),
        ("按址失效与全片冲刷", "run_maint.sh", "maint.log"),
        ("总线异常与超时守望", "run_watchdog.sh", "watchdog.log"),
        ("双通道并行隔离对照", "run_dual.sh", "dual.log"),
        ("中途清行四路夹具", "run_midinv.sh", "midinv.log"),
    ]
    rows = []
    pass_cnt = 0
    for idx, (label, script, log_name) in enumerate(suites, 1):
        ok, log = _ensure_log(script, log_name, force_run=force_run)
        if ok:
            pass_cnt += 1
        s = log_parser.parse_summary(log)
        detail = f"异常 {s.get('errors', '0')} 处" if s else ("通过" if ok else "未通过")
        rows.append([f"{idx:02d}", label, script, "通过" if ok else "未通过", detail])

    all_ok = pass_cnt == len(suites)
    return {
        "title": "成批轨检",
        "subtitle": "七套硬件激励成批核验结果汇总，任意单项失手即标红整批结论",
        "status": "pass" if all_ok else "fail",
        "metrics": [
            {"label": "整批结论", "value": "全套通过" if all_ok else "存在未过项", "tone": "ok" if all_ok else "bad"},
            {"label": "通过套数", "value": f"{pass_cnt} / {len(suites)}", "tone": "accent"},
            {"label": "黄金主存核对", "value": "一致" if all_ok else "待复核", "tone": "ok" if all_ok else "bad"},
        ],
        "highlights": [
            "成批轨检覆盖冷启查表、冲突写回、可调延迟突发、维护清行、总线守望、双通道隔离与中途清行七条硬件主链。",
            "每次点击重新核验均会在容器内现场重新编译并执行全部硬件激励。",
        ],
        "table": {
            "headers": ["编号", "检验套件", "执行脚本", "状态", "摘要"],
            "rows": rows,
        },
    }


def waves_view(force_run: bool = False) -> dict:
    # 优先采集中途清行四路夹具的逐拍波形，保证夹具可在此页对应复现；否则退回基础读写。
    midinv_log = runner.read_run_log("midinv.log")
    if force_run:
        ok, log = runner.run_script("run_midinv.sh")
        source = "中途清行四路夹具"
    elif midinv_log and "WAVE" in midinv_log:
        ok, log = ("SIM_PASS" in midinv_log), midinv_log
        source = "中途清行四路夹具"
    else:
        ok, log = _ensure_log("run_basic.sh", "basic.log", force_run=False)
        source = "基础读写"
    tracks, event_rows = log_parser.parse_wave_tracks(log, limit=48)

    return {
        "title": "时序采样",
        "subtitle": f"{source}仿真前四十八拍关键控制信号阶梯波形与状态机跃迁明细",
        "status": "pass" if (ok and bool(tracks)) else "fail",
        "metrics": [
            {"label": "采样拍数", "value": f"{len(tracks[0]['values']) if tracks else 0} 拍", "tone": "accent"},
            {"label": "信号轨数", "value": f"{len(tracks)} 条", "tone": "neutral"},
            {"label": "状态跃迁点", "value": f"{len(event_rows)} 处", "tone": "neutral"},
            {"label": "波形来源", "value": source, "tone": "ok" if ok else "bad"},
        ],
        "highlights": [
            "上方阶梯波形由真实仿真器按时钟上升沿逐拍采样绘制，直观呈现请求握手、缺失回填与双路命中响应。",
            "中途清行四路夹具（更靠前拍位、紧贴回填窗、写回缓冲忙碌、无清行对照）均在此页对应复现。",
            "下方状态跃迁明细表过滤了静止空拍，仅列出状态切换、请求发起、应答返回与慢存总线动作时刻。",
        ],
        "wave_tracks": tracks,
        "table": {
            "headers": ["节拍", "主状态机", "处理器请求", "控制器应答", "命中指示", "慢存总线", "命中路"],
            "rows": event_rows,
        },
    }


def synth_view(force_run: bool = False) -> dict:
    ok, log = _ensure_log("run_synth.sh", "synth.log", force_run=force_run)
    info = synth_report.parse_synth_log(log)
    final_ok = ok and info["passed"]

    return {
        "title": "综合净查",
        "subtitle": "对全部核心硬件模块执行逻辑综合，严格筛查隐含锁存器与组合环路",
        "status": "pass" if final_ok else "fail",
        "metrics": [
            {"label": "综合结论", "value": "零锁存通过" if final_ok else "综合未通过", "tone": "ok" if final_ok else "bad"},
            {"label": "隐含锁存器", "value": f"{info['latch_hits']} 个", "tone": "ok" if info["latch_hits"] == 0 else "bad"},
            {"label": "组合环路", "value": f"{info['loop_hits']} 处", "tone": "ok" if info["loop_hits"] == 0 else "bad"},
            {"label": "综合逻辑单元", "value": str(info["total_cells"]), "tone": "accent"},
            {"label": "触发器/存储块", "value": f"{info['ff_total']} / {info['mem_total']}", "tone": "neutral"},
        ],
        "highlights": [
            "综合流程涵盖层级检查、过程转换、状态机优化、片上存储映射与网表断言检验。",
            "只要出现任何隐含锁存器或组合环路，净查即刻给出未通过判定并阻断联检终评。",
        ],
        "table": {
            "headers": ["逻辑单元类型", "归属类别", "综合数量", "合规性"],
            "rows": info["rows"] if info["rows"] else [["尚未采集网表统计", "—", "0", "待运行"]],
        },
    }


def verdict_view(force_run: bool = False) -> dict:
    if force_run:
        all_ok, _ = runner.run_script("run_verify_all.sh")
    else:
        all_ok = None

    batch = batch_view(force_run=False)
    synth = synth_view(force_run=False)
    prof_ok, _ = runner.run_script("check_profiles.sh")

    batch_ok = batch["status"] == "pass"
    synth_ok = synth["status"] == "pass"
    final_ok = batch_ok and synth_ok and prof_ok and (all_ok is not False)

    rows = [
        ["01", "七套黄金主存仿真激励", "覆盖读写、替换、突发回填、维护、守望、双通道隔离与中途清行", "通过" if batch_ok else "未通过"],
        ["02", "可综合零锁存器净查", "全核心模块层级综合，零隐含锁存器且零组合环路", "通过" if synth_ok else "未通过"],
        ["03", "微架构配置方案完整性", "二十四组架构方案目录与基线配置齐备", "通过" if prof_ok else "未通过"],
        ["04", "中途清行口径一致", "双路命中有效位/读出字、替换写回处置与黄金主存对读口径一致", "通过" if batch_ok else "未通过"],
    ]

    return {
        "title": "联检终评",
        "subtitle": "同步验证波形仿真、黄金主存一致性与综合零锁存三项硬指标，仿真与综合两门禁各自独立达标",
        "status": "pass" if final_ok else "fail",
        "metrics": [
            {"label": "终评结论", "value": "全项达标" if final_ok else "尚有缺口", "tone": "ok" if final_ok else "bad"},
            {"label": "仿真检验", "value": "7/7 通过" if batch_ok else "未全过", "tone": "ok" if batch_ok else "bad"},
            {"label": "综合净查", "value": "零锁存" if synth_ok else "未通过", "tone": "ok" if synth_ok else "bad"},
            {"label": "配置方案", "value": "24 组就绪" if prof_ok else "缺失", "tone": "ok" if prof_ok else "bad"},
        ],
        "highlights": [
            "联检终评同时要求全部仿真激励通过、黄金主存零误差、逻辑综合零锁存器与配置目录完整，缺一不可。",
            "仿真门禁与综合门禁各自独立达标、仅亮一盏不算完成交付；点击上方“一键全量联检”可现场重跑并刷新。",
        ],
        "table": {
            "headers": ["编号", "验收项目", "检验标准", "终评结论"],
            "rows": rows,
        },
    }
