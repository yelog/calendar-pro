"""Offline release checks. All generated appcast writes stay in a temporary directory."""

import base64
import hashlib
import plistlib
import subprocess
import tempfile
import textwrap
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

from tools import release_app as release


class ReleaseAppTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        for name in release.CHANNELS:
            (self.directory / name).write_text(
                f'<rss xmlns:sparkle="{release.SPARKLE[1:-1]}"><channel><item>'
                '<sparkle:version>03999</sparkle:version>'
                '<sparkle:shortVersionString>0.3.9</sparkle:shortVersionString>'
                '</item></channel></rss>'
            )

    def feeds(self):
        return [(self.directory / name).read_bytes() for name in release.CHANNELS]

    def prepare_update(self, version="0.3.10", build="4000"):
        dmg = self.directory / f"CalendarPro-{version}-universal.dmg"
        dmg.write_bytes(b"stand-in for a signed disk image")
        checksum = hashlib.sha256(dmg.read_bytes()).hexdigest()
        Path(f"{dmg}.sha256").write_text(f"{checksum}  {dmg.name}\n")
        Path(f"{dmg}.sparkle-signature").write_bytes(base64.b64encode(b"x" * 64))
        plist = self.directory / "Info.plist"
        plist.write_bytes(plistlib.dumps({"CFBundleVersion": build, "CFBundleShortVersionString": version}))
        return version, self.directory, dmg, plist, {"en": "English", "zh-Hans": "中文"}

    def test_every_prerelease_and_cross_digit_bump_increases_the_same_counter(self):
        for build, version in enumerate((
            "0.3.10-alpha.0", "0.3.10-alpha.99", "0.3.10-beta.0", "0.3.10-beta.9",
            "0.3.10-beta.10", "0.3.10-rc.0", "0.3.10-rc.10", "0.3.10", "0.4.0", "1.0.0",
        ), start=4000):
            with self.subTest(version=version):
                self.assertEqual(str(build), release.build_number(version, self.directory))
                stable_before = self.feeds()[0]
                release.update_feeds(*self.prepare_update(version, str(build)))
                if "-" in version:
                    self.assertEqual(stable_before, self.feeds()[0])
                for feed in self.feeds()[1:] if "-" in version else self.feeds():
                    item = ET.fromstring(feed).find("channel/item")
                    self.assertEqual(item.findtext(release.SPARKLE + "version"), str(build))
                    self.assertEqual(item.findtext(release.SPARKLE + "shortVersionString"), version)

    def test_local_rebuilds_keep_legacy_builds_even_after_new_releases(self):
        release.update_feeds(*self.prepare_update())
        self.assertEqual("03999", release.build_number("0.3.9", self.directory, local=True))
        self.assertEqual("1", release.build_number("0.0.0-dev", self.directory, local=True))

    def test_rejects_duplicates_old_tags_and_bad_versions(self):
        release.update_feeds(*self.prepare_update("0.3.10-beta.10"))
        for version in ["0.3.10-beta.10", "0.3.10-alpha.20", "0.3.9", "0.3.10-beta.09", "1.0", "dev"]:
            with self.subTest(version=version), self.assertRaises(ValueError):
                release.build_number(version, self.directory)

    def test_main_advancing_after_build_prevents_number_reuse(self):
        pending = self.prepare_update("0.3.10", "4000")
        # Preserve a snapshot of the original downloaded bundle.
        original_plist = pending[3].read_bytes()
        release.update_feeds(*self.prepare_update("0.3.10-beta.1", "4000"))
        pending[3].write_bytes(original_plist)
        before = self.feeds()
        with self.assertRaisesRegex(ValueError, "4001"):
            release.update_feeds(*pending)
        self.assertEqual(before, self.feeds())

    def test_public_release_waiting_for_its_feed_reserves_the_next_build(self):
        for pending in ("0.3.10", "0.3.10-beta.1"):
            with self.subTest(pending=pending):
                tags = [f"v{pending}", "v0.3.9", "v0.3.8"]
                with self.assertRaisesRegex(ValueError, f"Retry v{pending} first"):
                    release.build_number("0.4.0", self.directory, published_tags=tags)
                self.assertEqual("4000", release.build_number(pending, self.directory, published_tags=tags))

    def test_beta_already_present_in_beta_feed_allows_stable_release(self):
        release.update_feeds(*self.prepare_update("0.3.10-beta.1"))
        tags = ["v0.3.10-beta.1", "v0.3.9"]
        self.assertEqual("4001", release.build_number("0.3.10", self.directory, published_tags=tags))

    def test_ci_refuses_drafts_and_only_reuses_published_releases(self):
        workflow = (release.ROOT / ".github/workflows/release-app.yml").read_text()
        check = workflow.split("      - name: Check release notes", 1)[1].split("      - name:", 1)[0]
        commands = textwrap.dedent(check.split("run: |", 1)[1])
        # Run the actual preflight block with no executable search path or remote access.
        stubs = """
            git() { :; }
            gh() {
                if [[ "$2" == list ]]; then echo v0.3.9; return; fi
                if [[ "$STATE" == missing ]]; then return 1; fi
                echo "$STATE"
            }
            python3() { :; }
        """
        for state in ("true", "false", "missing"):
            with self.subTest(state=state):
                output = self.directory / "output"
                output.write_text("")
                result = subprocess.run(
                    ["/bin/bash", "-e", "-c", stubs + commands], capture_output=True, text=True,
                    env={"PATH": "", "STATE": state, "TAG": "v0.3.10", "RELEASE_TEMP": str(self.directory),
                         "GITHUB_OUTPUT": str(output)},
                    cwd=self.directory,
                )
                self.assertEqual(result.returncode, int(state == "true"), result.stderr)
                self.assertEqual("existing=true" in output.read_text(), state == "false")
                if state == "true":
                    self.assertIn("is a draft", result.stdout)

    def test_mismatched_sha_signature_or_bundle_version_leaves_feeds_unchanged(self):
        before = self.feeds()
        for case in ("hash", "signature", "version", "build"):
            with self.subTest(case=case):
                args = self.prepare_update()
                if case == "hash":
                    args[2].write_bytes(b"unexpected download")
                elif case == "signature":
                    Path(f"{args[2]}.sparkle-signature").write_bytes(b"")
                else:
                    field = "CFBundleVersion" if case == "build" else "CFBundleShortVersionString"
                    plist = plistlib.loads(args[3].read_bytes())
                    plist[field] = "22"
                    args[3].write_bytes(plistlib.dumps(plist))
                with self.assertRaises(ValueError):
                    release.update_feeds(*args)
                self.assertEqual(before, self.feeds())

    def test_bilingual_descriptions_are_explicit_and_exclude_full_changelog(self):
        log = """## [0.3.10] - 2026-12-27
### Highlights (en)
- View <work> & home.
### Highlights (zh-Hans)
- 同时查看工作与家庭日历。
### Fixed
- Detailed engineering notes.
## [0.3.9]
### Highlights (en)
- Previous version.
"""
        notes, summaries = release.release_notes("0.3.10", log)
        self.assertIn("Detailed engineering notes", notes)
        self.assertNotIn("Previous version", notes)
        release.update_feeds(*self.prepare_update()[:-1], summaries)
        for feed in self.feeds():
            item = ET.fromstring(feed).find("channel/item")
            descriptions = item.findall("description")
            self.assertEqual([d.get(release.LANG) for d in descriptions], ["en", "zh-Hans"])
            self.assertIn("View &lt;work&gt; &amp; home.", descriptions[0].text)
            self.assertIn("工作与家庭日历", descriptions[1].text)
            for description in descriptions:
                self.assertNotIn("engineering", description.text)
                self.assertIn("/releases/tag/v0.3.10", description.text)
            self.assertIn("/releases/download/v0.3.10/", item.find("enclosure").get("url"))
            self.assertTrue(item.find("enclosure").get(release.SPARKLE + "edSignature"))

    def test_missing_or_mismatched_highlights_are_rejected(self):
        base = "## [1.0.0]\n### Highlights (en)\n- A\n"
        for extra in ["", "### Highlights (zh-Hans)\n", "### Highlights (zh-Hans)\n- 甲\n- 乙\n"]:
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                release.release_notes("1.0.0", base + extra)

    def test_workflow_preflights_then_verifies_public_assets_before_pushing(self):
        workflow = (release.ROOT / ".github/workflows/release-app.yml").read_text()
        actions = [
            'mktemp -d "$RUNNER_TEMP/', 'git worktree add --detach "$RELEASE_TEMP/main"',
            'gh release list --exclude-drafts',
            'release_app.py check', 'bash scripts/build/package-app.sh', 'gh release create',
            'curl --fail --location', '"$SIGN_UPDATE" --verify', 'git -C "$MAIN" fetch origin main',
            'release_app.py update', 'git push origin HEAD:main',
        ]
        indexes = [workflow.index(command) for command in actions]
        self.assertEqual(indexes, sorted(indexes))
        self.assertIn('--published-tags "$RELEASE_TEMP/published"', workflow)
        self.assertNotIn("--exclude-pre-releases", workflow)
        self.assertNotIn("git stash", workflow)
        self.assertNotIn("--force", workflow)


if __name__ == "__main__":
    unittest.main()
