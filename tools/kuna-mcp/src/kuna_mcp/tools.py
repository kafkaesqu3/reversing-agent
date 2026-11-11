"""Read-only Kuna tools as plain functions (Kuna spec §6.2; flags per §3.6).

Each function validates its paths first, so a rejected path never reaches Kuna, and
returns a dict ready for `shape.dumps`.
"""

import json
import re
from dataclasses import dataclass
from typing import Any

from kuna_mcp.paths import PathPolicy
from kuna_mcp.runner import KunaConfig, run_kuna
from kuna_mcp.shape import cap, diagnostics, dumps, strip

MAX_TARGETS = 20
MAX_OPTIONS = 15
NARROW_HINT = "Narrow the call, or run kuna_export and read bodies with kuna_export_read."
_BARE_HEX = re.compile(r"^0x[0-9a-f]+$", re.IGNORECASE)
_OPTION_FIELDS = ("option", "values", "default", "summary", "use_when")


@dataclass(frozen=True)
class Context:
    """Everything a tool call needs.

    Args:
        cfg: How to invoke Kuna.
        policy: Path confinement for every path argument.
        max_bytes: Response size cap for one tool result.
    """

    cfg: KunaConfig
    policy: PathPolicy
    max_bytes: int


def _json(ctx: Context, args: list[str]) -> tuple[Any, list[str]]:
    ran = run_kuna(ctx.cfg, args)
    return json.loads(ran.stdout), diagnostics(ran.stderr)


def _flags(args: list[str], pairs: dict[str, object]) -> list[str]:
    for name, value in pairs.items():
        if value is not None:
            args += [name, str(value)]
    return args


def split_targets(targets: list[str]) -> list[str]:
    """Route names to one --functions list and each 0x address to its own --addr."""
    names = [t for t in targets if not t.lower().startswith("0x")]
    out = ["--functions", ",".join(names)] if names else []
    for addr in (t for t in targets if t.lower().startswith("0x")):
        out += ["--addr", addr]
    return out


def _with_records(ctx: Context, doc: dict[str, Any], key: str, diag: list[str]) -> dict:
    """Keep a document's header and cap its record list within the byte budget."""
    records = doc.pop(key, [])
    budget = ctx.max_bytes - len(dumps(doc).encode("utf-8"))
    return {**doc, **cap(records, budget, NARROW_HINT), "diagnostics": diag}


def triage(ctx: Context, binary: str) -> dict[str, Any]:
    """Summarise a binary: counts, entry, runtime[] hand-offs and header warnings."""
    path = ctx.policy.binary(binary)
    data, diag = _json(ctx, ["functions", str(path), "--summary", "--json"])
    data = strip(data)
    data.setdefault("warnings", [])
    data.setdefault("summary", {}).setdefault("runtime", [])
    return {**data, "diagnostics": diag}


def functions(  # noqa: PLR0913 - keyword-only filters mirror the CLI
    ctx: Context,
    binary: str,
    *,
    filter: str | None = None,
    min_size: int | None = None,
    reachable_from: str | None = None,
    sort: str | None = None,
    offset: int = 0,
    limit: int = 200,
) -> dict[str, Any]:
    """List functions, paged here because kuna has --limit but no offset."""
    args = ["functions", str(ctx.policy.binary(binary)), "--json"]
    _flags(
        args,
        {
            "--filter": filter,
            "--min-size": min_size,
            "--reachable-from": reachable_from,
            "--sort": sort,
        },
    )
    data, diag = _json(ctx, args)
    rows = [
        {k: f.get(k) for k in ("name", "address_hex", "size", "aliases")}
        for f in data.get("functions", [])
    ]
    end = offset + limit
    return {
        "functions": rows[offset:end],
        "total": len(rows),
        "next_offset": end if end < len(rows) else None,
        "diagnostics": diag,
    }


def decompile(
    ctx: Context,
    binary: str,
    targets: list[str],
    mode: str | None = None,
    options: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Decompile 1-20 functions by name or 0x address, optionally flipping options."""
    if not 1 <= len(targets) <= MAX_TARGETS:
        raise ValueError(f"targets must hold 1 to {MAX_TARGETS} entries; got {len(targets)}")
    args = ["decompile-all", str(ctx.policy.binary(binary)), "--json", *split_targets(targets)]
    _flags(args, {"--mode": mode})
    for name, value in (options or {}).items():
        args += ["--option", name, str(value)]
    data, diag = _json(ctx, args)
    keep = ("name", "address_hex", "code", "error", "unstructured_gotos")
    records = [{k: f.get(k) for k in keep} for f in data.get("functions", [])]
    return {**cap(records, ctx.max_bytes, NARROW_HINT), "diagnostics": diag}


def _listing(ctx: Context, sub: str, binary: str, target: str, flags: list[str]) -> dict:
    args = [sub, str(ctx.policy.binary(binary)), target]
    if _BARE_HEX.match(target):
        args.append("--addr")
    data, diag = _json(ctx, [*args, "--json", *flags])
    key = "instructions" if "instructions" in data else "rows"
    return _with_records(ctx, strip(data), key, diag)


def disassemble(
    ctx: Context,
    binary: str,
    target: str,
    count: int | None = None,
    follow: bool = False,
) -> dict[str, Any]:
    """Disassemble a function, a 0x address, or a 0xS-0xE range."""
    flags = _flags([], {"--count": count})
    if follow:
        flags.append("--follow")
    return _listing(ctx, "disassemble", binary, target, flags)


def read(
    ctx: Context,
    binary: str,
    target: str,
    size: int | None = None,
    as_type: str | None = None,
) -> dict[str, Any]:
    """Read bytes or typed data at a target."""
    return _listing(ctx, "read", binary, target, _flags([], {"--bytes": size, "--as": as_type}))


def _scan(ctx: Context, sub: str, binary: str, flags: dict[str, object], key: str) -> dict:
    args = _flags([sub, str(ctx.policy.binary(binary)), "--json"], flags)
    data, diag = _json(ctx, args)
    return _with_records(ctx, strip(data), key, diag)


def xrefs(
    ctx: Context,
    binary: str,
    xref_to: str | None = None,
    xref_from: str | None = None,
    kind: str | None = None,
) -> dict[str, Any]:
    """References to (xref_to) or from (xref_from) one target; exactly one direction."""
    if (xref_to is None) == (xref_from is None):
        raise ValueError("pass exactly one of xref_to or xref_from")
    flags = {"--to": xref_to, "--from": xref_from, "--kind": kind}
    return _scan(ctx, "xrefs", binary, flags, "xrefs")


def strings(
    ctx: Context,
    binary: str,
    filter: str | None = None,
    encoding: str | None = None,
    min_length: int | None = None,
) -> dict[str, Any]:
    """Strings with the functions that reference them."""
    flags = {"--filter": filter, "--encoding": encoding, "--min-length": min_length}
    return _scan(ctx, "strings", binary, flags, "strings")


def crypto(ctx: Context, binary: str, algorithm: str | None = None) -> dict[str, Any]:
    """Crypto constants with the functions that use them."""
    return _scan(ctx, "crypto", binary, {"--algorithm": algorithm}, "constants")


def options(ctx: Context, query: str) -> dict[str, Any]:
    """Find decompiler options by symptom text (case-insensitive substring)."""
    rows, _ = _json(ctx, ["catalog", "--json"])
    q = query.lower()
    hits = [
        {k: o.get(k) for k in _OPTION_FIELDS}
        for o in rows
        if any(q in str(o.get(f, "")).lower() for f in ("option", "summary", "use_when"))
    ]
    return {"options": hits[:MAX_OPTIONS], "total_matches": len(hits)}
