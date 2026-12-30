#!/usr/bin/env python3
"""Tests for release_signing.py, with throwaway keys."""

import base64
import datetime
import io
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import release_signing as release

PASSWORD = "test password"
TEAM = "ABCDE12345"


def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def b64(data):
    return base64.b64encode(data).decode()


class Fixtures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp())
        cls.cert = cls._identity("dist")
        cls.other = cls._identity("other")
        run("openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(cls.tmp / "asc.p8"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(str(cls.tmp))

    @classmethod
    def _identity(cls, name):
        key, pem, p12 = (cls.tmp / (name + ext) for ext in (".key", ".pem", ".p12"))
        run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
            "-subj", "/CN=" + name, "-keyout", str(key), "-out", str(pem))
        run("openssl", "pkcs12", "-export", "-inkey", str(key), "-in", str(pem),
            "-passout", "pass:" + PASSWORD, "-out", str(p12))
        return release.openssl(["x509", "-in", str(pem), "-outform", "DER"]).stdout

    def profile(self, **changes):
        data = {
            "Name": "test profile",
            "UUID": "00000000-1111-2222-3333-444444444444",
            "TeamIdentifier": [TEAM],
            "ExpirationDate": datetime.datetime(2099, 1, 1),
            "DeveloperCertificates": [self.cert],
            "Entitlements": {"application-identifier": TEAM + "." + release.BUNDLE_ID, "get-task-allow": False},
        }
        data.update(changes)
        return data

    def signed_profile(self, data):
        """A CMS-signed plist, the container of a .mobileprovision."""
        source, out = self.tmp / "profile.plist", self.tmp / "profile.mobileprovision"
        source.write_bytes(plistlib.dumps(data))
        run("openssl", "cms", "-sign", "-binary", "-nodetach", "-outform", "DER",
            "-signer", str(self.tmp / "dist.pem"), "-inkey", str(self.tmp / "dist.key"),
            "-in", str(source), "-out", str(out))
        return out.read_bytes()

    def env(self, **changes):
        env = {
            "IOS_DIST_P12_BASE64": b64((self.tmp / "dist.p12").read_bytes()),
            "IOS_DIST_P12_PASSWORD": PASSWORD,
            "IOS_PROFILE_BASE64": b64(self.signed_profile(self.profile())),
            "ASC_API_KEY_P8_BASE64": b64((self.tmp / "asc.p8").read_bytes()),
            "ASC_API_KEY_ID": "ABC1234567",
            "ASC_API_ISSUER_ID": "00000000-0000-0000-0000-000000000000",
            "GITHUB_REF": self.tag(106, "-test"),
        }
        env.update(changes)
        return mock.patch.dict(os.environ, env)

    @staticmethod
    def tag(build, suffix=""):
        return "refs/tags/ios-testflight/%s-%d%s" % (release.RELEASE_VERSION, build, suffix)

    def project(self, build=106, version=release.RELEASE_VERSION):
        root = self.tmp / "project"
        root.mkdir(exist_ok=True)
        (root / "pubspec.yaml").write_text("name: x\nversion: %s+%s\n" % (version, build))
        return root

    @staticmethod
    def asc(latest):
        def fetch(url, token):
            if "/apps?" in url:
                return {"data": [
                    {"id": "2", "attributes": {"bundleId": release.BUNDLE_ID + ".other"}},
                    {"id": "1", "attributes": {"bundleId": release.BUNDLE_ID}},
                ]}
            return {"data": [{"attributes": {"version": str(latest)}}]}
        return fetch

    def preflight(self, latest=105, build=106, **env):
        env.setdefault("GITHUB_REF", self.tag(build))
        with self.env(**env), mock.patch("sys.stdout", new_callable=io.StringIO) as out:
            release.preflight(fetch=self.asc(latest), root=self.project(build))
        return out.getvalue()

    def assertFails(self, text, **kwargs):
        with self.assertRaisesRegex(release.CheckError, text):
            self.preflight(**kwargs)


