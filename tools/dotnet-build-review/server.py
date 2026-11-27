"""Expose operator-published, source-backed C# and IL as read-only MCP tools."""

import argparse
import json
from pathlib import Path
from typing import Literal

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.types import ToolAnnotations
from storage import LANGUAGES, read_report

MAX_PAGE_CHARS = 4096


def build_info(store: Path, review: str) -> dict:
    report, revision = read_report(store, review)
    info = {
        "review": review,
        "revision": revision,
        "target_type": report["target_type"],
        "assembly_sha256": report["assembly_sha256"],
        "compiler_sha256": report["compiler_sha256"],
        "decompiler_sha256": report["decompiler_sha256"],
        "sources": [
            {"name": src["name"], "sha256": src["sha256"]} for src in report["sources"]
        ],
        "lengths": {lang: len(report["views"][lang]) for lang in LANGUAGES},
    }
    if "publisher_sha256" in report:
        info["publisher_sha256"] = report["publisher_sha256"]
        info["framework_references"] = [
            {"name": ref["name"], "sha256": ref["sha256"]}
            for ref in report["framework_references"]
        ]
    return info


def view_page(
    store: Path, review: str, revision: str, language: str, offset: int, limit: int
) -> dict:
    if language not in LANGUAGES:
        raise ValueError("Choose csharp or il.")
    if offset < 0 or not 1 <= limit <= MAX_PAGE_CHARS:
        raise ValueError(
            f"Use a nonnegative offset and a limit of 1–{MAX_PAGE_CHARS} characters."
        )
    report, current = read_report(store, review)
    if revision != current:
        raise ValueError("The revision has changed. Read dotnet_build_info again.")
    text = report["views"][language]
    if offset > len(text):
        raise ValueError("The offset exceeds the length of the view.")
    end = min(offset + limit, len(text))
    return {
        "review": review,
        "revision": current,
        "assembly_sha256": report["assembly_sha256"],
        "language": language,
        "offset": offset,
        "next_offset": end if end < len(text) else None,
        "text": text[offset:end],
    }


def build_server(store: Path) -> MCPServer:
    mcp = MCPServer("dotnet-build-review")
    read_only = ToolAnnotations(
        read_only_hint=True, destructive_hint=False, open_world_hint=False
    )

    def answer(func, *args) -> str:
        try:
            return json.dumps(func(store, *args), ensure_ascii=True)
        except FileNotFoundError:
            raise ToolError("No review has been published under that name.") from None
        except ValueError as exc:
            raise ToolError(str(exc)) from exc

    @mcp.tool(annotations=read_only)
    def dotnet_build_info(review: str = "example") -> str:
        """Identify a named, published build, its source and tool hashes, and the revision to read."""
        return answer(build_info, review)

    @mcp.tool(annotations=read_only)
    def dotnet_build_view(
        review: str,
        revision: str,
        language: Literal["csharp", "il"],
        offset: int = 0,
        limit: int = MAX_PAGE_CHARS,
    ) -> str:
        """Read C# or IL from that revision. Character offsets are zero-based. Follow next_offset for more."""
        return answer(view_page, review, revision, language, offset, limit)

    return mcp


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--store", required=True, type=Path)
    build_server(parser.parse_args().store.resolve(strict=True)).run()
