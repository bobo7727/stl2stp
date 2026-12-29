#!/usr/bin/env python3
"""The iOS app must declare English (fallback) and Simplified Chinese.

1.0.1 shipped with a Chinese development region and only Base.lproj, so the App
Store listed it as Chinese only. Needs no Xcode. The built app is checked by
`release_signing.py` (verify_app) on the Mac.
"""
import plistlib
import re
import unittest

from release_signing import LANGUAGES, ROOT, localization_problems

RUNNER = ROOT / "ios" / "Runner"
CJK = re.compile("[\u3400-\u9fff]")


class LocalizationTests(unittest.TestCase):
    def test_source_tree_declares_english_and_simplified_chinese(self):
        info = plistlib.loads((RUNNER / "Info.plist").read_bytes())
        self.assertEqual(localization_problems(info, RUNNER), [])
        self.assertEqual(info["CFBundleLocalizations"][0], "en")

    def test_strings_are_copied_into_the_app(self):
        pbx = (ROOT / "ios" / "Runner.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
        self.assertRegex(pbx, r"developmentRegion = en;")
        regions = re.search(r"knownRegions = \((.*?)\);", pbx, re.S).group(1)
        self.assertIn('"zh-Hans"', regions)
        for language in LANGUAGES:
            self.assertIn("path = %s.lproj/InfoPlist.strings;" % language, pbx)
        group = re.search(r"(\w+) /\* InfoPlist\.strings \*/ = \{\s*isa = PBXVariantGroup;", pbx).group(1)
        build = re.search(r"(\w+) /\* InfoPlist\.strings in Resources \*/ = \{isa = PBXBuildFile; fileRef = %s " % group, pbx).group(1)
        phases = re.findall(r"isa = PBXResourcesBuildPhase;.*?files = \((.*?)\);", pbx, re.S)
        self.assertTrue(any(build in files for files in phases))

    def test_no_chinese_outside_the_chinese_folder(self):
        files = [RUNNER / "Info.plist"] + [
            p for p in RUNNER.rglob("*") if p.suffix in (".strings", ".storyboard") and p.parent.name != "zh-Hans.lproj"
        ]
        for path in files:
            self.assertIsNone(CJK.search(path.read_text(encoding="utf-8")), str(path))


if __name__ == "__main__":
    unittest.main()
