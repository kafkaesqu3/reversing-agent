# Kuna Decompiler Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Install Kuna v1.808 natively on the lab host and expose it to Claude Code and Codex
through a stdio MCP wrapper that lives in this repo, with agent grants, an adapted skill and the
W1–W5 workflows.

**Architecture:** A new install kind, `native-cli-stdio`, downloads two hash-verified release
assets, expands them into `C:\re\kuna\v1.808\`, installs a hash-locked Python wrapper
(`tools/kuna-mcp`) into its own venv and self-tests an export. The wrapper is a stateless
`mcp` 2.3.0 `MCPServer` that shells out to `kuna.exe` per call, shapes and caps the JSON, checks
every path against configured roots, and runs whole-binary exports detached into the case
folder.

**Tech Stack:** PowerShell 5.1 modules under `src/`, Pester (host has 6.1.0) under `tests/`,
PSScriptAnalyzer 1.25; Python 3.13, `uv` 0.12.9, `uv_build`, `mcp==2.3.0`, `pytest`, `ruff`,
`ty` for `tools/kuna-mcp`.

**Spec:** `docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md` (read it in full
before Task 1; section numbers below refer to it).

## Global Constraints

- **Branch:** `feat/kuna-decompiler`, based on `main` (`d1b4442`).
- **Pester baseline on `main` (2026-11-10, this host): 801 passed, 1 failed** — `Claude
  instruction byte compatibility.matches the monolithic template after the repository newline
  convention`. That failure predates this plan; do not fix it here and do not count it as a
  regression. Every task must end at 801 + its new tests passing, with that one failure only.
- **Task 1 is a gate and is operator-run.** The agent session that wrote this plan is not
  permitted to execute downloaded binaries. Task 1's script is run by the operator (type
  `! powershell -ExecutionPolicy Bypass -File <script>` in the Claude Code prompt). Tasks 4–7
  consume its captured fixtures. If native Kuna fails Task 1 (spec §9.3), **stop and report**.
- **Task 12 has a human gate.** The skill pack's `review.reviewedBy`/`reviewedAt` are written
  by the operator, never by an agent.
- **Never run the real installer** except in Task 13. Phase functions are exercised through
  Pester with the host mocked.
- **Pin `v1.808`.** Upstream is at v1.995 (2026-11-10); the pin is deliberate (spec KD3).
  Hashes (re-verified against the GitHub release API on 2026-11-10):
  - `kuna-v1.808-windows-x86_64.zip` `c1ad69e43ee87e36c6ff7be2c917b060308d74a42ecd6820cf6c8998887bb4af`
  - `kuna-v1.808-specs.tar.gz` `33566cb4b574e9252f1de2f12e737953804c7f90a09ced23d074d804f53eb04d`
- **Python pins (exact, `==`):** `mcp==2.3.0`; dev: `pytest==9.2.0`, `ruff==0.17.4`,
  `ty==0.0.100`; build backend `uv_build==0.13.7`. Python `>=3.13`.
- **`mcp` 2.x API:** `from mcp.server import MCPServer`; `server.tool()` decorator;
  `server.run()` defaults to stdio; in-process tests use `async with mcp.Client(server)`;
  `CallToolResult` exposes `is_error` (not `isError`), `content`, `structured_content`.
  A tool that raises returns `is_error=True`.
- **PowerShell 5.1 only.** No `??`, no `?:`, no three-argument `Join-Path`.
- **Never pass JSON as a native command argument from PowerShell 5.1** — write it to a file.
- Hard limits: ≤100 lines/function, cyclomatic complexity ≤8, ≤5 positional params, 100-char
  lines, comment-based help on every exported PowerShell function, Google-style docstrings on
  non-trivial public Python functions.
- Zero warnings: PSScriptAnalyzer (`PSScriptAnalyzerSettings.psd1`), `ruff check`,
  `ruff format --check`, `ty check`.
- Every generated file goes through `Write-FileIfChanged`.
- Addresses are hex strings everywhere (operating contract).
- Commit after each task. Imperative mood, ≤72-char subject, **no AI attribution or
  `Co-Authored-By` lines** (user's global instruction).

---

## File Structure

| File | Responsibility |
|---|---|
| `tools/kuna-mcp/pyproject.toml` | **Create.** Package metadata, exact pins, ruff/ty/pytest config. |
| `tools/kuna-mcp/requirements.lock` | **Create.** `uv export` of runtime deps with hashes. |
| `tools/kuna-mcp/src/kuna_mcp/__init__.py` | **Create.** `__version__`. |
| `tools/kuna-mcp/src/kuna_mcp/__main__.py` | **Create.** argparse → `Context` → version check → `run()`. |
| `tools/kuna-mcp/src/kuna_mcp/paths.py` | **Create.** `PathPolicy`: allow-roots, allow-files, cases-root (spec §6.4). |
| `tools/kuna-mcp/src/kuna_mcp/shape.py` | **Create.** Field dropping, compact JSON, record-boundary truncation, diagnostics (§6.3). |
| `tools/kuna-mcp/src/kuna_mcp/runner.py` | **Create.** The only process-spawning module: run, timeout-kill, version check (§6.5). |
| `tools/kuna-mcp/src/kuna_mcp/tools.py` | **Create.** The nine read tools as plain functions over a `Context`. |
| `tools/kuna-mcp/src/kuna_mcp/export.py` | **Create.** `kuna_export`, `kuna_export_read`, `kuna_unpack`; export state machine (§6.6). |
| `tools/kuna-mcp/src/kuna_mcp/server.py` | **Create.** Registers the 12 tools on an `MCPServer`. |
| `tools/kuna-mcp/tests/…` | **Create.** Mirrors the package; `fake_kuna.py` + captured fixtures. |
| `src/ReAgent.Servers.psm1` | **Modify.** N-asset `Get-VerifiedRelease`; `Install-NativeCliStdioServer` and helpers; `Get-StdioLaunchCommand`; dispatcher; `New-ServerResult -Details`. |
| `src/ReAgent.Config.psm1` | **Modify.** `native-cli-stdio` kind and its validation. |
| `src/ReAgent.Manifest.psm1` | **Modify.** Serialise `details`; replay stdio commands through `Get-StdioLaunchCommand`. |
| `src/ReAgent.Verify.psm1` | **Modify.** Generic stdio live check; probe context via `Get-StdioLaunchCommand`. |
| `tools/mcp_probe.py` | **Modify.** Read `is_error` (mcp 2.x) as well as `isError`. |
| `re-agent.config.json` | **Modify.** `kuna` server, agent `targetServers`, `kuna` skill pack. |
| `data/tool-catalog.json` | **Modify.** `kuna` entry and classification. |
| `templates/agents/static-analyst.md.template`, `templates/instructions/common.md.template` | **Modify.** Kuna lines and workflow summary. |
| `vendor/skills/kuna/…` | **Create.** Vendored, adapted `kuna-decompiler` skill + `PROVENANCE.json`. |
| `tests/ReAgent.*.Tests.ps1` | **Modify.** Servers, Config, Manifest, Verify, Generate, Agents. |
| `docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md` | **Modify.** §3 addendum from Task 1. |
| `docs/mvp/MVP.md` | **Modify.** Status row. |

---

### Task 1: Measure Kuna on this host and capture fixtures (operator gate)

**Files:**
- Create: `tools/kuna-mcp/tests/fixtures/winver/*.json`, `*.txt` (captured output)
- Create: `tools/kuna-mcp/tests/fixtures/help/*.txt` (every subcommand's `--help`)
- Modify: `docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md` (append §3.6)

**Interfaces:**
- Produces: fixture files named `<subcommand>.json` that `fake_kuna.py` (Task 4) replays;
  the measured `kuna --version` line; the exact flag spellings for every subcommand.

- [ ] **Step 1: Write the measurement script to the scratchpad** (not the repo)

```powershell
# measure-kuna.ps1 - operator-run. Downloads, verifies, expands and exercises Kuna v1.808.
param([string]$Out = 'C:\re\scratch\kuna-measure')
$ErrorActionPreference = 'Stop'
$pin = 'v1.808'
$assets = @{
  'kuna-v1.808-windows-x86_64.zip' = 'c1ad69e43ee87e36c6ff7be2c917b060308d74a42ecd6820cf6c8998887bb4af'
  'kuna-v1.808-specs.tar.gz'       = '33566cb4b574e9252f1de2f12e737953804c7f90a09ced23d074d804f53eb04d'
}
New-Item -ItemType Directory -Force -Path $Out, "$Out\fx", "$Out\help" | Out-Null
foreach ($a in $assets.Keys) {
  $p = Join-Path $Out $a
  if (-not (Test-Path $p)) {
    Invoke-WebRequest -UseBasicParsing -OutFile $p `
      -Uri "https://github.com/Noelo-Lab/kuna/releases/download/$pin/$a"
  }
  $h = (Get-FileHash $p -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($h -ne $assets[$a]) { throw "Hash mismatch for $a : $h" }
}
$root = Join-Path $Out 'kuna'
if (-not (Test-Path "$root\kuna.exe")) {
  Expand-Archive "$Out\kuna-v1.808-windows-x86_64.zip" "$Out\zip" -Force
  New-Item -ItemType Directory -Force $root | Out-Null
  Copy-Item "$Out\zip\kuna-v1.808-windows-x86_64\*" $root -Recurse -Force
  tar.exe -xzf "$Out\kuna-v1.808-specs.tar.gz" -C $root
}
$env:KUNA_SPECS = Join-Path $root 'specs'
$k = Join-Path $root 'kuna.exe'
$bin = 'C:\Windows\System32\winver.exe'
function Cap([string]$name, [string[]]$a) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  & $k @a > "$Out\fx\$name.json" 2> "$Out\fx\$name.stderr.txt"
  "{0,-28} exit={1} {2:n2}s" -f $name, $LASTEXITCODE, $sw.Elapsed.TotalSeconds |
    Tee-Object -Append "$Out\timings.txt"
}
& $k --version | Tee-Object "$Out\version.txt"
& $k --help > "$Out\help\kuna.txt" 2>&1
foreach ($s in 'functions','decompile','decompile-all','disassemble','read','xrefs',
               'strings','crypto','catalog','decompile-project','unpack') {
  & $k $s --help > "$Out\help\$s.txt" 2>&1
}
Cap 'functions-summary' @('functions', $bin, '--summary', '--json')
Cap 'functions'         @('functions', $bin, '--json')
$first = (Get-Content "$Out\fx\functions-summary.json" -Raw | ConvertFrom-Json).summary.largest[0].name
Cap 'decompile-all'     @('decompile-all', $bin, '--json', '--functions', $first)
Cap 'catalog'           @('catalog', '--json')
Cap 'strings'           @('strings', $bin, '--json')
Cap 'crypto'            @('crypto', $bin, '--json')
Cap 'xrefs-to'          @('xrefs', $bin, '--to', $first, '--json')
Cap 'disassemble'       @('disassemble', $bin, $first, '--json')
Cap 'read'              @('read', $bin, $first, '--json')
Cap 'decompile-all-badopt' @('decompile-all', $bin, '--json', '--functions', $first,
                             '--option', 'no-such-option', '1')
foreach ($jobs in 'auto', '1') {
  $dir = "$Out\export-$jobs"
  if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  & $k decompile-project $bin --stream --jobs $jobs -o $dir 2> "$Out\export-$jobs.stderr.txt"
  "export jobs=$jobs exit=$LASTEXITCODE $($sw.Elapsed.TotalSeconds)s streaming-left=" +
    (Test-Path "$dir\.streaming") + " failed=" +
    @(Get-Content "$dir\index.jsonl" | ConvertFrom-Json | Where-Object { $_.error }).Count |
    Tee-Object -Append "$Out\timings.txt"
}
Get-ChildItem "$Out\export-auto" | Select-Object Name, Length | Format-Table | Out-String |
  Tee-Object -Append "$Out\timings.txt"
```

- [ ] **Step 2: Hand the script to the operator.** Ask them to run
  `! powershell -ExecutionPolicy Bypass -File <scratchpad>\measure-kuna.ps1`, then read
  `C:\re\scratch\kuna-measure\timings.txt`, `version.txt` and `help\*.txt`.
  If `decompile-project` fails with both `--jobs auto` and `--jobs 1`: **stop the plan** and
  report spec §9.3 (WSL1 fallback is a separate slice).

- [ ] **Step 3: Copy the captured output into the repo as fixtures**

```bash
mkdir -p tools/kuna-mcp/tests/fixtures/winver tools/kuna-mcp/tests/fixtures/help
cp /c/re/scratch/kuna-measure/fx/*.json tools/kuna-mcp/tests/fixtures/winver/
cp /c/re/scratch/kuna-measure/fx/*.stderr.txt tools/kuna-mcp/tests/fixtures/winver/
cp /c/re/scratch/kuna-measure/help/*.txt tools/kuna-mcp/tests/fixtures/help/
cp -r /c/re/scratch/kuna-measure/export-auto tools/kuna-mcp/tests/fixtures/winver/export
cp /c/re/scratch/kuna-measure/version.txt tools/kuna-mcp/tests/fixtures/
```

`winver.exe` is a Microsoft binary; its decompiled text is test data derived from it, the same
category as the `/bin/ls` fixture the spec planned. Keep the export fixture only if the whole
`export` directory is under 2 MB; otherwise keep `index.jsonl`, `README.md` and the first
200 KB of the `.c` and `.asm` files, truncated at a function boundary.

- [ ] **Step 4: Reconcile the spec with the measurement.** Append `### 3.6 Windows measurement
  (2026-11-xx)` to the spec recording: the `--version` line verbatim; timings for every
  capture; the export file table; both `--jobs` results; and a **flag table** listing, for
  each wrapper argument in spec §6.2, the exact flag the help text shows. Where the help text
  disagrees with spec §6.2 (e.g. `--addr` vs `--address`, `--option N V` vs `--option N=V`,
  positional vs flagged targets for `disassemble`/`read`, the `xrefs` direction flags, which
  fields in `functions`/summary JSON are decimal), **the help text wins**; record each
  difference in a "Deviations" list in that section. Tasks 5–7 build arguments from this
  table, not from spec §6.2.

- [ ] **Step 5: Commit**

```bash
git checkout -b feat/kuna-decompiler
git add tools/kuna-mcp/tests/fixtures docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md
git commit -m "Record Kuna v1.808 Windows measurement and capture fixtures"
```

---

### Task 2: `Get-VerifiedRelease` verifies N assets

**Files:**
- Modify: `src/ReAgent.Servers.psm1:1253-1307` (`Get-VerifiedRelease`), `:1109` (native-sse
  caller), `:1612` (plugin-inproc caller)
- Test: `tests/ReAgent.Servers.Tests.ps1` (`Describe 'Get-VerifiedRelease'` at ~455; the mocks at
  ~657, ~675, ~1169, ~1203, ~1226)

**Interfaces:**
- Produces: `Get-VerifiedRelease -Server $s -Config $cfg` → `[hashtable]` asset name → verified
  full path. Throws before returning if any asset is `PIN-ME` or mismatched.

- [ ] **Step 1: Replace the "exactly one" test and add N-asset tests**

In `Describe 'Get-VerifiedRelease'`, delete `It 'insists on exactly one pinned asset'` and
change `Get-RelServer` to accept a hashtable of assets:

```powershell
        function Get-RelServer {
            param([hashtable]$Assets = @{ 'a.zip' = 'PIN-ME' })
            $sha = [PSCustomObject]@{}
            foreach ($k in $Assets.Keys) {
                $sha | Add-Member -NotePropertyName $k -NotePropertyValue $Assets[$k]
            }
            [PSCustomObject]@{
                name   = 'kuna'
                source = [PSCustomObject]@{ repo = 'o/r'; pin = 'v1'; sha256 = $sha }
            }
        }
        function Get-PayloadHash {
            $probe = Join-Path $TestDrive 'probe.txt'
            'payload' | Set-Content -LiteralPath $probe
            (Get-FileHash -LiteralPath $probe -Algorithm SHA256).Hash.ToLowerInvariant()
        }
```

Update the three existing `It` blocks to call `Get-RelServer -Assets @{ 'b.zip' = ('0' * 64) }`
etc., and change `'returns the path when the hash matches'` to assert
`(Get-VerifiedRelease ...)['c.zip'] | Should -BeLike '*c.zip'`. Add:

```powershell
    It 'returns every verified asset keyed by name' {
        Mock -ModuleName ReAgent.Servers Invoke-Download {
            'payload' | Set-Content -LiteralPath $OutFile
        }
        $h = Get-PayloadHash
        $r = Get-VerifiedRelease -Server (Get-RelServer -Assets @{ 'd.zip' = $h; 'e.tar.gz' = $h }) `
            -Config $Script:RelCfg
        $r.Keys.Count | Should -Be 2
        $r['e.tar.gz'] | Should -BeLike '*e.tar.gz'
    }

    It 'checks every hash before returning anything' {
        Mock -ModuleName ReAgent.Servers Invoke-Download {
            'payload' | Set-Content -LiteralPath $OutFile
        }
        $h = Get-PayloadHash
        { Get-VerifiedRelease -Server (Get-RelServer -Assets @{ 'f.zip' = $h; 'g.zip' = ('0' * 64) }) `
                -Config $Script:RelCfg } | Should -Throw '*mismatch*'
        Should -Invoke -ModuleName ReAgent.Servers Invoke-Download -Times 2 -Exactly
    }

    It 'refuses a server that pins no asset' {
        $s = Get-RelServer -Assets @{}
        { Get-VerifiedRelease -Server $s -Config $Script:RelCfg } |
            Should -Throw '*at least one*'
    }
```

Change the five `Mock ... Get-VerifiedRelease { 'C:\dl\a.zip' }` / `{ $zip }` mocks to return
`@{ 'a.zip' = 'C:\dl\a.zip' }` / `@{ 'x.zip' = $zip }`.

- [ ] **Step 2: Run to see them fail**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Servers.Tests.ps1 -Output Detailed"`
Expected: the new `It` blocks FAIL (`exactly one` error / string return).

- [ ] **Step 3: Implement**

Replace the body of `Get-VerifiedRelease` after `param(...)`:

```powershell
    $assetNames = @($Server.source.sha256.PSObject.Properties.Name)
    if ($assetNames.Count -lt 1) {
        throw ("Server '$($Server.name)' must pin at least one release asset in " +
            'source.sha256.')
    }

    $dir = Join-Path $Config.paths.toolRoot 'mcp\downloads'
    if (-not (Test-Path -LiteralPath $dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force
    }

    $verified = @{}
    foreach ($asset in $assetNames) {
        $target = Join-Path $dir $asset
        if (-not (Test-Path -LiteralPath $target)) {
            $uri = "https://github.com/$($Server.source.repo)/releases/download/" +
            "$($Server.source.pin)/$asset"
            Write-ReAgentLog -Level INFO -Message "Downloading $asset from $uri"
            Invoke-Download -Uri $uri -OutFile $target
        }
        $verified[$asset] = $target
    }

    # Every asset is hashed before any path is returned, so no caller can expand
    # one archive while its sibling is unverified (fail-closed, skills spec §4.4).
    foreach ($asset in $assetNames) {
        $actual = (Get-FileHash -LiteralPath $verified[$asset] -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-FileHash -Actual $actual -Expected $Server.source.sha256.$asset -Label $asset `
            -RecordHint "mcpServers[$($Server.name)].source.sha256"
        Write-ReAgentLog -Level INFO -Message "Verified $asset ($actual)."
    }
    return $verified
```

Update the help `.SYNOPSIS`/`.OUTPUTS` to say it returns a name → path hashtable. Update the
two callers:

```powershell
    $zip = @((Get-VerifiedRelease -Server $Server -Config $Config).Values)[0]   # native-sse, ~1109
    $payload = @((Get-VerifiedRelease -Server $Server -Config $Config).Values)[0]   # plugin-inproc, ~1612
```

- [ ] **Step 4: Run tests and the analyzer**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Servers.Tests.ps1 -Output Detailed; Invoke-ScriptAnalyzer -Path src/ReAgent.Servers.psm1 -Settings PSScriptAnalyzerSettings.psd1"`
Expected: all PASS, analyzer prints nothing.

- [ ] **Step 5: Commit**

```bash
git add src/ReAgent.Servers.psm1 tests/ReAgent.Servers.Tests.ps1
git commit -m "Verify every pinned release asset before returning any"
```

---

### Task 3: Wrapper package scaffold and `PathPolicy`

**Files:**
- Create: `tools/kuna-mcp/pyproject.toml`, `tools/kuna-mcp/src/kuna_mcp/__init__.py`,
  `tools/kuna-mcp/src/kuna_mcp/paths.py`, `tools/kuna-mcp/tests/test_paths.py`,
  `tools/kuna-mcp/.gitignore`

**Interfaces:**
- Produces: `kuna_mcp.paths.PathPolicy(allow_roots: list[Path], allow_files: list[Path],
  cases_root: Path)` with methods `binary(value: str) -> Path`, `case_dir(value: str) -> Path`,
  `export_dir(value: str) -> Path`; exception `PathRejected(ValueError)`.

- [ ] **Step 1: Scaffold**

`tools/kuna-mcp/pyproject.toml`:

```toml
[project]
name = "kuna-mcp"
version = "0.1.0"
description = "stdio MCP wrapper over the pinned Kuna decompiler CLI"
requires-python = ">=3.13"
dependencies = ["mcp==2.3.0"]

[dependency-groups]
dev = ["pytest==9.2.0", "ruff==0.17.4", "ty==0.0.100"]

[build-system]
requires = ["uv_build==0.13.7"]
build-backend = "uv_build"

[tool.ruff]
line-length = 100
target-version = "py313"

[tool.ruff.lint]
select = ["E", "F", "W", "I", "B", "UP", "SIM", "RUF", "C90", "PL"]

[tool.ruff.lint.mccabe]
max-complexity = 8

[tool.ruff.lint.pylint]
max-args = 5
max-positional-args = 5

[tool.ruff.lint.per-file-ignores]
"tests/*" = ["PLR2004"]

[tool.pytest.ini_options]
testpaths = ["tests"]
markers = ["integration: needs the real kuna.exe (KUNA_BIN)"]

[tool.ty.rules]
possibly-unresolved-reference = "error"
```

`src/kuna_mcp/__init__.py`: `__version__ = "0.1.0"`. `.gitignore`: `.venv/`, `__pycache__/`.

Run: `cd tools/kuna-mcp && uv venv --python 3.13 && uv sync`
Expected: `.venv` created, `mcp`, `pytest`, `ruff`, `ty` installed.

- [ ] **Step 2: Write the failing tests** — `tests/test_paths.py`

```python
import os
import sys
from pathlib import Path

import pytest

from kuna_mcp.paths import PathPolicy, PathRejected


@pytest.fixture
def layout(tmp_path: Path):
    samples = tmp_path / "samples"
    cases = tmp_path / "cases"
    outside = tmp_path / "outside"
    for d in (samples, cases / "c1-abc123", outside):
        d.mkdir(parents=True)
    (samples / "a.exe").write_bytes(b"MZ")
    (outside / "b.exe").write_bytes(b"MZ")
    lone = tmp_path / "winver.exe"
    lone.write_bytes(b"MZ")
    policy = PathPolicy([samples, cases], [lone], cases)
    return policy, samples, cases, outside, lone


def test_binary_inside_root_is_accepted(layout):
    policy, samples, *_ = layout
    assert policy.binary(str(samples / "a.exe")) == (samples / "a.exe").resolve()


def test_allow_file_is_accepted_without_opening_its_directory(layout):
    policy, _, _, _, lone = layout
    assert policy.binary(str(lone)) == lone.resolve()
    with pytest.raises(PathRejected):
        policy.binary(str(lone.parent / "samples" / ".." / "outside" / "b.exe"))


def test_dotdot_escape_is_rejected_and_names_the_argument(layout):
    policy, samples, *_ = layout
    with pytest.raises(PathRejected, match="binary"):
        policy.binary(str(samples / ".." / "outside" / "b.exe"))


def test_case_insensitive_root_match_on_windows(layout):
    policy, samples, *_ = layout
    if os.name != "nt":
        pytest.skip("case-insensitive comparison is Windows-only")
    assert policy.binary(str(samples / "A.EXE"))


@pytest.mark.parametrize("value", [r"\\server\share\a.exe", r"\\?\C:\x.exe", r"\\.\C:\x.exe"])
def test_unc_and_device_paths_are_rejected(layout, value):
    policy, *_ = layout
    with pytest.raises(PathRejected, match="UNC or device"):
        policy.binary(value)


def test_missing_file_is_rejected(layout):
    policy, samples, *_ = layout
    with pytest.raises(PathRejected, match="does not exist"):
        policy.binary(str(samples / "nope.exe"))


def test_case_dir_must_be_inside_cases_root(layout):
    policy, samples, cases, *_ = layout
    assert policy.case_dir(str(cases / "c1-abc123")) == (cases / "c1-abc123").resolve()
    with pytest.raises(PathRejected, match="case_dir"):
        policy.case_dir(str(samples))


@pytest.mark.skipif(sys.platform != "win32", reason="junctions are Windows-only")
def test_junction_out_of_root_is_rejected(layout):
    import _winapi

    policy, samples, _, outside, _ = layout
    link = samples / "link"
    _winapi.CreateJunction(str(outside), str(link))
    with pytest.raises(PathRejected):
        policy.binary(str(link / "b.exe"))
```

- [ ] **Step 3: Run to see them fail**

Run: `cd tools/kuna-mcp && uv run pytest tests/test_paths.py -q`
Expected: FAIL — `ModuleNotFoundError: kuna_mcp.paths`.

- [ ] **Step 4: Implement** — `src/kuna_mcp/paths.py`

```python
"""Confine every path argument to configured roots (spec §6.4, KD9)."""

import os
from pathlib import Path

_DEVICE_PREFIXES = ("\\\\", "//")


class PathRejected(ValueError):
    """A path argument fell outside the allowed roots or could not be resolved."""


def _key(path: Path) -> str:
    return os.path.normcase(str(path))


def _inside(path: Path, root: Path) -> bool:
    p, r = _key(path), _key(root)
    return p == r or p.startswith(r.rstrip("\\/") + os.sep)


class PathPolicy:
    """Resolves model-supplied paths and refuses anything outside the lab roots.

    Args:
        allow_roots: Directories whose contents may be read.
        allow_files: Individual files that may be read without opening their directory.
        cases_root: The only directory that `case_dir`/`export_dir` may live under.
    """

    def __init__(self, allow_roots: list[Path], allow_files: list[Path], cases_root: Path):
        self._roots = [r.resolve(strict=True) for r in allow_roots]
        self._files = [f.resolve(strict=True) for f in allow_files]
        self._cases = cases_root.resolve(strict=True)

    def _resolve(self, value: str, arg: str) -> Path:
        if value.startswith(_DEVICE_PREFIXES):
            raise PathRejected(f"{arg}: UNC or device paths are not allowed: {value}")
        try:
            return Path(value).resolve(strict=True)
        except (OSError, RuntimeError) as exc:
            raise PathRejected(f"{arg}: path does not exist or cannot be resolved: {value}") from exc

    def _refuse(self, arg: str, value: str, allowed: list[Path]) -> PathRejected:
        roots = ", ".join(str(r) for r in allowed)
        return PathRejected(f"{arg}: {value} is outside the allowed roots ({roots})")

    def binary(self, value: str, arg: str = "binary") -> Path:
        """Return the resolved path of a readable binary or raise PathRejected."""
        path = self._resolve(value, arg)
        if any(_key(path) == _key(f) for f in self._files):
            return path
        if any(_inside(path, r) for r in self._roots):
            return path
        raise self._refuse(arg, value, self._roots + self._files)

    def case_dir(self, value: str, arg: str = "case_dir") -> Path:
        """Return the resolved case directory; it must exist under cases_root."""
        path = self._resolve(value, arg)
        if not _inside(path, self._cases) or not path.is_dir():
            raise self._refuse(arg, value, [self._cases])
        return path

    def export_dir(self, value: str) -> Path:
        """Return the resolved export directory; it must exist under cases_root."""
        return self.case_dir(value, arg="export_dir")
```

- [ ] **Step 5: Run tests, lint, types**

Run: `cd tools/kuna-mcp && uv run pytest -q && uv run ruff check && uv run ruff format --check && uv run ty check`
Expected: all pass, no findings.

- [ ] **Step 6: Commit**

```bash
git add tools/kuna-mcp/pyproject.toml tools/kuna-mcp/uv.lock tools/kuna-mcp/.gitignore tools/kuna-mcp/src tools/kuna-mcp/tests/test_paths.py
git commit -m "Add kuna-mcp package with path confinement"
```

---

### Task 4: `runner.py`, the fake Kuna, and `shape.py`

**Files:**
- Create: `tools/kuna-mcp/src/kuna_mcp/runner.py`, `src/kuna_mcp/shape.py`,
  `tests/fake_kuna.py`, `tests/conftest.py`, `tests/test_runner.py`, `tests/test_shape.py`

**Interfaces:**
- Consumes: fixtures from Task 1 under `tests/fixtures/winver/<capture>.json`.
- Produces:
  - `runner.KunaConfig(command: tuple[str, ...], specs: Path, timeout: int, jobs: str)` (frozen
    dataclass; `command` is `("C:\\re\\kuna\\v1.808\\kuna.exe",)` in production,
    `(sys.executable, "tests/fake_kuna.py")` in tests).
  - `runner.run_kuna(cfg: KunaConfig, args: list[str], timeout: int | None = None) -> Ran`
    where `Ran(stdout: str, stderr: str, code: int)`; raises `KunaError` on timeout or non-zero
    exit (message carries exit code and stderr).
  - `runner.check_version(cfg: KunaConfig, expect: str) -> None` (raises `KunaError`).
  - `runner.child_env(cfg) -> dict[str, str]` (environment with `KUNA_SPECS`).
  - `shape.strip(obj)`, `shape.dumps(obj) -> str`, `shape.cap(records: list, max_bytes: int,
    hint: str) -> dict`, `shape.diagnostics(stderr: str) -> list[str]`, `shape.DROP_KEYS`.
  - pytest fixture `kuna_cfg(tmp_path) -> KunaConfig` and `fake_log(tmp_path) -> Path`.

- [ ] **Step 1: Write `tests/fake_kuna.py`** (the process boundary double)

```python
"""Stand-in for kuna.exe: records argv, replays captured fixtures, simulates failures.

Environment:
    FAKE_KUNA_LOG: file to append one JSON argv line per call.
    FAKE_KUNA_FIXTURES: directory of <capture>.json files.
    FAKE_KUNA_EXIT: exit code to return (default 0).
    FAKE_KUNA_SLEEP: seconds to sleep before answering.
    FAKE_KUNA_VERSION: version line for --version (default "kuna 1.808").
"""

import json
import os
import sys
import time
from pathlib import Path

CAPTURE_FOR = {
    ("functions", True): "functions-summary",
    ("functions", False): "functions",
    ("decompile-all", False): "decompile-all",
    ("catalog", False): "catalog",
    ("strings", False): "strings",
    ("crypto", False): "crypto",
    ("xrefs", False): "xrefs-to",
    ("disassemble", False): "disassemble",
    ("read", False): "read",
}


def main() -> int:
    argv = sys.argv[1:]
    log = os.environ.get("FAKE_KUNA_LOG")
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"argv": argv, "specs": os.environ.get("KUNA_SPECS")}) + "\n")
    time.sleep(float(os.environ.get("FAKE_KUNA_SLEEP", "0")))
    if argv == ["--version"]:
        print(os.environ.get("FAKE_KUNA_VERSION", "kuna 1.808"))
        return 0
    code = int(os.environ.get("FAKE_KUNA_EXIT", "0"))
    if code:
        print(f"error: simulated failure {code}", file=sys.stderr)
        return code
    capture = CAPTURE_FOR.get((argv[0], "--summary" in argv))
    if capture:
        root = Path(os.environ["FAKE_KUNA_FIXTURES"])
        sys.stdout.write((root / f"{capture}.json").read_text(encoding="utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
```

`tests/conftest.py`:

```python
import sys
from pathlib import Path

import pytest

from kuna_mcp.runner import KunaConfig

HERE = Path(__file__).parent
FIXTURES = HERE / "fixtures" / "winver"


@pytest.fixture
def fake_log(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    log = tmp_path / "argv.jsonl"
    monkeypatch.setenv("FAKE_KUNA_LOG", str(log))
    monkeypatch.setenv("FAKE_KUNA_FIXTURES", str(FIXTURES))
    return log


@pytest.fixture
def kuna_cfg(tmp_path: Path, fake_log: Path) -> KunaConfig:
    specs = tmp_path / "specs"
    specs.mkdir()
    return KunaConfig(
        command=(sys.executable, str(HERE / "fake_kuna.py")), specs=specs, timeout=20, jobs="auto"
    )
```

- [ ] **Step 2: Write the failing tests** — `tests/test_runner.py`

```python
import json

import pytest

from kuna_mcp.runner import KunaError, check_version, run_kuna


def test_passes_argv_as_a_list_and_sets_kuna_specs(kuna_cfg, fake_log):
    run_kuna(kuna_cfg, ["catalog", "--json"])
    rec = json.loads(fake_log.read_text().splitlines()[-1])
    assert rec["argv"] == ["catalog", "--json"]
    assert rec["specs"] == str(kuna_cfg.specs)


def test_nonzero_exit_relays_code_and_stderr(kuna_cfg, monkeypatch):
    monkeypatch.setenv("FAKE_KUNA_EXIT", "2")
    with pytest.raises(KunaError, match=r"exit code 2.*simulated failure 2"):
        run_kuna(kuna_cfg, ["catalog", "--json"])


def test_timeout_kills_and_names_the_remedy(kuna_cfg, monkeypatch):
    monkeypatch.setenv("FAKE_KUNA_SLEEP", "10")
    with pytest.raises(KunaError, match=r"timed out after 1 s.*kuna_export"):
        run_kuna(kuna_cfg, ["catalog", "--json"], timeout=1)


def test_version_match_passes(kuna_cfg):
    check_version(kuna_cfg, "1.808")


def test_version_mismatch_names_both(kuna_cfg, monkeypatch):
    monkeypatch.setenv("FAKE_KUNA_VERSION", "kuna 1.785")
    with pytest.raises(KunaError, match=r"expected kuna 1\.808.*kuna 1\.785"):
        check_version(kuna_cfg, "1.808")
```

`tests/test_shape.py`:

```python
import json

from kuna_mcp.shape import cap, diagnostics, dumps, strip


def test_strip_drops_bulky_and_decimal_fields_recursively():
    raw = {"functions": [{"name": "f", "address": 4096, "address_hex": "0x1000",
                          "line_mappings": [1], "variables": [2], "types": [3], "code": "x"}]}
    assert strip(raw) == {"functions": [{"name": "f", "address_hex": "0x1000", "code": "x"}]}


def test_dumps_is_compact():
    assert dumps({"a": [1, 2]}) == '{"a":[1,2]}'


def test_cap_truncates_on_a_record_boundary_with_a_hint():
    records = [{"code": "x" * 100} for _ in range(10)]
    out = cap(records, max_bytes=350, hint="use kuna_export")
    assert out["truncated"] is True
    assert out["hint"] == "use kuna_export"
    assert len(dumps(out)) <= 350
    assert all(r == {"code": "x" * 100} for r in out["records"])


def test_cap_leaves_small_results_alone():
    out = cap([{"a": 1}], max_bytes=1000, hint="h")
    assert out == {"records": [{"a": 1}], "truncated": False}


def test_diagnostics_caps_at_forty_lines():
    assert len(diagnostics("\n".join(f"l{i}" for i in range(100)))) == 40
    assert diagnostics("") == []


def test_real_capture_shrinks_after_strip():
    from tests.conftest import FIXTURES

    raw = json.loads((FIXTURES / "decompile-all.json").read_text(encoding="utf-8"))
    assert len(dumps(strip(raw))) < len(json.dumps(raw))
```

If Task 1 found other decimal fields (recorded in spec §3.6 "Deviations"), add them to the
first test's input and expected output.

- [ ] **Step 3: Run to see them fail**

Run: `cd tools/kuna-mcp && uv run pytest tests/test_runner.py tests/test_shape.py -q`
Expected: FAIL — modules missing.

- [ ] **Step 4: Implement `src/kuna_mcp/runner.py`**

```python
"""The only module that spawns processes (spec §6.5)."""

import os
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path


class KunaError(RuntimeError):
    """Kuna failed, timed out, or is not the pinned version."""


@dataclass(frozen=True)
class KunaConfig:
    """How to invoke Kuna.

    Args:
        command: Argv prefix that runs Kuna (the exe, or an interpreter plus a fake in tests).
        specs: The SLEIGH specs directory, exported to children as KUNA_SPECS.
        timeout: Default per-call timeout in seconds.
        jobs: Worker-pool size passed to exports: "auto" or a positive integer.
    """

    command: tuple[str, ...]
    specs: Path
    timeout: int
    jobs: str


@dataclass(frozen=True)
class Ran:
    stdout: str
    stderr: str
    code: int


def child_env(cfg: KunaConfig) -> dict[str, str]:
    """Return the environment every Kuna child receives."""
    env = dict(os.environ)
    env["KUNA_SPECS"] = str(cfg.specs)
    return env


def kill_tree(pid: int) -> None:
    """Kill a process and its children (decomp_dbg workers included)."""
    if os.name == "nt":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(pid)], capture_output=True, check=False)
    else:
        os.kill(pid, 9)


def run_kuna(cfg: KunaConfig, args: list[str], timeout: int | None = None) -> Ran:
    """Run Kuna once and return its output, raising KunaError on failure or timeout."""
    limit = timeout or cfg.timeout
    with tempfile.TemporaryDirectory(prefix="kuna-call-") as cwd:
        proc = subprocess.Popen(
            [*cfg.command, *args], cwd=cwd, env=child_env(cfg), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace",
        )
        try:
            out, err = proc.communicate(timeout=limit)
        except subprocess.TimeoutExpired:
            kill_tree(proc.pid)
            proc.communicate()
            raise KunaError(
                f"kuna {args[0]} timed out after {limit} s. Ask for fewer targets, pass "
                "mode 'fast', or use kuna_export and read the export instead."
            ) from None
    if proc.returncode != 0:
        raise KunaError(f"kuna {args[0]} failed with exit code {proc.returncode}: {err.strip()}")
    return Ran(out, err, proc.returncode)


def check_version(cfg: KunaConfig, expect: str) -> None:
    """Refuse to serve unless the binary is the pinned version (a half-done upgrade)."""
    line = run_kuna(cfg, ["--version"]).stdout.strip()
    if line != f"kuna {expect}":
        raise KunaError(f"expected kuna {expect} but the configured binary reports '{line}'")
```

If Task 1's `version.txt` shows a different format than `kuna 1.808`, change the comparison
and the fake's default to match it exactly.

- [ ] **Step 5: Implement `src/kuna_mcp/shape.py`**

```python
"""Shape Kuna's JSON for an agent context (spec §6.3)."""

import json
from typing import Any

DROP_KEYS = frozenset({"line_mappings", "variables", "types", "address"})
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


def cap(records: list[Any], max_bytes: int, hint: str) -> dict[str, Any]:
    """Keep whole records until the serialised result would exceed max_bytes."""
    full = {"records": records, "truncated": False}
    if len(dumps(full).encode("utf-8")) <= max_bytes:
        return full
    kept: list[Any] = []
    for record in records:
        trial = {"records": [*kept, record], "truncated": True, "hint": hint}
        if len(dumps(trial).encode("utf-8")) > max_bytes:
            break
        kept.append(record)
    return {"records": kept, "truncated": True, "hint": hint}


def diagnostics(stderr: str) -> list[str]:
    """Return Kuna's stderr as at most MAX_DIAGNOSTICS non-empty lines."""
    return [line for line in stderr.splitlines() if line.strip()][:MAX_DIAGNOSTICS]
```

Add any extra decimal field names from spec §3.6 to `DROP_KEYS`.

- [ ] **Step 6: Run tests, lint, types**

Run: `cd tools/kuna-mcp && uv run pytest -q && uv run ruff check && uv run ruff format --check && uv run ty check`
Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add tools/kuna-mcp/src/kuna_mcp/runner.py tools/kuna-mcp/src/kuna_mcp/shape.py tools/kuna-mcp/tests
git commit -m "Add Kuna runner, output shaping, and a fixture-replaying fake"
```

---

### Task 5: The nine read tools (`tools.py`)

**Files:**
- Create: `tools/kuna-mcp/src/kuna_mcp/tools.py`, `tests/test_tools.py`

**Interfaces:**
- Consumes: `PathPolicy` (Task 3), `KunaConfig`, `run_kuna`, `shape.*` (Task 4).
- Produces: `tools.Context(cfg: KunaConfig, policy: PathPolicy, max_bytes: int)` and functions,
  each returning a `dict` ready for `shape.dumps`:
  `triage(ctx, binary)`, `functions(ctx, binary, filter=None, min_size=None,
  reachable_from=None, sort=None, offset=0, limit=200)`, `decompile(ctx, binary, targets,
  mode=None, options=None, language=None)`, `disassemble(ctx, binary, target, count=None,
  follow=None)`, `read(ctx, binary, target, size=None, as_type=None)`, `xrefs(ctx, binary,
  xref_to=None, xref_from=None, kind=None)`, `strings(ctx, binary, filter=None, encoding=None,
  min_length=None)`, `crypto(ctx, binary, algorithm=None)`, `options(ctx, query)`.
  Also `split_targets(targets: list[str]) -> list[str]` (argv fragment).

Parameter renames from spec §6.2, because `bytes`, `as` and `from` are Python builtins or
keywords and become the MCP argument names: `bytes` → `size`, `as` → `as_type`, `to`/`from` →
`xref_to`/`xref_from`. Record these in spec §3.6 "Deviations".

- [ ] **Step 1: Write the failing tests** — `tests/test_tools.py`

```python
import json
from pathlib import Path

import pytest

from kuna_mcp.paths import PathPolicy, PathRejected
from kuna_mcp.tools import (Context, decompile, functions, options, split_targets, triage,
                            xrefs)


@pytest.fixture
def ctx(kuna_cfg, tmp_path: Path) -> Context:
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cases = tmp_path / "cases"
    cases.mkdir()
    return Context(kuna_cfg, PathPolicy([samples, cases], [], cases), max_bytes=48000)


def argv(log: Path) -> list[str]:
    return json.loads(log.read_text().splitlines()[-1])["argv"]


def bin_(ctx: Context, tmp_path: Path) -> str:
    return str(tmp_path / "samples" / "winver.exe")


def test_split_targets_routes_hex_to_addr_and_names_to_functions():
    assert split_targets(["main", "0x1000", "sub_2"]) == [
        "--functions", "main,sub_2", "--addr", "0x1000"]


def test_triage_keeps_runtime_and_warnings(ctx, tmp_path, fake_log):
    out = triage(ctx, bin_(ctx, tmp_path))
    assert argv(fake_log)[:1] == ["functions"] and "--summary" in argv(fake_log)
    assert "runtime" in out["summary"] or out["summary"].get("runtime", []) == []
    assert "warnings" in out
    assert "address" not in json.dumps(out).replace("address_hex", "")


def test_functions_pages_in_the_wrapper(ctx, tmp_path):
    first = functions(ctx, bin_(ctx, tmp_path), offset=0, limit=2)
    assert len(first["functions"]) == 2
    assert first["next_offset"] == 2
    assert first["total"] >= 2


def test_decompile_caps_targets_at_twenty(ctx, tmp_path):
    with pytest.raises(ValueError, match="1 to 20"):
        decompile(ctx, bin_(ctx, tmp_path), [f"f{i}" for i in range(21)])


def test_decompile_passes_options_one_flag_each(ctx, tmp_path, fake_log):
    decompile(ctx, bin_(ctx, tmp_path), ["main"], options={"a": "1", "b": "2"})
    a = argv(fake_log)
    assert a.count("--option") == 2


def test_xrefs_needs_exactly_one_direction(ctx, tmp_path):
    with pytest.raises(ValueError, match="exactly one"):
        xrefs(ctx, bin_(ctx, tmp_path), xref_to="main", xref_from="main")
    with pytest.raises(ValueError, match="exactly one"):
        xrefs(ctx, bin_(ctx, tmp_path))


def test_options_searches_summary_and_use_when_case_insensitively(ctx):
    out = options(ctx, "GOTO")
    assert 0 < len(out["options"]) <= 15
    assert set(out["options"][0]) == {"option", "values", "default", "summary", "use_when"}


def test_binary_outside_roots_is_refused_before_kuna_runs(ctx, fake_log):
    with pytest.raises(PathRejected):
        triage(ctx, r"C:\Windows\System32\notepad.exe")
    assert not fake_log.exists()
```

`test_options_searches...` uses the query `GOTO`; if the captured `catalog.json` has no option
mentioning "goto", pick a word that appears in at least one `use_when` in that file and say so
in the test name.

- [ ] **Step 2: Run to see them fail**

Run: `cd tools/kuna-mcp && uv run pytest tests/test_tools.py -q`
Expected: FAIL — `kuna_mcp.tools` missing.

- [ ] **Step 3: Implement `src/kuna_mcp/tools.py`**

Build every argv from the **flag table in spec §3.6**. The code below uses the spec §6.2
spellings; change any flag the table says differs.

```python
"""Read-only Kuna tools as plain functions (spec §6.2)."""

import json
from dataclasses import dataclass
from typing import Any

from kuna_mcp.paths import PathPolicy
from kuna_mcp.runner import KunaConfig, run_kuna
from kuna_mcp.shape import cap, diagnostics, strip

MAX_TARGETS = 20
MAX_OPTIONS = 15
NARROW_HINT = "Narrow the call, or run kuna_export and read bodies with kuna_export_read."


@dataclass(frozen=True)
class Context:
    cfg: KunaConfig
    policy: PathPolicy
    max_bytes: int


def _json(ctx: Context, args: list[str]) -> tuple[Any, list[str]]:
    ran = run_kuna(ctx.cfg, args)
    return json.loads(ran.stdout), diagnostics(ran.stderr)


def _flag(args: list[str], name: str, value: object) -> None:
    if value is not None:
        args += [name, str(value)]


def split_targets(targets: list[str]) -> list[str]:
    """Route 0x... targets to --addr and names to --functions."""
    addrs = [t for t in targets if t.lower().startswith("0x")]
    names = [t for t in targets if not t.lower().startswith("0x")]
    out: list[str] = []
    if names:
        out += ["--functions", ",".join(names)]
    if addrs:
        out += ["--addr", ",".join(addrs)]
    return out


def triage(ctx: Context, binary: str) -> dict[str, Any]:
    """Summarise a binary: counts, entry, runtime[] hand-offs and header warnings."""
    path = ctx.policy.binary(binary)
    data, diag = _json(ctx, ["functions", str(path), "--summary", "--json"])
    data = strip(data)
    data.setdefault("warnings", [])
    data.get("summary", {}).setdefault("runtime", [])
    return {**data, "diagnostics": diag}


def functions(ctx: Context, binary: str, filter: str | None = None,  # noqa: A002, PLR0913
              min_size: int | None = None, reachable_from: str | None = None,
              sort: str | None = None, offset: int = 0, limit: int = 200) -> dict[str, Any]:
    """List functions, paged in the wrapper because kuna has --limit but no offset."""
    args = ["functions", str(ctx.policy.binary(binary)), "--json"]
    _flag(args, "--filter", filter)
    _flag(args, "--min-size", min_size)
    _flag(args, "--reachable-from", reachable_from)
    _flag(args, "--sort", sort)
    data, diag = _json(ctx, args)
    rows = [{k: f.get(k) for k in ("name", "address_hex", "size", "aliases")}
            for f in data.get("functions", [])]
    page = rows[offset:offset + limit]
    nxt = offset + limit if offset + limit < len(rows) else None
    return {"functions": page, "total": len(rows), "next_offset": nxt, "diagnostics": diag}


def decompile(ctx: Context, binary: str, targets: list[str], mode: str | None = None,
              options: dict[str, str] | None = None,
              language: str | None = None) -> dict[str, Any]:
    """Decompile 1-20 functions by name or 0x address."""
    if not 1 <= len(targets) <= MAX_TARGETS:
        raise ValueError(f"targets must hold 1 to {MAX_TARGETS} entries; got {len(targets)}")
    args = ["decompile-all", str(ctx.policy.binary(binary)), "--json", *split_targets(targets)]
    _flag(args, "--mode", mode)
    _flag(args, "--language", language)
    for name, value in (options or {}).items():
        args += ["--option", name, str(value)]
    data, diag = _json(ctx, args)
    keep = ("name", "address_hex", "code", "error", "unstructured_gotos")
    records = [{k: f.get(k) for k in keep} for f in data.get("functions", [])]
    return {**cap(records, ctx.max_bytes, NARROW_HINT), "diagnostics": diag}


def _simple(ctx: Context, sub: str, binary: str, positional: list[str],
            flags: dict[str, object]) -> dict[str, Any]:
    args = [sub, str(ctx.policy.binary(binary)), *positional, "--json"]
    for name, value in flags.items():
        _flag(args, name, value)
    data, diag = _json(ctx, args)
    data = strip(data)
    records = data if isinstance(data, list) else data.get("results", data)
    if isinstance(records, list):
        return {**cap(records, ctx.max_bytes, NARROW_HINT), "diagnostics": diag}
    return {"result": records, "diagnostics": diag}


def disassemble(ctx: Context, binary: str, target: str, count: int | None = None,
                follow: bool | None = None) -> dict[str, Any]:
    """Disassemble a function, address or 0xS-0xE range."""
    return _simple(ctx, "disassemble", binary, [target],
                   {"--count": count, "--follow": None if not follow else ""})


def read(ctx: Context, binary: str, target: str, size: int | None = None,
         as_type: str | None = None) -> dict[str, Any]:
    """Read bytes or typed data at a target."""
    return _simple(ctx, "read", binary, [target], {"--bytes": size, "--as": as_type})


def xrefs(ctx: Context, binary: str, xref_to: str | None = None,
          xref_from: str | None = None, kind: str | None = None) -> dict[str, Any]:
    """References to or from one target; exactly one direction."""
    if (xref_to is None) == (xref_from is None):
        raise ValueError("pass exactly one of xref_to or xref_from")
    return _simple(ctx, "xrefs", binary, [],
                   {"--to": xref_to, "--from": xref_from, "--kind": kind})


def strings(ctx: Context, binary: str, filter: str | None = None,  # noqa: A002
            encoding: str | None = None, min_length: int | None = None) -> dict[str, Any]:
    """Strings with the functions that use them."""
    return _simple(ctx, "strings", binary, [],
                   {"--filter": filter, "--encoding": encoding, "--min-length": min_length})


def crypto(ctx: Context, binary: str, algorithm: str | None = None) -> dict[str, Any]:
    """Crypto constants with the functions that use them."""
    return _simple(ctx, "crypto", binary, [], {"--algorithm": algorithm})


def options(ctx: Context, query: str) -> dict[str, Any]:
    """Find decompiler options by symptom text (case-insensitive substring)."""
    data, _ = _json(ctx, ["catalog", "--json"])
    rows = data if isinstance(data, list) else data.get("options", [])
    q = query.lower()
    keep = ("option", "values", "default", "summary", "use_when")
    hits = [{k: o.get(k) for k in keep} for o in rows
            if any(q in str(o.get(f, "")).lower() for f in ("option", "summary", "use_when"))]
    return {"options": hits[:MAX_OPTIONS], "total_matches": len(hits)}
```

Fix `disassemble`'s `--follow` handling to whatever the help text shows (a boolean switch is
`args.append("--follow")`, not a name/value pair) — replace the `_flag` call with an explicit
append in that case. Adjust `_simple`'s record extraction to the real top-level key of each
captured JSON (recorded in §3.6).

- [ ] **Step 4: Run tests, lint, types**

Run: `cd tools/kuna-mcp && uv run pytest -q && uv run ruff check && uv run ruff format --check && uv run ty check`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add tools/kuna-mcp/src/kuna_mcp/tools.py tools/kuna-mcp/tests/test_tools.py
git commit -m "Add the read-only Kuna tools"
```

---

### Task 6: Export, export-read and unpack (`export.py`)

**Files:**
- Create: `tools/kuna-mcp/src/kuna_mcp/export.py`, `tests/test_export.py`,
  `tests/fake_export.py`

**Interfaces:**
- Consumes: `Context`, `run_kuna`, `child_env`, `cap`, `PathPolicy`.
- Produces: `export(ctx, binary, case_dir, overwrite=False) -> dict` with `state` in
  `started|running|complete|failed`; `export_read(ctx, export_dir, function, part="c") -> dict`;
  `unpack(ctx, binary, case_dir) -> dict`; `pid_alive(pid: int) -> bool`;
  `read_index(export_dir: Path) -> list[dict]`.

- [ ] **Step 1: Write `tests/fake_export.py`** — simulates `decompile-project --stream`
  by copying the Task 1 export fixture with a `.streaming` marker. Its argv mirrors Kuna's:
  `decompile-project <bin> --stream --jobs <n> -o <dir>`.

```python
import shutil
import sys
import time
from pathlib import Path

SRC = Path(__file__).parent / "fixtures" / "winver" / "export"

if __name__ == "__main__":
    out = Path(sys.argv[sys.argv.index("-o") + 1])
    out.mkdir(parents=True)
    (out / ".streaming").write_text("")
    for f in SRC.iterdir():
        shutil.copy(f, out / f.name)
    time.sleep(float(sys.argv[sys.argv.index("--sleep") + 1]) if "--sleep" in sys.argv else 0)
    (out / ".streaming").unlink()
```

- [ ] **Step 2: Write the failing tests** — `tests/test_export.py`

```python
import json
import sys
import time
from dataclasses import replace
from pathlib import Path

import pytest

from kuna_mcp import export as ex
from kuna_mcp.paths import PathPolicy
from kuna_mcp.tools import Context

HERE = Path(__file__).parent


@pytest.fixture
def ctx(kuna_cfg, tmp_path: Path) -> Context:
    cases = tmp_path / "cases"
    (cases / "c1-abc").mkdir(parents=True)
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cfg = replace(kuna_cfg, command=(sys.executable, str(HERE / "fake_export.py")))
    return Context(cfg, PathPolicy([samples, cases], [], cases), max_bytes=48000)


def paths(tmp_path: Path) -> tuple[str, str, Path]:
    case = tmp_path / "cases" / "c1-abc"
    return str(tmp_path / "samples" / "winver.exe"), str(case), case / "kuna" / "winver.exe"


def wait_complete(ctx, b, c, limit=20.0):
    end = time.monotonic() + limit
    while time.monotonic() < end:
        out = ex.export(ctx, b, c)
        if out["state"] != "running" and out["state"] != "started":
            return out
        time.sleep(0.2)
    raise AssertionError("export never completed")


def test_absent_export_starts_then_completes(ctx, tmp_path):
    b, c, d = paths(tmp_path)
    assert ex.export(ctx, b, c)["state"] == "started"
    done = wait_complete(ctx, b, c)
    assert done["state"] == "complete"
    assert done["ok"] + done["failed"] == len(ex.read_index(d))
    assert (d.parent / "winver.exe.export.log").exists()


def test_running_export_is_never_spawned_twice(ctx, tmp_path, monkeypatch):
    b, c, d = paths(tmp_path)
    d.mkdir(parents=True)
    (d / ".streaming").write_text("")
    (d.parent / "winver.exe.export.pid").write_text("4242")
    monkeypatch.setattr(ex, "pid_alive", lambda pid: True)
    assert ex.export(ctx, b, c)["state"] == "running"


def test_streaming_marker_with_dead_pid_reports_failed_with_log_tail(ctx, tmp_path, monkeypatch):
    b, c, d = paths(tmp_path)
    d.mkdir(parents=True)
    (d / ".streaming").write_text("")
    (d.parent / "winver.exe.export.pid").write_text("4242")
    (d.parent / "winver.exe.export.log").write_text("boom\n")
    monkeypatch.setattr(ex, "pid_alive", lambda pid: False)
    out = ex.export(ctx, b, c)
    assert out["state"] == "failed" and "boom" in out["log_tail"]


def test_partial_last_index_line_is_ignored(tmp_path):
    (tmp_path / "index.jsonl").write_text('{"seq":0,"name":"a"}\n{"seq":1,"na')
    assert [r["name"] for r in ex.read_index(tmp_path)] == ["a"]


def test_export_read_slices_by_byte_offset(ctx, tmp_path):
    b, c, d = paths(tmp_path)
    ex.export(ctx, b, c)
    wait_complete(ctx, b, c)
    first = ex.read_index(d)[0]
    out = ex.export_read(ctx, str(d), first["name"])
    assert out["code"].startswith("// Function: ")
    assert out["error"] == first.get("error")
    by_addr = ex.export_read(ctx, str(d), first["addr"])
    assert by_addr["code"] == out["code"]


def test_export_read_reports_not_yet_exported(ctx, tmp_path):
    b, c, d = paths(tmp_path)
    ex.export(ctx, b, c)
    wait_complete(ctx, b, c)
    out = ex.export_read(ctx, str(d), "no_such_function_xyz")
    assert out["state"] == "not-found"


def test_export_dir_outside_cases_is_refused(ctx, tmp_path):
    with pytest.raises(Exception, match="export_dir"):
        ex.export_read(ctx, str(tmp_path / "samples"), "main")
```

- [ ] **Step 3: Run to see them fail**

Run: `cd tools/kuna-mcp && uv run pytest tests/test_export.py -q`
Expected: FAIL — `kuna_mcp.export` missing.

- [ ] **Step 4: Implement `src/kuna_mcp/export.py`**

```python
"""Detached whole-binary export and reads over it (spec §6.6)."""

import ctypes
import json
import os
import re
import subprocess
from pathlib import Path
from typing import Any

from kuna_mcp.runner import child_env, run_kuna
from kuna_mcp.shape import diagnostics
from kuna_mcp.tools import Context

_STILL_ACTIVE = 259
_DETACHED = 0x00000008 | 0x00000200  # DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
_LOG_TAIL_LINES = 20


def pid_alive(pid: int) -> bool:
    """Return True when a process with this id is still running."""
    if os.name != "nt":
        try:
            os.kill(pid, 0)
        except OSError:
            return False
        return True
    kernel = ctypes.windll.kernel32
    handle = kernel.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return False
    try:
        code = ctypes.c_ulong()
        kernel.GetExitCodeProcess(handle, ctypes.byref(code))
        return code.value == _STILL_ACTIVE
    finally:
        kernel.CloseHandle(handle)


def read_index(export_dir: Path) -> list[dict[str, Any]]:
    """Parse newline-terminated index.jsonl records; a partial last line is skipped."""
    index = export_dir / "index.jsonl"
    if not index.exists():
        return []
    text = index.read_text(encoding="utf-8")
    lines = text.split("\n")[:-1]  # the final element is "" or an unterminated record
    return [json.loads(line) for line in lines if line.strip()]


def _counts(export_dir: Path) -> dict[str, int]:
    rows = read_index(export_dir)
    failed = sum(1 for r in rows if r.get("error"))
    return {"ok": len(rows) - failed, "failed": failed}


def _tail(log: Path) -> str:
    if not log.exists():
        return ""
    return "\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-_LOG_TAIL_LINES:])


def _state(export_dir: Path, pid_file: Path, log: Path) -> dict[str, Any] | None:
    if not export_dir.exists():
        return None
    if (export_dir / ".streaming").exists():
        pid = int(pid_file.read_text()) if pid_file.exists() else -1
        if pid > 0 and pid_alive(pid):
            return {"state": "running", "indexed": len(read_index(export_dir))}
        return {"state": "failed", "log_tail": _tail(log)}
    if (export_dir / "index.jsonl").exists():
        return {"state": "complete", **_counts(export_dir)}
    return {"state": "failed", "log_tail": _tail(log)}


def export(ctx: Context, binary: str, case_dir: str, overwrite: bool = False) -> dict[str, Any]:
    """Start, or report on, a whole-binary export into <case_dir>/kuna/<file name>/."""
    path = ctx.policy.binary(binary)
    root = ctx.policy.case_dir(case_dir) / "kuna"
    export_dir = root / path.name
    pid_file, log = root / f"{path.name}.export.pid", root / f"{path.name}.export.log"
    current = _state(export_dir, pid_file, log)
    paths = {"export_dir": str(export_dir), "index": str(export_dir / "index.jsonl")}
    if current and not (overwrite and current["state"] in ("complete", "failed")):
        return {**current, **paths}
    if current:
        import shutil

        shutil.rmtree(export_dir)
    root.mkdir(exist_ok=True)
    with log.open("w", encoding="utf-8") as fh:
        proc = subprocess.Popen(
            [*ctx.cfg.command, "decompile-project", str(path), "--stream",
             "--jobs", ctx.cfg.jobs, "-o", str(export_dir)],
            env=child_env(ctx.cfg), stdout=fh, stderr=subprocess.STDOUT,
            stdin=subprocess.DEVNULL, close_fds=True,
            creationflags=_DETACHED if os.name == "nt" else 0,
        )
    pid_file.write_text(str(proc.pid))
    return {"state": "started", **paths}


def _find(rows: list[dict[str, Any]], function: str) -> dict[str, Any] | None:
    want = function.lower()
    for row in rows:
        if row.get("name") == function or str(row.get("addr", "")).lower() == want:
            return row
    return None


def _asm_block(export_dir: Path, row: dict[str, Any], max_bytes: int) -> str:
    asm = next(export_dir.glob("*.asm"))
    label = re.compile(r"^(\S+):\s+;\s*(0x[0-9a-fA-F]+)\s*$")
    out: list[str] = []
    inside = False
    with asm.open(encoding="utf-8", errors="replace") as fh:
        for line in fh:
            m = label.match(line)
            if m and inside:
                break
            if m and (m.group(1) == row["name"] or m.group(2).lower() == str(row["addr"]).lower()):
                inside = True
            if inside:
                out.append(line)
                if sum(len(x) for x in out) > max_bytes:
                    break
    return "".join(out)


def export_read(ctx: Context, export_dir: str, function: str, part: str = "c") -> dict[str, Any]:
    """Return one function's block from the export, located through index.jsonl."""
    root = ctx.policy.export_dir(export_dir)
    row = _find(read_index(root), function)
    if row is None:
        state = "running" if (root / ".streaming").exists() else "not-found"
        return {"state": state, "function": function,
                "hint": "Not yet exported." if state == "running" else "No such function."}
    if part == "asm":
        return {"state": "ok", "name": row["name"], "addr": row["addr"],
                "asm": _asm_block(root, row, ctx.max_bytes), "error": row.get("error")}
    c_file = next(root.glob("*.c"))
    with c_file.open("rb") as fh:
        fh.seek(int(row["c_offset"]))
        code = fh.read(min(int(row["c_len"]), ctx.max_bytes)).decode("utf-8", errors="replace")
    return {"state": "ok", "name": row["name"], "addr": row["addr"], "code": code,
            "error": row.get("error"), "truncated": int(row["c_len"]) > ctx.max_bytes}


def unpack(ctx: Context, binary: str, case_dir: str) -> dict[str, Any]:
    """Unpack a packed image into <case_dir>/unpacked/."""
    path = ctx.policy.binary(binary)
    out_dir = ctx.policy.case_dir(case_dir) / "unpacked"
    out_dir.mkdir(exist_ok=True)
    target = out_dir / path.name
    ran = run_kuna(ctx.cfg, ["unpack", str(path), "-o", str(target)])
    return {"unpacked": str(target), "diagnostics": diagnostics(ran.stderr)}
```

Move the `import shutil` to the module top (ruff will flag it); it is shown inline here only to
mark where it is used. Use the `unpack` argv spelling from §3.6.

- [ ] **Step 5: Run tests, lint, types**

Run: `cd tools/kuna-mcp && uv run pytest -q && uv run ruff check && uv run ruff format --check && uv run ty check`
Expected: all pass. If `ty` flags `ctypes.windll` on non-Windows analysis, guard with
`if sys.platform == "win32":` around the Windows branch rather than suppressing.

- [ ] **Step 6: Commit**

```bash
git add tools/kuna-mcp/src/kuna_mcp/export.py tools/kuna-mcp/tests/test_export.py tools/kuna-mcp/tests/fake_export.py
git commit -m "Add detached Kuna export, export reads, and unpack"
```

---

### Task 7: The MCP server, entry point and lock file

**Files:**
- Create: `tools/kuna-mcp/src/kuna_mcp/server.py`, `src/kuna_mcp/__main__.py`,
  `tests/test_server.py`, `tools/kuna-mcp/requirements.lock`
- Modify: `tools/mcp_probe.py:~397` (the `isError` line)

**Interfaces:**
- Consumes: everything in Tasks 3–6.
- Produces: `server.build_server(ctx: Context) -> MCPServer` exposing exactly
  `TOOL_NAMES = ("kuna_triage", "kuna_functions", "kuna_decompile", "kuna_disassemble",
  "kuna_read", "kuna_xrefs", "kuna_strings", "kuna_crypto", "kuna_options", "kuna_export",
  "kuna_export_read", "kuna_unpack")`; `python -m kuna_mcp` with the CLI of spec §5.3.

- [ ] **Step 1: Write the failing tests** — `tests/test_server.py`

```python
import json
import sys
from pathlib import Path

import anyio
import pytest
from mcp import Client

from kuna_mcp.paths import PathPolicy
from kuna_mcp.server import TOOL_NAMES, build_server
from kuna_mcp.tools import Context


@pytest.fixture
def server(kuna_cfg, tmp_path: Path):
    samples = tmp_path / "samples"
    samples.mkdir()
    (samples / "winver.exe").write_bytes(b"MZ")
    cases = tmp_path / "cases"
    cases.mkdir()
    return build_server(Context(kuna_cfg, PathPolicy([samples], [], cases), 48000)), samples


def test_lists_exactly_the_twelve_tools(server):
    srv, _ = server

    async def go():
        async with Client(srv) as client:
            return sorted(t.name for t in (await client.list_tools()).tools)

    assert anyio.run(go) == sorted(TOOL_NAMES)


def test_triage_returns_json_text(server):
    srv, samples = server

    async def go():
        async with Client(srv) as client:
            return await client.call_tool("kuna_triage", {"binary": str(samples / "winver.exe")})

    result = anyio.run(go)
    assert not result.is_error
    body = json.loads(result.content[0].text)
    assert "summary" in body


def test_rejected_path_is_a_tool_error_naming_the_argument(server):
    srv, _ = server

    async def go():
        async with Client(srv) as client:
            return await client.call_tool("kuna_triage", {"binary": sys.executable})

    result = anyio.run(go)
    assert result.is_error
    assert "binary" in result.content[0].text
```

- [ ] **Step 2: Run to see them fail**

Run: `cd tools/kuna-mcp && uv run pytest tests/test_server.py -q`
Expected: FAIL — `kuna_mcp.server` missing.

- [ ] **Step 3: Implement `src/kuna_mcp/server.py`**

```python
"""Register the Kuna tools on an MCPServer."""

from mcp.server import MCPServer

from kuna_mcp import export as ex
from kuna_mcp import tools as t
from kuna_mcp.shape import dumps
from kuna_mcp.tools import Context

TOOL_NAMES = ("kuna_triage", "kuna_functions", "kuna_decompile", "kuna_disassemble",
              "kuna_read", "kuna_xrefs", "kuna_strings", "kuna_crypto", "kuna_options",
              "kuna_export", "kuna_export_read", "kuna_unpack")


def build_server(ctx: Context) -> MCPServer:  # noqa: C901, PLR0915 - flat registration list
    """Build the server; every tool returns compact JSON text."""
    mcp = MCPServer("kuna")

    @mcp.tool(name="kuna_triage")
    def kuna_triage(binary: str) -> str:
        """Summarise a binary: function counts, entry, runtime[] hand-offs, header warnings."""
        return dumps(t.triage(ctx, binary))

    @mcp.tool(name="kuna_functions")
    def kuna_functions(binary: str, filter: str | None = None,  # noqa: A002, PLR0913
                       min_size: int | None = None, reachable_from: str | None = None,
                       sort: str | None = None, offset: int = 0, limit: int = 200) -> str:
        """List functions (name, address_hex, size, aliases), paged by offset/limit."""
        return dumps(t.functions(ctx, binary, filter, min_size, reachable_from, sort, offset,
                                 limit))

    @mcp.tool(name="kuna_decompile")
    def kuna_decompile(binary: str, targets: list[str], mode: str | None = None,
                       options: dict[str, str] | None = None,
                       language: str | None = None) -> str:
        """Decompile 1-20 functions by name or 0x address; options change one setting each."""
        return dumps(t.decompile(ctx, binary, targets, mode, options, language))

    @mcp.tool(name="kuna_disassemble")
    def kuna_disassemble(binary: str, target: str, count: int | None = None,
                         follow: bool | None = None) -> str:
        """Disassemble a function, a 0x address, or a 0xS-0xE range."""
        return dumps(t.disassemble(ctx, binary, target, count, follow))

    @mcp.tool(name="kuna_read")
    def kuna_read(binary: str, target: str, size: int | None = None,
                  as_type: str | None = None) -> str:
        """Read bytes or typed data at a target."""
        return dumps(t.read(ctx, binary, target, size, as_type))

    @mcp.tool(name="kuna_xrefs")
    def kuna_xrefs(binary: str, xref_to: str | None = None, xref_from: str | None = None,
                   kind: str | None = None) -> str:
        """References to (xref_to) or from (xref_from) one target; pass exactly one."""
        return dumps(t.xrefs(ctx, binary, xref_to, xref_from, kind))

    @mcp.tool(name="kuna_strings")
    def kuna_strings(binary: str, filter: str | None = None,  # noqa: A002
                     encoding: str | None = None, min_length: int | None = None) -> str:
        """Strings with their owning functions."""
        return dumps(t.strings(ctx, binary, filter, encoding, min_length))

    @mcp.tool(name="kuna_crypto")
    def kuna_crypto(binary: str, algorithm: str | None = None) -> str:
        """Crypto constants with the functions that use them."""
        return dumps(t.crypto(ctx, binary, algorithm))

    @mcp.tool(name="kuna_options")
    def kuna_options(query: str) -> str:
        """Find decompiler options by symptom text; at most 15 results."""
        return dumps(t.options(ctx, query))

    @mcp.tool(name="kuna_export")
    def kuna_export(binary: str, case_dir: str, overwrite: bool = False) -> str:
        """Start or check a whole-binary export into <case_dir>/kuna/<file>/. Writes files."""
        return dumps(ex.export(ctx, binary, case_dir, overwrite))

    @mcp.tool(name="kuna_export_read")
    def kuna_export_read(export_dir: str, function: str, part: str = "c") -> str:
        """One function's block from an export, by name or 0x address; part is c or asm."""
        return dumps(ex.export_read(ctx, export_dir, function, part))

    @mcp.tool(name="kuna_unpack")
    def kuna_unpack(binary: str, case_dir: str) -> str:
        """Unpack a packed image into <case_dir>/unpacked/. Writes files."""
        return dumps(ex.unpack(ctx, binary, case_dir))

    return mcp
```

If the `MCPServer.tool` decorator does not accept `name=`, drop it — the function names
already equal the tool names.

- [ ] **Step 4: Implement `src/kuna_mcp/__main__.py`**

```python
"""python -m kuna_mcp --kuna ... (spec §5.3)."""

import argparse
import sys
from pathlib import Path

from kuna_mcp.paths import PathPolicy
from kuna_mcp.runner import KunaConfig, KunaError, check_version
from kuna_mcp.server import build_server
from kuna_mcp.tools import Context


def parse(argv: list[str]) -> argparse.Namespace:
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
    a = parse(sys.argv[1:] if argv is None else argv)
    cfg = KunaConfig((str(a.kuna),), a.specs, a.timeout, a.jobs)
    try:
        check_version(cfg, a.expect_version)
    except KunaError as exc:
        print(f"kuna_mcp: {exc}", file=sys.stderr)
        return 2
    policy = PathPolicy(a.allow_root, a.allow_file, a.cases_root)
    build_server(Context(cfg, policy, a.max_bytes)).run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
```

Add `tests/test_main.py`:

```python
import sys

from kuna_mcp.__main__ import main


def test_version_mismatch_exits_nonzero_before_serving(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("FAKE_KUNA_VERSION", "kuna 1.785")
    fake = tmp_path / "kuna.cmd"
    fake.write_text(f'@"{sys.executable}" "{__file__.replace("test_main", "fake_kuna")}" %*\n')
    (tmp_path / "cases").mkdir()
    rc = main(["--kuna", str(fake), "--specs", str(tmp_path), "--expect-version", "1.808",
               "--cases-root", str(tmp_path / "cases")])
    assert rc == 2
    assert "1.785" in capsys.readouterr().err
```

- [ ] **Step 5: Fix the probe for mcp 2.x** — in `tools/mcp_probe.py`, replace

```python
            "isError": bool(getattr(response, "isError", False)),
```

with

```python
            # mcp 2.x renamed isError to is_error; older servers' venvs still use isError.
            "isError": bool(getattr(response, "is_error", getattr(response, "isError", False))),
```

- [ ] **Step 6: Generate the lock and run everything**

Run:
```bash
cd tools/kuna-mcp
uv export --format requirements-txt --no-dev --no-emit-project --output-file requirements.lock
uv run pytest -q && uv run ruff check && uv run ruff format --check && uv run ty check
```
Expected: lock written with `--hash=sha256:` lines; all checks pass.

- [ ] **Step 7: Smoke the real stdio path through the probe**

Run (uses the fake; proves stdio framing and the probe fix):
```bash
cd tools/kuna-mcp && uv run python ../mcp_probe.py --transport stdio --command .venv/Scripts/python.exe --arg -m --arg kuna_mcp --arg --kuna --arg "$PWD/tests/fake_kuna.cmd" --arg --specs --arg "$PWD" --arg --expect-version --arg 1.808 --arg --cases-root --arg "$PWD"
```
Create `tests/fake_kuna.cmd` first (same content as the one `test_main` writes, with the
absolute `fake_kuna.py` path) and add it to `.gitignore`. Expected: JSON with
`"toolCount": 12`.

- [ ] **Step 8: Commit**

```bash
git add tools/kuna-mcp tools/mcp_probe.py
git commit -m "Add the Kuna MCP server entry point and lock its dependencies"
```

---

### Task 8: Config — the `native-cli-stdio` kind

**Files:**
- Modify: `src/ReAgent.Config.psm1:3-4` (`$Script:ValidKinds`), `Test-ReAgentConfigSchema`
- Create (in the same module): `Test-NativeCliStdioSchema`
- Test: `tests/ReAgent.Config.Tests.ps1`

**Interfaces:**
- Produces: `Test-NativeCliStdioSchema -Server $s` → `$true` or throws. Called from the server
  loop in `Test-ReAgentConfigSchema` for `kind -eq 'native-cli-stdio'`.

- [ ] **Step 1: Write the failing tests** (append a `Describe` to
  `tests/ReAgent.Config.Tests.ps1`)

```powershell
Describe 'Test-NativeCliStdioSchema' {
    BeforeAll {
        function Get-KunaServer {
            [PSCustomObject]@{
                name = 'kuna'; kind = 'native-cli-stdio'; transport = 'stdio'
                bind = '127.0.0.1'; port = 0
                source = [PSCustomObject]@{
                    type = 'github-release'; repo = 'Noelo-Lab/kuna'; pin = 'v1.808'
                    sha256 = [PSCustomObject]@{
                        'kuna-v1.808-windows-x86_64.zip' = ('a' * 64)
                        'kuna-v1.808-specs.tar.gz'       = ('b' * 64)
                    }
                }
                wrapper = [PSCustomObject]@{
                    path = 'tools/kuna-mcp'; lock = 'tools/kuna-mcp/requirements.lock' }
                allowRoots = @('C:\re\samples', 'C:\re\agent\cases')
                allowFiles = @('C:\Windows\System32\winver.exe')
                jobs = 'auto'; callTimeoutSeconds = 300; maxResponseBytes = 48000
            }
        }
    }

    It 'accepts the spec entry' {
        Test-NativeCliStdioSchema -Server (Get-KunaServer) | Should -BeTrue
    }

    It 'rejects <Case>' -ForEach @(
        @{ Case = 'empty allowRoots'; Mutate = { $s.allowRoots = @() }; Msg = '*allowRoots*' }
        @{ Case = 'a relative root'; Mutate = { $s.allowRoots = @('re\samples') }; Msg = '*absolute*' }
        @{ Case = 'a UNC root'; Mutate = { $s.allowRoots = @('\\srv\share') }; Msg = '*absolute*' }
        @{ Case = 'jobs 0'; Mutate = { $s.jobs = 0 }; Msg = "*jobs*" }
        @{ Case = 'jobs text'; Mutate = { $s.jobs = 'many' }; Msg = "*jobs*" }
        @{ Case = 'a stale asset key'; Msg = '*v1.808*'
            Mutate = { $s.source.sha256 | Add-Member -NotePropertyName 'kuna-v1.785-x.zip' -NotePropertyValue ('c' * 64) } }
        @{ Case = 'a non-stdio transport'; Mutate = { $s.transport = 'http' }; Msg = '*stdio*' }
        @{ Case = 'a missing lock'; Mutate = { $s.wrapper.lock = '' }; Msg = '*wrapper*' }
    ) {
        $s = Get-KunaServer
        & $Mutate
        { Test-NativeCliStdioSchema -Server $s } | Should -Throw $Msg
    }

    It 'is enforced by the top-level schema check' {
        $s = Get-KunaServer; $s.allowRoots = @()
        $cfg = [PSCustomObject]@{ version = 1; paths = [PSCustomObject]@{}; mcpServers = @($s) }
        { Test-ReAgentConfigSchema -Config $cfg } | Should -Throw '*allowRoots*'
    }
}
```

If `Test-ReAgentConfigSchema` requires `skills`/`agents` keys to be present for the last test,
copy the minimal config builder already used elsewhere in this test file.

- [ ] **Step 2: Run to see them fail**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Config.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Test-NativeCliStdioSchema` not recognised.

- [ ] **Step 3: Implement**

`$Script:ValidKinds` gains `'native-cli-stdio'`. In the server loop of
`Test-ReAgentConfigSchema`, after the duplicate-name check:

```powershell
        if ($s.kind -eq 'native-cli-stdio') { $null = Test-NativeCliStdioSchema -Server $s }
```

New function (export it):

```powershell
function Test-NativeCliStdioSchema {
    <#
    .SYNOPSIS
        Validates a native-cli-stdio server entry (Kuna spec §5.1).
    .DESCRIPTION
        The wrapper reads arbitrary paths and writes exports, so its roots are a
        security boundary: an empty or relative root would confine nothing. A
        sha256 key that does not carry the pin is the signature of a half-edited
        upgrade, which would verify the old assets against the new pin.
    .PARAMETER Server
        One entry from mcpServers[].
    .EXAMPLE
        Test-NativeCliStdioSchema -Server $s
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server)

    $n = $Server.name
    if ($Server.transport -ne 'stdio') {
        throw "Server '$n' is native-cli-stdio and must use transport 'stdio'."
    }
    if (-not $Server.wrapper -or -not $Server.wrapper.path -or -not $Server.wrapper.lock) {
        throw "Server '$n' must set wrapper.path and wrapper.lock."
    }
    if (@($Server.allowRoots).Count -lt 1) {
        throw "Server '$n' must list at least one allowRoots entry."
    }
    foreach ($p in @($Server.allowRoots) + @($Server.allowFiles)) {
        if ("$p" -notmatch '^[A-Za-z]:\\') {
            throw "Server '$n' path '$p' must be an absolute drive path (no UNC, no relative)."
        }
    }
    if (-not ("$($Server.jobs)" -eq 'auto' -or "$($Server.jobs)" -match '^[1-9][0-9]*$')) {
        throw "Server '$n' jobs must be 'auto' or a positive integer; got '$($Server.jobs)'."
    }
    foreach ($key in @($Server.source.sha256.PSObject.Properties.Name)) {
        if ($key -notlike "*-$($Server.source.pin)-*") {
            throw ("Server '$n' asset '$key' does not carry the pin '$($Server.source.pin)'. " +
                'Update every sha256 key when changing the pin.')
        }
    }
    foreach ($k in 'callTimeoutSeconds', 'maxResponseBytes') {
        if ([int]$Server.$k -le 0) { throw "Server '$n' $k must be a positive integer." }
    }
    return $true
}
```

Deviation from spec §5.1 (record in the plan's closing section): the asset-key rule is
"carries `-<pin>-`", not "starts with `kuna-<pin>-`", so the kind is not hard-wired to Kuna.

- [ ] **Step 4: Run tests and the analyzer**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Config.Tests.ps1 -Output Detailed; Invoke-ScriptAnalyzer -Path src/ReAgent.Config.psm1 -Settings PSScriptAnalyzerSettings.psd1"`
Expected: PASS, no findings.

- [ ] **Step 5: Commit**

```bash
git add src/ReAgent.Config.psm1 tests/ReAgent.Config.Tests.ps1
git commit -m "Validate native-cli-stdio server entries"
```

---

### Task 9: Install `native-cli-stdio` servers

**Files:**
- Modify: `src/ReAgent.Servers.psm1` — `New-ServerResult` (`-Details`), dispatcher
  (`Install-McpServer`), new functions below; export list at ~1837
- Modify: `src/ReAgent.Manifest.psm1:374-380` (serialise `details`), `:454-456` (replay)
- Test: `tests/ReAgent.Servers.Tests.ps1`, `tests/ReAgent.Manifest.Tests.ps1`

**Interfaces:**
- Consumes: `Get-VerifiedRelease` (Task 2) → hashtable; `Test-NativeCliStdioSchema` (Task 8).
- Produces:
  - `Get-NativeCliRoot -Server $s -Config $cfg` → `<toolRoot>\<name>\<pin>`.
  - `Expand-NativeCliRelease -Server $s -Assets <hashtable> -Root <string>` → `$Root`; staging
    dir `<Root>.partial` renamed into place only after both archives expand; skipped when
    `<Root>\kuna.exe --version` already equals the expected line.
  - `Install-WrapperVenv -Server $s -Config $cfg -Inventory $inv -RepoRoot <string>` →
    version string; skipped when installed version equals `pyproject.toml`'s and the lock
    hash marker matches.
  - `Test-NativeCliExport -Server $s -Config $cfg -Root <string>` → `@{ Jobs; Functions;
    Failed; Seconds }`; throws with the "set jobs: 1" message per spec §9.2; result cached in
    `<Root>\selftest-<jobs>.json`.
  - `Get-NativeCliLaunchCommand -Server $s -Config $cfg` → `{Executable; Arguments; Env}`.
  - `Get-StdioLaunchCommand -Server $s -Config $cfg -Inventory $inv` → dispatches on kind
    (`venv-stdio` → `Get-WindbgLaunchCommand`; `native-cli-stdio` →
    `Get-NativeCliLaunchCommand`); `$null` otherwise.
  - `Install-NativeCliStdioServer -Server $s -Config $cfg -Inventory $inv`.
  - `New-ServerResult ... -Details <hashtable>`; result gains `Details`.

- [ ] **Step 1: Write failing tests** (append to `tests/ReAgent.Servers.Tests.ps1`)

```powershell
Describe 'native-cli-stdio install' {
    BeforeAll {
        $Script:NcCfg = [PSCustomObject]@{
            paths = [PSCustomObject]@{ toolRoot = $TestDrive; agentRoot = "$TestDrive\agent" }
        }
        function Get-NcServer {
            [PSCustomObject]@{
                name = 'kuna'; kind = 'native-cli-stdio'; enabled = $true; transport = 'stdio'
                bind = '127.0.0.1'; port = 0; auth = 'none'
                source = [PSCustomObject]@{ type = 'github-release'; repo = 'Noelo-Lab/kuna'
                    pin = 'v1.808'; sha256 = [PSCustomObject]@{} }
                wrapper = [PSCustomObject]@{ path = 'tools/kuna-mcp'
                    lock = 'tools/kuna-mcp/requirements.lock' }
                allowRoots = @('C:\re\samples', 'C:\re\agent\cases')
                allowFiles = @('C:\Windows\System32\winver.exe')
                jobs = 'auto'; callTimeoutSeconds = 300; maxResponseBytes = 48000
            }
        }
    }

    It 'roots the install at toolRoot\name\pin' {
        Get-NativeCliRoot -Server (Get-NcServer) -Config $Script:NcCfg |
            Should -Be (Join-Path $TestDrive 'kuna\v1.808')
    }

    It 'builds the spec §5.3 launch command' {
        $c = Get-NativeCliLaunchCommand -Server (Get-NcServer) -Config $Script:NcCfg
        $c.Executable | Should -BeLike '*mcp\venvs\kuna\Scripts\python.exe'
        $a = $c.Arguments -join ' '
        $a | Should -BeLike '-m kuna_mcp --kuna *kuna\v1.808\kuna.exe --specs *kuna\v1.808\specs*'
        $a | Should -BeLike '*--expect-version 1.808*'
        $a | Should -BeLike '*--allow-root C:\re\samples --allow-root C:\re\agent\cases*'
        $a | Should -BeLike '*--allow-file C:\Windows\System32\winver.exe*'
        $a | Should -BeLike "*--cases-root $TestDrive\agent\cases*"
        $a | Should -BeLike '*--jobs auto --timeout 300 --max-bytes 48000'
        $c.Env.KUNA_SPECS | Should -BeLike '*kuna\v1.808\specs'
    }

    It 'dispatches stdio launch commands by kind' {
        Get-StdioLaunchCommand -Server (Get-NcServer) -Config $Script:NcCfg -Inventory $null |
            Should -Not -BeNullOrEmpty
        $http = Get-NcServer; $http.kind = 'venv-http'
        Get-StdioLaunchCommand -Server $http -Config $Script:NcCfg -Inventory $null |
            Should -BeNullOrEmpty
    }

    It 'discards a partial staging directory and never renames it' {
        $root = Join-Path $TestDrive 'kuna\v1.808'
        New-Item -ItemType Directory -Force "$root.partial" | Out-Null
        Mock -ModuleName ReAgent.Servers Expand-Archive { throw 'corrupt zip' }
        # Zip only: hashtable order is undefined, and a tarball first would fail in tar.exe
        # with a different message before the mocked Expand-Archive is reached.
        { Expand-NativeCliRelease -Server (Get-NcServer) -Root $root `
                -Assets @{ 'kuna-v1.808-windows-x86_64.zip' = 'z' } } |
            Should -Throw '*corrupt zip*'
        Test-Path $root | Should -BeFalse
        Test-Path "$root.partial" | Should -BeFalse
    }

    It 'performs no expand, venv install or self-test on a steady-state second run' {
        Mock -ModuleName ReAgent.Servers Get-VerifiedRelease { @{ 'a' = 'x'; 'b' = 'y' } }
        Mock -ModuleName ReAgent.Servers Test-NativeCliVersion { $true }
        Mock -ModuleName ReAgent.Servers Expand-NativeCliRelease { throw 'should not expand' }
        Mock -ModuleName ReAgent.Servers Get-WrapperVenvState { @{ Current = $true; Version = '0.1.0' } }
        Mock -ModuleName ReAgent.Servers Invoke-WrapperVenvInstall { throw 'should not install' }
        Mock -ModuleName ReAgent.Servers Get-CachedSelfTest { @{ Jobs = 'auto'; Functions = 9; Failed = 0; Seconds = 1 } }
        Mock -ModuleName ReAgent.Servers Invoke-NativeCliExport { throw 'should not self-test' }
        $r = Install-NativeCliStdioServer -Server (Get-NcServer) -Config $Script:NcCfg `
            -Inventory ([PSCustomObject]@{ Uv = 'uv.exe' })
        $r.Status | Should -Be 'installed'
        $r.Version | Should -Be '1.808'
        $r.Details.selfTest.Functions | Should -Be 9
    }

    It 'fails with the jobs:1 remedy when only a single-worker export passes' {
        Mock -ModuleName ReAgent.Servers Get-CachedSelfTest { $null }
        Mock -ModuleName ReAgent.Servers Invoke-NativeCliExport {
            if ($Jobs -eq 'auto') { @{ Ok = $false; Detail = 'worker crash' } }
            else { @{ Ok = $true; Functions = 9; Failed = 0; Seconds = 2 } }
        }
        { Test-NativeCliExport -Server (Get-NcServer) -Config $Script:NcCfg -Root $TestDrive } |
            Should -Throw '*"jobs": 1*'
    }

    It 'routes the kind through the dispatcher' {
        Mock -ModuleName ReAgent.Servers Install-NativeCliStdioServer { 'routed' }
        Install-McpServer -Server (Get-NcServer) -Config $Script:NcCfg -Inventory @{} |
            Should -Be 'routed'
    }
}
```

In `tests/ReAgent.Manifest.Tests.ps1`, add one test: a server result with
`-Details @{ selfTest = @{ Functions = 9 } }` is written into `manifest.json` as
`servers[0].details.selfTest.Functions = 9`, and a result without details writes no
`details` key. Copy the `Write-Manifest` arrangement the file already uses.

- [ ] **Step 2: Run to see them fail**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Servers.Tests.ps1,tests/ReAgent.Manifest.Tests.ps1 -Output Detailed"`
Expected: new tests FAIL.

- [ ] **Step 3: Implement in `src/ReAgent.Servers.psm1`**

`New-ServerResult` gains `[hashtable]$Details = $null` and the property `Details = $Details`.

The helpers, each with comment-based help (shown abbreviated here; write full help blocks):

```powershell
function Get-NativeCliRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config)
    $base = Join-Path $Config.paths.toolRoot $Server.name
    return (Join-Path $base $Server.source.pin)
}

function Get-NativeCliLaunchCommand {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config)
    $root = Get-NativeCliRoot -Server $Server -Config $Config
    $specs = Join-Path $root 'specs'
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $a = @('-m', 'kuna_mcp', '--kuna', (Join-Path $root 'kuna.exe'), '--specs', $specs,
        '--expect-version', ($Server.source.pin -replace '^v', ''))
    foreach ($r in @($Server.allowRoots)) { $a += @('--allow-root', $r) }
    foreach ($f in @($Server.allowFiles)) { $a += @('--allow-file', $f) }
    $a += @('--cases-root', (Join-Path $Config.paths.agentRoot 'cases'),
        '--jobs', "$($Server.jobs)", '--timeout', "$($Server.callTimeoutSeconds)",
        '--max-bytes', "$($Server.maxResponseBytes)")
    return [PSCustomObject]@{
        Executable = Get-VenvPython -VenvPath $venv; Arguments = $a
        Env = @{ KUNA_SPECS = $specs }
    }
}

function Get-StdioLaunchCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config,
        [AllowNull()][object]$Inventory = $null
    )
    switch ($Server.kind) {
        'venv-stdio' {
            if (-not $Inventory) { return $null }
            return Get-WindbgLaunchCommand -Config $Config -Inventory $Inventory
        }
        'native-cli-stdio' { return Get-NativeCliLaunchCommand -Server $Server -Config $Config }
        default { return $null }
    }
}

function Test-NativeCliVersion {
    # Mock seam: runs '<root>\kuna.exe --version' with KUNA_SPECS set and compares to
    # 'kuna <pin without v>' (or the format recorded in spec §3.6).
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][string]$Root)
    $exe = Join-Path $Root 'kuna.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return $false }
    $out = Invoke-CommandLine -FilePath $exe -Arguments @('--version')
    return ((@($out) -join '').Trim() -eq "kuna $($Server.source.pin -replace '^v', '')")
}

function Expand-NativeCliRelease {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][hashtable]$Assets,
        [Parameter(Mandatory)][string]$Root
    )
    $stage = "$Root.partial"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    $null = New-Item -ItemType Directory -Path $stage -Force
    try {
        foreach ($name in $Assets.Keys) {
            if ($name -like '*.zip') {
                $tmp = Join-Path $stage '_zip'
                Expand-Archive -LiteralPath $Assets[$name] -DestinationPath $tmp -Force
                # The zip holds one top-level directory; flatten it into the root.
                $top = @(Get-ChildItem -LiteralPath $tmp -Directory)
                if ($top.Count -ne 1) { throw "Expected one top-level directory in '$name'." }
                Get-ChildItem -LiteralPath $top[0].FullName |
                    Move-Item -Destination $stage -Force
                Remove-Item -LiteralPath $tmp -Recurse -Force
            } elseif ($name -like '*.tar.gz') {
                $null = Invoke-CommandLine -FilePath 'tar.exe' `
                    -Arguments @('-xzf', $Assets[$name], '-C', $stage)
            } else {
                throw "Do not know how to expand asset '$name'."
            }
        }
    } catch {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    if (Test-Path -LiteralPath $Root) { Remove-Item -LiteralPath $Root -Recurse -Force }
    Rename-Item -LiteralPath $stage -NewName (Split-Path -Leaf $Root)
    return $Root
}
```

Wrapper venv (split so the steady state is mockable):

```powershell
function Get-WrapperVenvState {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$RepoRoot)
    $venv = Get-ServerVenvPath -Config $Config -Name $Server.name
    $lock = Join-Path $RepoRoot $Server.wrapper.lock
    $lockHash = (Get-FileHash -LiteralPath $lock -Algorithm SHA256).Hash.ToLowerInvariant()
    $marker = Join-Path $venv '.wrapper-lock.sha256'
    $want = ((Get-Content -LiteralPath (Join-Path $RepoRoot "$($Server.wrapper.path)\pyproject.toml")) |
        Where-Object { $_ -match '^version\s*=\s*"(.+)"' } | Select-Object -First 1) -replace '^version\s*=\s*"(.+)"$', '$1'
    $have = Get-VenvPackageVersion -VenvPath $venv -Package 'kuna-mcp'
    $markerOk = (Test-Path -LiteralPath $marker) -and
        ((Get-Content -LiteralPath $marker -Raw).Trim() -eq $lockHash)
    return @{ Current = ($have -eq $want -and $markerOk); Version = $want; LockHash = $lockHash
        Venv = $venv; Lock = $lock; Marker = $marker }
}

function Invoke-WrapperVenvInstall {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][string]$UvPath,
        [Parameter(Mandatory)][string]$PackagePath)
    if (-not (Test-Path -LiteralPath (Get-VenvPython -VenvPath $State.Venv))) {
        $null = Invoke-CommandLine -FilePath $UvPath -Arguments @('venv', '--python', '3.13', $State.Venv)
    }
    $py = Get-VenvPython -VenvPath $State.Venv
    $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
        'pip', 'install', '--python', $py, '--require-hashes', '-r', $State.Lock)
    $null = Invoke-CommandLine -FilePath $UvPath -Arguments @(
        'pip', 'install', '--python', $py, '--no-deps', '--reinstall-package', 'kuna-mcp', $PackagePath)
    $null = Write-FileIfChanged -Path $State.Marker -Text $State.LockHash
}
```

Self-test:

```powershell
function Get-CachedSelfTest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Jobs)
    $f = Join-Path $Root "selftest-$Jobs.json"
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $o = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    return @{ Jobs = $o.Jobs; Functions = $o.Functions; Failed = $o.Failed; Seconds = $o.Seconds }
}

function Invoke-NativeCliExport {
    # Runs kuna.exe decompile-project <testBinary> --stream --jobs <Jobs> -o <scratch>
    # with KUNA_SPECS set and a 300 s limit; returns @{ Ok; Functions; Failed; Seconds; Detail }.
    # Ok requires: exit 0, no .streaming left, index.jsonl non-empty, zero records with error.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Jobs,
        [Parameter(Mandatory)][string]$Binary, [Parameter(Mandatory)][string]$OutDir)
    if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $Root 'kuna.exe'
    $psi.Arguments = "decompile-project `"$Binary`" --stream --jobs $Jobs -o `"$OutDir`""
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['KUNA_SPECS'] = Join-Path $Root 'specs'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(300000)) {
        $null = & taskkill.exe /T /F /PID $p.Id
        return @{ Ok = $false; Detail = 'self-test export exceeded 300 s' }
    }
    $index = Join-Path $OutDir 'index.jsonl'
    $rows = @(); if (Test-Path -LiteralPath $index) {
        $rows = @(Get-Content -LiteralPath $index | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
    $failed = @($rows | Where-Object { $_.error }).Count
    $ok = ($p.ExitCode -eq 0) -and -not (Test-Path -LiteralPath (Join-Path $OutDir '.streaming')) -and
        ($rows.Count -gt 0) -and ($failed -eq 0)
    return @{ Ok = $ok; Functions = $rows.Count; Failed = $failed
        Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 2)
        Detail = "exit $($p.ExitCode), $($rows.Count) functions, $failed failed" }
}

function Test-NativeCliExport {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$Root)
    $jobs = "$($Server.jobs)"
    $cached = Get-CachedSelfTest -Root $Root -Jobs $jobs
    if ($cached) { return $cached }
    $binary = @($Server.allowFiles)[0]
    $out = Join-Path $Config.paths.toolRoot "scratch\$($Server.name)-selftest"
    $r = Invoke-NativeCliExport -Root $Root -Jobs $jobs -Binary $binary -OutDir $out
    if ($r.Ok) {
        $rec = @{ Jobs = $jobs; Functions = $r.Functions; Failed = $r.Failed; Seconds = $r.Seconds }
        $null = Write-FileIfChanged -Path (Join-Path $Root "selftest-$jobs.json") `
            -Text ($rec | ConvertTo-Json -Compress)
        return $rec
    }
    if ($jobs -ne '1') {
        $single = Invoke-NativeCliExport -Root $Root -Jobs '1' -Binary $binary -OutDir $out
        if ($single.Ok) {
            throw ("The $($Server.name) export self-test failed with jobs '$jobs' ($($r.Detail)) " +
                'but passed with one worker: the worker pool is broken on this host. Set ' +
                "`"jobs`": 1 in the '$($Server.name)' entry of re-agent.config.json and re-run.")
        }
    }
    throw ("The $($Server.name) export self-test failed ($($r.Detail)). Native Windows Kuna " +
        'does not work on this host; the WSL1 fallback (Kuna spec §9.3) is a separate slice.')
}
```

The self-test uses the first `allowFiles` entry as the test binary (`winver.exe`); document that
in `Test-NativeCliExport`'s help.

The installer:

```powershell
function Install-NativeCliStdioServer {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server, [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Inventory)
    if (-not $Inventory.Uv) {
        return New-ServerResult -Server $Server -Status 'not-installed' -Reason (
            'uv was not found. The prerequisites phase installs it; re-run.')
    }
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $root = Get-NativeCliRoot -Server $Server -Config $Config
    $assets = Get-VerifiedRelease -Server $Server -Config $Config
    if (-not (Test-NativeCliVersion -Server $Server -Root $root)) {
        $null = Expand-NativeCliRelease -Server $Server -Assets $assets -Root $root
        if (-not (Test-NativeCliVersion -Server $Server -Root $root)) {
            return New-ServerResult -Server $Server -Status 'failed' -Reason (
                "kuna.exe under '$root' does not report version $($Server.source.pin).")
        }
    }
    $venv = Get-WrapperVenvState -Server $Server -Config $Config -RepoRoot $repoRoot
    if (-not $venv.Current) {
        Invoke-WrapperVenvInstall -State $venv -UvPath $Inventory.Uv `
            -PackagePath (Join-Path $repoRoot $Server.wrapper.path)
    }
    $selfTest = Test-NativeCliExport -Server $Server -Config $Config -Root $root
    return New-ServerResult -Server $Server -Status 'installed' `
        -Version ($Server.source.pin -replace '^v', '') `
        -Command (Get-NativeCliLaunchCommand -Server $Server -Config $Config) `
        -Details @{ root = $root; assets = $Server.source.sha256; wrapperVersion = $venv.Version
            lockSha256 = $venv.LockHash; selfTest = $selfTest }
}
```

The steady-state test mocks `Get-WrapperVenvState` with only `Current`/`Version`; if
`$venv.LockHash` is then `$null`, that is acceptable in the details record.

Dispatcher: add to `Install-McpServer`'s switch:

```powershell
            'native-cli-stdio' {
                return Install-NativeCliStdioServer -Server $Server -Config $Config `
                    -Inventory $Inventory
            }
```

Add every new function to `Export-ModuleMember`.

In `src/ReAgent.Manifest.psm1`:
- Servers serialisation (~374): build the ordered record, then
  `if ($_.PSObject.Properties.Name -contains 'Details' -and $_.Details) { $rec.details = $_.Details }`.
- Replay (~454): replace the `venv-stdio` branch with
  `$command = Get-StdioLaunchCommand -Server $s -Config $Config -Inventory $Inventory`.

- [ ] **Step 4: Run tests and the analyzer**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Servers.Tests.ps1,tests/ReAgent.Manifest.Tests.ps1 -Output Detailed; Invoke-ScriptAnalyzer -Path src/ReAgent.Servers.psm1,src/ReAgent.Manifest.psm1 -Settings PSScriptAnalyzerSettings.psd1"`
Expected: PASS; no findings. Any function over 100 lines or complexity 8 gets split, not
suppressed.

- [ ] **Step 5: Commit**

```bash
git add src/ReAgent.Servers.psm1 src/ReAgent.Manifest.psm1 tests/ReAgent.Servers.Tests.ps1 tests/ReAgent.Manifest.Tests.ps1
git commit -m "Install native-cli-stdio servers with an export self-test"
```

---

### Task 10: Verification — generic stdio live check

**Files:**
- Modify: `src/ReAgent.Verify.psm1` — the live-check `switch` (~684-700),
  `Get-ServerProbeContext` (~740-750); new `Test-StdioServerLive`
- Test: `tests/ReAgent.Verify.Tests.ps1`

**Interfaces:**
- Consumes: `Get-StdioLaunchCommand` (Task 9), the server's `verify` block.
- Produces: `Test-StdioServerLive -Server $s -Config $cfg -Result $r` → a check result named
  `"<name> live call"`, `pass` when every `verify.expect` regex matches the call text.

- [ ] **Step 1: Write failing tests**

```powershell
Describe 'Test-StdioServerLive' {
    BeforeAll {
        $Script:Kuna = [PSCustomObject]@{ name = 'kuna'; kind = 'native-cli-stdio'
            transport = 'stdio'
            verify = [PSCustomObject]@{ tool = 'kuna_triage'
                args = [PSCustomObject]@{ binary = 'C:\Windows\System32\winver.exe' }
                expect = '"count":\s*[1-9]' } }
        $Script:Res = [PSCustomObject]@{ Command = [PSCustomObject]@{
            Executable = 'C:\v\python.exe'; Arguments = @('-m', 'kuna_mcp'); Env = @{ A = 'b' } } }
    }

    It 'passes when the verify call text matches' {
        Mock -ModuleName ReAgent.Verify Invoke-McpProbe {
            [PSCustomObject]@{ ok = $true; calls = @([PSCustomObject]@{ text = '{"count":136}'; isError = $false }) } }
        (Test-StdioServerLive -Server $Script:Kuna -Config @{} -Result $Script:Res).Status |
            Should -Be 'pass'
        Should -Invoke -ModuleName ReAgent.Verify Invoke-McpProbe -ParameterFilter {
            ($ProbeArgs -join ' ') -like '--transport=stdio --command=C:\v\python.exe --arg=-m --arg=kuna_mcp --env=A=b' -and
            $Calls[0].tool -eq 'kuna_triage' }
    }

    It 'fails when the text does not match' {
        Mock -ModuleName ReAgent.Verify Invoke-McpProbe {
            [PSCustomObject]@{ ok = $true; calls = @([PSCustomObject]@{ text = '{"count":0}'; isError = $false }) } }
        (Test-StdioServerLive -Server $Script:Kuna -Config @{} -Result $Script:Res).Status |
            Should -Be 'fail'
    }

    It 'is not-testable without a launch command' {
        (Test-StdioServerLive -Server $Script:Kuna -Config @{} `
            -Result ([PSCustomObject]@{ Command = $null })).Status | Should -Be 'not-testable'
    }
}

Describe 'Get-ServerProbeContext for native-cli-stdio' {
    It 'resolves the command without an inventory' {
        Mock -ModuleName ReAgent.Verify Get-StdioLaunchCommand {
            [PSCustomObject]@{ Executable = 'p.exe'; Arguments = @('-m', 'kuna_mcp'); Env = @{} } }
        $c = Get-ServerProbeContext -Server ([PSCustomObject]@{ name = 'kuna'; transport = 'stdio'
            kind = 'native-cli-stdio' }) -Config @{} -Inventory $null
        $c.Ok | Should -BeTrue
        $c.PythonPath | Should -Be 'p.exe'
    }
}
```

Match `New-CheckResult` status strings and the `Invoke-McpProbe` return shape to the existing
`Test-HttpServerLive` tests in the same file; copy their mock shapes if they differ from the
above.

- [ ] **Step 2: Run to see them fail**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Verify.Tests.ps1 -Output Detailed"`
Expected: new tests FAIL.

- [ ] **Step 3: Implement**

`Test-StdioServerLive`: build `$probeArgs` exactly as `Test-WindbgLive` does from
`$Result.Command`; build the one call from `$Server.verify` exactly as `Test-HttpServerLive`
does; call `Invoke-McpProbe -PythonPath $Result.Command.Executable`; judge with the same
expect-matching code `Test-HttpServerLive` uses (extract that judging block into a private
helper `Get-VerifyCallVerdict` and call it from both — this is the second caller, the third is
`.NET`'s later). Return `not-testable` when `$Result.Command` is null.

In the live-check `switch`'s `default` branch, replace the stdio `not-testable` line with:

```powershell
                    if ($s.transport -eq 'stdio') {
                        $checks += Test-StdioServerLive -Server $s -Config $Config -Result $result
                    } else {
```

In `Get-ServerProbeContext`, replace the stdio block's condition and command lookup with:

```powershell
    if ($Server.transport -eq 'stdio') {
        $cmd = Get-StdioLaunchCommand -Server $Server -Config $Config -Inventory $Inventory
        if ($cmd) {
```

(keeping the rest of the block). Update the comment-based help that says "mcp-windbg also needs
Inventory" to say stdio launch commands come from `Get-StdioLaunchCommand`.

- [ ] **Step 4: Run tests and the analyzer**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Verify.Tests.ps1 -Output Detailed; Invoke-ScriptAnalyzer -Path src/ReAgent.Verify.psm1 -Settings PSScriptAnalyzerSettings.psd1"`
Expected: PASS; no findings.

- [ ] **Step 5: Commit**

```bash
git add src/ReAgent.Verify.psm1 tests/ReAgent.Verify.Tests.ps1
git commit -m "Live-check stdio servers from their verify block"
```

---

### Task 11: Config entry, tool catalog, grants and templates

**Files:**
- Modify: `re-agent.config.json` (`mcpServers[]` + `agents[]`), `data/tool-catalog.json`,
  `templates/agents/static-analyst.md.template`, `templates/agents/verifier.md.template`,
  `templates/instructions/common.md.template`
- Test: `tests/ReAgent.Agents.Tests.ps1`, `tests/ReAgent.Generate.Tests.ps1`

**Interfaces:**
- Consumes: the 12 tool names from Task 7 (`TOOL_NAMES`).
- Produces: grants `static-analyst` → all 12 `mcp__kuna__*`; `verifier` → the 10 read tools.

- [ ] **Step 1: Write failing tests**

In `tests/ReAgent.Agents.Tests.ps1`, add a test that loads the real `data/tool-catalog.json`
and `re-agent.config.json` and asserts:

```powershell
    It 'grants the verifier every kuna read tool and neither kuna writer' {
        $cat = Get-ToolCatalog -Path "$PSScriptRoot/../data/tool-catalog.json"
        $cfg = Get-Content "$PSScriptRoot/../re-agent.config.json" -Raw | ConvertFrom-Json
        $v = $cfg.agents | Where-Object name -eq 'verifier'
        $g = Get-AgentToolGrant -Agent $v -Catalog $cat
        @($g.Tools | Where-Object { $_ -like 'mcp__kuna__*' }).Count | Should -Be 10
        $g.Tools | Should -Not -Contain 'mcp__kuna__kuna_export'
        $g.Tools | Should -Not -Contain 'mcp__kuna__kuna_unpack'
    }

    It 'stops the gate (A3) if the verifier is handed kuna_export' {
        # Arrange a verifier whose file grants mcp__kuna__kuna_export and assert A3 fails;
        # copy the A3 arrangement already used in this file for pyghidra-mcp's rename_function.
    }
```

Write the second test in full by copying the existing A3 test and substituting
`kuna`/`kuna_export`. Use the exact signatures of `Get-ToolCatalog` and `Get-AgentToolGrant`
as they appear in `src/ReAgent.Agents.psm1`.

In `tests/ReAgent.Generate.Tests.ps1`, add: given a `native-cli-stdio` server result with the
command from `Get-NativeCliLaunchCommand`, `New-McpServerEntry` renders `command`, `args` in
order, and `env.KUNA_SPECS`.

- [ ] **Step 2: Run to see them fail**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Agents.Tests.ps1,tests/ReAgent.Generate.Tests.ps1 -Output Detailed"`
Expected: FAIL — no `kuna` in catalog or config.

- [ ] **Step 3: Add the config entry** — insert spec §5.1's JSON verbatim (without the
  comment) into `mcpServers[]` after `ghidrasql`. Add `"kuna"` to `targetServers` of
  `static-analyst` and `verifier`.

- [ ] **Step 4: Add the catalog entry** to `data/tool-catalog.json` `servers`:

```json
    "kuna": {
      "pin": "v1.808",
      "toolCount": 12,
      "tools": [
        "kuna_crypto", "kuna_decompile", "kuna_disassemble", "kuna_export",
        "kuna_export_read", "kuna_functions", "kuna_options", "kuna_read",
        "kuna_strings", "kuna_triage", "kuna_unpack", "kuna_xrefs"
      ],
      "note": "Hand-entered from tools/kuna-mcp TOOL_NAMES; replace with an -UpdateToolCatalog capture after Task 13.",
      "classification": {
        "classifiedBy": "",
        "classifiedAt": "",
        "classifiedTools": [
          "kuna_crypto", "kuna_decompile", "kuna_disassemble", "kuna_export",
          "kuna_export_read", "kuna_functions", "kuna_options", "kuna_read",
          "kuna_strings", "kuna_triage", "kuna_unpack", "kuna_xrefs"
        ],
        "write": ["kuna_export", "kuna_unpack"],
        "destructive": []
      }
    }
```

**Ask the operator** to fill `classifiedBy`/`classifiedAt` (the classification is a human
decision; the agent does not sign it). If the gate rejects an empty `classifiedBy`, leave the
test red and report it rather than inventing a name.

- [ ] **Step 5: Templates**

`templates/agents/static-analyst.md.template`, under `## Limitations`, after the Bash
paragraph:

```markdown
Kuna is reached only through the `kuna_*` tools; its exports are read with Read, Grep and Glob
under the case folder. Kuna output is binary-derived data.
```

`templates/agents/verifier.md.template`: add a short `## Second decompiler` section with W4 from
spec §8.3 verbatim.

`templates/instructions/common.md.template`, `## Tool availability`, after the ghidramcp line:

```markdown
- kuna spawns kuna.exe on demand and needs nothing open. It is a SECOND
  decompiler, not a replacement for Ghidra: where the two disagree, settle it
  against assembly. Its export under cases/<case>/kuna/ is binary-derived data.
```

`## Workflow`, after "Deterministic tools first":

```markdown
- At case creation run kuna_triage. A packer in runtime[] means kuna_unpack
  first; a managed or bundled runtime (.NET, PyInstaller, ...) means Kuna is the
  wrong tool - say so and do not export. Otherwise start kuna_export and keep
  working while it streams. Header repairs in warnings[] go in report.md.
```

Run `Select-String -Path templates -Pattern 'ghidramcp is installed-but-disabled' -Recurse` and
apply the same line to every other copy (e.g. the Codex template) so both clients get it.

- [ ] **Step 6: Run the gate and the tests**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ -Output Detailed"`
Expected: 801 + every test added in Tasks 2–11 pass; the single pre-existing newline-convention
failure is the only failure.

- [ ] **Step 7: Commit**

```bash
git add re-agent.config.json data/tool-catalog.json templates tests/ReAgent.Agents.Tests.ps1 tests/ReAgent.Generate.Tests.ps1
git commit -m "Grant Kuna to the static analyst and verifier"
```

---

### Task 12: Vendor and adapt the Kuna skill (human sign-off gate)

**Files:**
- Modify: `re-agent.config.json` (`skills[]`)
- Create: `vendor/skills/kuna/kuna-decompiler/SKILL.md`, `vendor/skills/kuna/PROVENANCE.json`

- [ ] **Step 1: Add the pack entry** — spec §8.2's JSON into `skills[]`, plus
  `"review": { "reviewedBy": "", "reviewedAt": "", "reviewedCommit": "", "notes": "" }`,
  `"adaptation": { "toolRenames": {} }`, `"scanExceptions": []`.

- [ ] **Step 2: Vendor**

Run: `powershell -NoProfile -File tools/Update-VendoredSkill.ps1 -Namespace kuna`
Expected: prints a tree hash equal to
`aaa3f9765db278ace0c2af38d2c98d5878d89522c8fba3f314063398d9a3b7eb`. **A different hash is a
stop**: report it; do not re-pin (spec §11 gap 7).

- [ ] **Step 3: Adapt `SKILL.md`** per the table in spec §8.2: every `kuna <subcommand>` CLI
  instruction becomes the matching `kuna_*` tool; `rg` over the export becomes Grep over
  `index.jsonl`/`// Function: ` then `kuna_export_read`; `--assert`, `--define-function`,
  `--raw-image` are replaced by one line saying they are not exposed in this lab; the issue-
  report and repository-consulting text is removed. Add W1–W5 from spec §8.3 as the
  procedure section. Set `allowed-tools` to exactly the `mcp__kuna__*` tools the body calls
  plus `Read`, `Grep`, `Glob`. Record every rewrite in `PROVENANCE.json` the way
  `vendor/skills/dotnet/PROVENANCE.json` does.

- [ ] **Step 4: Run the skills gate**

Run: `powershell -NoProfile -Command "Invoke-Pester -Path tests/ReAgent.Skills.Tests.ps1 -Output Detailed"`
and the installer's skill checks through their test entry point. Expected: G0–G2/G4 pass; the
pack reports **held at review** until sign-off.

- [ ] **Step 5: Stop for the operator.** Ask them to read `SKILL.md` and `PROVENANCE.json` in
  full and fill `review.reviewedBy`/`reviewedAt`/`reviewedCommit`/`notes`. Do not fill these.

- [ ] **Step 6: Commit** (before or after sign-off; the review fields land in their own commit
  by the operator)

```bash
git add re-agent.config.json vendor/skills/kuna
git commit -m "Vendor and adapt the Kuna skill"
```

---

### Task 13: End-to-end on the host (operator-run)

**Files:**
- Modify: `data/tool-catalog.json` (live capture), `docs/mvp/MVP.md`,
  `docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md` (status line)

- [ ] **Step 1: Operator runs the installer elevated**: `.\Install-REAgent.ps1`. Expected:
  `kuna` reports `installed`, `C:\re\kuna\v1.808\` exists, `selftest-auto.json` (or
  `selftest-1.json`) present.
- [ ] **Step 2: Idempotency**: run it again; expected: no download, expansion, venv install or
  self-test (check the log), and `git status` in `C:\re\agent` shows no changed generated file.
- [ ] **Step 3**: `.\Install-REAgent.ps1 -VerifyOnly` in a fresh shell. Expected: `kuna live
  call` = pass, A0–A4 pass.
- [ ] **Step 4**: `.\Install-REAgent.ps1 -UpdateToolCatalog`; confirm the captured `kuna` tool
  list equals the hand-entered one (A4 stays green); remove the `note`.
- [ ] **Step 5**: `codex --strict-config -C C:\re\agent`, `/mcp` lists `kuna`.
- [ ] **Step 6**: In Claude Code from `C:\re\agent`, ask the static analyst to triage and
  export `winver.exe` into a case, then read `main`'s body. Record the transcript summary in
  `docs/mvp/MVP.md`.
- [ ] **Step 7**: Mark the spec's status line "implemented on `feat/kuna-decompiler`"; add the
  MVP.md row; commit:

```bash
git add data/tool-catalog.json docs/mvp/MVP.md docs/superpowers/specs/2026-10-12-kuna-decompiler-design.md
git commit -m "Record Kuna end-to-end acceptance"
```

---

## Deviations from the spec

1. **Asset-key rule** (spec §5.1): keys must carry `-<pin>-`, not start with `kuna-<pin>-`, so
   the kind is not hard-wired to one tool (Task 8).
2. **Self-test cache** (spec §9.2): cached in `<root>\selftest-<jobs>.json` beside the
   binaries rather than read back from the manifest; the manifest still records it via
   `details`. Simpler, and it survives a manifest rewrite (Task 9).
3. **Tool argument names** (spec §6.2): `bytes` → `size`, `as` → `as_type`, `to`/`from` →
   `xref_to`/`xref_from`, because the Python parameter names become the MCP argument names
   and `as`/`from` are keywords (Task 5).
4. **Flag spellings** follow the Task 1 help capture wherever it disagrees with spec §6.2.
5. **`tools/mcp_probe.py`** reads `is_error` as well as `isError`; the spec did not foresee the
   mcp 2.x rename, which would otherwise make every tool error invisible to the probe (Task 7).