class PreflightTest(Fixtures):
    def test_good_inputs_pass_without_naming_the_profile(self):
        output = self.preflight()
        self.assertNotIn("test profile", output)
        self.assertNotIn(PASSWORD, output)

    def test_each_missing_secret_is_named(self):
        for name in release.SECRET_NAMES:
            self.assertFails(name, **{name: ""})

    def test_wrong_password_fails_without_printing_it(self):
        with self.assertRaises(release.CheckError) as caught:
            self.preflight(IOS_DIST_P12_PASSWORD="not-the-password")
        self.assertIn("does not open", str(caught.exception))
        self.assertNotIn("not-the-password", str(caught.exception))

    def test_bad_base64_fails(self):
        self.assertFails("not valid base64", IOS_DIST_P12_BASE64="!!!")

    def test_ids_with_stray_whitespace_fail(self):
        self.assertFails("ASC_API_KEY_ID is malformed", ASC_API_KEY_ID="ABC1234567\n")
        self.assertFails("ASC_API_ISSUER_ID is malformed",
                         ASC_API_ISSUER_ID=" 00000000-0000-0000-0000-000000000000")

    def test_profile_for_another_certificate_fails(self):
        data = b64(self.signed_profile(self.profile(DeveloperCertificates=[self.other])))
        self.assertFails("does not include the certificate", IOS_PROFILE_BASE64=data)

    def test_bad_profiles_fail(self):
        for text, change in (
            ("not for", {"Entitlements": {"application-identifier": TEAM + ".*"}}),
            ("expired", {"ExpirationDate": datetime.datetime(2020, 1, 1)}),
            ("not an App Store", {"ProvisionedDevices": ["x"]}),
            ("unexpected characters", {"Name": 'a"; X = "'}),
        ):
            data = b64(self.signed_profile(self.profile(**change)))
            self.assertFails(text, IOS_PROFILE_BASE64=data)

    def test_build_number_must_be_new(self):
        self.assertFails("which is uploaded", build=104, latest=1)
        self.assertFails("not above App Store Connect", build=106, latest=106)
        self.assertFails("not above App Store Connect", build=106, latest=200)

    def test_the_same_commit_gives_a_test_build_and_an_app_store_build(self):
        root = self.project(build=106)
        self.assertEqual(release.build_args(self.tag(106, "-test"), root),
                         ["--build-number=106", "--dart-define=STL2STP_TEST_INFO=true"])
        self.assertEqual(release.build_args(self.tag(107), root), ["--build-number=107"])
        self.assertEqual(release.build_args(self.tag(106), root), ["--build-number=106"])
        for text, ref in (
            ("does not fit", self.tag(107, "-test")), ("does not fit", self.tag(108)), ("does not fit", self.tag(105)),
            ("not a release tag", self.tag(106, "-tset")), ("not a release tag", self.tag(106, "-TEST")),
            ("not a release tag", self.tag(106, "-test\n")), ("not a release tag", "refs/tags/ios-testflight/1.0.2-106"),
            ("not a release tag", "refs/heads/master"), ("not a release tag", ""),
        ):
            with self.assertRaisesRegex(release.CheckError, text, msg=ref):
                release.build_args(ref, root)

    def test_the_number_of_the_tag_is_checked(self):
        self.assertIn("107 is above App Store Connect's 106; for the App Store",
                      self.preflight(latest=106, GITHUB_REF=self.tag(107)))
        self.assertFails("not above App Store Connect", latest=107, GITHUB_REF=self.tag(107))

    def test_the_workflow_asks_the_tag(self):
        text = (release.ROOT.parents[1] / ".github/workflows/ios-testflight.yml").read_text(encoding="utf-8")
        self.assertIn("args=$(python3 tool/ios/release_signing.py build-args)", text)
        self.assertIn("flutter build ipa --release --no-pub $args ", text)
        self.assertLess(text.index("release_signing.py verify-app"), text.index("release_signing.py upload build/ios/ipa/*.ipa"))

    def test_this_checkout_builds_for_the_app_store_from_a_plain_tag(self):
        build = release.pubspec_build_number()
        self.assertEqual(release.build_args(self.tag(build)), ["--build-number=%d" % build])

    def test_marketing_version_is_fixed(self):
        with self.assertRaisesRegex(release.CheckError, "version must be"):
            release.pubspec_build_number(self.project(version="1.0.0"))

    def test_this_checkout_has_a_new_build_number(self):
        self.assertGreater(release.pubspec_build_number(), release.UPLOADED_BUILD)

    def test_codemagic_number_is_above_github_and_app_store_connect(self):
        root = self.project(build=110)
        self.assertEqual(release.codemagic_build_number(106, "102", root), 112)  # GitHub's 110 and 111 not listed yet
        self.assertEqual(release.codemagic_build_number(106, "200", root), 201)
        self.assertEqual(release.codemagic_build_number(300, "200", root), 300)
        for latest in ("", "None", "0"):
            with self.assertRaisesRegex(release.CheckError, "no latest build number"):
                release.codemagic_build_number(106, latest, root)

    def test_latest_build_reads_every_page(self):
        pages = {
            "apps": {"data": [{"id": "1", "attributes": {"bundleId": release.BUNDLE_ID}}]},
            "builds": {"data": [{"attributes": {"version": "9"}}], "links": {"next": "second"}},
            "second": {"data": [{"attributes": {"version": "102"}}]},
        }

        def fetch(url, token):
            return pages["apps" if "/apps?" in url else "builds" if "/builds?" in url else url]

        self.assertEqual(release.latest_build_number("t", fetch), 102)
        with self.assertRaisesRegex(release.CheckError, "does not see"):
            release.latest_build_number("t", lambda url, token: {"data": []})

    def test_token_signature_verifies(self):
        public = self.tmp / "asc.pub"
        run("openssl", "ec", "-in", str(self.tmp / "asc.p8"), "-pubout", "-out", str(public))
        for now in range(1, 9):  # r and s vary in length between signatures
            signing_input, signature = release.asc_token(self.tmp / "asc.p8", "K", "I", now).rsplit(".", 1)
            raw = base64.urlsafe_b64decode(signature + "==")
            self.assertEqual(len(raw), 64)
            der = b""
            for part in (raw[:32], raw[32:]):
                part = part.lstrip(b"\x00")
                if part[0] & 0x80:
                    part = b"\x00" + part
                der += b"\x02" + bytes([len(part)]) + part
            (self.tmp / "sig").write_bytes(b"\x30" + bytes([len(der)]) + der)
            result = release.openssl(["dgst", "-sha256", "-verify", str(public), "-signature", str(self.tmp / "sig")],
                                     signing_input.encode())
            self.assertEqual(result.returncode, 0)


