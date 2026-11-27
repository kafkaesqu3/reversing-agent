import hashlib
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))


def put_report(store, csharp="return value * 2;"):
    report = {
        "schema_version": 1,
        "review": "example",
        "target_type": "ReAgent.BuildReview.Arithmetic",
        "assembly_sha256": "a" * 64,
        "compiler_sha256": "b" * 64,
        "decompiler_sha256": "c" * 64,
        "sources": [{"name": "Example.cs", "sha256": "d" * 64}],
        "views": {"csharp": csharp, "il": "IL_0000: ldarg.0\nIL_0001: ldc.i4.2\n"},
    }
    raw = json.dumps(report, ensure_ascii=False).encode("utf-8")
    (store / "example.json").write_bytes(raw)
    return hashlib.sha256(raw).hexdigest()


class ReaderTests(unittest.TestCase):
    def test_recipe_provenance_is_available_for_new_publications(self):
        from server import build_info

        path = self.store / "example.json"
        report = json.loads(path.read_bytes())
        report["publisher_sha256"] = "e" * 64
        refs = [
            {"name": name, "sha256": "f" * 64}
            for name in ("System.dll", "System.Core.dll")
        ]
        report["framework_references"] = refs
        path.write_text(json.dumps(report), encoding="utf-8")
        info = build_info(self.store, "example")
        self.assertEqual(info["publisher_sha256"], report["publisher_sha256"])
        self.assertEqual(info["framework_references"], refs)
        report["framework_references"][0]["sha256"] = "incomplete"
        path.write_text(json.dumps(report), encoding="utf-8")
        with self.assertRaises(ValueError):
            build_info(self.store, "example")

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Path(folder.name)
        self.revision = put_report(self.store)

    def test_metadata_and_page_are_bound_to_exact_published_bytes(self):
        from server import build_info, view_page

        info = build_info(self.store, "example")
        self.assertEqual(info["revision"], self.revision)
        self.assertEqual(info["sources"][0]["name"], "Example.cs")
        self.assertEqual(info["lengths"]["csharp"], len("return value * 2;"))
        self.assertNotIn("views", info)
        page = view_page(self.store, "example", self.revision, "csharp", 7, 5)
        self.assertEqual(page["text"], "value")
        self.assertEqual(page["next_offset"], 12)
        self.assertEqual(page["assembly_sha256"], info["assembly_sha256"])
        self.assertEqual(page["revision"], info["revision"])

    def test_replacement_between_calls_rejects_stale_revision(self):
        from server import view_page

        put_report(self.store, "return 4;")
        with self.assertRaisesRegex(ValueError, "revision"):
            view_page(self.store, "example", self.revision, "il", 0, 15)

    def test_only_named_reviews_are_read_from_store(self):
        from storage import read_report

        for name in ("../example", "c:/windows", "example.json", "nul", "a:b", ""):
            with self.subTest(name=name), self.assertRaises(ValueError):
                read_report(self.store, name)
        with self.assertRaises(FileNotFoundError):
            read_report(self.store, "absent")

    def test_rejects_incomplete_oversize_and_misnamed_reports(self):
        from storage import MAX_REPORT_BYTES, read_report

        path = self.store / "example.json"
        for data in (b"{", b"{}", b" " * (MAX_REPORT_BYTES + 1)):
            path.write_bytes(data)
            with self.assertRaises(ValueError):
                read_report(self.store, "example")
        put_report(self.store)
        path.rename(self.store / "another.json")
        with self.assertRaises(ValueError):
            read_report(self.store, "another")

    def test_pages_cover_unicode_and_reject_invalid_ranges(self):
        from server import MAX_PAGE_CHARS, view_page

        # Exercise character offsets on a single line longer than the page cap.
        source = "λ\U0001f9ea" * MAX_PAGE_CHARS
        revision = put_report(self.store, source)
        first = view_page(self.store, "example", revision, "csharp", 0, MAX_PAGE_CHARS)
        second = view_page(
            self.store,
            "example",
            revision,
            "csharp",
            first["next_offset"],
            MAX_PAGE_CHARS,
        )
        self.assertEqual(first["text"] + second["text"], source)
        self.assertIsNone(second["next_offset"])
        for offset, limit in (
            (-1, 2),
            (len(source) + 1, 1),
            (0, 0),
            (0, MAX_PAGE_CHARS + 1),
        ):
            with (
                self.subTest(offset=offset, limit=limit),
                self.assertRaises(ValueError),
            ):
                view_page(self.store, "example", revision, "csharp", offset, limit)
        with self.assertRaises(ValueError):
            view_page(self.store, "example", revision, "yaml", 0, 20)
