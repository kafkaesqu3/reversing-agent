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
    policy, _, _, outside, lone = layout
    assert policy.binary(str(lone)) == lone.resolve()
    with pytest.raises(PathRejected):
        policy.binary(str(outside / "b.exe"))


def test_dotdot_escape_is_rejected_and_names_the_argument(layout):
    policy, samples, *_ = layout
    with pytest.raises(PathRejected, match="binary"):
        policy.binary(str(samples / ".." / "outside" / "b.exe"))


def test_sibling_with_a_shared_prefix_is_not_inside_the_root(layout, tmp_path):
    policy, *_ = layout
    twin = tmp_path / "samples-evil"
    twin.mkdir()
    (twin / "c.exe").write_bytes(b"MZ")
    with pytest.raises(PathRejected):
        policy.binary(str(twin / "c.exe"))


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


def test_export_dir_names_its_own_argument(layout):
    policy, samples, *_ = layout
    with pytest.raises(PathRejected, match="export_dir"):
        policy.export_dir(str(samples))


@pytest.mark.skipif(sys.platform != "win32", reason="junctions are Windows-only")
def test_junction_out_of_root_is_rejected(layout):
    winapi = pytest.importorskip("_winapi")
    policy, samples, _, outside, _ = layout
    link = samples / "link"
    winapi.CreateJunction(str(outside), str(link))
    with pytest.raises(PathRejected):
        policy.binary(str(link / "b.exe"))
