"""Detached whole-binary export and reads over it (Kuna spec §6.6, §3.6).

State lives on disk only, so a restarted stdio server picks up a running export:
- Kuna's `.streaming` JSON document (phase, pid, progress, error) while it runs or after a
  load failure;
- `index.jsonl` without `.streaming` once complete;
- our `<file>.export.pid` for the moment before Kuna has created anything.
"""

import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

from kuna_mcp.runner import child_env, run_kuna
from kuna_mcp.shape import diagnostics, strip
from kuna_mcp.tools import Context

_STILL_ACTIVE = 259
_QUERY_LIMITED = 0x1000  # PROCESS_QUERY_LIMITED_INFORMATION
_DETACHED = 0x00000008 | 0x00000200  # DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
_LOG_TAIL_LINES = 20
_ASM_LABEL = re.compile(r"^(\S+):\s+;\s*(0x[0-9a-fA-F]+)\s*$")


# Exports this server started. Holding the Popen objects and polling them reaps finished
# children; the exports themselves are detached and outlive the server if it exits.
_CHILDREN: list[subprocess.Popen] = []


def _reap() -> None:
    _CHILDREN[:] = [p for p in _CHILDREN if p.poll() is None]


def pid_alive(pid: int) -> bool:
    """Return True while a process with this id is running."""
    if sys.platform == "win32":
        kernel = ctypes.windll.kernel32
        handle = kernel.OpenProcess(_QUERY_LIMITED, False, pid)
        if not handle:
            return False
        try:
            code = ctypes.c_ulong()
            kernel.GetExitCodeProcess(handle, ctypes.byref(code))
            return code.value == _STILL_ACTIVE
        finally:
            kernel.CloseHandle(handle)
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


def read_index(export_dir: Path) -> list[dict[str, Any]]:
    """Parse newline-terminated index.jsonl records; a partial last line is skipped."""
    index = export_dir / "index.jsonl"
    if not index.exists():
        return []
    lines = index.read_text(encoding="utf-8").split("\n")[:-1]
    return [json.loads(line) for line in lines if line.strip()]


def _read_json(path: Path) -> dict[str, Any] | None:
    if not path.exists():
        return None
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}  # Kuna may be mid-rewrite; treat as "running, no detail yet".
    return doc if isinstance(doc, dict) else {}


def _read_pid(pid_file: Path) -> int | None:
    try:
        return int(pid_file.read_text().strip())
    except (OSError, ValueError):
        return None


def _tail(log: Path) -> str:
    if not log.exists():
        return ""
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
    return "\n".join(lines[-_LOG_TAIL_LINES:])


def _streaming_state(doc: dict[str, Any], pid: int | None, log: Path) -> dict[str, Any]:
    if doc.get("phase") == "failed":
        return {"state": "failed", "error": doc.get("error"), "log_tail": _tail(log)}
    owner = doc.get("pid") or pid
    if owner and pid_alive(int(owner)):
        progress = {k: doc.get(k) for k in ("phase", "functions_done", "functions_total")}
        return {"state": "running", **progress}
    return {"state": "failed", "error": doc.get("error"), "log_tail": _tail(log)}


def _state(export_dir: Path, pid_file: Path, log: Path) -> dict[str, Any] | None:
    pid = _read_pid(pid_file)
    doc = _read_json(export_dir / ".streaming")
    if doc is not None:
        return _streaming_state(doc, pid, log)
    rows = read_index(export_dir)
    if rows:
        failed = sum(1 for r in rows if r.get("error"))
        return {"state": "complete", "ok": len(rows) - failed, "failed": failed}
    if pid and pid_alive(pid):
        return {"state": "running", "phase": "starting"}
    if export_dir.exists() or pid_file.exists():
        return {"state": "failed", "error": None, "log_tail": _tail(log)}
    return None


