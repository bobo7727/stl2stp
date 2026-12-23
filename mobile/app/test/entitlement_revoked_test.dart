// Pro can be taken away (refund) at any moment, and saving that answer can fail.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/core/engine.dart';
import 'package:stl2stp_app/core/models.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/purchase/ios_store_service.dart';
import 'package:stl2stp_app/purchase/purchase.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/preview_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';

import 'tip_test.dart' show FakeNative;

/// Fails every conversion and records the requests it was given.
class _FailingEngine extends DemoEngine {
  _FailingEngine(this.status) : super(stepDelay: Duration.zero);
  final int status;
  final requests = <ConvertRequest>[];
  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    requests.add(request);
    return ConvertResult(status: status, outputPath: request.outputPath);
  }
}

/// Like the real plugin: the in-memory value changes first, then the disk
/// write may throw.
class _FlakyPrefs implements SharedPreferences {
  _FlakyPrefs(this.memory) : disk = {...memory};
  final Map<String, Object> memory, disk;
  int failures = 0;
  @override
  bool? getBool(String key) => memory[key] as bool?;
  @override
  Future<bool> setBool(String key, bool value) async {
    memory[key] = value;
    if (failures > 0) {
      failures--;
      throw Exception('disk full');
    }
    disk[key] = value;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
  });

  group('retry after Pro was revoked on the error page', () {
    late MockPurchaseService purchase;

    Future<_FailingEngine> failOnce(WidgetTester tester,
        {required int faces, required ConvertSettings settings, FreeTierLimits limits = FreeTierLimits.release}) async {
      SharedPreferences.setMockInitialValues(
          {'onboardingSeen': true, 'language': 'zh', 'mock.proOwned': true, 'mock.proActive': true});
      final p = await SharedPreferences.getInstance();
      final dir = Directory.systemTemp.createTempSync('stl2stp_revoked');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final engine = _FailingEngine(CoreStatus.errorOcct);
      purchase = MockPurchaseService(p, priceLabel: r'$4.99', delay: Duration.zero);
      final state =
          AppState(engine: engine, prefs: p, outputDir: dir, purchase: purchase, limits: limits, memoryBudgetBytes: 1 << 40);
      final model = LoadedModel(
          MeshInfo(
              path: '/tmp/x.stl', fileName: 'x.stl', fileSize: 1, faces: faces, vertices: 1, edges: 1,
              min: const [0, 0, 0], max: const [1, 1, 1], isAscii: false),
          null);
      await tester.pumpWidget(
          Stl2StpApp(state: state, homeOverride: PreviewScreen(model: model, initialSettings: settings)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('convertButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('errorTitle')), findsOneWidget);
      expect(engine.requests, hasLength(1));
      expect(engine.requests.single.maxFaces, isNull, reason: 'was Pro at the first start');
      return engine;
    }

    Future<void> retry(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('errorPrimary')));
      await tester.pumpAndSettle();
    }

    testWidgets('IGES: paywall, the engine is not started; "use STEP" converts to a .step file', (tester) async {
      final e = await failOnce(tester, faces: 100, settings: const ConvertSettings(format: ExportFormat.iges));
      await purchase.reset();
      await retry(tester);
      expect(e.requests, hasLength(1));
      expect(find.byKey(const Key('proTitle')), findsOneWidget);

      await tester.tap(find.byKey(const Key('freeOption')));
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(2));
      expect(e.requests.last.settings.format, ExportFormat.step);
      expect(e.requests.last.outputPath, endsWith('.step'));
      expect(e.requests.last.maxFaces, FreeTierLimits.freeMaxTriangles);
    });

    testWidgets('over the free limit: paywall; "Not now" stays on the error page', (tester) async {
      final e = await failOnce(tester, faces: 60000, settings: const ConvertSettings());
      await purchase.reset();
      await retry(tester);
      expect(find.byKey(const Key('proTitle')), findsOneWidget);
      await tester.tap(find.byKey(const Key('laterButton')));
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(1));
      expect(find.byKey(const Key('errorTitle')), findsOneWidget);
    });

    testWidgets('allowed settings retry, but with the free limit on the real mesh', (tester) async {
      final e = await failOnce(tester, faces: 100, settings: const ConvertSettings());
      await purchase.reset();
      await retry(tester);
      expect(e.requests, hasLength(2));
      expect(e.requests.last.maxFaces, FreeTierLimits.freeMaxTriangles);
    });

    testWidgets('still Pro, or no limits at all: retry starts straight away', (tester) async {
      var e = await failOnce(tester, faces: 60000, settings: const ConvertSettings(format: ExportFormat.iges));
      await retry(tester);
      expect(e.requests, hasLength(2));
      expect(e.requests.last.maxFaces, isNull);

      await tester.pumpWidget(const SizedBox());
      e = await failOnce(tester,
          faces: 60000, settings: const ConvertSettings(format: ExportFormat.iges), limits: FreeTierLimits.none);
      await purchase.reset();
      await retry(tester);
      expect(e.requests, hasLength(2));
    });
  });

  group('IosStoreService when saving the entitlement fails', () {
    late FakeNative native;
    setUp(() => native = FakeNative());
    tearDown(() => native.dispose());
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

    test('unlock write throws → a later refund still turns Pro off, now and on disk', () async {
      final prefs = _FlakyPrefs({'store.proActive': false});
      final s = IosStoreService(prefs);
      native.startReply = {'type': 'pro', 'pro': false};
      await s.init();
      prefs.failures = 1;
      native.events!.success({'type': 'pro', 'pro': true});
      await settle();
      expect(s.isPro, isTrue);
      native.events!.success({'type': 'pro', 'pro': false});
      await settle();
      expect(s.isPro, isFalse);
      expect(prefs.disk['store.proActive'], isFalse);
      s.dispose();
    });

    test('refund write throws → Pro is off at once, listeners know, and the next answer saves it', () async {
      final prefs = _FlakyPrefs({'store.proActive': true});
      final s = IosStoreService(prefs);
      native.startReply = {'type': 'pro', 'pro': true};
      await s.init();
      var notified = 0;
      s.addListener(() => notified++);
      prefs.failures = 1;
      native.events!.success({'type': 'pro', 'pro': false});
      await settle();
      expect(s.isPro, isFalse);
      expect(notified, greaterThan(0));
      expect(prefs.disk['store.proActive'], isTrue, reason: 'that write failed');
      native.events!.success({'type': 'pro', 'pro': false});
      await settle();
      expect(prefs.disk['store.proActive'], isFalse);
      s.dispose();
    });

    test('refund write throws → restore can still unlock and reports it', () async {
      final prefs = _FlakyPrefs({'store.proActive': true});
      final s = IosStoreService(prefs);
      native.startReply = {'type': 'pro', 'pro': true};
      await s.init();
      prefs.failures = 1;
      native.events!.success({'type': 'pro', 'pro': false});
      await settle();
      native.restoreReply = {'outcome': 'restored', 'pro': true};
      expect((await s.restore()).outcome, PurchaseOutcome.restored);
      expect(s.isPro, isTrue);
      s.dispose();
    });
  });
}
