"""The only module that spawns processes (Kuna spec §6.5)."""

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
    """One completed Kuna invocation."""

    stdout: str
    stderr: str
    code: int


def child_env(cfg: KunaConfig) -> dict[str, str]:
    """Return the environment every Kuna child receives."""
    env = dict(os.environ)
    env["KUNA_SPECS"] = str(cfg.specs)
    return env


def kill_tree(pid: int) -> None:
    """Kill a process and its children (Kuna's decomp_dbg workers included)."""
    if os.name == "nt":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(pid)], capture_output=True, check=False)
    else:
        os.kill(pid, 9)


def run_kuna(cfg: KunaConfig, args: list[str], timeout: int | None = None) -> Ran:
    """Run Kuna once and return its output.

    Args:
        cfg: How to invoke Kuna.
        args: Arguments after the executable; never passed through a shell.
        timeout: Seconds before the process tree is killed; defaults to cfg.timeout.

    Returns:
        The captured stdout, stderr and exit code.

    Raises:
        KunaError: On timeout (with the remedy) or a non-zero exit (with Kuna's stderr).
    """
    limit = timeout or cfg.timeout
    with tempfile.TemporaryDirectory(prefix="kuna-call-") as cwd:
        proc = subprocess.Popen(
            [*cfg.command, *args],
            cwd=cwd,
            env=child_env(cfg),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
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
