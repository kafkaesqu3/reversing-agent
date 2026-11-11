"""Shape Kuna's JSON for an agent context (Kuna spec §6.3, §3.6)."""

import json
from typing import Any

# Bulky fields with no reading value, and the decimal twins of every *_hex field.
DROP_KEYS = frozenset(
    {
        "line_mappings",
        "variables",
        "types",
        "address",
        "start",
        "end",
        "from_address",
        "to_address",
    }
)
MAX_DIAGNOSTICS = 40


def strip(obj: Any) -> Any:
    """Recursively drop fields that cost bytes and carry no reading value."""
    if isinstance(obj, dict):
        return {k: strip(v) for k, v in obj.items() if k not in DROP_KEYS}
    if isinstance(obj, list):
        return [strip(v) for v in obj]
    return obj


def dumps(obj: Any) -> str:
    """Serialise compactly."""
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


def _size(obj: Any) -> int:
    return len(dumps(obj).encode("utf-8"))


def cap(records: list[Any], max_bytes: int, hint: str) -> dict[str, Any]:
    """Keep whole records until the serialised result would exceed max_bytes."""
    full = {"records": records, "truncated": False}
    if _size(full) <= max_bytes:
        return full
    kept: list[Any] = []
    for record in records:
        if _size({"records": [*kept, record], "truncated": True, "hint": hint}) > max_bytes:
            break
        kept.append(record)
    return {"records": kept, "truncated": True, "hint": hint}


def diagnostics(stderr: str) -> list[str]:
    """Return Kuna's stderr as at most MAX_DIAGNOSTICS non-empty lines."""
    return [line for line in stderr.splitlines() if line.strip()][:MAX_DIAGNOSTICS]
