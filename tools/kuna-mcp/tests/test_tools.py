import json
from pathlib import Path

import pytest

from kuna_mcp.paths import PathPolicy, PathRejected
from kuna_mcp.runner import KunaError
from kuna_mcp.shape import dumps
from kuna_mcp.tools import (
    Context,
    crypto,
    decompile,
    disassemble,
    functions,
    options,
    read,
    split_targets,
    strings,
    triage,
    xrefs,
)


@pytest.fixture
def ctx(kuna_cfg, tmp_path: Path) -> Context:
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cases = tmp_path / "cases"
    cases.mkdir()
    return Context(kuna_cfg, PathPolicy([samples, cases], [], cases), max_bytes=48000)


@pytest.fixture
def binary(tmp_path: Path) -> str:
    return str(tmp_path / "samples" / "winver.exe")


def argv(log: Path) -> list[str]:
    return json.loads(log.read_text().splitlines()[-1])["argv"]


def test_split_targets_repeats_addr_and_joins_names():
    assert split_targets(["main", "0x1000", "sub_2", "0X2000"]) == [
        "--functions",
        "main,sub_2",
        "--addr",
        "0x1000",
        "--addr",
        "0X2000",
    ]


def test_triage_keeps_runtime_and_warnings_and_drops_decimals(ctx, binary, fake_log):
    out = triage(ctx, binary)
    assert argv(fake_log) == ["functions", binary, "--summary", "--json"]
    assert out["summary"]["runtime"] == []
    assert out["warnings"] == []
    assert '"address":' not in dumps(out)
    assert out["summary"]["entry"]["address_hex"].startswith("0x")


def test_functions_pages_in_the_wrapper(ctx, binary):
    first = functions(ctx, binary, offset=0, limit=2)
    assert len(first["functions"]) == 2
    assert first["next_offset"] == 2
    assert first["total"] == 69
    assert set(first["functions"][0]) == {"name", "address_hex", "size", "aliases"}
    last = functions(ctx, binary, offset=68, limit=2)
    assert len(last["functions"]) == 1
    assert last["next_offset"] is None


def test_functions_passes_triage_flags(ctx, binary, fake_log):
    functions(ctx, binary, filter="^sub_", min_size=16, reachable_from="0x1400013c0", sort="size")
    assert argv(fake_log)[2:] == [
        "--json",
        "--filter",
        "^sub_",
        "--min-size",
        "16",
        "--reachable-from",
        "0x1400013c0",
        "--sort",
        "size",
    ]


def test_decompile_caps_targets_at_twenty(ctx, binary):
    with pytest.raises(ValueError, match="1 to 20"):
        decompile(ctx, binary, [f"f{i}" for i in range(21)])
    with pytest.raises(ValueError, match="1 to 20"):
        decompile(ctx, binary, [])


def test_decompile_passes_options_and_mode(ctx, binary, fake_log):
    out = decompile(ctx, binary, ["sub_140002010"], mode="fast", options={"a": "1", "b": "2"})
    assert argv(fake_log)[2:] == [
        "--json",
        "--functions",
        "sub_140002010",
        "--mode",
        "fast",
        "--option",
        "a",
        "1",
        "--option",
        "b",
        "2",
    ]
    record = out["records"][0]
    assert set(record) == {"name", "address_hex", "code", "error", "unstructured_gotos"}
    assert record["code"]


def test_decompile_truncates_on_a_function_boundary(ctx, binary):
    small = Context(ctx.cfg, ctx.policy, max_bytes=200)
    out = decompile(small, binary, ["sub_140002010"])
    assert out["truncated"] is True
    assert out["records"] == []
    assert "kuna_export" in out["hint"]


def test_disassemble_marks_a_bare_hex_target_and_passes_switches(ctx, binary, fake_log):
    disassemble(ctx, binary, "0x140002010", count=8, follow=True)
    assert argv(fake_log)[1:] == [
        binary,
        "0x140002010",
        "--addr",
        "--json",
        "--count",
        "8",
        "--follow",
    ]
    disassemble(ctx, binary, "0x1000-0x1040")
    assert "--addr" not in argv(fake_log)


def test_disassemble_returns_instructions_without_decimal_bounds(ctx, binary):
    out = disassemble(ctx, binary, "sub_140002010")
    assert out["records"][0]["mnemonic"]
    assert "start" not in out and out["start_hex"] == "0x140002010"


def test_read_uses_size_and_as_type(ctx, binary, fake_log):
    out = read(ctx, binary, "sub_140002010", size=32, as_type="data")
    assert argv(fake_log)[3:] == ["--json", "--bytes", "32", "--as", "data"]
    assert "ascii" in out["records"][0]


def test_xrefs_needs_exactly_one_direction(ctx, binary):
    with pytest.raises(ValueError, match="exactly one"):
        xrefs(ctx, binary, xref_to="a", xref_from="b")
    with pytest.raises(ValueError, match="exactly one"):
        xrefs(ctx, binary)


def test_xrefs_to_passes_kind(ctx, binary, fake_log):
    out = xrefs(ctx, binary, xref_to="sub_140002010", kind="call")
    assert argv(fake_log)[2:] == ["--json", "--to", "sub_140002010", "--kind", "call"]
    assert out["count"] == 2 and len(out["records"]) == 2


def test_strings_and_crypto_use_their_record_keys(ctx, binary):
    assert len(strings(ctx, binary)["records"]) == 92
    assert crypto(ctx, binary)["records"] == []


def test_options_searches_case_insensitively_and_caps_at_fifteen(ctx):
    out = options(ctx, "GOTO")
    assert len(out["options"]) == 15
    assert out["total_matches"] == 30
    assert set(out["options"][0]) == {"option", "values", "default", "summary", "use_when"}


def test_binary_outside_roots_is_refused_before_kuna_runs(ctx, fake_log, tmp_path):
    other = tmp_path / "elsewhere.exe"
    other.write_bytes(b"MZ")
    with pytest.raises(PathRejected):
        triage(ctx, str(other))
    assert not fake_log.exists()


def test_kuna_failure_surfaces_as_kuna_error(ctx, binary, monkeypatch):
    monkeypatch.setenv("FAKE_KUNA_EXIT", "2")
    with pytest.raises(KunaError, match="exit code 2"):
        strings(ctx, binary)
