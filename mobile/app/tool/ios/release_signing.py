#!/usr/bin/env python3
"""Checks and signing setup for .github/workflows/ios-testflight.yml.

  preflight           Before anything is compiled: every secret is set, the
                      password opens the distribution certificate, the App Store
                      profile matches the bundle ID and that certificate and has
                      not expired, and the build number is new.
  check-build-number  Only the last of these, again in the macOS job: re-running
                      that job keeps the earlier preflight result.
  decode ENV PATH     Write the base64 secret in $ENV to PATH (mode 0600).
  install-profile     Check the profile and copy it where Xcode looks for it;
                      prints the installed path.
  configure-signing   Switch Runner's Release configuration of this checkout to
                      manual signing and write the export options.
  build-args          The `flutter build` arguments that the pushed tag asks for.
  verify-app APP      The archived app carries the expected identity, and the
                      page for testers only if the tag ends in -test.
  upload IPA          Send the IPA to App Store Connect with altool. After an
                      HTTP 5xx or a timeout of Apple's, the same file again.
  codemagic-build-number COUNTER LATEST
                      For codemagic.yaml: the number to build, above both App
                      Store Connect's LATEST and every number GitHub has used.

The tag in $GITHUB_REF decides what is built, from the same commit:
  ios-testflight/1.1.0-N-test  for testers, with the page of measurements
  ios-testflight/1.1.0-N       for the App Store, without it
N is the +N of pubspec.yaml; after a test build of it, N+1 is for the App Store.

Standard library plus the openssl command. Secrets come from the environment;
they are never printed, and the logs of this public repository must not carry
certificate or profile names either.
"""

import argparse
import base64
import datetime
import json
import os
import plistlib
import re
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from xml.parsers.expat import ExpatError

ROOT = Path(__file__).resolve().parents[2]  # mobile/app
BUNDLE_ID = "com.stl2stp.stl2stpApp"
RELEASE_VERSION = "1.1.0"
# 1.0.2 (105) is uploaded. App Store Connect is asked too; this holds even if
# its answer misses a build.
UPLOADED_BUILD = 105
# Under the icon. iOS takes the English name for every other language.
APP_NAMES = {"en": "STEP Viewer", "zh-Hans": "STEP查看器"}
LANGUAGES = tuple(APP_NAMES)
ASC_SECRETS = ("ASC_API_KEY_P8_BASE64", "ASC_API_KEY_ID", "ASC_API_ISSUER_ID")
SECRET_NAMES = ("IOS_DIST_P12_BASE64", "IOS_DIST_P12_PASSWORD", "IOS_PROFILE_BASE64") + ASC_SECRETS
RUNNER_RELEASE_ID = "97C147071CF9000F007C117D"
ASC_API = "https://api.appstoreconnect.apple.com/v1/"


TAG_PREFIX = "refs/tags/ios-testflight/"
TEST_DEFINE = "--dart-define=STL2STP_TEST_INFO=true"
# In the compiled Dart code: a text of the page for testers (lib/step/step_test_info.dart),
# and one that every build has (lib/step/incoming_files.dart).
TEST_PAGE_TEXT = b"Turn for 10 s"
EVERY_BUILD_TEXT = b"stl2stp/files"


class CheckError(Exception):
    pass


def require_env(names):
    missing = [name for name in names if not os.environ.get(name, "").strip()]
    if missing:
        raise CheckError("secrets not set: %s" % ", ".join(missing))


def decode_secret(name):
    require_env([name])
    try:
        return base64.b64decode("".join(os.environ[name].split()), validate=True)
    except ValueError:
        raise CheckError("%s is not valid base64" % name) from None


