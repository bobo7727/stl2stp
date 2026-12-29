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
        }
        env.update(changes)
        return mock.patch.dict(os.environ, env)

    def project(self, build=105, version=release.RELEASE_VERSION):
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

    def preflight(self, latest=104, build=105, **env):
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
        self.assertFails("not above App Store Connect", build=105, latest=105)
        self.assertFails("not above App Store Connect", build=105, latest=200)

    def test_marketing_version_is_fixed(self):
        with self.assertRaisesRegex(release.CheckError, "version must be"):
            release.pubspec_build_number(self.project(version="1.0.0"))

    def test_this_checkout_has_a_new_build_number(self):
        self.assertGreater(release.pubspec_build_number(), release.UPLOADED_BUILD)

    def test_codemagic_number_is_above_github_and_app_store_connect(self):
        root = self.project(build=110)
        self.assertEqual(release.codemagic_build_number(105, "102", root), 111)  # GitHub's 110 not listed yet
        self.assertEqual(release.codemagic_build_number(105, "200", root), 201)
        self.assertEqual(release.codemagic_build_number(300, "200", root), 300)
        for latest in ("", "None", "0"):
            with self.assertRaisesRegex(release.CheckError, "no latest build number"):
                release.codemagic_build_number(105, latest, root)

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
        info = {"CFBundleIdentifier": release.BUNDLE_ID, "CFBundleName": "STL2STP",
                "CFBundleDisplayName": "STL2STP", "CFBundleShortVersionString": release.RELEASE_VERSION,
                "CFBundleVersion": "105", "ITSAppUsesNonExemptEncryption": False,
                "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "zh-Hans"]}
        for language in release.LANGUAGES:
            (app / (language + ".lproj")).mkdir(exist_ok=True)
            (app / (language + ".lproj") / "InfoPlist.strings").write_bytes(b"x")
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        with mock.patch("sys.stdout"):
            release.verify_app(app, self.project())
        (app / "Info.plist").write_bytes(plistlib.dumps(dict(info, CFBundleName="stl2stp_app")))
        with self.assertRaisesRegex(release.CheckError, "CFBundleName"):
            release.verify_app(app, self.project())
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        (app / "en.lproj" / "InfoPlist.strings").unlink()
        (app / "en.lproj").rmdir()
        with self.assertRaisesRegex(release.CheckError, "lproj"):
            release.verify_app(app, self.project())


if __name__ == "__main__":
    unittest.main()
