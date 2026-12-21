import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import affected_tests


class AffectedTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        root = patch.object(affected_tests, "ROOT", self.root)
        root.start()
        self.addCleanup(root.stop)
        self.write("CalendarPro/Features/Clock.swift", "struct Clock {}")
        self.write("CalendarPro/Views/LabelView.swift", "struct LabelFormat {}")
        self.write("CalendarProTests/DisplayTests.swift", """
final class ClockTests: XCTestCase {
    func testHour() {}
    func testMinute() {}
}
@MainActor
final class FormatTests: XCTestCase {
    func testLabel() { print(Clock(), LabelFormat()) }
}
""")
        self.write("CalendarProUITests/PanelTests.swift", """
final class PanelTests: XCTestCase {
    func testOpen() throws {}
    func testClose() throws {}
}
""")

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def invoke(self, *args):
        output = io.StringIO()
        with redirect_stdout(output):
            status = affected_tests.main(list(args))
        return status, output.getvalue()

    @patch("affected_tests.subprocess.run")
    @patch("affected_tests.subprocess.check_output")
    def test_preview_combines_tracked_and_untracked_paths_without_running_tests(self, git, run):
        git.side_effect = ["CalendarPro/Features/Clock.swift\0", "CalendarPro/Views/LabelView.swift\0"]
        status, output = self.invoke()
        self.assertEqual(status, 0)
        self.assertIn("HEAD", git.call_args_list[0].args[0])
        self.assertIn("--others", git.call_args_list[1].args[0])
        self.assertIn("-only-testing:CalendarProTests/ClockTests", output)
        self.assertIn("-only-testing:CalendarProTests/FormatTests", output)
        self.assertNotIn("CalendarProUITests", output)
        run.assert_not_called()

    @patch("affected_tests.run_xcode")
    def test_explicit_path_prefers_named_suite_over_incidental_references(self, run):
        self.invoke("CalendarPro/Features/Clock.swift", "--run")
        command, count = run.call_args.args
        filters = [value for value in command if value.startswith("-only-testing:")]
        self.assertEqual(filters, ["-only-testing:CalendarProTests/ClockTests"])
        self.assertEqual(count, 2)

    def test_test_file_selects_all_declared_suites_once(self):
        _, output = self.invoke("CalendarProTests/DisplayTests.swift", "CalendarPro/Features/Clock.swift")
        self.assertEqual(output.count("-only-testing:"), 2)
        self.assertIn("选中 3 项", output)

    @patch("affected_tests.subprocess.check_output")
    def test_only_changed_ui_methods_are_selected(self, git):
        path = "CalendarProUITests/PanelTests.swift"
        original = (self.root / path).read_text(encoding="utf-8")
        git.return_value = original
        self.write(path, original.replace(
            "    func testOpen() throws {}",
            "    @MainActor\n    func testOpen() throws {\n        openPanel()\n    }",
        ))
        _, output = self.invoke(path)
        self.assertIn("-only-testing:CalendarProUITests/PanelTests/testOpen", output)
        self.assertNotIn("testClose", output)

    @patch("affected_tests.subprocess.check_output")
    def test_modified_test_helpers_keep_whole_unit_class(self, git):
        path = "CalendarProTests/ClockTests.swift"
        git.return_value = """final class HoursTests: XCTestCase {
    func testHour() { tick() }
    func testMinute() {}
    func tick() {}
}
"""
        self.write(path, git.return_value.replace("func tick() {}", "func tick() { print(1) }"))
        _, output = self.invoke(path)
        self.assertIn("选中 2 项", output)
        self.assertIn("-only-testing:CalendarProTests/HoursTests", output)

    @patch("affected_tests.run_xcode")
    def test_only_runs_reviewed_methods_and_serializes_ui(self, run):
        self.invoke("--only", "CalendarProTests/ClockTests/testHour",
                    "--only", "CalendarProUITests/PanelTests/testOpen", "--run")
        command, count = run.call_args.args
        self.assertEqual(count, 2)
        self.assertIn("-only-testing:CalendarProUITests/PanelTests/testOpen", command)
        self.assertIn("-parallel-testing-enabled", command)
        self.assertIn("CODE_SIGN_IDENTITY=-", command)

    @patch("affected_tests.subprocess.run")
    def test_invalid_or_broad_filters_do_not_start_xcode(self, run):
        for value in ("CalendarProTests", "CalendarProTests/MissingTests",
                      "CalendarProTests/ClockTests/testMissing", "CalendarProUITests/PanelTests"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.invoke("--only", value, "--run")
        with self.assertRaises(ValueError):
            affected_tests.xcode_command([])
        run.assert_not_called()

    @patch("affected_tests.run_xcode")
    def test_unknown_and_ui_files_require_review_even_with_known_changes(self, run):
        for path in ("CalendarPro/New.swift", "CalendarProUITests/PanelTests.swift"):
            status, output = self.invoke("CalendarPro/Features/Clock.swift", path, "--run")
            self.assertNotEqual(status, 0)
            self.assertIn("--only", output)
        run.assert_not_called()

    @patch("affected_tests.subprocess.run")
    def test_empty_and_document_only_changes_skip_tests(self, run):
        with patch("affected_tests.changed_paths", return_value=[]):
            self.assertEqual(self.invoke("--run")[0], 0)
        self.assertEqual(self.invoke("README.md", "docs/plans/guide.md", "--run")[0], 0)
        run.assert_not_called()

    @patch("affected_tests.subprocess.run")
    def test_python_changes_run_only_matching_module(self, run):
        self.write("tools/tests/test_sync.py", "")
        self.invoke("tools/sync.py", "tools/tests/test_sync.py", "--run")
        self.assertEqual(run.call_args.args[0], ["python3", "-B", "-m", "unittest", "tools/tests/test_sync.py"])

    @patch("affected_tests.subprocess.check_output")
    @patch("affected_tests.subprocess.run")
    def test_successful_command_with_no_executed_tests_is_not_a_pass(self, run, summary):
        summary.return_value = '{"passedTests": 0, "totalTestCount": 1, "skippedTests": 1}'
        with patch("affected_tests.tempfile.mkdtemp", return_value=str(self.root)):
            with self.assertRaises(ValueError):
                self.invoke("--only", "CalendarProTests/ClockTests/testMinute", "--run")
        run.assert_called_once()
