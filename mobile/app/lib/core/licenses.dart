import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// OCCT licence files bundled from the OCCT 8.0.1 install
/// (`share/doc/opencascade/`), shown in Settings › About › 开源许可 and in
/// Flutter's licence page next to the Dart/Flutter package licences.
const occtLicenseAssets = [
  'assets/licenses/occt/LICENSE_LGPL_21.txt',
  'assets/licenses/occt/OCCT_LGPL_EXCEPTION.txt',
];
const occtPackageName = 'Open CASCADE Technology (OCCT) 8.0.1';

/// Copy of the repository's root LICENSE (Apache-2.0); a test keeps them equal.
const appLicenseAsset = 'assets/licenses/app/LICENSE.txt';
const appPackageName = 'STEP Viewer';

/// Bundled texts Flutter's own NOTICES does not cover, per component.
const _otherLicenses = {
  appPackageName: appLicenseAsset,
  '$occtPackageName – third-party code': 'assets/licenses/occt/THIRD_PARTY_NOTICES.txt',
  'Material Icons font': 'assets/licenses/fonts/MaterialIcons_LICENSE.txt',
};

bool _registered = false;

/// Adds the bundled licence texts to [LicenseRegistry] once (packages from
/// pubspec are collected by Flutter automatically).
void registerAppLicenses({AssetBundle? bundle}) {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() => occtLicenseEntries(bundle: bundle));
  LicenseRegistry.addLicense(() => otherLicenseEntries(bundle: bundle));
}

/// This app, the third-party code inside OCCT and the icon font.
Stream<LicenseEntry> otherLicenseEntries({AssetBundle? bundle}) async* {
  final b = bundle ?? rootBundle;
  for (final e in _otherLicenses.entries) {
    yield LicenseEntryWithLineBreaks([e.key], await b.loadString(e.value));
  }
}

/// The OCCT entries handed to [LicenseRegistry] (one per bundled text).
Stream<LicenseEntry> occtLicenseEntries({AssetBundle? bundle}) async* {
  final b = bundle ?? rootBundle;
  for (final asset in occtLicenseAssets) {
    yield LicenseEntryWithLineBreaks([occtPackageName], await b.loadString(asset));
  }
}

/// Both OCCT texts, LGPL first, separated by a blank line.
Future<String> loadOcctLicenseText() async {
  final parts = [for (final a in occtLicenseAssets) await rootBundle.loadString(a)];
  return parts.join('\n\n${'—' * 20}\n\n');
}

Future<String> loadAppLicenseText() => rootBundle.loadString(appLicenseAsset);
