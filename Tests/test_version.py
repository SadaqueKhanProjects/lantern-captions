"""Release checks use temporary plists and never edit the checkout."""

from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

from scripts import version


class VersionTests(unittest.TestCase):
    def test_first_changelog_entry_identifies_the_app(self):
        current = version.read()
        lines = (version.ROOT / "CHANGELOG.md").read_text().splitlines()
        heading = next(line for line in lines if line.startswith("## "))
        self.assertEqual(heading, f"## {current.number} (build {current.build})")

    def test_bump_resets_lower_components_and_advances_build(self):
        current = version.Version("1.9.9", 99)
        for part, expected in (("patch", "1.9.10"), ("minor", "1.10.0"), ("major", "2.0.0")):
            with self.subTest(part=part):
                updated = current.bumped(part)
                self.assertEqual(updated, version.Version(expected, 100))
                version.check(updated, base=current, tag=f"v{expected}")
                self.assertEqual(updated.archive, f"Lantern-{expected}-Intel.zip")

    def test_portable_archives_use_separate_names_and_keep_the_default_intel_cli(self):
        def archive(*args):
            return subprocess.check_output(
                [sys.executable, version.ROOT / "scripts/version.py", "archive", *args], text=True
            ).strip()

        current = version.read()
        self.assertEqual(archive(), current.archive)
        self.assertEqual(archive("--arch", "x86_64"), current.archive)
        self.assertEqual(archive("--arch", "arm64"), f"Lantern-{current.number}-AppleSilicon.zip")

    def test_legacy_numbers_are_read_only_for_migration(self):
        info = {version.NUMBER: "1.11", version.BUILD: "12", "CFBundleName": "Lantern"}
        self.assertEqual(version.parse(info, legacy=True), version.Version("1.11.0", 12))
        with self.assertRaises(ValueError):
            version.parse(info)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Info.plist"
            path.write_bytes(plistlib.dumps(info))
            result = version.bump("patch", path)
            self.assertEqual(result, version.Version("1.11.1", 13))
            self.assertEqual(version.read(path), result)
            self.assertEqual(plistlib.loads(path.read_bytes())["CFBundleName"], "Lantern")

    def test_reject_invalid_bundle_strings(self):
        for number in ("1", "01.0.0", "1.0.00", "1.0.x", "v1.0.0", "1.2.3-beta", "1.2.3.4", 1):
            with self.subTest(number=number), self.assertRaises(ValueError):
                version.parse({version.NUMBER: number, version.BUILD: "1"})
        for build in ("0", "03", "-2", "1.2", 10, None):
            with self.subTest(build=build), self.assertRaises(ValueError):
                version.parse({version.NUMBER: "1.2.3", version.BUILD: build})

    def test_ordinary_pr_can_keep_current_number_but_release_must_advance(self):
        base = version.Version("1.10.0", 11)
        version.check(base, base=base)
        with self.assertRaises(ValueError):
            version.check(base, base=base, tag=base.tag)
        for number, build in (("1.9.0", 12), ("1.10.0", 12), ("1.11.0", 11), ("1.12.0", 12)):
            with self.subTest(number=number), self.assertRaises(ValueError):
                version.check(version.Version(number, build), base=base)

    def test_reject_tag_or_built_app_from_another_release(self):
        current = version.Version("1.10.0", 11)
        with self.assertRaises(ValueError):
            version.check(current, tag="v1.10")
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Lantern.app"
            path = app / "Contents/Info.plist"
            path.parent.mkdir(parents=True)
            path.write_bytes(plistlib.dumps({version.NUMBER: "1.10.0", version.BUILD: "11"}))
            version.check(current, app=app)
            for mismatch in (version.Version("1.10.1", 11), version.Version("1.10.0", 12)):
                with self.assertRaises(ValueError):
                    version.check(mismatch, app=app)
