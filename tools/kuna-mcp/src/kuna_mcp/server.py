"""Register the twelve Kuna tools on an MCPServer (Kuna spec §6.2)."""

from collections.abc import Callable
from typing import Any

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.types import ToolAnnotations

from kuna_mcp import export as ex
from kuna_mcp import tools as t
from kuna_mcp.paths import PathRejected
from kuna_mcp.runner import KunaError
from kuna_mcp.shape import dumps
from kuna_mcp.tools import Context

TOOL_NAMES = (
    "kuna_triage",
    "kuna_functions",
    "kuna_decompile",
    "kuna_disassemble",
    "kuna_read",
    "kuna_xrefs",
    "kuna_strings",
    "kuna_crypto",
    "kuna_options",
    "kuna_export",
    "kuna_export_read",
    "kuna_unpack",
)
_READ = ToolAnnotations(read_only_hint=True, open_world_hint=False)
_WRITE = ToolAnnotations(read_only_hint=False, destructive_hint=False, open_world_hint=False)


def _answer(call: Callable[[], dict[str, Any]]) -> str:
    """Run a tool and serialise it; expected failures reach the model with their message.

    mcp 2.x reports any other exception as a bare "Error executing tool <name>", which would
    hide the argument name, the allowed roots and Kuna's own stderr from the agent.
    """
    try:
        return dumps(call())
    except (PathRejected, KunaError, ValueError) as exc:
        raise ToolError(str(exc)) from exc


def _register_read_tools(mcp: MCPServer, ctx: Context) -> None:  # noqa: C901 - flat list
    @mcp.tool(annotations=_READ)
    def kuna_triage(binary: str) -> str:
        """Summarise a binary: function counts, entry, runtime[] hand-offs, header warnings."""
        return _answer(lambda: t.triage(ctx, binary))

    @mcp.tool(annotations=_READ)
    def kuna_functions(  # noqa: PLR0913 - keyword-only filters mirror the CLI
        binary: str,
        *,
        filter: str | None = None,
        min_size: int | None = None,
        reachable_from: str | None = None,
        sort: str | None = None,
        offset: int = 0,
        limit: int = 200,
    ) -> str:
        """List functions (name, address_hex, size, aliases), paged by offset/limit.

        filter is a regex over names and aliases; sort is addr, size or name.
        """
        return _answer(
            lambda: t.functions(
                ctx,
                binary,
                filter=filter,
                min_size=min_size,
                reachable_from=reachable_from,
                sort=sort,
                offset=offset,
                limit=limit,
            )
        )

    @mcp.tool(annotations=_READ)
    def kuna_decompile(
        binary: str,
        targets: list[str],
        mode: str | None = None,
        options: dict[str, str] | None = None,
    ) -> str:
        """Decompile 1-20 functions by name or 0x address.

        mode is auto, reliable, aggressive or fast. options maps a kuna_options name to a
        value; change one at a time when chasing a discrepancy.
        """
        return _answer(lambda: t.decompile(ctx, binary, targets, mode, options))

    @mcp.tool(annotations=_READ)
    def kuna_disassemble(
        binary: str, target: str, count: int | None = None, follow: bool = False
    ) -> str:
        """Disassemble a function name, a 0x address, or a 0xSTART-0xEND range."""
        return _answer(lambda: t.disassemble(ctx, binary, target, count, follow))

    @mcp.tool(annotations=_READ)
    def kuna_read(
        binary: str, target: str, size: int | None = None, as_type: str | None = None
    ) -> str:
        """Read bytes at a target; size is a byte count, as_type is code, data or auto."""
        return _answer(lambda: t.read(ctx, binary, target, size, as_type))

    @mcp.tool(annotations=_READ)
    def kuna_xrefs(
        binary: str,
        xref_to: str | None = None,
        xref_from: str | None = None,
        kind: str | None = None,
    ) -> str:
        """References to (xref_to) or from (xref_from) one target; pass exactly one.

        kind filters by call, jump, data, read, write (comma-separated).
        """
        return _answer(lambda: t.xrefs(ctx, binary, xref_to, xref_from, kind))

    @mcp.tool(annotations=_READ)
    def kuna_strings(
        binary: str,
        filter: str | None = None,
        encoding: str | None = None,
        min_length: int | None = None,
    ) -> str:
        """Strings with their referencing functions; encoding is ascii, utf8, utf16 or all."""
        return _answer(lambda: t.strings(ctx, binary, filter, encoding, min_length))

    @mcp.tool(annotations=_READ)
    def kuna_crypto(binary: str, algorithm: str | None = None) -> str:
        """Well-known crypto constants with the functions that use them."""
        return _answer(lambda: t.crypto(ctx, binary, algorithm))

    @mcp.tool(annotations=_READ)
    def kuna_options(query: str) -> str:
        """Find decompiler options by symptom text; at most 15 results."""
        return _answer(lambda: t.options(ctx, query))

    @mcp.tool(annotations=_READ)
    def kuna_export_read(export_dir: str, function: str, part: str = "c") -> str:
        """One function's block from a kuna_export folder, by name or 0x address.

        part is c (decompiled body) or asm (labelled disassembly).
        """
        return _answer(lambda: ex.export_read(ctx, export_dir, function, part))


def _register_write_tools(mcp: MCPServer, ctx: Context) -> None:
    @mcp.tool(annotations=_WRITE)
    def kuna_export(binary: str, case_dir: str, overwrite: bool = False) -> str:
        """Start or check a whole-binary export into <case_dir>/kuna/<file name>/.

        Returns state started, running, complete or failed. Call again to poll. Writes files.
        """
        return _answer(lambda: ex.export(ctx, binary, case_dir, overwrite))

    @mcp.tool(annotations=_WRITE)
    def kuna_unpack(binary: str, case_dir: str) -> str:
        """Unpack a packed image into <case_dir>/unpacked/. Writes files."""
        return _answer(lambda: ex.unpack(ctx, binary, case_dir))


def build_server(ctx: Context) -> MCPServer:
    """Build the Kuna server; every tool returns compact JSON text."""
    mcp = MCPServer("kuna")
    _register_read_tools(mcp, ctx)
    _register_write_tools(mcp, ctx)
    return mcp
