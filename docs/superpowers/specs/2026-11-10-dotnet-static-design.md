# .NET static analysis — design

**Implementation update, 2026-11-26.** The harness now supports source-backed .NET
Framework build review through FLARE's dnSpy console and the read-only
`dotnet-build-review` MCP server. Its published C# and IL cover one selected type.
The general assembly intake and index described below remain proposed.
[Build review usage](../../../README.md#reviewing-a-net-framework-build)

**Status:** draft, 2026-11-10, awaiting approval. Based on `main` (`d1b4442`), which carries the
MVP, skills vendoring, agent topology, the SQL query layer, Codex parity, runtime prerequisites
and the host privacy pre-flight. **The Kuna slice (`2026-10-12-kuna-decompiler-design.md`) is
designed but not implemented**: no config entry, server kind, wrapper or skill for it exists on
`main`. This slice does not depend on it (§2 DN9, §11).

Companion to `2026-09-07-agent-topology-design.md` (grants and the A0–A4 gate),
`2026-09-09-sql-query-layer-design.md` (the query-tool precedent) and the Kuna spec (the
`native-cli-stdio` kind, the stdio wrapper pattern and the export state machine, all reused
here). This slice makes **managed (.NET) executables** analysable: today every static tool in
the lab reads them as native PE and sees only the `_CorExeMain` stub.

---

## 1. Goal

Install the pinned Native AOT build of **`ilspycmd`** (ILSpy's command-line decompiler) on the
FLARE VM, add a stdio MCP server in this repo that wraps it together with a **metadata and IL
cross-reference index** built by `dnfile` + `dncil`, and give the agents defined workflows for
triaging, exporting, navigating and verifying managed code.

### 1.1 Why now

**The lab cannot read managed code.** A .NET assembly is a PE whose real content is ECMA-335
metadata and CIL. Ghidra, `pyghidra-mcp`, `ghidrasql` and (when it lands) Kuna decompile its
native stub and nothing else; Kuna's own triage names .NET as a runtime to hand off, not to
decompile (Kuna spec §3.2). The only .NET-specific capability is the vendored `dotnet-debugging`
skill, which drives SOS through `mcp-windbg` against a running process or dump. There is no
static path at all, and Windows targets are frequently managed (DEPLOYMENT_PLAN §Phase 3).

**Decompiled C# is close to source.** Unlike native decompilation, managed decompilation
recovers type names, method signatures, field types, string literals and control flow almost
losslessly unless an obfuscator intervenes. A whole-assembly export to `.cs` files is directly
`Grep`-able by agents that already hold `Read`/`Grep`/`Glob` — the same "export, then search"
tactic as Kuna W2.

**But a C# tree cannot answer cross-reference questions.** "Who calls `Assembly.Load`", "where
is this string used", "which methods reach this P/Invoke" need a call graph and string-load
sites. `ilspycmd` does not emit them and none of the surveyed MCP servers does headless (§1.2).
A SQLite index built from the metadata tables and decoded IL answers them as queries, which is
the SQL-layer tactic (BLUEPRINT §5 (d)) applied to managed code.

### 1.2 Out of scope

- **Third-party .NET MCP servers.** Surveyed 2026-11-10; none adopted:

  | Server | Why not |
  |---|---|
  | `bivex/ILSpy-Mcp` (78★, MIT, stdio) | 8 tools; no xrefs, no string search; needs .NET 9 SDK |
  | `notgate/dnSpy-MCP` (21★, stdio) | Closest headless fit, but no license shown, no releases |
  | `malwarecakefactory/dnspy-mcp-extension` (9★) | GUI-hosted; binds `0.0.0.0` with no auth; no releases |
  | `HullaBrian/dnspyex-mcp` (5★) | GUI-hosted; one `execute_csharp` tool is arbitrary code execution inside dnSpy |
  | `Ign1s-Reiga/dnspy-mcp`, `xrkk/dnSpy.Extension.MCP`, others | GUI-hosted; no auth by default; immature |
  | `@iffrce/mcp-dotnetdc` (npm) | Installs `ilspycmd` itself if missing — defeats pinning |

  Every GUI-hosted option also needs dnSpyEx open with the sample loaded (attended only), and
  every one would need a full vendoring review. Recorded so the choice is not re-litigated.
- **Deobfuscation** (`de4dot` and forks, `NETReactorSlayer`, ConfuserEx unpackers). Upstream
  `de4dot` is unmaintained since 2020; its `delegate` string-decryption mode loads the sample
  and **calls its code**. That is dynamic execution and belongs to a separate slice with its own
  isolation decision. This slice *detects* obfuscation and says so (§6.4); see §11 gap 1.
- **dnSpyEx** as an agent tool, GUI or extension. It stays an operator tool on the VM.
- **Assembly editing or patching.** Nothing writes to a sample.
- **NativeAOT reconstruction.** A NativeAOT image has no IL; it is native code and goes to the
  native workflow. This slice only recognises it (§6.4).
- **`--generate-diagrammer`, `-genpdb`, `--dump-pdb`.** Not exposed.
- **A dedicated `dotnet-analyst` agent.** The tools join the existing agents (DN8).
- **A new skill pack.** The skills pipeline vendors only third-party `github-archive` sources;
  there is no upstream skill written for these tools. Workflows go into the operating contract
  and agent templates instead (DN10).

### 1.3 Definition of done

1. The pinned `ilspycmd.win-x64` package is downloaded, SHA-256-verified, and `ilspycmd.exe`
   is extracted to `C:\re\ilspycmd\11.2.0.10050\` with its own hash verified; a re-run downloads
   and rewrites nothing.
2. The `dotnet-static` MCP server answers a real `dotnet_triage` call against the managed test
   binary (§5.1) with `"classification": "managed"` — unattended, through `-VerifyOnly`, with no
   prior run in the session.
3. The install-time self-test (§9.2) exports and indexes the test binary with exit 0, a
   non-empty `.cs` tree and a non-empty `calls` table.
4. `static-analyst` and `verifier` are regenerated with their grants and pass A0–A4; the
   verifier's grant contains no `write` tool.
5. Codex lists `dotnet-static` (stdio is supported) and the regenerated `.codex/agents` files
   carry the same grants.
6. `Invoke-Pester -Path tests/` passes with zero PSScriptAnalyzer findings; in
   `tools/dotnet-mcp/`, `pytest -q`, `ruff check`, `ruff format --check` and `ty check` are
   clean.

---

## 2. Locked decisions (proposed)

| # | Decision | Rationale |
|---|---|---|
| DN1 | **Our own stdio MCP wrapper, in this repo** (`tools/dotnet-mcp`), over the pinned CLI | Topology §4 forbids `Bash` to every agent, so `ilspycmd` must be reached through MCP. The surveyed servers are immature, GUI-bound or unauthenticated (§1.2). Same reasoning as Kuna KD1. |
| DN2 | **Pin the RID-specific package `ilspycmd.win-x64`, not `dotnet tool install`** | Since 11.2, `ilspycmd` is a pointer package resolved at install time to a per-platform package; `dotnet tool install` needs SDK 10.0.100+ and resolves the pointer at run time, which is not a pin. Downloading the `.nupkg` by exact version from NuGet's flat container and hashing it is. |
| DN3 | **Native AOT build: no .NET runtime or SDK prerequisite** | The win-x64 package carries one self-contained `ilspycmd.exe` (21.5 MB, `Runner="executable"`). `ReAgent.Prereqs` gains nothing. |
| DN4 | **Reuse the `native-cli-stdio` kind with a per-server `layout`** | Kuna KD2 defines the kind for "pinned native binary + local wrapper, spawned on demand", which is exactly this. Its install function is Kuna-specific (zip + specs tarball); a `layout` field (`kuna-release`, `nuget-tool`) selects the expansion step and keeps the dispatcher generic. Whichever slice lands first adds the kind. |
| DN5 | **Index with `dnfile` + `dncil` in the wrapper, into SQLite in the case folder** | Both are pure Python: `dnfile` (MIT, 0.18.0) parses metadata tables, heaps and resources; `dncil` (Apache-2.0, 1.0.2, derived from dnlib's CIL reader) decodes method bodies. No C# build on the VM. A second IL reader, independent of ILSpy's, is also the verifier's oracle (W4). |
| DN6 | **Query the index through read-only SQL, like `pdbsql`/`ghidrasql`** | Two tools (`dotnet_help`, `dotnet_query`) instead of one tool per question. Agents already use this shape. The database is opened `mode=ro` with `PRAGMA query_only=ON`. |
| DN7 | **Static only: nothing loads the sample into a CLR** | `ilspycmd` reads metadata through `System.Reflection.Metadata`; `dnfile` parses bytes. No tool calls `Assembly.Load*`, reflection or a deobfuscator. |
| DN8 | **Tools join `static-analyst` (all) and `verifier` (read); no new agent** | Same split as Kuna KD6. `dynamic-analyst` keeps `dotnet-debugging` over `mcp-windbg`. |
| DN9 | **Detection is our own `dotnet_triage`, independent of Kuna** | Kuna is not implemented. When it lands, its W1 `.NET` route points at this slice's W1, and a test asserts the two detections agree on the fixture (§10). |
| DN10 | **Workflows live in the operating contract and agent templates, not a skill** | No upstream skill fits these tools; adding a repo-authored skill source type is its own decision (§11 gap 5). |
| DN11 | **Every path argument is checked against configured roots** | Same as Kuna KD9: `binary`, `case_dir` and `index_db` arrive from model output driven by binary content. |
| DN12 | **Binary-derived names are escaped before they reach the model** | Obfuscators emit names with control, bidi-override and zero-width characters, and names can carry arbitrary text. The wrapper renders non-printable and bidi code points as `\uXXXX` (§6.3). The trust boundary still applies to everything else. |

---

## 3. The measurement that grounds this

Measured 2026-11-10 on the development host **without executing the binary** (running a
downloaded executable was not permitted in that session). Everything that needs execution is
task 1 of §12.

### 3.1 The package

| Item | Value |
|---|---|
| Package | `ilspycmd.win-x64` `11.2.0.10050` (NuGet, published 2026-10-27, MIT) |
| URL | `https://api.nuget.org/v3-flatcontainer/ilspycmd.win-x64/11.2.0.10050/ilspycmd.win-x64.11.2.0.10050.nupkg` |
| `.nupkg` size / SHA-256 | 9,134,969 bytes, `b67478eb22fedff149c37e7dd4512d716c5e1dbe7425a591ae8cf8eb773da158` |
| Entry | `tools/any/win-x64/ilspycmd.exe` |
| Entry size / SHA-256 | 21,473,280 bytes, `a3596974949cac05cab79fe42ad4fc7a2fe1b40a996e7656295a922f1440b3f4` |
| Source commit | `icsharpcode/ILSpy` `c86190ef4e24f3137c13a9275316042842d2fada` (release `v11.2`) |
| Other entries | `DotnetToolSettings.xml` (`Runner="executable"`), `ICSharpCode.Decompiler.xml` (docs) |

The pointer package `ilspycmd` `11.2.0.10050` (23 KB, no binaries) and the framework-dependent
`ilspycmd.any` are not used. The `.nupkg` carries a NuGet signature (`.signature.p7s`); this
slice relies on the SHA-256 pin, as every other component does.

### 3.2 The CLI surface (from the packaged README)

The options this slice uses:

| Option | Use |
|---|---|
| `-p -o <dir> --nested-directories` | Whole-assembly export, one `.cs` per type, namespace folders |
| `-t <type>` | Decompile one type to stdout |
| `-m <doc-id-or-token>` | Decompile one member, by XML doc id or metadata token (`0x06000005`) |
| `-il` | IL instead of C# (with `-t`/`-m`) |
| `--list-resources`, `--resource <name> -o <dir>` | Enumerate and extract embedded resources (entries in `.resources` containers listed as `<container>/<entry>`) |
| `-d -o <dir>`, `--bundle-entry <name>` | Dump a single-file bundle's assemblies; select one entry |
| `--dump-table <table> --json` | Metadata table rows as JSON (triage cross-check) |
| `--ignore-decompilation-errors` | Exit 0 on partial failure; failures still listed on stderr |
| `-r <dir>` | Reference-assembly search path |
| `--disable-updatecheck` | Always passed: the lab has no outbound network |

The README's embedded help text prints `ilspycmd: 11.0.0.9283`, a stale capture; the actual
`--version` output of 11.2 is measured in task 1 and the startup check (§6.5) matches it.

### 3.3 Python packages

`dnfile` 0.18.0 (2026-01-31, MIT, depends on `pefile`), `dncil` 1.0.2 (2022-12-12,
Apache-2.0), `mcp` 2.3.0 — all current on 2026-11-10. `dncil` is old but stable: CIL's encoding
has not changed, and capa's .NET feature extractor uses the same pair.

### 3.4 Open measurements (task 1)

1. `ilspycmd --version` output format.
2. `-p --nested-directories` layout: file naming for nested, generic and obfuscated type names;
   behaviour on paths past 260 characters; whether a type's file can be derived from its full
   name (feeds `types.source_path`).
3. Wall-clock and peak memory of `-p` on the test binary, one typical managed sample, and one
   assembly of 10 MB or more.
4. Exit codes and stderr format on partial decompilation failure, with and without
   `--ignore-decompilation-errors`.
5. Output when given a single-file bundle without `--bundle-entry`, and the `-d` layout.
6. Exit code and message when given a native PE and a NativeAOT image.
7. That `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\InstallUtil.exe` is managed on the VM
   (it is the proposed test binary, §5.1).

---

## 4. Architecture

```
re-agent.config.json ──► Install-REAgent.ps1
                           │ phase: servers  (kind native-cli-stdio, layout nuget-tool)
                           │   Get-VerifiedRelease (nuget-package) ─► C:\re\mcp\downloads\
                           │   Expand-NugetTool (entry + hash)     ─► C:\re\ilspycmd\11.2.0.10050\ilspycmd.exe
                           │   Install wrapper (uv venv)           ─► C:\re\mcp\venvs\dotnet-static\
                           │   Test-DotnetExport (self-test)       ─► C:\re\scratch\dotnet-selftest\
                           │ phase: generate ─► .mcp.json / .codex/config.toml
                           │ phase: agents   ─► static-analyst, verifier (+ dotnet-static grants)
                           ▼
Claude Code / Codex ──stdio──► python -m dotnet_mcp --ilspycmd … --allow-root … --cases-root …
                                  │ subprocess per call (timeout, output cap)  │ in-process
                                  ▼                                            ▼
                               ilspycmd.exe                               dnfile + dncil
                                  │ export job (detached)                      │ index job
                                  ▼                                            ▼
                     C:\re\agent\cases\<slug>-<hash>\dotnet\<file name>\
                        src\…\*.cs   <stem>.csproj   index.db   job.json   job.log
                        resources\   bundle\
                                  ▲
               agents: Read / Grep / Glob over src\, dotnet_query over index.db
```

The wrapper holds no state between calls beyond what is on disk in the case folder.

---

## 5. Installer

### 5.1 Config entry

```jsonc
{
  "name": "dotnet-static",
  "enabled": true,
  "kind": "native-cli-stdio",
  "layout": "nuget-tool",
  "source": {
    "type": "nuget-package",
    "package": "ilspycmd.win-x64",
    "pin": "11.2.0.10050",
    "sha256": {
      "ilspycmd.win-x64.11.2.0.10050.nupkg":
        "b67478eb22fedff149c37e7dd4512d716c5e1dbe7425a591ae8cf8eb773da158"
    },
    "entry": "tools/any/win-x64/ilspycmd.exe",
    "entrySha256": "a3596974949cac05cab79fe42ad4fc7a2fe1b40a996e7656295a922f1440b3f4"
  },
  "wrapper": { "path": "tools/dotnet-mcp", "lock": "tools/dotnet-mcp/requirements.lock" },
  "transport": "stdio",
  "bind": "127.0.0.1",
  "port": 0,
  "auth": "none",
  "authExemptReason": "stdio child of the client; no listening socket",
  "allowRoots": ["C:\\re\\samples", "C:\\re\\agent\\cases"],
  "allowFiles": ["C:\\Windows\\Microsoft.NET\\Framework64\\v4.0.30319\\InstallUtil.exe"],
  "callTimeoutSeconds": 120,
  "exportTimeoutSeconds": 1800,
  "maxResponseBytes": 48000,
  "requiresHostApp": false,
  "verifyTier": "unattended",
  "verify": {
    "tool": "dotnet_triage",
    "args": { "binary": "C:\\Windows\\Microsoft.NET\\Framework64\\v4.0.30319\\InstallUtil.exe" },
    "expect": "\"classification\":\\s*\"managed\""
  }
}
```

The test binary is in-box on Windows 10/11 (.NET Framework 4.8), so verification needs no
fixture on the VM; §3.4 item 7 confirms it. Config validation (`ReAgent.Config`) rejects a
`nuget-tool` entry whose `source.type` is not `nuget-package`, whose single `sha256` key is not
`<package>.<pin>.nupkg`, or whose `entry` or `entrySha256` is missing, plus Kuna's rules for
`allowRoots`.

### 5.2 `Get-VerifiedRelease`: the `nuget-package` source type

Today the function builds a GitHub release URL unconditionally. It gains a branch on
`source.type`: `github-release` (unchanged) and `nuget-package`, which downloads
`https://api.nuget.org/v3-flatcontainer/<lower(package)>/<lower(pin)>/<lower(package)>.<lower(pin)>.nupkg`.
Hashing, `PIN-ME` handling and fail-closed ordering are shared. If Kuna's N-asset change has
landed, this composes with it; if not, the one-asset rule already fits. Existing callers are
the regression check.

### 5.3 `layout: nuget-tool` installation

1. `Get-VerifiedRelease` → verified `.nupkg`.
2. **Extract `entry` only** (`System.IO.Compression.ZipFile`, one entry, no other files) to
   `C:\re\ilspycmd\11.2.0.10050.partial\ilspycmd.exe`, hash it against `entrySha256`, then rename
   the directory into place. A mismatch deletes the partial directory and throws. If the final
   directory exists and its `ilspycmd.exe` hash matches, skip.
3. **Wrapper venv** at `Get-ServerVenvPath -Name dotnet-static`, exactly as Kuna §5.3 step 3
   (hash-locked, non-editable, skipped on matching version and lock hash).
4. **Self-test** (§9.2).
5. Return `New-ServerResult` with `Status installed`, `Version 11.2.0.10050`, and `Command`:

```text
C:\re\mcp\venvs\dotnet-static\Scripts\python.exe -m dotnet_mcp
  --ilspycmd C:\re\ilspycmd\11.2.0.10050\ilspycmd.exe
  --expect-sha256 a3596974949cac05cab79fe42ad4fc7a2fe1b40a996e7656295a922f1440b3f4
  --allow-root C:\re\samples --allow-root C:\re\agent\cases
  --allow-file C:\Windows\Microsoft.NET\Framework64\v4.0.30319\InstallUtil.exe
  --cases-root C:\re\agent\cases
  --timeout 120 --export-timeout 1800 --max-bytes 48000
```

Old version directories are not deleted; the manifest records which one is live.

### 5.4 Manifest

The `dotnet-static` record carries: `pin`, the `.nupkg` and entry hashes, the install path,
`ilspycmd --version` output, the wrapper version, the lock-file hash, and the self-test result
(seconds, `.cs` file count, `methods`/`calls`/`strings` row counts).

---

## 6. The MCP server (`tools/dotnet-mcp/`)

### 6.1 Package

Python 3.13, `uv`, `uv_build`. Runtime dependencies `mcp==2.3.0`, `dnfile==0.18.0`,
`dncil==1.0.2` (and `pefile` transitively), locked with hashes. Layout:
`src/dotnet_mcp/{__main__.py, server.py, runner.py, paths.py, shape.py, triage.py, index.py,
export.py}` and `tests/` mirroring it. `runner.py` is the only module that spawns processes.
`paths.py` starts as a copy of `kuna_mcp/paths.py`; it is extracted to a shared package only
when a third wrapper needs it.

### 6.2 Tools

Tokens in and out are hex strings (`0x06000123`), per the operating contract. `binary` is an
absolute path. `target` is a full type name (`Ns.Outer+Inner`), an XML doc id (`M:Ns.T.M(…)`)
or a token.

| Tool | Level | Backed by | Arguments | Returns |
|---|---|---|---|---|
| `dotnet_triage` | read | `dnfile` | `binary` | §6.4 record |
| `dotnet_decompile` | read | `ilspycmd -t` / `-m` [`-il`] | `binary`, `target`, `il=false`, `bundle_entry?` | Source text, `diagnostics[]` |
| `dotnet_disassemble` | read | `dncil` | `binary`, `method` (token) | Header, instructions with offsets and resolved operands, exception clauses |
| `dotnet_resources` | read | `ilspycmd --list-resources` + `dnfile` | `binary` | Name, kind, size, Shannon entropy |
| `dotnet_help` | read | — | — | Index schema, the views, example queries (§7) |
| `dotnet_query` | read | SQLite, read-only | `index_db`, `sql`, `limit=200` | Rows, `truncated` |
| `dotnet_export` | write | `ilspycmd -p` then `index.py` | `binary`, `case_dir`, `overwrite=false`, `bundle_entry?` | `export_dir`, `state`, paths |
| `dotnet_resource_extract` | write | `ilspycmd --resource` | `binary`, `case_dir`, `name` | Path under `export_dir\resources\`, SHA-256 |
| `dotnet_bundle_extract` | write | `ilspycmd -d` | `binary`, `case_dir` | Paths under `export_dir\bundle\`, each with SHA-256 and `dotnet_triage` classification |

`dotnet_decompile` refuses a whole-assembly request (no `target`) and points at
`dotnet_export`. `dotnet_query` rejects any statement that is not a single `SELECT` or `WITH …
SELECT` before execution, in addition to the read-only connection.

### 6.3 Shaping and caps (`shape.py`)

- Compact JSON; truncation at a record (or, for source text, line) boundary, with `truncated:
  true` and a `hint` naming the narrower call or the export.
- **Name escaping (DN12):** in every string field derived from metadata, code points in Unicode
  categories `Cc`, `Cf` (which includes bidi overrides and zero-width characters) and `Co`, and
  unpaired surrogates, are rendered `\uXXXX`. Applied to tool output only; the on-disk export is
  `ilspycmd`'s, and the operating contract tells agents it is binary-derived.
- `ilspycmd` stderr is returned as `diagnostics[]`, capped at 40 lines.

### 6.4 `dotnet_triage`

| Field | Source |
|---|---|
| `classification` | `managed` (CLR header, `ILONLY`), `mixed` (CLR header, not `ILONLY`), `bundle` (no CLR header; single-file bundle marker — exact test fixed by §3.4 item 5), `native-aot-suspected` (no CLR header; `.managed` section or NativeAOT runtime export names), `not-dotnet` |
| `clr` | Runtime version, flags (`ILONLY`, `32BITREQUIRED`, `32BITPREFERRED`, `STRONGNAMESIGNED`), entry point token, metadata version string |
| `assembly` | Name, version, culture, public key token, MVID, `TargetFrameworkAttribute` value |
| `counts` | TypeDefs, MethodDefs, P/Invokes (ImplMap rows), ManifestResources, AssemblyRefs |
| `references[]` | AssemblyRef name + version |
| `module_initializer` | Whether `<Module>` has a `.cctor`, and its IL size — code there runs before `Main` |
| `obfuscation[]` | Signals, each with its evidence: known marker attributes (`ConfusedByAttribute`, `SmartAssembly.Attributes.*`, `DotfuscatorAttribute`, …), share of type/method names that are non-printable or non-identifier, invalid or overlapping method bodies (`dncil` failures), high-entropy resources, a large `<Module>..cctor` |
| `warnings[]` | `dnfile` parse warnings; malformed tables or heaps |

Signals are evidence, not a verdict: the field never names an obfuscator without the attribute
or byte pattern that identifies it.

### 6.5 Running `ilspycmd` (`runner.py`)

As Kuna §6.5: argument lists only, never a shell; per-call temp `cwd`; `--timeout` kills the
process tree (`taskkill /T /F`) and returns the remedy; non-zero exit relays stderr unchanged.
`--disable-updatecheck` is always added. Startup check: the configured `ilspycmd.exe` must hash
to `--expect-sha256`, otherwise the server exits non-zero naming both hashes — a pin edit
without a re-install fails loudly.

### 6.6 Export and index (`export.py`, `index.py`)

`export_dir = <case_dir>\dotnet\<binary file name>\` (with `bundle_entry`, a subdirectory per
entry). One detached job (`DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP`) runs two steps and
records state in `job.json`:

1. `python -m dotnet_mcp.index <binary> <export_dir>\index.db` — written to `index.db.partial`
   and renamed on success, so a reader never sees a half-built database.
2. `ilspycmd -p --nested-directories --ignore-decompilation-errors --disable-updatecheck -o
   <export_dir>\src <binary>` (nested directories are dropped if §3.4 item 2 shows long-path
   failures).

| State on disk | `dotnet_export` returns |
|---|---|
| No `export_dir` | Spawns the job; `started` |
| `job.json` `running`, PID alive | `running`, current step |
| `job.json` `running`, PID gone | `failed`, log tail |
| `job.json` `complete` | `complete`, `.cs` count, per-table row counts, failure count from stderr — unless `overwrite=true` |

The index runs first because it is a single parsing pass while `-p` decompiles every method:
`dotnet_query` works as soon as step 1 finishes, while the `.cs` tree is still being written,
and `dotnet_decompile` works throughout. `exportTimeoutSeconds` bounds the whole job.

---

## 7. The index (`index.db`)

SQLite, one database per exported assembly. Tokens stored as hex text. Built in one pass over
the metadata tables and every method body.

| Table | Columns |
|---|---|
| `assembly` | `name`, `version`, `mvid`, `sha256`, `clr_flags`, `metadata_version`, `entry_token` |
| `assembly_refs` | `name`, `version`, `public_key_token` |
| `types` | `token`, `namespace`, `name`, `full_name`, `extends`, `flags`, `source_path` |
| `methods` | `token`, `type_token`, `name`, `full_name`, `signature`, `rva`, `il_size`, `flags`, `is_pinvoke`, `source_path` |
| `fields` | `token`, `type_token`, `name`, `signature`, `flags`, `has_rva_data` |
| `calls` | `caller_token`, `il_offset`, `opcode` (`call`/`callvirt`/`newobj`/`ldftn`/`ldvirtftn`), `callee_token`, `callee_full_name`, `callee_assembly` |
| `strings` | `method_token`, `il_offset`, `value` (from `ldstr`) |
| `field_refs` | `method_token`, `il_offset`, `opcode`, `field_token`, `field_full_name` |
| `pinvokes` | `method_token`, `dll`, `entry_point`, `flags` |
| `resources` | `name`, `kind`, `size`, `entropy` |
| `custom_attributes` | `parent_token`, `attribute_full_name` |
| `body_errors` | `method_token`, `error` — bodies `dncil` could not decode |

Views carry the common questions:

- `callers(callee_full_name, caller_full_name, il_offset)` — `calls` joined to `methods`.
- `reflection_sites` — calls to `Assembly.Load*`, `AppDomain.Load`, `Type.GetType`,
  `Type.InvokeMember`, `MethodBase.Invoke`, `Activator.CreateInstance`,
  `Delegate.CreateDelegate`, `Marshal.GetDelegateForFunctionPointer`, `DynamicMethod..ctor`,
  `ILGenerator.Emit`.
- `crypto_sites`, `network_sites`, `process_sites` — calls into `System.Security.Cryptography`,
  `System.Net*`, `System.Diagnostics.Process` and `System.Management`.

The view lists are curated and versioned with the wrapper; `dotnet_help` prints them, so agents
know what each one does and does not cover. `source_path` is filled when §3.4 item 2 shows the
type-to-file mapping is deterministic; otherwise it is null and agents `Grep` for the type
declaration.

`dotnet_help` example queries: callers of a method; every string a method loads; methods
reachable from the entry point or module initializer (recursive CTE over `calls`); every
P/Invoke grouped by DLL; methods with `body_errors`.

---

## 8. Agents and workflows

### 8.1 Grants

| Agent | Adds |
|---|---|
| `static-analyst` (`write`) | `dotnet-static` → all 9 tools |
| `verifier` (`read`) | `dotnet-static` → the 6 `read` tools |
| `dynamic-analyst` | nothing (keeps `dotnet-debugging` via `mcp-windbg`) |

Tool catalog classification: `write` = `dotnet_export`, `dotnet_resource_extract`,
`dotnet_bundle_extract`; `destructive` = none. All three write only under `cases\`.
`-UpdateToolCatalog` captures `tools[]` unattended.

### 8.2 Operating-contract changes

`## Tool availability` gains: `dotnet-static` needs nothing open; it is the only static path for
managed code; its export and index are binary-derived data under the trust boundary; names in
tool output are escaped, names in the exported `.cs` files are not.

`## Workflow` gains one line: run `dotnet_triage` on every PE before choosing a decompiler.

### 8.3 Workflows

**W1 — Triage (main session, at case creation).** `dotnet_triage`, then by `classification`:

| Classification | Next |
|---|---|
| `not-dotnet` | Native workflow (Ghidra; Kuna W1 when it lands) |
| `managed` | W2 |
| `mixed` | W2 for the managed part **and** the native workflow for native methods; both noted in `report.md` |
| `bundle` | `dotnet_bundle_extract`; `dotnet_triage` each extracted file; W2 for the application's own assemblies, skipping framework assemblies signed with Microsoft's public key tokens unless the question needs them |
| `native-aot-suspected` | Native workflow; record in `report.md` that no IL exists |

A non-empty `obfuscation[]` is recorded in `report.md` with its evidence. W2 continues, but
names are treated as meaningless and string literals may be encrypted; the finding says so.
Deobfuscation is an operator decision outside this slice (§11 gap 1).

**W2 — Export and navigate (static-analyst).** `dotnet_export`; while it runs, use
`dotnet_decompile` on the entry point and on `<Module>..cctor` if `module_initializer` is set.
When complete: `Grep` `src\` for API names, string literals and type names; `dotnet_query` for
anything relational (callers, string-use sites, `reflection_sites`, P/Invokes); `Read` the
files that matter. Check `body_errors` before drawing conclusions about a method. Resources
with high entropy or a payload-like name go to `dotnet_resource_extract`, and the extracted
file is triaged as a new sample (a nested assembly goes back to W1). Summarise; never paste
large regions into findings.

**W3 — IL when C# is in doubt (static-analyst).** When decompiled C# conflicts with observed
behaviour, looks impossible, or carries an `ilspycmd` error comment: `dotnet_decompile` with
`il=true` and `dotnet_disassemble` for the same token. Settle the claim on IL.

**W4 — Verification (verifier).** For each behavioural claim, find the supporting site in the
index (`dotnet_query`: the call, string load or field reference at a specific `il_offset`) and
confirm it in IL from **both** readers — `dotnet_decompile il=true` (ILSpy's metadata reader)
and `dotnet_disassemble` (`dncil`, a separate implementation). Agreement is supporting evidence;
disagreement means one parser is wrong about a malformed body and the claim is unverified until
resolved. The `ai_` exclusion rule applies first. In an obfuscated assembly, a claim resting
only on a type or method name is unverified.

**W5 — Hand-off to dynamic analysis (main session).** When the answer needs runtime values
(decrypted strings, a resource decoded at run time, a reflectively loaded stage), route to
`dynamic-analyst` with the method tokens and IL offsets from W2. `dotnet-debugging` sets
breakpoints and inspects through SOS. Whether running the sample is allowed is the operator's
call, as for any dynamic work.

---

## 9. Verification

### 9.1 Tier 1 (unattended, every `-VerifyOnly`)

`tools/mcp_probe.py` over stdio calls `dotnet_triage` on `InstallUtil.exe` and matches
`"classification":\s*"managed"`. Replays from the manifest with no prior run.

### 9.2 Install-time self-test

`Test-DotnetExport` runs the export job (§6.6) synchronously against `InstallUtil.exe` into
`C:\re\scratch\dotnet-selftest\` with a 300 s limit and asserts: exit 0, at least one `.cs`
file, `index.db` opens read-only, `methods`, `calls` and `strings` are non-empty, and
`body_errors` is empty. Cached in the manifest per pin and wrapper version.

---

## 10. Testing

**Pester** (`tests/`):
- `Get-VerifiedRelease`: `nuget-package` builds the lower-cased flat-container URL; mismatch
  throws; `PIN-ME` throws with the computed hash; `github-release` callers unchanged.
- `nuget-tool` install: entry hash mismatch → partial directory removed, nothing renamed; second
  run with matching hashes performs no download, extract, venv install or self-test.
- Config validation: `layout` and `source.type` mismatch, bad `sha256` key, missing `entry` or
  `entrySha256` → rejected.
- Generation: `.mcp.json` and Codex `config.toml` render the exact `command`/`args`.
- Gate: verifier granted `dotnet_export` → **A3**; an unclassified new tool → **A4**.

**pytest** (`tools/dotnet-mcp/tests/`), mocking only the `ilspycmd` process boundary:
- **Fixture:** a small C# program checked in as `tests/fixtures/Sample.cs` together with the
  `Sample.exe` built from it once by the in-box .NET Framework `csc.exe`, with its SHA-256
  recorded. It exercises a static constructor, `ldstr`, a P/Invoke, an embedded resource, a
  nested type, a generic type, and an `Assembly.Load` call. The in-box compiler (C# 5) cannot
  emit a `<Module>..cctor`, so `module_initializer` is covered by the task-1 sample, not a
  fixture. A second fixture, `Obfuscated.exe`, is the same assembly with some type names
  overwritten in place in the `#Strings` heap by same-length UTF-8 sequences carrying bidi and
  zero-width code points, produced by a checked-in patch script.
- Triage: each classification on a constructed PE (`not-dotnet` on `winver.exe`'s header
  bytes; `mixed` with `ILONLY` cleared); obfuscation signals report their evidence.
- Index: on `Sample.exe`, the P/Invoke row, the `ldstr` row at its offset, the `Assembly.Load`
  row in `reflection_sites`, the `callers` view, and a recursive reachability CTE all return the
  expected rows. A truncated method body lands in `body_errors` and indexing continues.
- `dotnet_query`: `INSERT`, `ATTACH`, `PRAGMA`, multiple statements → rejected before execution;
  read-only connection enforced independently.
- Shaping: escaped names on `Obfuscated.exe`; truncation on record and line boundaries.
- Paths, runner and export state machine: as Kuna §10 (traversal, junction, UNC, `case_dir`
  outside `cases-root`; timeout kill; stderr relay; `running`/dead-PID/`complete`).
- **Integration** (marked, skipped unless `ILSPYCMD_BIN` is set): the real `ilspycmd.exe`
  against `Sample.exe` — one triage, one decompile by token, one IL, one export plus index.
- **Kuna agreement** (marked, skipped unless both servers are installed): `kuna_triage`
  `runtime[]` names .NET exactly when `dotnet_triage` classifies `managed` or `mixed`.

---

## 11. Known gaps and deliberate divergences

| # | Gap | Disposition |
|---|---|---|
| 1 | **No deobfuscation.** ConfuserEx, .NET Reactor and similar leave names meaningless and strings encrypted. | Detected and reported (§6.4). A deobfuscation slice must decide on isolation first, because the effective tools execute the sample's decrypters. Candidates: `de4dot-cex`, `NETReactorSlayer`, the cyber.wtf combined `de4dot` fork. |
| 2 | **No live dnSpy-style debugging.** | `dotnet-debugging` over SOS covers managed debugging for `dynamic-analyst`; dnSpyEx remains an operator GUI tool. |
| 3 | **Single-file bundle detection is unmeasured.** | §3.4 item 5 decides whether triage uses `ilspycmd`'s package detection or a header-marker test. |
| 4 | **Exported `.cs` files carry raw names.** Only tool output is escaped (DN12). | The trust-boundary contract covers it; rewriting the export would make `Grep` hits diverge from the index. |
| 5 | **No skill.** Workflows live in templates (DN10). | Adding a repo-authored skill source type is a skills-pipeline change and its own decision. |
| 6 | **Kuna is not implemented.** Its W1 currently routes .NET to "`dotnet-*` skill", which today means only the debugging skill. | When Kuna is implemented, its W1 route points at this slice's W1 instead; the agreement test (§10) holds them together. |
| 7 | **Pin drift.** ILSpy releases roughly monthly (11.0 → 11.1 → 11.2 in Aug–Oct 2026). | Upgrade is a config edit of `pin`, both hashes, a tool-catalog refresh and a re-run; the startup hash check catches a half-done upgrade. |
| 8 | **The indexer's view lists are curated.** An API missing from `reflection_sites` is a false negative. | `dotnet_help` prints the lists; agents fall back to `calls` and `Grep`. |

---

## 12. Implementation order

1. **Measure on the VM** (operator runs; agents cannot execute it). Extract `ilspycmd.exe` from
   the pinned package, verify its hash, and answer every item in §3.4 against `InstallUtil.exe`
   and one real managed sample. Record the results here as an addendum and settle the open
   choices (nested directories, `source_path`, bundle detection).
2. `Get-VerifiedRelease` `nuget-package` source type and its regression tests.
3. `tools/dotnet-mcp`: fixtures, then triage, index, query, runner, export — tests first.
4. `native-cli-stdio` kind with `layout` dispatch (or the `nuget-tool` layout added to it, if
   Kuna has landed), extraction, venv, self-test, manifest.
5. Generation (`.mcp.json`, Codex), tool-catalog capture and classification.
6. Agent grants, template and operating-contract lines; gate run.
7. Elevated end-to-end run on the VM; `-VerifyOnly`; Codex `/mcp` listing.

---

## 13. References

- ILSpy — `github.com/icsharpcode/ILSpy` (MIT), release `v11.2` (2026-10-27);
  `ICSharpCode.ILSpyCmd/README.md`
- NuGet `ilspycmd.win-x64` `11.2.0.10050`
- `dnfile` — `github.com/malwarefrank/dnfile` (MIT), PyPI 0.18.0
- `dncil` — `github.com/mandiant/dncil` (Apache-2.0), PyPI 1.0.2
- MCP Python SDK — PyPI `mcp` 2.3.0
- Considered and rejected (§1.2): `bivex/ILSpy-Mcp`, `notgate/dnSpy-MCP`,
  `malwarecakefactory/dnspy-mcp-extension`, `HullaBrian/dnspyex-mcp`, `Ign1s-Reiga/dnspy-mcp`,
  `xrkk/dnSpy.Extension.MCP`, `@iffrce/mcp-dotnetdc`
- Deobfuscation background: cyber.wtf, ".NET Deobfuscation" (2025-04-07); `TheProxyRE/de4dot-cex`;
  `SychicBoy/NETReactorSlayer`
- This repo: topology §4–§8, SQL layer design, Kuna spec §5–§6 and §8.3, `docs/GAP_ANALYSIS.md`
  (`dotnet-artisan`, Arkana, rikune entries)