GATEWAY = """Running altool at path '/Applications/Xcode.app/altool'...
2026-12-30 15:54:18.027 ERROR: [ContentDelivery.Uploader.AAD044740]
UPLOAD FAILED with 1 error, 1 warning
2026-12-30 15:54:18.035 ERROR: [altool.AAD044740] Failed to upload part number 5. (504) HTTP response: gateway timed out. HTTP status code: 504
2026-12-30 15:54:18.036  WARN: [altool.AAD044740] SDK version issue. (90725)
Failed to upload package."""
GOOD = "UPLOAD SUCCEEDED with 0 warnings, 0 messages\nNo errors uploading 'x.ipa'."


class UploadTest(unittest.TestCase):
    def upload(self, *answers):
        """(number of uploads, pauses, error or None)"""
        calls, pauses, error = [], [], None

        def run(ipa):
            calls.append(ipa)
            return answers[len(calls) - 1]

        env = {"ASC_API_KEY_P8_BASE64": "eA==", "ASC_API_KEY_ID": "ABC1234567",
               "ASC_API_ISSUER_ID": "00000000-0000-0000-0000-000000000000"}
        with mock.patch.dict(os.environ, env), mock.patch("sys.stdout"):
            try:
                release.upload(Path("x.ipa"), run, pauses.append)
            except release.CheckError as caught:
                error = str(caught)
        self.assertEqual(set(calls), {Path("x.ipa")})
        return len(calls), pauses, error

    def test_no_retry_after_success(self):
        self.assertEqual(self.upload((0, GOOD)), (1, [], None))

    def test_gateway_errors_and_timeouts_are_retried(self):
        for first in ((1, GATEWAY), (0, GATEWAY), (None, ""), (1, "ERROR: HTTP status code: 500"),
                      (1, "ERROR: The request timed out. (-1001)")):
            self.assertEqual(self.upload(first, (0, GOOD)), (2, [60], None), first)

    def test_gives_up_after_three_retries(self):
        count, pauses, error = self.upload(*[(1, GATEWAY)] * 5)
        self.assertEqual((count, pauses), (4, [60] * 3))
        self.assertIn("altool exit 1", error)

    def test_other_errors_fail_at_once(self):
        for status, text in ((1, "ERROR ITMS-90062: This bundle is invalid"), (1, "ERROR: HTTP status code: 401"),
                             (1, "ERROR: something else"), (0, "nothing about the result"),
                             (1, "ERROR ITMS-90062: invalid\nERROR: HTTP status code: 504"),
                             (1, "x WARN: the request timed out\nERROR: something else")):
            count, _, error = self.upload((status, text))
            self.assertEqual(count, 1, text)
            self.assertIn("upload (altool exit %d)" % status, error)
            self.assertNotIn("may have arrived", error)

    def test_a_number_taken_by_an_earlier_attempt_is_explained(self):
        count, _, error = self.upload((1, GATEWAY), (1, "ERROR: The bundle version has already been used (409)"))
        self.assertEqual(count, 2)
        self.assertIn("may have arrived", error)

    def test_altool_is_stopped_when_it_hangs(self):
        folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, str(folder))
        (folder / "xcrun").write_text('#!/bin/sh\necho "$@"\n[ "$6" = ios ] && [ "$4" = "a b.ipa" ] || exit 7\n[ -z "$HANG" ] || sleep 60\n')
        (folder / "xcrun").chmod(0o755)
        env = {"PATH": "%s:%s" % (folder, os.environ["PATH"]), "ASC_API_KEY_ID": "K", "ASC_API_ISSUER_ID": "I", "HANG": ""}
        with mock.patch.dict(os.environ, env), mock.patch.object(release, "UPLOAD_TIMEOUT", 1):
            self.assertEqual(release.run_altool("a b.ipa"), (0, "altool --upload-app -f a b.ipa -t ios --apiKey K --apiIssuer I\n"))
            os.environ["HANG"] = "1"
            self.assertIsNone(release.run_altool("a b.ipa")[0])


