import 'package:flutter/material.dart';

import '../core/licenses.dart';
import '../core/links.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';

/// Open-source licences (ui-spec §4.15): OCCT (LGPL-2.1 + OCCT exception, full
/// text bundled), this app and its core (Apache-2.0), and every Flutter/Dart package via
/// [showLicensePage].
class LicensesScreen extends StatelessWidget {
  const LicensesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    TextStyle h = TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.label);
    TextStyle b = TextStyle(fontSize: 13, color: t.label2);
    Widget link(String key, String label, String url) => TextButton(
          key: Key(key),
          onPressed: () => openLinkOrCopy(context, url, copiedMessage: s.t('settings.about.link_copied')),
          child: Text(s.t(label)),
        );
    Widget url(String u) => Text(u, style: TextStyle(fontSize: 12, color: t.label2));
    return Scaffold(
      appBar: AppBar(title: Text(s.t('licenses.title'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Surface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('licenses.occt.name'), style: h),
            Text(s.t('licenses.occt.license'), style: b),
            const SizedBox(height: 8),
            Text(s.t('licenses.occt.notice'), style: b),
            const SizedBox(height: 8),
            Text(s.t('x.licenses.rebuild'), style: b),
            TextButton(
              key: const Key('occtLicenseText'),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const LicenseTextScreen(title: occtPackageName, load: loadOcctLicenseText))),
              child: Text(s.t('x.licenses.occt_text')),
            ),
            link('occtSource', 'x.licenses.occt_source', occtSourceUrl),
            url(occtSourceUrl),
            link('appSource', 'x.licenses.app_source', appSourceUrl),
            url(appSourceUrl),
          ]),
        ),
        const SizedBox(height: 12),
        Surface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('licenses.core.name'), style: h),
            Text(s.t('licenses.core.license'), style: b),
            TextButton(
              key: const Key('appLicenseText'),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => LicenseTextScreen(title: s.t('app.name'), load: loadAppLicenseText))),
              child: Text(s.t('x.licenses.app_text')),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Surface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('x.licenses.others'), style: b),
            TextButton(
              key: const Key('allLicenses'),
              onPressed: () {
                registerAppLicenses();
                showLicensePage(context: context, applicationName: s.t('app.name'));
              },
              child: Text(s.t('x.licenses.all')),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// One bundled licence text in full.
class LicenseTextScreen extends StatefulWidget {
  const LicenseTextScreen({super.key, required this.title, required this.load});
  final String title;
  final Future<String> Function() load;
  @override
  State<LicenseTextScreen> createState() => _LicenseTextScreenState();
}

class _LicenseTextScreenState extends State<LicenseTextScreen> {
  late final Future<String> _text = widget.load();
  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
      body: FutureBuilder<String>(
        future: _text,
        builder: (context, snap) => snap.hasData
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(snap.data!,
                    key: const Key('licenseBody'),
                    style: TextStyle(fontSize: 12, fontFamily: 'monospace', color: t.label)))
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
