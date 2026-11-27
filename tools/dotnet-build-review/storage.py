"""On-disk contract shared by the manual publisher and the read-only MCP server."""

import hashlib
import json
import re
import stat
from pathlib import Path

MAX_REPORT_BYTES = 4 * 1024 * 1024
LANGUAGES = ("csharp", "il")
FRAMEWORK_REFERENCES = ("System.dll", "System.Core.dll")
_NAME = re.compile(r"[a-z][a-z0-9-]{0,47}")
_DEVICE = re.compile(r"(?:aux|con|nul|prn|com[1-9]|lpt[1-9])")
_HASH = re.compile(r"[0-9a-f]{64}")


def review_path(store: Path, review: str) -> Path:
    if not _NAME.fullmatch(review) or _DEVICE.fullmatch(review):
        raise ValueError(
            "Use a review name of 1–48 lowercase letters, digits or hyphens, starting with a letter."
        )
    path = store / f"{review}.json"
    try:
        status = path.lstat()
    except FileNotFoundError:
        return path
    if (
        not stat.S_ISREG(status.st_mode)
        or getattr(status, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    ):
        raise ValueError(
            "A published review must be a regular file in the report store."
        )
    return path


def _label(value: object) -> bool:
    return isinstance(value, str) and 0 < len(value) <= 512 and value.isprintable()


def _digest(value: object) -> bool:
    return isinstance(value, str) and _HASH.fullmatch(value) is not None


def _validate(report: dict) -> None:
    if type(report.get("schema_version")) is not int or report["schema_version"] != 1:
        raise ValueError("Unsupported build report version.")
    if not _label(report.get("target_type")):
        raise ValueError("The report target type is invalid.")
    if "publisher_sha256" in report or "framework_references" in report:
        refs = report.get("framework_references")
        if (
            not _digest(report.get("publisher_sha256"))
            or not isinstance(refs, list)
            or len(refs) != len(FRAMEWORK_REFERENCES)
        ):
            raise ValueError("The build recipe provenance is incomplete.")
        for ref, name in zip(refs, FRAMEWORK_REFERENCES, strict=True):
            if (
                not isinstance(ref, dict)
                or ref.get("name") != name
                or not _digest(ref.get("sha256"))
            ):
                raise ValueError("The report contains an invalid framework reference.")
    if not all(
        _digest(report.get(key))
        for key in ("compiler_sha256", "decompiler_sha256", "assembly_sha256")
    ):
        raise ValueError(
            "The report is missing a valid compiler, decompiler or assembly digest."
        )
    sources = report.get("sources")
    if not isinstance(sources, list) or not 1 <= len(sources) <= 128:
        raise ValueError("The report must identify 1–128 source files.")
    for source in sources:
        if (
            not isinstance(source, dict)
            or not _label(source.get("name"))
            or not _digest(source.get("sha256"))
        ):
            raise ValueError("The report contains an invalid source record.")
        if any(char in source["name"] for char in "/\\:"):
            raise ValueError("Source records must contain file names.")
    views = report.get("views")
    if not isinstance(views, dict) or not all(
        isinstance(views.get(lang), str) and views[lang].strip() for lang in LANGUAGES
    ):
        raise ValueError("A complete report needs both C# and IL text.")


def read_report(store: Path, review: str) -> tuple[dict, str]:
    """Read and hash one snapshot, including when the publisher replaces it concurrently."""
    with review_path(store, review).open("rb") as handle:
        raw = handle.read(MAX_REPORT_BYTES + 1)
    if len(raw) > MAX_REPORT_BYTES:
        raise ValueError("The published report exceeds the size limit.")
    try:
        report = json.loads(raw.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError, RecursionError) as exc:
        raise ValueError("The published report contains invalid UTF-8 JSON.") from exc
    if not isinstance(report, dict) or report.get("review") != review:
        raise ValueError("The published report must identify this review.")
    _validate(report)
    return report, hashlib.sha256(raw).hexdigest()
