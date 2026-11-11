"""python -m kuna_mcp --kuna ... (Kuna spec §5.3)."""

import argparse
import sys
from pathlib import Path

from kuna_mcp.paths import PathPolicy
from kuna_mcp.runner import KunaConfig, KunaError, check_version
from kuna_mcp.server import build_server
from kuna_mcp.tools import Context


def parse(argv: list[str]) -> argparse.Namespace:
    """Parse the launch arguments the installer renders into .mcp.json."""
    p = argparse.ArgumentParser(prog="kuna_mcp")
    p.add_argument("--kuna", required=True, type=Path)
    p.add_argument("--specs", required=True, type=Path)
    p.add_argument("--expect-version", required=True)
    p.add_argument("--allow-root", action="append", default=[], type=Path)
    p.add_argument("--allow-file", action="append", default=[], type=Path)
    p.add_argument("--cases-root", required=True, type=Path)
    p.add_argument("--jobs", default="auto")
    p.add_argument("--timeout", type=int, default=300)
    p.add_argument("--max-bytes", type=int, default=48000)
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    """Check the pinned version, then serve MCP over stdio until the client disconnects."""
    a = parse(sys.argv[1:] if argv is None else argv)
    cfg = KunaConfig((str(a.kuna),), a.specs, a.timeout, a.jobs)
    try:
        check_version(cfg, a.expect_version)
        policy = PathPolicy(a.allow_root, a.allow_file, a.cases_root)
    except (KunaError, OSError) as exc:
        print(f"kuna_mcp: {exc}", file=sys.stderr)
        return 2
    build_server(Context(cfg, policy, a.max_bytes)).run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