class SigningSetupTest(Fixtures):
    def test_install_profile(self):
        with self.env():
            path, profile = release.install_profile(home=self.tmp / "home")
        self.assertEqual(path.name, profile["UUID"] + ".mobileprovision")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_only_runner_release_signs_manually(self):
        original = (release.ROOT / "ios/Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        patched = release.configure_signing(original, "test profile", TEAM)
        self.assertEqual(patched.count("PROVISIONING_PROFILE_SPECIFIER"), 1)
        self.assertEqual(patched.count("DEVELOPMENT_TEAM = " + TEAM), 1)
        with self.assertRaises(release.CheckError):
            release.configure_signing(patched, "again", TEAM)

    def test_verify_app(self):
        app = self.tmp / "Runner.app"
        app.mkdir(exist_ok=True)
        info = {"CFBundleIdentifier": release.BUNDLE_ID, "CFBundleName": "STEP Viewer",
                "CFBundleDisplayName": "STEP Viewer", "CFBundleShortVersionString": release.RELEASE_VERSION,
                "CFBundleVersion": "106", "ITSAppUsesNonExemptEncryption": False,
                "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "zh-Hans"]}
        for language in release.LANGUAGES:
            (app / (language + ".lproj")).mkdir(exist_ok=True)
            (app / (language + ".lproj") / "InfoPlist.strings").write_bytes(plistlib.dumps(
                {k: release.APP_NAMES[language] for k in ("CFBundleName", "CFBundleDisplayName")}, fmt=plistlib.FMT_BINARY))
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        code = app / "Frameworks/App.framework/App"
        code.parent.mkdir(parents=True)
        plain, tester = (b"\0" + release.EVERY_BUILD_TEXT + b"\0" + extra for extra in (b"", release.TEST_PAGE_TEXT))
        for data, build, suffix, problem in (
            (tester, 106, "-test", None), (plain, 107, "", None),
            (plain, 106, "-test", "missing in"), (tester, 107, "", "is in this build"), (b"\0", 107, "", "cannot tell"),
        ):
            code.write_bytes(data)
            (app / "Info.plist").write_bytes(plistlib.dumps(dict(info, CFBundleVersion=str(build))))
            with mock.patch("sys.stdout"), mock.patch.dict(os.environ, GITHUB_REF=self.tag(build, suffix)):
                if problem:
                    with self.assertRaisesRegex(release.CheckError, problem):
                        release.verify_app(app, self.project())
                else:
                    release.verify_app(app, self.project())
        # The number must be that of the tag.
        with mock.patch.dict(os.environ, GITHUB_REF=self.tag(106)):
            with self.assertRaisesRegex(release.CheckError, "CFBundleVersion"):
                release.verify_app(app, self.project())
        patch = mock.patch.dict(os.environ, GITHUB_REF=self.tag(106))
        patch.start()
        self.addCleanup(patch.stop)
        (app / "Info.plist").write_bytes(plistlib.dumps(dict(info, CFBundleName="stl2stp_app")))
        with self.assertRaisesRegex(release.CheckError, "CFBundleName"):
            release.verify_app(app, self.project())
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        chinese = app / "zh-Hans.lproj" / "InfoPlist.strings"
        for encoding in ("utf-8", "utf-16"):
            chinese.write_bytes('"CFBundleName" = "STEP查看器";\n"CFBundleDisplayName" = "STEP查看器";\n'.encode(encoding))
            self.assertEqual(release.localization_problems(info, app), [])
        chinese.write_text('"CFBundleName" = "STEP查看器";\n"CFBundleDisplayName" = "STL2STP";\n', encoding="utf-8")
        with self.assertRaisesRegex(release.CheckError, "zh-Hans: CFBundleDisplayName is 'STL2STP'"):
            release.verify_app(app, self.project())
        (app / "en.lproj" / "InfoPlist.strings").unlink()
        (app / "en.lproj").rmdir()
        with self.assertRaisesRegex(release.CheckError, "lproj"):
            release.verify_app(app, self.project())

    def test_the_texts_that_verify_app_looks_for_are_in_the_source(self):
        lib = release.ROOT / "lib/step"
        self.assertIn(release.TEST_PAGE_TEXT, (lib / "step_test_info.dart").read_bytes())
        self.assertIn(release.EVERY_BUILD_TEXT, (lib / "incoming_files.dart").read_bytes())


if __name__ == "__main__":
    unittest.main()
