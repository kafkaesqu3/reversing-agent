# Host privacy pre-flight design

Date: 2026-10-21

## Goal

A pre-flight script that configures a dedicated Windows reverse-engineering host so
nothing about the samples or the analysis is sent to Microsoft or synced to the cloud.

## Scope

- Host is a dedicated RE box/VM (Windows 11 Pro). No profiles; one default set.
- Defender is already disabled on this host. The script does not touch Defender at all.
- Windows Update is not touched.
- Local crash dumps must keep working. Crash *uploads* to Microsoft must not.
- No state tracking and no revert path (not requested).

## Components

| File | Role |
|---|---|
| `data/host-privacy-settings.json` | Declarative table: registry values, services, scheduled tasks |
| `src/ReAgent.HostPrivacy.psm1` | Reads the table, applies/audits each entry, returns result objects |
| `tools/Initialize-REHost.ps1` | Admin-only entry point. `-Audit` reports only; `-WhatIf` previews |
| `tests/ReAgent.HostPrivacy.Tests.ps1` | Pester tests; registry/service/task access sits behind thin wrappers that tests mock |

PowerShell 5.1-compatible syntax (per `PSScriptAnalyzerSettings.psd1`).

## Settings

| Group | Change |
|---|---|
| Error reporting | Policy `Windows Error Reporting\Disabled=1`, `DontSendAdditionalData=1`; stop and disable `WerSvc`; disable `QueueReporting` task |
| SmartScreen | Off for Explorer and system (`EnableSmartScreen=0`) |
| Telemetry | `AllowTelemetry=0`; stop and disable `DiagTrack`, `dmwappushservice`; disable Compatibility Appraiser, CEIP and Application Experience tasks |
| OneDrive | `DisableFileSyncNGSC=1` |
| AI and history | `DisableAIDataAnalysis=1` (Recall), Copilot off, activity history off, clipboard sync off, settings sync off |
| Search and ads | No web results in Start; advertising ID, tailored experiences, feedback prompts, online speech, inking personalization off |
| Network leakage | NCSI active probing off; Delivery Optimization `DODownloadMode=0`; LLMNR, NetBIOS over TCP/IP, mDNS off |

## Crash-dump handling

Requirement: local dumps work, nothing is uploaded.

1. Implementation first checks empirically: configure `LocalDumps`, crash a throwaway
   process with the settings above applied, confirm a dump is written.
2. If `Disabled=1` suppresses local dumps, drop `Disabled`/service-stop and instead keep
   `WerSvc` running with `LocalDumps` configured and block uploads by pointing
   `CorporateWERServer` at `127.0.0.1` plus `DefaultConsent=1`. Audit then asserts the
   upload path is neutralized rather than WER being off.
3. The audit output states which mode is active.

## Behavior

- Idempotent. Each entry yields `Applied`, `AlreadySet` or `Failed` (with the value
  expected, the value found, and the error).
- `-Audit` yields `Compliant` or `Drift` and writes nothing; exit code is non-zero on drift.
- `-WhatIf` uses `SupportsShouldProcess`.
- Fails fast with an actionable message when not elevated.
- On Windows Pro, `AllowTelemetry=0` is treated by Windows as level 1 (Required). The
  script sets it anyway and reports the effective level; the service and task
  disables are what actually stop collection.

## Testing

- Table schema validation (required fields, no duplicate keys).
- Idempotency: second run reports `AlreadySet` for everything.
- Failure reporting: a wrapper that throws produces `Failed` with context, and the run continues.
- `-Audit` makes no write calls.
- Not-elevated run exits early with a clear message.
- Manual verification on the host: the crash-dump check above and an `-Audit` pass.
