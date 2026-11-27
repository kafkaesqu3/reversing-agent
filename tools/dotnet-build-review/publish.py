"""Build selected C# sources and publish a static review of one managed type."""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from storage import FRAMEWORK_REFERENCES, MAX_REPORT_BYTES, read_report, review_path

DECOMPILER = Path(r"C:\Tools\dnSpy\dnSpy.Console.exe")
DIAGNOSTIC_BYTES = 64 * 1024
TOOL_TIMEOUT_SECONDS = 60
CHUNK_BYTES = 1024 * 1024


def find_compiler() -> Path:
    frameworks = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "Microsoft.NET"
    for architecture in ("Framework64", "Framework"):
        compiler = frameworks / architecture / "v4.0.30319" / "csc.exe"
        if compiler.is_file():
            return compiler
    raise ValueError("The in-box .NET Framework C# compiler was not found.")


def file_sha256(path: Path) -> str:
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(CHUNK_BYTES), b""):
            digest.update(chunk)
        return digest.hexdigest()


def snapshot_sources(sources: list[Path], work: Path) -> list[dict[str, str]]:
    if not 1 <= len(sources) <= 128:
        raise ValueError("Supply between 1 and 128 C# source files.")

    records = []
    arguments = []
    for index, source in enumerate(sources):
        name = source.name
        if (
            source.suffix.lower() != ".cs"
            or not source.is_file()
            or len(name) > 512
            or not name.isprintable()
            or any(c in name for c in '\\/:"*?')
        ):
            raise ValueError(f"Supply a regular .cs source file: {source}")

        relative = Path("sources") / str(index) / name
        snapshot = work / relative
        snapshot.parent.mkdir(parents=True)
        digest = hashlib.sha256()
        with source.open("rb") as original, snapshot.open("wb") as staged:
            for chunk in iter(lambda: original.read(CHUNK_BYTES), b""):
                staged.write(chunk)
                digest.update(chunk)
        records.append({"name": name, "sha256": digest.hexdigest()})
        arguments.append(f'"{relative}"')

    # A UTF-8 BOM tells csc how to read filenames in the response file.
    (work / "sources.rsp").write_text("\n".join(arguments) + "\n", encoding="utf-8-sig")
    return records


def read_tool_stream(stream, limit: int) -> bytes:
    data = stream.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"output exceeds {limit} bytes")
    return data


