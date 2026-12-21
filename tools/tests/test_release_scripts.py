#!/usr/bin/env python3
"""Static acceptance checks for the macOS release and MCP bundle scripts."""

from pathlib import Path
import re
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[2]
PACKAGE_SCRIPT = ROOT / "scripts/build/package-app.sh"
SIGN_SCRIPT = ROOT / "scripts/build/codesign-and-notarize.sh"
PROJECT_FILE = ROOT / "CalendarPro.xcodeproj/project.pbxproj"
RELEASE_CHECKLIST = ROOT / "docs/release-checklist.md"
MCP_DOC = ROOT / "docs/mcp.md"


class ReleaseScriptsTests(unittest.TestCase):
    def test_release_scripts_have_valid_shell_syntax(self):
        for script in (PACKAGE_SCRIPT, SIGN_SCRIPT):
            result = subprocess.run(
                ["bash", "-n", str(script)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_package_script_verifies_embedded_bridge_and_nested_signature(self):
        source = PACKAGE_SCRIPT.read_text()
        self.assertIn('BRIDGE_RELATIVE_PATH="Contents/Helpers/$BRIDGE_NAME"', source)
        self.assertIn("verify_bridge_bundle \"$APP_DIR\"", source)
        self.assertIn("verify_bridge_bundle \"$DIST_APP\"", source)
        self.assertIn("codesign --verify --deep --strict --verbose=2 \"$DIST_APP\"", source)

    def test_signing_script_signs_and_verifies_bridge_inside_out(self):
        source = SIGN_SCRIPT.read_text()
        self.assertIn('BRIDGE_RELATIVE_PATH="Contents/Helpers/$BRIDGE_NAME"', source)
        self.assertIn('echo "==> Signing embedded MCP Bridge"', source)
        self.assertIn('"$APP_DIR/$BRIDGE_RELATIVE_PATH"', source)
        self.assertIn('codesign --verify --deep --strict --verbose=2 "$APP_DIR"', source)

    def test_app_target_depends_on_bridge_and_embeds_helper(self):
        source = PROJECT_FILE.read_text()
        app_target = re.search(
            r'F747D3606D0BAA01C9B04B5F /\* CalendarPro \*/ = \{.*?\n\t\t\};',
            source,
            re.DOTALL,
        )
        self.assertIsNotNone(app_target)
        app_target_source = app_target.group(0)
        self.assertIn("C0A3F00523456789ABCDEF01 /* Embed MCP Bridge */", app_target_source)
        self.assertIn("C0A3F00623456789ABCDEF01 /* PBXTargetDependency */", app_target_source)
        self.assertIn("remoteGlobalIDString = ACD576C36EA72409BF880FCE", source)
        self.assertIn("BRIDGE_DESTINATION=\\\"${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers/CalendarProMCPBridge\\\"", source)
        self.assertIn("MACOSX_DEPLOYMENT_TARGET = 14.0;", source)

    def test_release_docs_describe_bridge_verification(self):
        checklist = RELEASE_CHECKLIST.read_text()
        mcp_doc = MCP_DOC.read_text()
        self.assertIn("Contents/Helpers/CalendarProMCPBridge", checklist)
        self.assertIn("codesign --verify --deep --strict", checklist)
        self.assertIn("CalendarProMCPBridge", mcp_doc)
        self.assertIn("delete_event", mcp_doc)


if __name__ == "__main__":
    unittest.main()
