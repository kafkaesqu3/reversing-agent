import json

from kuna_mcp.shape import cap, diagnostics, dumps, strip
from tests.conftest import FIXTURES


def test_strip_drops_bulky_and_decimal_fields_recursively():
    raw = {
        "start": 1,
        "start_hex": "0x1",
        "end": 2,
        "end_hex": "0x2",
        "bytes": 4,
        "functions": [
            {
                "name": "f",
                "address": 4096,
                "address_hex": "0x1000",
                "line_mappings": [1],
                "variables": [2],
                "types": [3],
                "code": "x",
            }
        ],
        "xrefs": [
            {"from_address": 1, "from_address_hex": "0x1", "to_address": 2, "to_address_hex": "0x2"}
        ],
    }
    assert strip(raw) == {
        "start_hex": "0x1",
        "end_hex": "0x2",
        "bytes": 4,
        "functions": [{"name": "f", "address_hex": "0x1000", "code": "x"}],
        "xrefs": [{"from_address_hex": "0x1", "to_address_hex": "0x2"}],
    }


def test_dumps_is_compact_and_keeps_non_ascii():
    assert dumps({"a": [1, 2], "s": "é"}) == '{"a":[1,2],"s":"é"}'


def test_cap_truncates_on_a_record_boundary_with_a_hint():
    records = [{"code": "x" * 100} for _ in range(10)]
    out = cap(records, max_bytes=350, hint="use kuna_export")
    assert out["truncated"] is True
    assert out["hint"] == "use kuna_export"
    assert len(dumps(out).encode()) <= 350
    assert out["records"] and all(r == {"code": "x" * 100} for r in out["records"])


def test_cap_leaves_small_results_alone():
    assert cap([{"a": 1}], max_bytes=1000, hint="h") == {"records": [{"a": 1}], "truncated": False}


def test_diagnostics_caps_at_forty_non_empty_lines():
    assert len(diagnostics("\n".join(f"l{i}" for i in range(100)))) == 40
    assert diagnostics("\n\n") == []


def test_real_capture_loses_every_decimal_address():
    raw = json.loads((FIXTURES / "xrefs-to.json").read_text(encoding="utf-8"))
    text = dumps(strip(raw))
    for key in ('"address":', '"from_address":', '"to_address":'):
        assert key not in text
    assert '"address_hex":' in text