def run_tool(
    command: list, work: Path, stdout_limit: int
) -> subprocess.CompletedProcess:
    with (
        subprocess.Popen(
            command,
            cwd=work,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as process,
        ThreadPoolExecutor(max_workers=2) as workers,
    ):
        deadline = time.monotonic() + TOOL_TIMEOUT_SECONDS
        outputs = {
            workers.submit(read_tool_stream, process.stdout, stdout_limit): "stdout",
            workers.submit(
                read_tool_stream, process.stderr, DIAGNOSTIC_BYTES
            ): "stderr",
        }
        try:
            captured = {
                outputs[future]: future.result()
                for future in as_completed(
                    outputs,
                    timeout=TOOL_TIMEOUT_SECONDS,
                )
            }
            return_code = process.wait(timeout=max(0, deadline - time.monotonic()))
        except (TimeoutError, subprocess.TimeoutExpired) as error:
            raise ValueError(f"{Path(command[0]).name} timed out.") from error
        except ValueError as error:
            raise ValueError(f"{Path(command[0]).name} {error}.") from error
        finally:
            if process.poll() is None:
                process.kill()
    return subprocess.CompletedProcess(command, return_code, **captured)


def diagnostics(result: subprocess.CompletedProcess) -> str:
    output = (result.stdout + b"\n" + result.stderr).decode("utf-8", errors="replace")
    return output.strip()[-1500:] or f"exit status {result.returncode}"


def compile_sources(compiler: Path, work: Path, references: list[Path]) -> Path:
    output = work / "review.dll"
    result = run_tool(
        [
            compiler,
            "/nologo",
            "/noconfig",
            "/target:library",
            "/optimize+",
            "/utf8output",
            "/codepage:65001",
            f"/out:{output.name}",
            *(f"/reference:{reference}" for reference in references),
            "@sources.rsp",
        ],
        work,
        stdout_limit=DIAGNOSTIC_BYTES,
    )
    if result.returncode or not output.is_file():
        raise ValueError(f"C# compilation failed. {diagnostics(result)}")
    return output


def render_view(work: Path, target_type: str, language: str) -> str:
    result = run_tool(
        [
            DECOMPILER,
            "--no-color",
            "--no-gac",
            "--no-xml-doc",
            "-l",
            language,
            "-t",
            target_type,
            "review.dll",
        ],
        work,
        stdout_limit=MAX_REPORT_BYTES,
    )
    text = result.stdout.decode("utf-8-sig")
    if (
        result.returncode
        or result.stderr.strip()
        or not text.strip()
        or text.startswith("dnSpy.Console.exe [options]")
        or re.search(r"(?im)^\s*error:", text)
    ):
        raise ValueError(
            f"dnSpy could not render {target_type} in {language}. {diagnostics(result)}"
        )
    return text


def write_report(path: Path, report: dict) -> None:
    data = (json.dumps(report, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if len(data) > MAX_REPORT_BYTES:
        raise ValueError("The completed build report exceeds the size limit.")

    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(
            dir=path.parent, suffix=".tmp", delete=False
        ) as stream:
            temporary = Path(stream.name)
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        for retries_remaining in range(5, -1, -1):
            try:
                os.replace(temporary, path)
                break
            except OSError as error:
                # Windows reports a reader's open handle as access denied or a sharing violation.
                if not retries_remaining or getattr(error, "winerror", None) not in (
                    5,
                    32,
                ):
                    raise
                time.sleep(0.05)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def publish(store: Path, review: str, target_type: str, sources: list[Path]) -> None:
    path = review_path(store, review)
    if (
        not target_type
        or not target_type.isprintable()
        or len(target_type) > 512
        or target_type != target_type.strip()
        or target_type.startswith(("-", "/"))
    ):
        raise ValueError("Supply a qualified .NET type name.")

    compiler = find_compiler()
    references = [compiler.parent / name for name in FRAMEWORK_REFERENCES]
    with tempfile.TemporaryDirectory(prefix="dotnet-build-review-") as directory:
        work = Path(directory)
        provenance = {
            "schema_version": 1,
            "review": review,
            "target_type": target_type,
            "compiler_sha256": file_sha256(compiler),
            "decompiler_sha256": file_sha256(DECOMPILER),
            "publisher_sha256": file_sha256(Path(__file__)),
            "framework_references": [
                {"name": reference.name, "sha256": file_sha256(reference)}
                for reference in references
            ],
            "sources": snapshot_sources(sources, work),
        }
        try:
            previous, _ = read_report(store, review)
        except (FileNotFoundError, ValueError):
            previous = None
        if previous is not None and all(
            previous.get(key) == value for key, value in provenance.items()
        ):
            return

        assembly = compile_sources(compiler, work, references)
        report = {
            **provenance,
            "assembly_sha256": file_sha256(assembly),
            "views": {
                "csharp": render_view(work, target_type, "C#"),
                "il": render_view(work, target_type, "IL"),
            },
        }
    write_report(path, report)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--store", required=True, type=Path)
    parser.add_argument("--review", required=True)
    parser.add_argument("--type", required=True, dest="target_type")
    parser.add_argument("--source", required=True, action="append", type=Path)
    args = parser.parse_args()

    try:
        publish(args.store, args.review, args.target_type, args.source)
    except (OSError, ValueError) as error:
        print(f"publish: {error}", file=sys.stderr)
        return 1
    print(f"Build review '{args.review}' is available.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
