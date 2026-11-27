"""Real FLARE publisher and stdio MCP acceptance test."""

import asyncio
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

TOOL = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.name == "nt", "The FLARE acceptance test requires Windows")
class BuildReviewAcceptance(unittest.IsolatedAsyncioTestCase):
    async def test_published_csharp_and_il_show_the_same_calculation(self):
        with tempfile.TemporaryDirectory(prefix="managed review acceptance ") as folder:
            result = await asyncio.to_thread(
                subprocess.run,
                [
                    sys.executable,
                    str(TOOL / "publish.py"),
                    "--store",
                    folder,
                    "--review",
                    "example",
                    "--type",
                    "ReAgent.BuildReview.Arithmetic",
                    "--source",
                    str(TOOL / "Example.cs"),
                ],
                capture_output=True,
                text=True,
                timeout=90,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            params = StdioServerParameters(
                command=sys.executable,
                args=[str(TOOL / "server.py"), "--store", folder],
            )
            async with (
                stdio_client(params) as (reader, writer),
                ClientSession(reader, writer) as session,
            ):
                await session.initialize()
                advertised = (await session.list_tools()).tools
                self.assertEqual(
                    {tool.name for tool in advertised},
                    {"dotnet_build_info", "dotnet_build_view"},
                )
                self.assertTrue(
                    all(tool.annotations.read_only_hint for tool in advertised)
                )
                info_call = await session.call_tool(
                    "dotnet_build_info", {"review": "example"}
                )
                self.assertFalse(info_call.is_error, str(info_call.content))
                info = json.loads(info_call.content[0].text)
                self.assertEqual(info["target_type"], "ReAgent.BuildReview.Arithmetic")
                views = {}
                for language in ("csharp", "il"):
                    call = await session.call_tool(
                        "dotnet_build_view",
                        {
                            "review": "example",
                            "revision": info["revision"],
                            "language": language,
                        },
                    )
                    self.assertFalse(call.is_error, str(call.content))
                    page = json.loads(call.content[0].text)
                    self.assertEqual(page["assembly_sha256"], info["assembly_sha256"])
                    self.assertEqual(page["revision"], info["revision"])
                    self.assertIsNone(page["next_offset"])
                    views[language] = page["text"]
                self.assertRegex(
                    views["csharp"], r"Twice\(int value\)\s*\{\s*return value \* 2;"
                )
                # dnSpy also prints offsets and token commentary between the opcodes.
                self.assertRegex(
                    views["il"],
                    re.compile(
                        r"Twice\s*\(.*?ldarg\.0.*?ldc\.i4\.2.*?\bmul\b.*?\bret\b",
                        re.DOTALL,
                    ),
                )
                for args in ({"review": "../example"}, {"review": "missing"}):
                    error = await session.call_tool("dotnet_build_info", args)
                    self.assertTrue(error.is_error)
