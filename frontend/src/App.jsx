import React, { useCallback, useEffect, useState } from "react";
import { NavLink, Route, Routes, useNavigate } from "react-router-dom";

const NAV_GROUPS = [
  {
    group: "架构与查表",
    items: [
      { to: "/", label: "缓存概貌" },
      { to: "/decode", label: "地址分段" },
      { to: "/lookup", label: "双路命中" },
      { to: "/evict", label: "替换写回" },
    ],
  },
  {
    group: "写回与维护",
    items: [
      { to: "/refill", label: "慢存回填" },
      { to: "/maint", label: "清行冲刷" },
      { to: "/midinv", label: "中途清行" },
      { to: "/watchdog", label: "总线守望" },
      { to: "/dual", label: "双核隔墙" },
    ],
  },
  {
    group: "校验与综合",
    items: [
      { to: "/batch", label: "成批轨检" },
      { to: "/waves", label: "时序采样" },
      { to: "/synth", label: "综合净查" },
      { to: "/verdict", label: "联检终评" },
    ],
  },
];

async function requestView(path, method = "GET") {
  const res = await fetch(path, {
    method,
    headers: { "Content-Type": "application/json" },
    body: method === "POST" ? "{}" : undefined,
  });
  const body = await res.json();
  if (!res.ok) {
    throw new Error(body.subtitle || body.detail || "服务请求未能完成");
  }
  return body;
}

function safeText(val) {
  if (val === null || val === undefined) return "—";
  const text = String(val).trim();
  if (!text) return "—";
  if (text.startsWith("{") || text.startsWith("[")) return "已过滤非展示内容";
  return text;
}

function cellBadgeClass(text) {
  if (text === "通过" || text === "合规" || text === "命中" || text === "全套通过" || text === "正常返回" || text === "已清除") {
    return "cell-pill tone-ok";
  }
  if (text === "未通过" || text === "异常" || text === "报错返回" || text === "超时触发" || text === "已锁存") {
    return "cell-pill tone-bad";
  }
  if (text === "缺失回填" || text === "缺失触发替换" || text === "整行回填" || text === "缺失") {
    return "cell-pill tone-warn";
  }
  return "";
}