def write_private(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as handle:
        handle.write(data)


def openssl(args, data=None):
    return subprocess.run(["openssl", *args], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def _pem_blocks(text, label):
    pattern = rb"-----BEGIN %s-----.*?-----END %s-----" % (label, label)
    return re.findall(pattern, text, re.S)


def open_p12(path):
    """DER certificates of the .p12 that come with their private key. openssl
    reads the password from $IOS_DIST_P12_PASSWORD; the key only passes
    through pipes."""
    base = ["pkcs12", "-in", str(path), "-passin", "env:IOS_DIST_P12_PASSWORD"]
    # -legacy: Keychain Access exports still use RC2/3DES, which OpenSSL 3 hides.
    for extra in ([], ["-legacy"]):
        certs = openssl(base + ["-nokeys"] + extra)
        keys = openssl(base + ["-nocerts", "-nodes"] + extra)
        if certs.returncode == 0 and keys.returncode == 0:
            break
    else:
        raise CheckError("IOS_DIST_P12_PASSWORD does not open the certificate (or it is not a .p12)")
    public_keys = set()
    for label in (b"PRIVATE KEY", b"RSA PRIVATE KEY"):
        for block in _pem_blocks(keys.stdout, label):
            public_keys.add(openssl(["pkey", "-pubout"], block).stdout)
    usable = []
    for block in _pem_blocks(certs.stdout, b"CERTIFICATE"):
        if openssl(["x509", "-noout", "-pubkey"], block).stdout in public_keys:
            if openssl(["x509", "-noout", "-checkend", "0"], block).returncode != 0:
                raise CheckError("the distribution certificate has expired")
            usable.append(openssl(["x509", "-outform", "DER"], block).stdout)
    if not usable:
        raise CheckError("the .p12 holds no certificate with its private key")
    return usable


def read_profile(path):
    result = openssl(["cms", "-verify", "-noverify", "-inform", "DER", "-in", str(path)])
    if result.returncode != 0:
        raise CheckError("IOS_PROFILE_BASE64 is not a provisioning profile")
    try:
        return plistlib.loads(result.stdout)
    except (plistlib.InvalidFileException, ValueError):
        raise CheckError("the provisioning profile has no readable plist") from None


def team_id(profile):
    teams = profile.get("TeamIdentifier") or [""]
    return str(teams[0])


def check_profile(profile, certificates=None, now=None):
    """Raise unless this is a current App Store profile for the app. With
    `certificates`, one of them must be listed in the profile."""
    now = now or datetime.datetime.utcnow()
    errors = []
    entitlements = profile.get("Entitlements") or {}
    team = team_id(profile)
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        errors.append("profile has no team ID")
    if entitlements.get("application-identifier") != "%s.%s" % (team, BUNDLE_ID):
        errors.append("profile is not for %s" % BUNDLE_ID)
    if "ProvisionedDevices" in profile or profile.get("ProvisionsAllDevices") or entitlements.get("get-task-allow"):
        errors.append("profile is not an App Store profile")
    expires = profile.get("ExpirationDate")
    if not isinstance(expires, datetime.datetime) or expires <= now:
        errors.append("profile has expired (%s)" % expires)
    if certificates is not None and not set(certificates) & set(profile.get("DeveloperCertificates") or []):
        errors.append("profile does not include the certificate in the .p12")
    # Both end up in a path or in project.pbxproj.
    for key in ("Name", "UUID"):
        if not re.fullmatch(r"[A-Za-z0-9 ._()-]+", str(profile.get(key, ""))):
            errors.append("profile %s is missing or has unexpected characters" % key)
    if errors:
        raise CheckError("; ".join(errors))


def pubspec_build_number(root=ROOT):
    text = (Path(root) / "pubspec.yaml").read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([0-9.]+)\+([1-9][0-9]*)\s*$", text, re.M)
    if not match or match.group(1) != RELEASE_VERSION:
        raise CheckError("pubspec.yaml: version must be %s+<build number>" % RELEASE_VERSION)
    return int(match.group(2))


def tagged_build(ref=None, root=ROOT):
    """(build number, for testers) of the tag. Anything but an exact tag fails,
    so a typing error cannot turn into the other kind of build."""
    ref = os.environ.get("GITHUB_REF", "") if ref is None else ref
    first = pubspec_build_number(root)
    match = re.fullmatch(re.escape(TAG_PREFIX + RELEASE_VERSION) + r"-([1-9][0-9]*)(-test)?", ref)
    if not match:
        raise CheckError("not a release tag: %r; expected ios-testflight/%s-%d-test or ios-testflight/%s-%d"
                         % (ref, RELEASE_VERSION, first, RELEASE_VERSION, first + 1))
    build, test = int(match.group(1)), bool(match.group(2))
    # The commit's own number, or the next one for the App Store build after it.
    allowed = (first,) if test else (first, first + 1)
    if build not in allowed:
        raise CheckError("%s build %d does not fit pubspec.yaml's +%d" % ("test" if test else "App Store", build, first))
    return build, test


def build_args(ref=None, root=ROOT):
    build, test = tagged_build(ref, root)
    return ["--build-number=%d" % build] + ([TEST_DEFINE] if test else [])


def _b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_to_raw_signature(der):
    """ECDSA P-256: openssl writes SEQUENCE{INTEGER r, INTEGER s}, JWT wants r||s."""
    out, index = b"", 2
    for _ in range(2):
        length = der[index + 1]
        value = der[index + 2 : index + 2 + length]
        out += value.lstrip(b"\x00").rjust(32, b"\x00")
        index += 2 + length
    return out


def asc_token(key_path, key_id, issuer_id, now=None):
    now = int(now or time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer_id, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = b".".join(_b64url(json.dumps(part, separators=(",", ":")).encode()) for part in (header, claims))
    result = openssl(["dgst", "-sha256", "-sign", str(key_path)], signing_input)
    if result.returncode != 0:
        raise CheckError("ASC_API_KEY_P8_BASE64 is not a usable .p8 key")
    return (signing_input + b"." + _b64url(der_to_raw_signature(result.stdout))).decode()


def fetch_json(url, token):
    request = urllib.request.Request(url, headers={"Authorization": "Bearer " + token})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        hint = " (check the three ASC_API secrets)" if error.code == 401 else ""
        raise CheckError("App Store Connect returned HTTP %d%s" % (error.code, hint)) from None
    except (OSError, ValueError) as error:
        raise CheckError("App Store Connect request failed: %s" % error) from None


def latest_build_number(token, fetch=fetch_json):
    """Highest CFBundleVersion over all versions of the app."""
    query = urllib.parse.urlencode({"filter[bundleId]": BUNDLE_ID, "fields[apps]": "bundleId"})
    # The filter also matches longer IDs with this prefix.
    apps = [app["id"] for app in fetch(ASC_API + "apps?" + query, token).get("data") or []
            if (app.get("attributes") or {}).get("bundleId") == BUNDLE_ID]
    if len(apps) != 1:
        raise CheckError("this API key does not see the App Store Connect app %s" % BUNDLE_ID)
    query = urllib.parse.urlencode({"filter[app]": apps[0], "fields[builds]": "version", "limit": 200})
    url = ASC_API + "builds?" + query
    numbers = []
    while url:
        page = fetch(url, token)
        for build in page.get("data") or []:
            version = str((build.get("attributes") or {}).get("version"))
            if not re.fullmatch(r"[0-9]+", version):
                raise CheckError("unexpected build number in App Store Connect: %r" % version)
            numbers.append(int(version))
        url = (page.get("links") or {}).get("next")
    if not numbers:
        # The app already has builds, so an empty answer is wrong.
        raise CheckError("App Store Connect listed no builds for %s" % BUNDLE_ID)
    return max(numbers)


def codemagic_build_number(counter, latest, root=ROOT):
    """GitHub uploads pubspec's +N and the number after it, so staying above both
    also covers an upload that App Store Connect does not list yet."""
    if not re.fullmatch(r"[1-9][0-9]*", latest):
        # The app has builds, so an empty or odd answer is a failed lookup.
        raise CheckError("no latest build number from App Store Connect: %r" % latest)
    return max(counter, int(latest) + 1, pubspec_build_number(root) + 2)


def check_asc_ids():
    """altool gets these exactly as stored, so a stray newline or space must
    fail here rather than be trimmed for the check only."""
    require_env(ASC_SECRETS)
    for name, pattern in (("ASC_API_KEY_ID", r"[A-Z0-9]+"), ("ASC_API_ISSUER_ID", r"[0-9a-fA-F-]{36}")):
        if not re.fullmatch(pattern, os.environ[name]):
            raise CheckError("%s is malformed (stray space or newline?); set the secret again" % name)


def check_build_number(fetch=fetch_json, root=ROOT):
    check_asc_ids()
    build, test = tagged_build(root=root)
    if build <= UPLOADED_BUILD:
        raise CheckError("build number %d is not above %d, which is uploaded" % (build, UPLOADED_BUILD))
    with tempfile.TemporaryDirectory() as scratch:  # mode 0700, removed on exit
        p8 = Path(scratch) / "asc.p8"
        write_private(p8, decode_secret("ASC_API_KEY_P8_BASE64"))
        token = asc_token(p8, os.environ["ASC_API_KEY_ID"], os.environ["ASC_API_ISSUER_ID"])
        latest = latest_build_number(token, fetch)
    if build <= latest:
        raise CheckError("build number %d is not above App Store Connect's %d; raise it in pubspec.yaml" % (build, latest))
    print("OK build number %d is above App Store Connect's %d; %s"
          % (build, latest, "for testers" if test else "for the App Store"))


def preflight(fetch=fetch_json, root=ROOT):
    require_env(SECRET_NAMES)
    check_asc_ids()
    with tempfile.TemporaryDirectory() as scratch:
        p12, profile_path = (Path(scratch) / name for name in ("dist.p12", "app.mobileprovision"))
        write_private(p12, decode_secret("IOS_DIST_P12_BASE64"))
        write_private(profile_path, decode_secret("IOS_PROFILE_BASE64"))
        certificates = open_p12(p12)
        print("OK certificate opens, has its private key and has not expired")
        profile = read_profile(profile_path)
        check_profile(profile, certificates)
        print("OK App Store profile matches %s and the certificate; expires %s"
              % (BUNDLE_ID, profile["ExpirationDate"].date()))
    check_build_number(fetch, root)


def install_profile(home=None):
    data = decode_secret("IOS_PROFILE_BASE64")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "app.mobileprovision"
        write_private(source, data)
        profile = read_profile(source)
    check_profile(profile)
    # Xcode 16 and later read profiles from here.
    target = Path(home or Path.home()) / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    target = target / ("%s.mobileprovision" % profile["UUID"])
    write_private(target, data)
    return target, profile


def configure_signing(pbxproj, profile_name, team):
    """project.pbxproj text with Runner's Release configuration signed
    manually. Pods and tests must not get the profile, so nothing else
    changes."""
    pattern = r"(\t\t%s /\* Release \*/ = \{\s*isa = XCBuildConfiguration;.*?buildSettings = \{\n)(.*?)(\n\t\t\t\};)" % RUNNER_RELEASE_ID
    match = re.search(pattern, pbxproj, re.S)
    if not match or "PRODUCT_BUNDLE_IDENTIFIER = %s;" % BUNDLE_ID not in match.group(2):
        raise CheckError("project.pbxproj: Runner Release configuration not found")
    if re.search(r"CODE_SIGN_STYLE|PROVISIONING_PROFILE|CODE_SIGN_IDENTITY|DEVELOPMENT_TEAM", match.group(2)):
        raise CheckError("project.pbxproj: Runner Release already has signing settings")
    settings = "".join("\t\t\t\t%s;\n" % line for line in (
        '"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Distribution"',
        "CODE_SIGN_STYLE = Manual",
        "DEVELOPMENT_TEAM = %s" % team,
        'PROVISIONING_PROFILE_SPECIFIER = "%s"' % profile_name,
    ))
    return pbxproj[: match.start(2)] + settings + pbxproj[match.start(2) :]


def export_options(profile_name, team):
    return {
        "method": "app-store-connect",
        "destination": "export",
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {BUNDLE_ID: profile_name},
        # Keep the build number that preflight checked.
        "manageAppVersionAndBuildNumber": False,
        "uploadSymbols": True,
    }


def localization_problems(info, folder):
    """The App Store lists the languages of the .lproj folders, and iOS falls back
    to the development region. `folder` is the built .app, or ios/Runner."""
    problems = []
    if info.get("CFBundleDevelopmentRegion") != "en":
        problems.append("CFBundleDevelopmentRegion is %r, not 'en'" % info.get("CFBundleDevelopmentRegion"))
    if sorted(info.get("CFBundleLocalizations", [])) != list(LANGUAGES):
        problems.append("CFBundleLocalizations is %r, not %r" % (info.get("CFBundleLocalizations"), list(LANGUAGES)))
    found = sorted(p.name[:-len(".lproj")] for p in Path(folder).glob("*.lproj") if p.name != "Base.lproj")
    if found != list(LANGUAGES):
        problems.append(".lproj folders are %r, not %r" % (found, list(LANGUAGES)))
    missing = [l for l in found if not (Path(folder) / (l + ".lproj") / "InfoPlist.strings").is_file()]
    if missing:
        problems.append("InfoPlist.strings missing for %r" % missing)
    for language in sorted(set(found) & set(LANGUAGES) - set(missing)):
        strings = read_strings(Path(folder) / (language + ".lproj") / "InfoPlist.strings")
        for key in ("CFBundleDisplayName", "CFBundleName"):
            if strings.get(key) != APP_NAMES[language]:
                problems.append("%s: %s is %r, not %r" % (language, key, strings.get(key), APP_NAMES[language]))
    return problems


def read_strings(path):
    """A .strings file: text in the source, a binary plist (or UTF-16) in a built app."""
    data = Path(path).read_bytes()
    try:
        return plistlib.loads(data)
    except (plistlib.InvalidFileException, ValueError, ExpatError):
        text = data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8")
        return dict(re.findall(r'^\s*"?([^"=]+?)"?\s*=\s*"([^"]*)";', text, re.M))


def check_test_page(app, wanted):
    """Looks into the compiled Dart code, so it holds however the app was built."""
    code = (Path(app) / "Frameworks/App.framework/App").read_bytes()
    if EVERY_BUILD_TEXT not in code:
        raise CheckError("cannot tell whether the page for testers is in the app: no known text found")
    found = TEST_PAGE_TEXT in code
    if found != wanted:
        raise CheckError("the page for testers is %s this build" % ("missing in" if wanted else "in"))
    print("OK the page for testers is %s" % ("in this test build" if found else "not in this App Store build"))


def verify_app(app, root=ROOT):
    build, test = tagged_build(root=root)
    info = plistlib.loads((Path(app) / "Info.plist").read_bytes())
    expected = {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleName": APP_NAMES["en"],
        "CFBundleDisplayName": APP_NAMES["en"],
        "CFBundleShortVersionString": RELEASE_VERSION,
        "CFBundleVersion": str(build),
        "ITSAppUsesNonExemptEncryption": False,
    }
    wrong = ["%s is %r, not %r" % (k, info.get(k), v) for k, v in expected.items() if info.get(k) != v]
    if wrong:
        raise CheckError("; ".join(wrong))
    problems = localization_problems(info, app)
    if problems:
        raise CheckError("; ".join(problems))
    check_test_page(app, test)
    print("OK %s %s (%s)" % (BUNDLE_ID, RELEASE_VERSION, info["CFBundleVersion"]))


UPLOAD_RETRIES = 3
UPLOAD_PAUSE = 60  # seconds
# An upload takes about 2.5 minutes. Four of these and the pauses still fit in the job.
UPLOAD_TIMEOUT = 15 * 60
_REFUSED = re.compile(r"ITMS-\d+|status code: 4\d\d|\(4\d\d\) HTTP|already been (?:used|uploaded)|previously uploaded", re.I)
_TRANSIENT = re.compile(r"status code: 5\d\d|\(5\d\d\) HTTP|\bHTTP(?: error)? 5\d\d\b|timed[ -]?out|\btime-?out\b", re.I)


def run_altool(ipa):
    """(exit status, output); None as status when it was stopped for taking too long."""
    command = ["xcrun", "altool", "--upload-app", "-f", str(ipa), "-t", "ios",
               "--apiKey", os.environ["ASC_API_KEY_ID"], "--apiIssuer", os.environ["ASC_API_ISSUER_ID"]]
    # Its own process group: xcrun's child must end too.
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        output, _ = process.communicate(timeout=UPLOAD_TIMEOUT)
        return process.returncode, output.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        output, _ = process.communicate()
        return None, output.decode("utf-8", "replace")


def upload_result(status, output):
    """"ok", "retry" or "failed"."""
    if status == 0 and not re.search(r"UPLOAD FAILED|ERROR ITMS|Failed to upload", output):  # it has exited 0 on failure
        return "ok" if re.search(r"UPLOAD SUCCEEDED|No errors uploading", output) else "failed"
    errors = "\n".join(line for line in output.splitlines() if " WARN: " not in line)
    if _REFUSED.search(errors):
        return "failed"
    return "retry" if status is None or _TRANSIENT.search(errors) else "failed"


def upload(ipa, run=run_altool, sleep=time.sleep):
    check_asc_ids()
    for attempt in range(1 + UPLOAD_RETRIES):
        if attempt:
            print("Apple's server did not answer; retry %d of %d in %d s" % (attempt, UPLOAD_RETRIES, UPLOAD_PAUSE), flush=True)
            sleep(UPLOAD_PAUSE)
        status, output = run(ipa)
        print(output, flush=True)
        result = upload_result(status, output)
        if result == "ok":
            print("OK uploaded")
            return
        if result == "failed":
            break
    ended = "stopped after %d s" % UPLOAD_TIMEOUT if status is None else "altool exit %d" % status
    hint = ("; an earlier attempt may have arrived all the same, so look for this build in App Store Connect "
            "before building again") if attempt else ""
    raise CheckError("upload (%s)%s" % (ended, hint))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command")
    sub.required = True
    sub.add_parser("preflight")
    sub.add_parser("check-build-number")
    sub.add_parser("build-args")
    d = sub.add_parser("decode")
    d.add_argument("env")
    d.add_argument("path", type=Path)
    sub.add_parser("install-profile")
    c = sub.add_parser("configure-signing")
    c.add_argument("--profile", type=Path, required=True, help="installed .mobileprovision")
    c.add_argument("--export-options", type=Path, required=True)
    v = sub.add_parser("verify-app")
    v.add_argument("app", type=Path)
    u = sub.add_parser("upload")
    u.add_argument("ipa", type=Path)
    m = sub.add_parser("codemagic-build-number")
    m.add_argument("counter", type=int)
    m.add_argument("latest")
    args = parser.parse_args(argv)

    try:
        if args.command == "preflight":
            preflight()
        elif args.command == "check-build-number":
            check_build_number()
        elif args.command == "build-args":
            print("\n".join(build_args()))
        elif args.command == "decode":
            write_private(args.path, decode_secret(args.env))
        elif args.command == "install-profile":
            print(install_profile()[0])
        elif args.command == "codemagic-build-number":
            print(codemagic_build_number(args.counter, args.latest))
        elif args.command == "upload":
            upload(args.ipa)
        elif args.command == "verify-app":
            verify_app(args.app)
        else:
            profile = read_profile(args.profile)
            project = ROOT / "ios/Runner.xcodeproj/project.pbxproj"
            text = configure_signing(project.read_text(encoding="utf-8"), profile["Name"], team_id(profile))
            project.write_text(text, encoding="utf-8")
            args.export_options.write_bytes(plistlib.dumps(export_options(profile["Name"], team_id(profile))))
            print("Runner Release signs manually")
    except CheckError as error:
        print("FAIL %s" % error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
