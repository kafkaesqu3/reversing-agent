import json

import pytest

from kuna_mcp.runner import KunaError, check_version, run_kuna


def test_passes_argv_as_a_list_and_sets_kuna_specs(kuna_cfg, fake_log):
    run_kuna(kuna_cfg, ["catalog", "--json"])
    rec = json.loads(fake_log.read_text().splitlines()[-1])
    assert rec["argv"] == ["catalog", "--json"]
    assert rec["specs"] == str(kuna_cfg.specs)


def test_argument_with_spaces_and_quotes_arrives_intact(kuna_cfg, fake_log):
    odd = r'C:\a dir\x "y".exe'
    run_kuna(kuna_cfg, ["strings", odd, "--json"])
    assert json.loads(fake_log.read_text().splitlines()[-1])["argv"][1] == odd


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
