"""仿真与综合脚本执行封装。"""

from __future__ import annotations

import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS_DIR = ROOT / "scripts"
RUNS_DIR = ROOT / "data" / "runs"
SCENARIOS_DIR = ROOT / "data" / "scenarios"
PROFILES_DIR = ROOT / "configs" / "profiles"


def run_script(script_name: str, timeout: int = 180) -> tuple[bool, str]:
    script_path = SCRIPTS_DIR / script_name
    RUNS_DIR.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        ["sh", str(script_path)],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    combined = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    return proc.returncode == 0, combined


def read_run_log(filename: str) -> str:
    target = RUNS_DIR / filename
    if not target.exists():
        return ""
    return target.read_text(encoding="utf-8", errors="replace")


def read_pipe_table(path: Path) -> list[list[str]]:
    if not path.exists():
        return []
    rows: list[list[str]] = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        rows.append([cell.strip() for cell in line.split("|")])
    return rows


def list_profiles() -> list[dict[str, str]]:
    out: list[dict[str, str]] = []
    if not PROFILES_DIR.exists():
        return out
    for cfg in sorted(PROFILES_DIR.glob("*/profile.cfg")):
        entry: dict[str, str] = {"dir": cfg.parent.name}
        for line in cfg.read_text(encoding="utf-8").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                entry[k.strip()] = v.strip()
        out.append(entry)
    return out
