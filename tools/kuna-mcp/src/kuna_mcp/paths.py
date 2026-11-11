"""Confine every path argument to configured roots (Kuna spec §6.4, KD9).

Path arguments arrive from model output, which is driven by binary content, so an
unchecked path is traversal steered by the sample under analysis.
"""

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

    Resolution is strict, so junctions and symlinks are followed before the check.

    Args:
        allow_roots: Directories whose contents may be read.
        allow_files: Individual files that may be read without opening their directory.
        cases_root: The only directory that `case_dir` and `export_dir` may live under.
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
            raise PathRejected(
                f"{arg}: path does not exist or cannot be resolved: {value}"
            ) from exc

    @staticmethod
    def _refuse(arg: str, value: str, allowed: list[Path]) -> PathRejected:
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
