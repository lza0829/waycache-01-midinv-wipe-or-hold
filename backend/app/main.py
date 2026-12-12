"""路存观测服务接口：只输出结构化展示字段，确保页面无原始文本甩屏。"""

from __future__ import annotations

from typing import Any

from fastapi import FastAPI, Query
from fastapi.middleware.cors import CORSMiddleware

from harness import views

app = FastAPI(title="路存 · 二路组相联片上缓存观测服务", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


def _sanitize(payload: dict[str, Any]) -> dict[str, Any]:
    clean_highlights = []
    for item in payload.get("highlights") or []:
        if isinstance(item, str):
            text = item.strip()
            if text and not text.startswith("{") and not text.startswith("["):
                clean_highlights.append(text)
    out: dict[str, Any] = {
        "title": str(payload.get("title") or ""),
        "subtitle": str(payload.get("subtitle") or ""),
        "status": str(payload.get("status") or "ready"),
        "metrics": list(payload.get("metrics") or []),
        "highlights": clean_highlights,
    }
    if payload.get("query_addr"):
        out["query_addr"] = str(payload["query_addr"])
    if payload.get("table") is not None:
        out["table"] = payload["table"]
    if payload.get("secondary_table") is not None:
        out["secondary_table"] = payload["secondary_table"]
    if payload.get("wave_tracks") is not None:
        out["wave_tracks"] = payload["wave_tracks"]
    return out


@app.get("/api/health")
def health():
    return {"status": "pass", "service": "waycache", "ready": True}


@app.get("/api/overview")
def api_overview():
    return _sanitize(views.overview_view())


@app.get("/api/decode")
def api_decode(addr: str = Query(default="0x000D")):
    return _sanitize(views.decode_view(addr))


@app.get("/api/lookup")
def api_lookup_get():
    return _sanitize(views.lookup_view(force_run=False))


@app.post("/api/lookup")
def api_lookup_run():
    return _sanitize(views.lookup_view(force_run=True))


@app.get("/api/evict")
def api_evict_get():
    return _sanitize(views.evict_view(force_run=False))


@app.post("/api/evict")
def api_evict_run():
    return _sanitize(views.evict_view(force_run=True))


@app.get("/api/refill")
def api_refill_get():
    return _sanitize(views.refill_view(force_run=False))


@app.post("/api/refill")
def api_refill_run():
    return _sanitize(views.refill_view(force_run=True))


@app.get("/api/maint")
def api_maint_get():
    return _sanitize(views.maint_view(force_run=False))


@app.post("/api/maint")
def api_maint_run():
    return _sanitize(views.maint_view(force_run=True))


@app.get("/api/watchdog")
def api_watchdog_get():
    return _sanitize(views.watchdog_view(force_run=False))


@app.post("/api/watchdog")
def api_watchdog_run():
    return _sanitize(views.watchdog_view(force_run=True))


@app.get("/api/dual")
def api_dual_get():
    return _sanitize(views.dual_view(force_run=False))


@app.post("/api/dual")
def api_dual_run():
    return _sanitize(views.dual_view(force_run=True))


@app.get("/api/midinv")
def api_midinv_get():
    return _sanitize(views.midinv_view(force_run=False))


@app.post("/api/midinv")
def api_midinv_run():
    return _sanitize(views.midinv_view(force_run=True))


@app.get("/api/batch")
def api_batch_get():
    return _sanitize(views.batch_view(force_run=False))


@app.post("/api/batch")
def api_batch_run():
    return _sanitize(views.batch_view(force_run=True))


@app.get("/api/waves")
def api_waves_get():
    return _sanitize(views.waves_view(force_run=False))


@app.post("/api/waves")
def api_waves_run():
    return _sanitize(views.waves_view(force_run=True))


@app.get("/api/synth")
def api_synth_get():
    return _sanitize(views.synth_view(force_run=False))


@app.post("/api/synth")
def api_synth_run():
    return _sanitize(views.synth_view(force_run=True))


@app.get("/api/verdict")
def api_verdict_get():
    return _sanitize(views.verdict_view(force_run=False))


@app.post("/api/verdict")
def api_verdict_run():
    return _sanitize(views.verdict_view(force_run=True))
