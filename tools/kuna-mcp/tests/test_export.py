import json
import sys
import time
from dataclasses import replace
from pathlib import Path

import pytest

from kuna_mcp import export as ex
from kuna_mcp.paths import PathPolicy, PathRejected
from kuna_mcp.tools import Context

HERE = Path(__file__).parent


@pytest.fixture
def ctx(kuna_cfg, tmp_path: Path) -> Context:
    cases = tmp_path / "cases"
    (cases / "c1-abc").mkdir(parents=True)
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cfg = replace(kuna_cfg, command=(sys.executable, str(HERE / "fake_export.py")))
    return Context(cfg, PathPolicy([samples, cases], [], cases), max_bytes=48000)


@pytest.fixture
def where(tmp_path: Path) -> tuple[str, str, Path]:
    case = tmp_path / "cases" / "c1-abc"
    return str(tmp_path / "samples" / "winver.exe"), str(case), case / "kuna" / "winver.exe"


def settle(ctx: Context, binary: str, case: str, limit: float = 20.0) -> dict:
    end = time.monotonic() + limit
    while time.monotonic() < end:
        out = ex.export(ctx, binary, case)
        if out["state"] not in ("started", "running"):
            return out
        time.sleep(0.1)
    raise AssertionError("export never settled")


def test_absent_export_starts_then_completes(ctx, where):
    b, c, d = where
    assert ex.export(ctx, b, c)["state"] == "started"
    done = settle(ctx, b, c)
    assert done["state"] == "complete"
    assert (done["ok"], done["failed"]) == (32, 0)
    assert (d.parent / "winver.exe.export.log").exists()


def test_second_call_while_starting_never_spawns_again(ctx, where, monkeypatch):
    b, c, _ = where
    monkeypatch.setenv("FAKE_EXPORT_SLEEP", "1")
    assert ex.export(ctx, b, c)["state"] == "started"
    assert ex.export(ctx, b, c)["state"] == "running"
    settle(ctx, b, c)


def test_failed_phase_in_streaming_document_reports_failed(ctx, where, monkeypatch):
    b, c, _ = where
    monkeypatch.setenv("FAKE_EXPORT_FAIL", "1")
    ex.export(ctx, b, c)
    out = settle(ctx, b, c)
    assert out["state"] == "failed"
    assert "sleigh" in out["error"]


def test_streaming_document_with_dead_pid_reports_failed_with_log_tail(ctx, where, monkeypatch):
    b, c, d = where
    d.mkdir(parents=True)
    (d / ".streaming").write_text(json.dumps({"phase": "decompiling", "pid": 4242}))
    (d.parent / "winver.exe.export.log").write_text("boom\n")
    monkeypatch.setattr(ex, "pid_alive", lambda pid: False)
    out = ex.export(ctx, b, c)
    assert out["state"] == "failed"
    assert "boom" in out["log_tail"]


def test_running_export_reports_progress(ctx, where, monkeypatch):
    b, c, d = where
    d.mkdir(parents=True)
    (d / ".streaming").write_text(
        json.dumps(
            {"phase": "decompiling", "pid": 4242, "functions_done": 3, "functions_total": 32}
        )
    )
    monkeypatch.setattr(ex, "pid_alive", lambda pid: True)
    out = ex.export(ctx, b, c)
    assert (out["state"], out["functions_done"], out["functions_total"]) == ("running", 3, 32)


def test_overwrite_replaces_a_complete_export(ctx, where):
    b, c, _ = where
    ex.export(ctx, b, c)
    settle(ctx, b, c)
    assert ex.export(ctx, b, c)["state"] == "complete"
    assert ex.export(ctx, b, c, overwrite=True)["state"] == "started"
    assert settle(ctx, b, c)["state"] == "complete"


def test_partial_last_index_line_is_ignored(tmp_path):
    (tmp_path / "index.jsonl").write_text('{"seq":0,"name":"a"}\n{"seq":1,"na')
    assert [r["name"] for r in ex.read_index(tmp_path)] == ["a"]


def test_export_read_slices_c_by_byte_offset_by_name_and_address(ctx, where):
    b, c, d = where
    ex.export(ctx, b, c)
    settle(ctx, b, c)
    out = ex.export_read(ctx, str(d), "sub_140001010")
    assert out["code"].startswith("// Function: sub_140001010 @ 0x140001010")
    assert out["error"] is None
    assert ex.export_read(ctx, str(d), "0x140001010")["code"] == out["code"]


def test_export_read_asm_returns_one_labelled_block(ctx, where):
    b, c, d = where
    ex.export(ctx, b, c)
    settle(ctx, b, c)
    asm = ex.export_read(ctx, str(d), "sub_140001010", part="asm")["asm"]
    assert asm.startswith("sub_140001010:")
    assert "sub_1400010f0:" not in asm


def test_export_read_unknown_function(ctx, where):
    b, c, d = where
    ex.export(ctx, b, c)
    settle(ctx, b, c)
    assert ex.export_read(ctx, str(d), "no_such_fn")["state"] == "not-found"


def test_export_read_rejects_a_bad_part(ctx, where):
    b, c, d = where
    ex.export(ctx, b, c)
    settle(ctx, b, c)
    with pytest.raises(ValueError, match="part"):
        ex.export_read(ctx, str(d), "sub_140001010", part="h")


def test_export_dir_outside_cases_is_refused(ctx, tmp_path):
    with pytest.raises(PathRejected, match="export_dir"):
        ex.export_read(ctx, str(tmp_path / "samples"), "main")
