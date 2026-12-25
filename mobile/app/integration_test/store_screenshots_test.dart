// App Store and in-app purchase review screenshots: the real app, the real
// stl2stp-core and the real pages. Test-only; nothing here ships.
//
// Not run on its own. tool/ios/store_screenshots.sh builds the app with this
// file as entry point, StoreScreenshotsTests.swift hosts it and supplies the
// StoreKit prices, and the script takes each picture with `simctl io screenshot`
// (status bar and system share sheet included) when `<name>.request` appears.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/memory_guard.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/main.dart' show createEngine, limitsFor;
import 'package:stl2stp_app/purchase/purchase.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/preview_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';

/// Shared with the script and the XCTest (simulator apps see the Mac's /tmp).
const _dir = '/tmp/stl2stp-shots';
const _sample = '$_dir/in/gear.stl';

final _taken = <String>{};

Future<void> _settle(WidgetTester tester, [int tenths = 15]) async {
  for (var i = 0; i < tenths; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _until(WidgetTester tester, bool Function() ready, String what,
    {Duration timeout = const Duration(seconds: 60)}) async {
  final end = DateTime.now().add(timeout);
  while (!ready()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('timeout waiting for $what');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _untilKey(WidgetTester tester, String key, {Duration timeout = const Duration(seconds: 60)}) =>
    _until(tester, () => find.byKey(Key(key)).evaluate().isNotEmpty, key, timeout: timeout);

Future<void> _shot(WidgetTester tester, String name) async {
  await _settle(tester);
  final request = File('$_dir/$name.request')..writeAsStringSync('');
  await _until(tester, () => !request.existsSync(), 'the screenshot $name');
  _taken.add(name);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

void main() {
  final enabled = File('$_dir/enabled');
  if (!enabled.existsSync()) return; // app launched for the plain RunnerTests
  final iap = enabled.readAsStringSync().contains('iap');

  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late AppState state;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'onboardingSeen': true,
      'language': 'en',
      'themeMode': 'light',
      // Store pictures must not show prices (App Review Guideline 2.3.7).
      for (final id in AppState.closableProCards) 'proCardClosed.$id': true,
    });
    await S.preload();
    final prefs = await SharedPreferences.getInstance();
    final purchase = createPurchaseService(prefs);
    unawaited(purchase.init());
    state = AppState(
        engine: createEngine(releaseMode: true), // the real core or an error, never the demo
        prefs: prefs,
        outputDir: Directory('$_dir/out')..createSync(recursive: true),
        purchase: purchase,
        limits: limitsFor(purchase),
        memoryBudgetBytes: await MemoryBudget.detect());
  });

  tearDownAll(() {
    final expected = {
      for (final page in ['01-result', '02-preview', '03-settings']) ...['en-$page', 'zh-$page'],
      'en-04-share',
      if (iap) ...['iap-tip-review-en', 'iap-pro-review-en'],
    };
    final problems = [
      for (final f in binding.failureMethodsDetails) '${f.methodName}: ${f.details}',
      for (final name in expected.difference(_taken)) 'missing $name',
    ];
    // Renamed into place so the XCTest never reads half a file.
    File('$_dir/result.tmp')
      ..writeAsStringSync(problems.isEmpty ? 'ok' : problems.join('\n'))
      ..renameSync('$_dir/result.txt');
  });

  /// English, then the same page in Simplified Chinese.
  Future<void> both(WidgetTester tester, String page) async {
    await _shot(tester, 'en-$page');
    state.language = 'zh';
    await _shot(tester, 'zh-$page');
    state.language = 'en';
    await _settle(tester);
  }

  Future<void> openSample(WidgetTester tester) async {
    expect(state.engine.isReal, isTrue, reason: 'stl2stp-core is not linked: ${state.engine.name}');
    await tester.pumpWidget(Stl2StpApp(state: state));
    await _untilKey(tester, 'importCard');
    unawaited(openModel(tester.element(find.byKey(const Key('importCard'))), _sample));
    await _untilKey(tester, 'convertButton');
    await _settle(tester);
  }

  Finder options() => find.descendant(of: find.byType(PreviewScreen), matching: find.byType(ListView)).last;

  /// Inside the switch only: on iPad the history beside it has "STEP" badges too,
  /// and tapping one opens a share sheet.
  Finder format(String name) =>
      find.descendant(of: find.byKey(const Key('formatSegment')), matching: find.text(name));

  Future<void> convertToStep(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('convertButton')));
    await _until(tester,
        () => find.byKey(const Key('doneTitle')).evaluate().isNotEmpty || find.byKey(const Key('errorTitle')).evaluate().isNotEmpty,
        'the conversion', timeout: const Duration(minutes: 4));
    expect(find.byKey(const Key('doneTitle')), findsOneWidget);
    final step = File(state.history.first.outputPath).readAsStringSync();
    expect(step.startsWith('ISO-10303-21;'), isTrue);
    expect(step.contains('MANIFOLD_SOLID_BREP'), isTrue);
    expect(step.contains('DEMO'), isFalse);
    expect(find.text(S.of(tester.element(find.byKey(const Key('doneTitle')))).t('x.repaired')), findsNothing,
        reason: 'the sample must be a clean model');
  }

  testWidgets('store: preview, settings, result', (tester) async {
    await openSample(tester);
    await both(tester, '02-preview');

    final format = find.byKey(const Key('formatSegment'));
    await tester.dragUntilVisible(format, options(), const Offset(0, -150));
    await tester.dragUntilVisible(find.byKey(const Key('advancedToggle')), options(), const Offset(0, -150));
    await _tap(tester, 'advancedToggle');
    await Scrollable.ensureVisible(tester.element(format), alignment: 0.08);
    await both(tester, '03-settings');

    await convertToStep(tester);
    await both(tester, '01-result');
  });

  if (iap) {
    testWidgets('IAP review: tip page and paywall before any purchase', (tester) async {
      await tester.pumpWidget(Stl2StpApp(state: state));
      await _untilKey(tester, 'settingsButton');
      // The XCTest installs its StoreKit configuration after the app has started.
      final end = DateTime.now().add(const Duration(seconds: 90));
      while (state.purchase.product?.priceLabel != r'$4.99' && DateTime.now().isBefore(end)) {
        await state.purchase.init();
        await _settle(tester, 10);
      }
      expect(state.purchase.product?.priceLabel, r'$4.99', reason: 'StoreKit returned no Pro price');
      expect(state.tips.products.map((p) => p.priceLabel), [r'$0.99']);
      expect(state.isPro, isFalse);

      await _tap(tester, 'settingsButton');
      await _tap(tester, 'supportRow');
      expect(find.textContaining(r'$0.99'), findsOneWidget);
      await _shot(tester, 'iap-tip-review-en');
      navigatorKey.currentState!.popUntil((r) => r.isFirst);
      await _settle(tester);

      await openSample(tester);
      await tester.dragUntilVisible(find.byKey(const Key('formatSegment')), options(), const Offset(0, -150));
      await tester.tap(format('IGES'));
      await _settle(tester);
      await _tap(tester, 'convertButton');
      await _untilKey(tester, 'proTitle');
      await _settle(tester);
      expect(find.textContaining(r'$4.99'), findsOneWidget);
      expect(find.text('Restore Purchases'), findsOneWidget);
      final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
      for (final key in ['proTitle', 'buyButton', 'restoreButton']) {
        final r = tester.getRect(find.byKey(Key(key)));
        expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight), isTrue, reason: '$key must be on screen');
      }
      await _shot(tester, 'iap-pro-review-en');
    });
  }

  // Last: nothing on the Dart side can close the system sheet again.
  testWidgets('store: share sheet over the result', (tester) async {
    await openSample(tester);
    await tester.dragUntilVisible(find.byKey(const Key('formatSegment')), options(), const Offset(0, -150));
    await tester.tap(format('STEP'));
    await _settle(tester);
    await convertToStep(tester);
    await _settle(tester);
    final shown = File('$_dir/share-shown');
    expect(shown.existsSync(), isFalse, reason: 'a share sheet was already open');
    await tester.tap(find.byKey(const Key('shareButton')));
    // The app reports a failed share in a snackbar; the XCTest sees the system sheet.
    final failed = find.byType(SnackBar);
    await _until(tester, () => failed.evaluate().isNotEmpty || shown.existsSync(), 'the share sheet');
    expect(failed, findsNothing, reason: 'sharing failed');
    await _settle(tester, 50);
    expect(failed, findsNothing, reason: 'sharing failed');
    await _shot(tester, 'en-04-share');
  });
}