function DataTable({ title, table }) {
  if (!table || !Array.isArray(table.headers) || !table.headers.length) return null;
  const rows = Array.isArray(table.rows) ? table.rows : [];
  return (
    <div className="sheet-block">
      {title && <h3 className="block-heading">{title}</h3>}
      <div className="table-scroll">
        <table className="spec-table">
          <thead>
            <tr>
              {table.headers.map((h, i) => (
                <th key={i}>{safeText(h)}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.length === 0 ? (
              <tr>
                <td colSpan={table.headers.length} className="empty-row">
                  暂无记录，可点击上方运行按钮采集最新结果
                </td>
              </tr>
            ) : (
              rows.map((row, rIdx) => (
                <tr key={rIdx}>
                  {row.map((cell, cIdx) => {
                    const txt = safeText(cell);
                    const badge = cellBadgeClass(txt);
                    const isMono = txt.startsWith("0x") || /^[01]{4}$/.test(txt);
                    return (
                      <td key={cIdx} className={isMono ? "mono-cell" : undefined}>
                        {badge ? <span className={badge}>{txt}</span> : txt}
                      </td>
                    );
                  })}
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function WaveChart({ tracks }) {
  if (!Array.isArray(tracks) || tracks.length === 0) return null;
  const sampleCount = tracks[0].values.length;
  const stepW = 16;
  const labelW = 104;
  const rowH = 38;
  const padTop = 24;
  const svgW = labelW + sampleCount * stepW + 18;
  const svgH = padTop + tracks.length * rowH + 14;

  const buildPath = (values, baseY) => {
    if (!values.length) return "";
    const highY = baseY - 18;
    const lowY = baseY;
    let d = `M ${labelW} ${values[0] ? highY : lowY}`;
    for (let i = 0; i < values.length; i++) {
      const y = values[i] ? highY : lowY;
      const x1 = labelW + i * stepW;
      const x2 = x1 + stepW;
      if (i > 0 && values[i] !== values[i - 1]) {
        d += ` L ${x1} ${y}`;
      }
      d += ` L ${x2} ${y}`;
    }
    return d;
  };

  return (
    <div className="sheet-block">
      <h3 className="block-heading">节拍阶梯波形图（时钟上升沿采样）</h3>
      <div className="wave-scroll">
        <svg width={svgW} height={svgH} className="wave-svg" role="img" aria-label="缓存控制信号阶梯波形">
          {Array.from({ length: sampleCount + 1 }).map((_, idx) => {
            const x = labelW + idx * stepW;
            const major = idx % 4 === 0;
            return (
              <g key={idx}>
                <line
                  x1={x}
                  y1={padTop - 8}
                  x2={x}
                  y2={svgH - 8}
                  stroke={major ? "#D7CAB8" : "#EFE7DB"}
                  strokeWidth={major ? "1" : "0.75"}
                />
                {major && idx < sampleCount && (
                  <text x={x + 2} y={14} className="wave-tick">
                    {tracks[0].cycles[idx]}
                  </text>
                )}
              </g>
            );
          })}
          {tracks.map((tr, idx) => {
            const baseY = padTop + idx * rowH + 26;
            return (
              <g key={tr.label}>
                <text x={8} y={baseY - 4} className="wave-label">
                  {tr.label}
                </text>
                <path
                  d={buildPath(tr.values, baseY)}
                  fill="none"
                  stroke={tr.color || "#7C1D35"}
                  strokeWidth="2.1"
                  strokeLinejoin="miter"
                />
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}

function StatusBanner({ status, busy }) {
  if (busy) return <span className="status-tag tone-busy">正在执行校验</span>;
  if (status === "pass") return <span className="status-tag tone-ok">核验通过</span>;
  if (status === "fail") return <span className="status-tag tone-bad">发现异常</span>;
  return <span className="status-tag tone-neutral">就绪</span>;
}

function ViewPage({ endpoint, title, allowRun = true, runLabel = "重新运行验证", secondaryTitle }) {
  const [data, setData] = useState(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const fetchData = useCallback(
    async (method) => {
      setBusy(true);
      setErr("");
      try {
        const res = await requestView(endpoint, method);
        setData(res);
      } catch (e) {
        setErr(String(e.message || e));
      } finally {
        setBusy(false);
      }
    },
    [endpoint]
  );

  useEffect(() => {
    fetchData("GET");
  }, [fetchData]);

  return (
    <article className="workspace-sheet">
      <div className="sheet-header">
        <div>
          <div className="sheet-title-row">
            <h2>{safeText(data?.title || title)}</h2>
            <StatusBanner status={data?.status} busy={busy} />
          </div>
          <p className="sheet-subtitle">{safeText(data?.subtitle || "正在读取硬件状态与仿真记录")}</p>
        </div>
        <div className="sheet-actions">
          <button type="button" className="btn-ghost" disabled={busy} onClick={() => fetchData("GET")}>
            刷新视图
          </button>
          {allowRun && (
            <button type="button" className="btn-primary" disabled={busy} onClick={() => fetchData("POST")}>
              {busy ? "执行中…" : runLabel}
            </button>
          )}
        </div>
      </div>

      {err && <div className="error-strip">{safeText(err)}</div>}

      {Array.isArray(data?.metrics) && data.metrics.length > 0 && (
        <div className="metric-grid">
          {data.metrics.map((m, idx) => (
            <div key={idx} className={`metric-tile tone-${m.tone || "neutral"}`}>
              <span className="metric-label">{safeText(m.label)}</span>
              <strong className="metric-value">{safeText(m.value)}</strong>
            </div>
          ))}
        </div>
      )}

      {Array.isArray(data?.highlights) && data.highlights.length > 0 && (
        <div className="highlights-card">
          <span className="highlights-tag">硬件要点</span>
          <ul>
            {data.highlights.map((line, i) => (
              <li key={i}>{safeText(line)}</li>
            ))}
          </ul>
        </div>
      )}

      <WaveChart tracks={data?.wave_tracks} />
      <DataTable title="主明细表" table={data?.table} />
      <DataTable title={secondaryTitle || "补充明细"} table={data?.secondary_table} />
    </article>
  );
}

function DecodePage() {
  const [addrInput, setAddrInput] = useState("0x000D");
  const [data, setData] = useState(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const queryAddr = useCallback(async (val) => {
    setBusy(true);
    setErr("");
    try {
      const res = await requestView(`/api/decode?addr=${encodeURIComponent(val)}`, "GET");
      setData(res);
    } catch (e) {
      setErr(String(e.message || e));
    } finally {
      setBusy(false);
    }
  }, []);

  useEffect(() => {
    queryAddr("0x000D");
  }, [queryAddr]);

  const onSubmit = (e) => {
    e.preventDefault();
    queryAddr(addrInput);
  };

  const quickAddrs = ["0x000C", "0x000D", "0x004C", "0x0088", "0x003C", "0x012B"];

  return (
    <article className="workspace-sheet">
      <div className="sheet-header">
        <div>
          <div className="sheet-title-row">
            <h2>{safeText(data?.title || "地址分段")}</h2>
            <StatusBanner status={data?.status} busy={busy} />
          </div>
          <p className="sheet-subtitle">{safeText(data?.subtitle || "输入十四位字地址实时切分标记、组号与行内字位")}</p>
        </div>
      </div>

      <form className="decode-bar" onSubmit={onSubmit}>
        <label htmlFor="addr-field">输入字地址</label>
        <input
          id="addr-field"
          type="text"
          value={addrInput}
          onChange={(e) => setAddrInput(e.target.value)}
          placeholder="例如 0x004C"
        />
        <button type="submit" className="btn-primary" disabled={busy}>
          切分地址
        </button>
        <div className="quick-chips">
          {quickAddrs.map((q) => (
            <button
              key={q}
              type="button"
              className="chip-btn"
              onClick={() => {
                setAddrInput(q);
                queryAddr(q);
              }}
            >
              {q}
            </button>
          ))}
        </div>
      </form>

      <div className="bit-ruler" aria-label="十四位字地址位段标尺">
        <div className="bit-seg seg-tag">
          <span>位 13 至 6 · 高八位标记</span>
          <strong>{data?.metrics?.[1]?.value || "0x00"}</strong>
        </div>
        <div className="bit-seg seg-set">
          <span>位 5 至 2 · 四位组号</span>
          <strong>{data?.metrics?.[2]?.value || "第 3 组"}</strong>
        </div>
        <div className="bit-seg seg-off">
          <span>位 1 至 0 · 行内字位</span>
          <strong>{data?.metrics?.[3]?.value || "字位 1"}</strong>
        </div>
      </div>

      {err && <div className="error-strip">{safeText(err)}</div>}

      {Array.isArray(data?.metrics) && (
        <div className="metric-grid">
          {data.metrics.map((m, idx) => (
            <div key={idx} className={`metric-tile tone-${m.tone || "neutral"}`}>
              <span className="metric-label">{safeText(m.label)}</span>
              <strong className="metric-value">{safeText(m.value)}</strong>
            </div>
          ))}
        </div>
      )}

      {Array.isArray(data?.highlights) && (
        <div className="highlights-card">
          <span className="highlights-tag">切分说明</span>
          <ul>
            {data.highlights.map((line, i) => (
              <li key={i}>{safeText(line)}</li>
            ))}
          </ul>
        </div>
      )}

      <DataTable title="典型访问地址分段样本" table={data?.table} />
    </article>
  );
}

export default function App() {
  const navigate = useNavigate();

  return (
    <div className="page-frame">
      <header className="top-ruler">
        <div className="brand-block">
          <div className="brand-seal">路存</div>
          <div className="brand-meta">
            <h1>二路组相联片上缓存观测工作台</h1>
            <p>16 组 × 2 路 × 4 字/行 · 写回脏行缓冲 · 慢存突发回填 · 综合零锁存检验</p>
          </div>
        </div>
        <div className="ruler-right">
          <div className="spec-scale">
            <span>字宽 32 位</span>
            <span>字址 14 位</span>
            <span>容量 128 字</span>
          </div>
          <button
            type="button"
            className="btn-primary"
            onClick={() => navigate("/verdict")}
          >
            前往联检终评
          </button>
        </div>
      </header>

      <nav className="grouped-nav" aria-label="功能分区导航">
        {NAV_GROUPS.map((g) => (
          <div key={g.group} className="nav-cluster">
            <span className="cluster-title">{g.group}</span>
            <div className="cluster-tabs">
              {g.items.map((item) => (
                <NavLink
                  key={item.to}
                  to={item.to}
                  end={item.to === "/"}
                  className={({ isActive }) => (isActive ? "nav-tab active" : "nav-tab")}
                >
                  {item.label}
                </NavLink>
              ))}
            </div>
          </div>
        ))}
      </nav>

      <main className="main-stage">
        <Routes>
          <Route
            path="/"
            element={
              <ViewPage
                endpoint="/api/overview"
                title="缓存概貌"
                allowRun={false}
                secondaryTitle="微架构配置方案目录（前十二组）"
              />
            }
          />
          <Route path="/decode" element={<DecodePage />} />
          <Route path="/lookup" element={<ViewPage endpoint="/api/lookup" title="双路命中" runLabel="运行基础读写验证" />} />
          <Route
            path="/evict"
            element={
              <ViewPage
                endpoint="/api/evict"
                title="替换写回"
                runLabel="运行冲突写回验证"
                secondaryTitle="写回缓冲逐字落盘记录"
              />
            }
          />
          <Route
            path="/refill"
            element={
              <ViewPage
                endpoint="/api/refill"
                title="慢存回填"
                runLabel="运行突发回填验证"
                secondaryTitle="多档慢存延迟检验方案"
              />
            }
          />
          <Route path="/maint" element={<ViewPage endpoint="/api/maint" title="清行冲刷" runLabel="运行维护冲刷验证" />} />
          <Route
            path="/midinv"
            element={
              <ViewPage
                endpoint="/api/midinv"
                title="中途清行"
                runLabel="运行四路夹具验证"
                secondaryTitle="双口径账目交换核对"
              />
            }
          />
          <Route path="/watchdog" element={<ViewPage endpoint="/api/watchdog" title="总线守望" runLabel="运行异常守望验证" />} />
          <Route path="/dual" element={<ViewPage endpoint="/api/dual" title="双核隔墙" runLabel="运行双通道隔离验证" />} />
          <Route path="/batch" element={<ViewPage endpoint="/api/batch" title="成批轨检" runLabel="重跑全部七套激励" />} />
          <Route path="/waves" element={<ViewPage endpoint="/api/waves" title="时序采样" runLabel="重新采样仿真波形" />} />
          <Route path="/synth" element={<ViewPage endpoint="/api/synth" title="综合净查" runLabel="执行逻辑综合净查" />} />
          <Route path="/verdict" element={<ViewPage endpoint="/api/verdict" title="联检终评" runLabel="一键全量联检" />} />
        </Routes>
      </main>
    </div>
  );
}
