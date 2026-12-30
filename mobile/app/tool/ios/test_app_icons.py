#!/usr/bin/env python3
"""The shipped icon and launch image are the approved artwork, not Flutter's
template, and the app is not named after the Dart package."""

import plistlib
import unittest

import app_icons as icons


class AppIconsTest(unittest.TestCase):
    def test_every_png_matches_the_master(self):
        expected = list(icons.outputs())
        for path, size, bpp, rows in expected:
            with self.subTest(path.name):
                width, height, channels, actual = icons.read_png(path)
                self.assertEqual((width, height, channels), (size, size, bpp))
                self.assertTrue(actual == rows, "%s differs from design/icon/icon.png; "
                                "run python3 tool/ios/app_icons.py" % path.name)
        # No leftover PNG the asset catalog could still pick up.
        made = {path for path, *_ in expected}
        self.assertEqual(set(icons.ICONSET.glob("*.png")) | set(icons.LAUNCHSET.glob("*.png")), made)

    def test_marketing_icon_is_the_master_without_alpha(self):
        path = icons.ICONSET / "Icon-App-1024x1024@1x.png"
        # assertTrue: unittest's diff of two large pixel lists takes minutes.
        self.assertTrue(icons.read_png(path) == icons.read_png(icons.MASTER))
        self.assertEqual(icons.read_png(path)[2], 3)

    def test_names_and_launch_screens(self):
        runner = icons.APP / "ios/Runner"
        info = plistlib.loads((runner / "Info.plist").read_bytes())
        self.assertEqual(info["CFBundleName"], "STEP Viewer")
        self.assertEqual(info["CFBundleDisplayName"], "STEP Viewer")
        for name in ("LaunchScreen", "Main"):
            story = (runner / "Base.lproj" / (name + ".storyboard")).read_text(encoding="utf-8")
            self.assertIn('systemColor="systemGroupedBackgroundColor"', story, name)


if __name__ == "__main__":
    unittest.main()
