# REVERSING_AGENT

Wires Claude Code and Codex to a reverse-engineering toolchain on an existing
FLARE VM via MCP: x64dbg, Ghidra, Binary Ninja, WinDbg, and a SQL query layer over Ghidra/PDB
symbols. One script inventories the host, installs only what's missing, and generates all agent
configuration from `re-agent.config.json` — idempotent, so a second run changes nothing.

**Read `docs/mvp/HANDOFF.md` first**, then `docs/mvp/MVP_SPEC.md`. `docs/mvp/MVP.md` tracks
status; `docs/GAP_ANALYSIS.md` and `docs/BLUEPRINT.md` describe the broader system this MVP is
the first slice of.

## What it delivers

A single elevated PowerShell run on a FLARE VM (an *existing* one — this adopts and reconciles,
it does not assume a clean baseline) leaves you with:

1. `claude --version` and `claude doctor` succeeding.
2. `claude mcp list` showing every enabled server connected.
3. Codex reading every installed MCP server whose transport it supports.
4. Each server answering a real tool call against a known test binary.
5. A `manifest.json` recording every component, version, source, and hash installed.

## MCP servers

| Tool | Server | Transport | Notes |
|---|---|---|---|
| x64dbg (x64/x32) | `duty1g/x64dbg-mcp-server` | HTTP+SSE, `:9094`/`:9095` | One server per architecture — the port is compiled in from pointer width |
| WinDbg | `svnscha/mcp-windbg` | stdio | Wraps `cdb.exe` from the WinDbg MSIX package |
| .NET build review | `dotnet-build-review` | stdio | Serves C# and IL for a type published from an operator's C# build |
| Ghidra | `clearbluejar/pyghidra-mcp` | streamable-http, `:8762` | Default backend; headless |
| Ghidra (alt) | `LaurieWired/GhidraMCP` | SSE | Installed but disabled — escape hatch, not a default |
| `ghidrasql` | `0xeb/ghidrasql` | SSE, `:8771` | SQL query layer over a Ghidra project via the LibGhidraHost extension |
| `pdbsql` | native binary | `:8770` | SQL query layer over PDB symbols, resolved through the symbol-server tree |
| Binary Ninja | official built-in server | HTTP, `:24642/mcp` | Enabled via Binary Ninja's own settings; does not autostart |

## Usage

```powershell
# Full install
.\Install-REAgent.ps1

# Verify only, including tier-2 checks that need GUI tools open
.\Install-REAgent.ps1 -VerifyOnly -Attended

# The full installer provisions missing Codex and Claude Code CLIs, then
# configures both clients in the same PowerShell session.
.\Install-REAgent.ps1
```

Codex supports the STDIO and Streamable HTTP entries. The legacy SSE-only `pdbsql`,
`ghidrasql`, and disabled `ghidramcp` entries remain available to Claude and are reported as
skipped for Codex until they gain a supported transport or bridge.

## Reviewing a .NET Framework build

The installer publishes an example named `example` using the .NET Framework compiler and
FLARE's `dnSpy.Console.exe`. In the installed workspace, ask the static analyst to read
`ReAgent.BuildReview.Arithmetic.Twice` from that review and the verifier to check its IL.
Use a different name for your own review because the installer refreshes `example`.

To publish your own source-backed review on the default installation, run the following
from a directory containing your C# file. Supply additional files with repeated `--source`
arguments. The in-box C# compiler builds a temporary .NET Framework library with
`mscorlib`, `System`, and `System.Core`. The publisher renders one type in both
languages and prints the review name.

```powershell
& C:\re\mcp\venvs\dotnet-build-review\Scripts\python.exe C:\re\mcp\dotnet-build-review\publish.py `
    --store C:\re\mcp\dotnet-build-review\published --review calculator `
    --type Example.Calculator --source .\Calculator.cs
```

Give the agent the review name (`calculator` in this example). `dotnet_build_info` returns
the assembly digest and report revision. `dotnet_build_view` reads `csharp` or `il` using
that revision. Publishing an updated report under the same name invalidates the old revision.

To repeat the publisher, reader, and real stdio acceptance tests on FLARE, run this from
the repository root.

```powershell
& C:\re\mcp\venvs\dotnet-build-review\Scripts\python.exe -m unittest discover -s tools/dotnet-build-review/tests -v
```

## Codex project workspace

Trust the project before starting Codex so it loads the generated `AGENTS.md`,
`.agents/skills`, and `.codex/agents` layers. Start the attended acceptance session with:

```powershell
codex --strict-config -C C:\re\agent
```

The full acceptance procedure, expected eleven `/skills` entries, two enabled specialists, and
the legacy SSE limitation are in [docs/mvp/CODEX.md](docs/mvp/CODEX.md). Project agent files may
contain local endpoints and commands needed for their complete MCP transports; they never contain
credentials.

RUN ONLY ON A VIRTUAL MACHINE. Requires Administrator for a full install.

## Layout

- `src/ReAgent.*.psm1` — phase implementations, imported by `Install-REAgent.ps1`
- `tools/` — standalone build/probe scripts (e.g. `Build-LibGhidraExtension.ps1`, `mcp_probe.py`)
- `re-agent.config.json` — the single source of config that `.mcp.json` and friends are generated from
- `data/tool-catalog.json` — observed server/tool baseline, refreshed via `-UpdateToolCatalog`
- `tests/` — Pester tests for the PowerShell modules
- `vendor/skills/` — vendored, gated skill packs (see `docs/mvp/SKILLS_SIGNOFF.md`)
- `docs/mvp/` — MVP spec, findings, handoff, and status
