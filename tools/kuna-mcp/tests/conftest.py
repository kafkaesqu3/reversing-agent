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