def export(ctx: Context, binary: str, case_dir: str, overwrite: bool = False) -> dict[str, Any]:
    """Start, or report on, a whole-binary export into <case_dir>/kuna/<file name>/.

    Never starts a second export while one is running, even with overwrite.
    """
    path = ctx.policy.binary(binary)
    root = ctx.policy.case_dir(case_dir) / "kuna"
    export_dir = root / path.name
    pid_file, log = root / f"{path.name}.export.pid", root / f"{path.name}.export.log"
    paths = {"export_dir": str(export_dir), "index": str(export_dir / "index.jsonl")}
    _reap()
    current = _state(export_dir, pid_file, log)
    if current and (current["state"] == "running" or not overwrite):
        return {**current, **paths}
    if export_dir.exists():
        shutil.rmtree(export_dir)
    root.mkdir(exist_ok=True)
    with log.open("w", encoding="utf-8") as fh:
        proc = subprocess.Popen(
            [
                *ctx.cfg.command,
                "decompile-project",
                str(path),
                "--stream",
                "--jobs",
                ctx.cfg.jobs,
                "-o",
                str(export_dir),
            ],
            env=child_env(ctx.cfg),
            stdin=subprocess.DEVNULL,
            stdout=fh,
            stderr=subprocess.STDOUT,
            close_fds=True,
            creationflags=_DETACHED if sys.platform == "win32" else 0,
        )
    _CHILDREN.append(proc)
    pid_file.write_text(str(proc.pid))
    return {"state": "started", **paths}


def _find(rows: list[dict[str, Any]], function: str) -> dict[str, Any] | None:
    want = function.lower()
    for row in rows:
        if row.get("name") == function or str(row.get("addr", "")).lower() == want:
            return row
    return None


def _asm_block(export_dir: Path, row: dict[str, Any], max_bytes: int) -> str:
    asm = next(export_dir.glob("*.asm"))
    want = str(row["addr"]).lower()
    out: list[str] = []
    used = 0
    with asm.open(encoding="utf-8", errors="replace") as fh:
        for line in fh:
            label = _ASM_LABEL.match(line)
            inside = bool(out)
            if label and inside:
                break  # the next function's label ends this block
            if not inside and not (label and label.group(2).lower() == want):
                continue
            out.append(line)
            used += len(line)
            if used > max_bytes:
                break
    return "".join(out)


def _c_block(export_dir: Path, row: dict[str, Any], max_bytes: int) -> tuple[str, bool]:
    c_file = next(export_dir.glob("*.c"))
    length = int(row["c_len"])
    with c_file.open("rb") as fh:
        fh.seek(int(row["c_offset"]))
        raw = fh.read(min(length, max_bytes))
    return raw.decode("utf-8", errors="replace"), length > max_bytes


def export_read(ctx: Context, export_dir: str, function: str, part: str = "c") -> dict[str, Any]:
    """Return one function's block from an export, located through index.jsonl."""
    if part not in ("c", "asm"):
        raise ValueError(f"part must be 'c' or 'asm'; got {part!r}")
    root = ctx.policy.export_dir(export_dir)
    row = _find(read_index(root), function)
    if row is None:
        running = (root / ".streaming").exists()
        return {
            "state": "running" if running else "not-found",
            "function": function,
            "hint": "Not exported yet; retry when kuna_export reports complete."
            if running
            else "No such function in this export.",
        }
    head = {"state": "ok", "name": row["name"], "addr": row["addr"], "error": row.get("error")}
    if part == "asm":
        return {**head, "asm": _asm_block(root, row, ctx.max_bytes)}
    code, truncated = _c_block(root, row, ctx.max_bytes)
    return {**head, "code": code, "truncated": truncated}


def unpack(ctx: Context, binary: str, case_dir: str) -> dict[str, Any]:
    """Unpack a packed image into <case_dir>/unpacked/<file name>."""
    path = ctx.policy.binary(binary)
    out_dir = ctx.policy.case_dir(case_dir) / "unpacked"
    out_dir.mkdir(exist_ok=True)
    target = out_dir / path.name
    ran = run_kuna(ctx.cfg, ["unpack", str(path), "-o", str(target), "--json"])
    return {
        "unpacked": str(target),
        "result": strip(json.loads(ran.stdout)) if ran.stdout.strip() else None,
        "diagnostics": diagnostics(ran.stderr),
    }
