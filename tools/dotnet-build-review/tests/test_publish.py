import errno
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOL_DIR = Path(__file__).resolve().parents[1]
PUBLISHER = TOOL_DIR / "publish.py"
COMPILER = (
    Path(os.environ.get("SystemRoot", r"C:\Windows"))
    / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
)
DECOMPILER = Path(r"C:\Tools\dnSpy\dnSpy.Console.exe")
TARGET_TYPE = "BuildReview.Arithmetic"


@unittest.skipUnless(
    sys.platform == "win32" and COMPILER.is_file() and DECOMPILER.is_file(),
    "requires the in-box .NET Framework compiler and FLARE dnSpy",
)
class PublishIntegrationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="build review ")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.store = self.root / "rapports révisés"
        self.source = self.root / "arithmétique simple.cs"
        self.constants = self.root / "second source.cs"
        self.source.write_text(
            "namespace BuildReview { public static class Arithmetic { "
            "public static int Twice(int valeur) { return valeur * Constants.Scale; } "
            'public static string Note() { return "café"; } } }',
            encoding="utf-8",
        )
        self.constants.write_text(
            "namespace BuildReview { static class Constants { public const int Scale = 2; } }",
            encoding="utf-8",
        )
        self.report = self.store / "sample.json"

    def publish(self, *sources, target_type=TARGET_TYPE, review="sample"):
        command = [
            sys.executable,
            str(PUBLISHER),
            "--store",
            str(self.store),
            "--review",
            review,
            "--type",
            target_type,
        ]
        for source in sources or (self.source, self.constants):
            command.extend(("--source", str(source)))
        return subprocess.run(command, capture_output=True, timeout=120, check=False)

    def publish_successfully(self):
        result = self.publish()
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))

    def test_publishes_only_the_selected_type_with_two_views_and_provenance(self):
        self.publish_successfully()
        report = json.loads(self.report.read_bytes())
        self.assertEqual(report["schema_version"], 1)
        self.assertEqual(report["review"], "sample")
        self.assertEqual(report["target_type"], TARGET_TYPE)
        self.assertEqual(
            report["compiler_sha256"], hashlib.sha256(COMPILER.read_bytes()).hexdigest()
        )
        self.assertEqual(
            report["decompiler_sha256"],
            hashlib.sha256(DECOMPILER.read_bytes()).hexdigest(),
        )
        self.assertRegex(report["assembly_sha256"], r"^[a-f0-9]{64}$")
        self.assertEqual(
            report["sources"],
            [
                {
                    "name": path.name,
                    "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                }
                for path in (self.source, self.constants)
            ],
        )
        csharp = report["views"]["csharp"]
        self.assertIn("return valeur * 2;", csharp)
        self.assertIn("café", csharp)
        self.assertNotIn("class Constants", csharp)
        il = report["views"]["il"]
        self.assertIn("ldc.i4.2", il)
        self.assertRegex(il, r"\bmul\b")
        self.assertNotIn("BuildReview.Constants", il)

    def test_missing_type_preserves_previous_report(self):
        self.publish_successfully()
        previous = self.report.read_bytes()
        result = self.publish(target_type="BuildReview.Missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"BuildReview.Missing", result.stderr)
        self.assertEqual(self.report.read_bytes(), previous)
        self.assertEqual(list(self.store.iterdir()), [self.report])

    def test_publishes_linq_with_fixed_framework_provenance(self):
        self.source.write_text(
            "using System.Linq; namespace BuildReview { public static class Arithmetic { "
            "public static int Count(int[] values) { return values.Count(); } } }",
            encoding="utf-8",
        )
        result = self.publish(self.source)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        report = json.loads(self.report.read_bytes())
        self.assertRegex(
            report["views"]["csharp"],
            r"return (?:Enumerable\.Count<int>\(values\)|values\.Count\(\));",
        )
        self.assertIn(
            "[System.Core]System.Linq.Enumerable::Count", report["views"]["il"]
        )
        self.assertEqual(
            report["publisher_sha256"],
            hashlib.sha256(PUBLISHER.read_bytes()).hexdigest(),
        )
        self.assertEqual(
            report["framework_references"],
            [
                {
                    "name": name,
                    "sha256": hashlib.sha256(
                        (COMPILER.parent / name).read_bytes()
                    ).hexdigest(),
                }
                for name in ("System.dll", "System.Core.dll")
            ],
        )

    def test_compiler_failure_preserves_previous_report(self):
        self.publish_successfully()
        previous = self.report.read_bytes()
        self.source.write_text("invalid C# source", encoding="utf-8")
        result = self.publish()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"error CS", result.stderr)
        self.assertEqual(self.report.read_bytes(), previous)
        self.assertEqual(list(self.store.iterdir()), [self.report])

    def test_prebuilt_assembly_input_is_rejected(self):
        result = self.publish(DECOMPILER)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b".cs", result.stderr)
        self.assertFalse(self.report.exists())

    def test_republishing_identical_inputs_does_not_replace_report(self):
        self.publish_successfully()
        previous = self.report.read_bytes()
        os.utime(self.report, (1_700_000_000, 1_700_000_000))
        previous_mtime = self.report.stat().st_mtime_ns
        self.publish_successfully()
        self.assertEqual(self.report.read_bytes(), previous)
        self.assertEqual(self.report.stat().st_mtime_ns, previous_mtime)

    def test_invalid_previous_report_is_replaced(self):
        self.publish_successfully()
        report = json.loads(self.report.read_bytes())
        report["views"]["il"] = ""
        self.report.write_text(json.dumps(report), encoding="utf-8")
        self.publish_successfully()
        self.assertIn("ldc.i4.2", json.loads(self.report.read_bytes())["views"]["il"])

    def test_legacy_report_is_rebuilt_with_current_compiler_recipe(self):
        self.publish_successfully()
        legacy = json.loads(self.report.read_bytes())
        legacy.pop("publisher_sha256", None)
        legacy.pop("framework_references", None)
        legacy["assembly_sha256"] = "0" * 64
        self.report.write_text(json.dumps(legacy), encoding="utf-8")

        self.publish_successfully()
        updated = json.loads(self.report.read_bytes())
        self.assertNotEqual(updated["assembly_sha256"], legacy["assembly_sha256"])
        self.assertIn("publisher_sha256", updated)
        self.assertIn("framework_references", updated)

    def test_changed_source_replaces_report(self):
        self.publish_successfully()
        previous = json.loads(self.report.read_bytes())
        self.constants.write_text(
            "namespace BuildReview { static class Constants { public const int Scale = 3; } }",
            encoding="utf-8",
        )
        self.publish_successfully()
        updated = json.loads(self.report.read_bytes())
        self.assertIn("return valeur * 3;", updated["views"]["csharp"])
        self.assertIn("ldc.i4.3", updated["views"]["il"])
        self.assertNotEqual(updated["assembly_sha256"], previous["assembly_sha256"])


class PublisherToolTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(TOOL_DIR))
        cls.addClassCleanup(sys.path.remove, str(TOOL_DIR))
        import publish

        cls.publisher = publish

    def test_dnspy_missing_type_diagnostic_fails_even_on_exit_zero(self):
        missing_type = subprocess.CompletedProcess(
            args=[],
            returncode=0,
            stdout=b"ERROR: Could not find type 'BuildReview.Missing'\r\n",
            stderr=b"",
        )
        with (
            patch.object(self.publisher, "run_tool", return_value=missing_type),
            self.assertRaisesRegex(ValueError, r"BuildReview\.Missing"),
        ):
            self.publisher.render_view(Path.cwd(), "BuildReview.Missing", "C#")

    def test_tool_with_excess_output_fails(self):
        command = [sys.executable, "-c", "import sys; sys.stdout.write('x' * 65536)"]
        with self.assertRaisesRegex(ValueError, "output exceeds"):
            self.publisher.run_tool(command, Path.cwd(), stdout_limit=1024)

    @unittest.skipUnless(sys.platform == "win32", "requires Windows file sharing")
    def test_report_replacement_retries_after_reader_closes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "sample.json"
            path.write_bytes(b'{"previous": true}')
            updated = {"updated": True}
            with (
                path.open("rb") as reader,
                patch.object(
                    self.publisher.time,
                    "sleep",
                    side_effect=lambda _delay: reader.close(),
                ),
            ):
                self.publisher.write_report(path, updated)

            self.assertEqual(json.loads(path.read_bytes()), updated)
            self.assertEqual(list(path.parent.iterdir()), [path])

    @unittest.skipUnless(sys.platform == "win32", "requires Windows file sharing")
    def test_report_remains_intact_when_reader_blocks_replacement(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "sample.json"
            previous = b'{"previous": true}'
            path.write_bytes(previous)
            with path.open("rb"), self.assertRaises(PermissionError):
                self.publisher.write_report(path, {"updated": True})

            self.assertEqual(path.read_bytes(), previous)
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_unrelated_replacement_error_propagates_immediately(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "sample.json"
            previous = b'{"previous": true}'
            path.write_bytes(previous)
            error = OSError(errno.ENOSPC, "No space left on device")
            with (
                patch.object(
                    self.publisher.os, "replace", side_effect=error
                ) as replace,
                self.assertRaises(OSError) as failure,
            ):
                self.publisher.write_report(path, {"updated": True})

            self.assertIs(failure.exception, error)
            replace.assert_called_once()
            self.assertEqual(path.read_bytes(), previous)
            self.assertEqual(list(path.parent.iterdir()), [path])


if __name__ == "__main__":
    unittest.main()
