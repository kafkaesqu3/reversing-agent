import json
from pathlib import Path

import anyio
import pytest
from mcp import Client

from kuna_mcp.__main__ import main
from kuna_mcp.paths import PathPolicy
from kuna_mcp.server import TOOL_NAMES, build_server
from kuna_mcp.tools import Context

HERE = Path(__file__).parent


@pytest.fixture
def server(kuna_cfg, tmp_path: Path):
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cases = tmp_path / "cases"
    cases.mkdir()
    return build_server(Context(kuna_cfg, PathPolicy([samples], [], cases), 48000)), samples


def call(srv, name: str, args: dict):
    async def go():
        async with Client(srv) as client:
            return await client.call_tool(name, args)

    return anyio.run(go)


def test_lists_exactly_the_twelve_tools_with_read_hints(server):
    srv, _ = server

    async def go():
        async with Client(srv) as client:
            return (await client.list_tools()).tools

    tools = {tool.name: tool for tool in anyio.run(go)}
    assert sorted(tools) == sorted(TOOL_NAMES)
    assert tools["kuna_triage"].annotations.read_only_hint is True
    assert tools["kuna_export"].annotations.read_only_hint is False


def test_triage_returns_json_text(server):
    srv, samples = server
    result = call(srv, "kuna_triage", {"binary": str(samples / "winver.exe")})
    assert not result.is_error
    assert "summary" in json.loads(result.content[0].text)


def test_functions_keyword_filters_reach_kuna(server, fake_log):
    srv, samples = server
    result = call(srv, "kuna_functions", {"binary": str(samples / "winver.exe"), "limit": 3})
    assert len(json.loads(result.content[0].text)["functions"]) == 3


def test_rejected_path_is_a_tool_error_naming_the_argument(server, tmp_path):
    srv, _ = server
    stray = tmp_path / "stray.exe"
    stray.write_bytes(b"MZ")
    result = call(srv, "kuna_triage", {"binary": str(stray)})
    assert result.is_error
    assert "binary" in result.content[0].text


def test_version_mismatch_exits_nonzero_before_serving(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("FAKE_KUNA_VERSION", "kuna 1.785")
    fake = tmp_path / "kuna.cmd"
    python = Path(__import__("sys").executable)
    fake.write_text(f'@"{python}" "{HERE / "fake_kuna.py"}" %*\n')
    (tmp_path / "cases").mkdir()
    rc = main(
        [
            "--kuna",
            str(fake),
            "--specs",
            str(tmp_path),
            "--expect-version",
            "1.808",
            "--cases-root",
            str(tmp_path / "cases"),
        ]
    )
    assert rc == 2
    assert "1.785" in capsys.readouterr().err
