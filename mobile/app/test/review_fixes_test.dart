// Regression tests for the pre-release review of 7c91b37.
import 'dart:async';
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
import 'package:stl2stp_app/screens/batch_screen.dart';
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/paywall_screen.dart';
import 'package:stl2stp_app/screens/preview_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/state/history.dart';

import 'tip_test.dart' show FakeNative;

/// Records requests; each conversion ends with [answer] (or throws it).
class _Engine extends DemoEngine {
  _Engine({this.faces = 100}) : super(stepDelay: Duration.zero);
  final int faces;
  final requests = <ConvertRequest>[];
  Completer<void>? gate;
  Object? throws;

  @override
  Future<MeshInfo> inspect(String path) async => _info(faces, path);

  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    requests.add(request);
    await gate?.future;
    if (throws != null) throw throws!;
    File(request.outputPath).writeAsStringSync('x');
    return ConvertResult(status: CoreStatus.ok, outputPath: request.outputPath, verified: true);
  }
}

MeshInfo _info(int faces, [String path = '/tmp/x.stl']) => MeshInfo(
    path: path, fileName: path.split('/').last, fileSize: 1, faces: faces, vertices: 1, edges: 1,
    min: const [0, 0, 0], max: const [1, 1, 1], isAscii: false);

const _iges = ConvertSettings(format: ExportFormat.iges);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
  });

  Future<AppState> makeState(WidgetTester tester, _Engine engine,
      {bool pro = false, int budget = 1 << 40, PurchaseService Function(SharedPreferences)? store}) async {
    SharedPreferences.setMockInitialValues({
      'onboardingSeen': true,
      'language': 'en',
      if (pro) ...{'mock.proOwned': true, 'mock.proActive': true, 'store.proActive': true},
    });
    final p = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('stl2stp_review');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return AppState(
        engine: engine,
        prefs: p,
        outputDir: dir,
        purchase: store?.call(p) ?? MockPurchaseService(p, priceLabel: r'$4.99', delay: Duration.zero),
        limits: FreeTierLimits.release,
        memoryBudgetBytes: budget);
  }

  Future<void> openPreview(WidgetTester tester, AppState state, int faces, ConvertSettings settings) async {
    await tester.pumpWidget(Stl2StpApp(
        state: state, homeOverride: PreviewScreen(model: LoadedModel(_info(faces), null), initialSettings: settings)));
    await tester.pumpAndSettle();
  }

  final paywall = find.byKey(const Key('proTitle'));
  final convert = find.byKey(const Key('convertButton'));

  group('1. nobody is asked to pay for a file this device cannot convert', () {
    testWidgets('preview: 1.5 M faces on a 1.5 GB budget is refused before any paywall', (tester) async {
      final e = _Engine();
      await openPreview(tester, await makeState(tester, e, budget: 1500 * 1000 * 1000), 1500000, const ConvertSettings());
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(paywall, findsNothing);
      expect(find.byKey(const Key('memoryDialog')), findsOneWidget);
      expect(find.byKey(const Key('memoryContinue')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(paywall, findsNothing);
      expect(e.requests, isEmpty);
    });

    testWidgets('preview: a file that fits still gets the paywall', (tester) async {
      await openPreview(tester, await makeState(tester, _Engine()), 100, _iges);
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(paywall, findsOneWidget);
    });

    Future<void> openBatch(WidgetTester tester, AppState state) async {
      final f = File('${state.outputDir.path}/big.stl')..writeAsStringSync('x');
      await tester.pumpWidget(Stl2StpApp(state: state, homeOverride: BatchScreen(paths: [f.path])));
      await tester.pumpAndSettle();
    }

    testWidgets('batch: files that cannot fit are named and Start stays off', (tester) async {
      final e = _Engine(faces: 1500000);
      await openBatch(tester, await makeState(tester, e, budget: 1500 * 1000 * 1000));
      expect(find.textContaining('Not enough memory'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('batchStart'))).onPressed, isNull);
      expect(paywall, findsNothing);
    });

    testWidgets('batch: a free user with a file that fits gets the paywall at Start', (tester) async {
      final e = _Engine();
      await openBatch(tester, await makeState(tester, e));
      await tester.tap(find.byKey(const Key('batchStart')));
      await tester.pumpAndSettle();
      expect(paywall, findsOneWidget);
      expect(e.requests, isEmpty);
    });
  });

  group('2. success means Pro is on', () {
    late FakeNative native;
    late IosStoreService store;
    setUp(() async {
      native = FakeNative();
      SharedPreferences.setMockInitialValues({});
      store = IosStoreService(await SharedPreferences.getInstance());
      await store.init();
    });
    tearDown(() {
      store.dispose();
      native.dispose();
    });

    test('no event arrives: the entitlement in the reply is applied before the result', () async {
      native.buyProReply = {'outcome': 'success', 'pro': true};
      final r = await store.buyPro();
      expect((r.outcome, r.unlocked, store.isPro), (PurchaseOutcome.success, true, true));
    });

    test('paid but StoreKit does not list it yet: never success', () async {
      for (final reply in ['success', 'notActive']) {
        native.buyProReply = {'outcome': reply, 'pro': false};
        final r = await store.buyPro();
        expect((r.outcome.name, r.unlocked, store.isPro), ('notActive', false, false), reason: reply);
      }
    });

    test('restore: "restored" without the entitlement is not a success either', () async {
      native.restoreReply = {'outcome': 'restored', 'pro': false};
      final r = await store.restore();
      expect((r.outcome.name, r.unlocked, store.isPro), ('notActive', false, false));
    });
  });

  testWidgets('2. the paywall stays and says to restore later, not to pay again', (tester) async {
    final native = FakeNative()..buyProReply = {'outcome': 'success', 'pro': false};
    addTearDown(native.dispose);
    final state = await makeState(tester, _Engine(), store: IosStoreService.new);
    await tester.pumpWidget(Stl2StpApp(state: state, homeOverride: const PaywallScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('buyButton')));
    await tester.pumpAndSettle();
    expect(paywall, findsOneWidget);
    expect(find.textContaining('Restore Purchases later'), findsOneWidget);
    expect(find.textContaining('no need to pay again'), findsOneWidget);
  });

  group('3. the entitlement when the conversion starts', () {
    testWidgets('cached Pro waits for StoreKit; a refund it could not save is seen', (tester) async {
      final native = FakeNative()..startGate = Completer();
      addTearDown(native.dispose);
      final e = _Engine();
      final state = await makeState(tester, e, pro: true, store: IosStoreService.new);
      unawaited(state.purchase.init());
      await openPreview(tester, state, 100, _iges);
      expect(state.isPro, isTrue, reason: 'only the cache so far');
      await tester.tap(convert);
      await tester.pump(const Duration(milliseconds: 100));
      expect(e.requests, isEmpty, reason: 'no paid conversion on the cache alone');
      native.startGate!.complete();
      await tester.pumpAndSettle();
      expect(e.requests, isEmpty);
      expect(paywall, findsOneWidget);
    });

    testWidgets('StoreKit says Pro although the cache does not: no paywall flash', (tester) async {
      final native = FakeNative()
        ..startGate = Completer()
        ..startReply = {'type': 'pro', 'pro': true};
      addTearDown(native.dispose);
      final e = _Engine();
      final state = await makeState(tester, e, store: IosStoreService.new);
      unawaited(state.purchase.init());
      await openPreview(tester, state, 100, _iges);
      await tester.tap(convert);
      await tester.pump(const Duration(milliseconds: 100));
      expect(paywall, findsNothing);
      native.startGate!.complete();
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(1));
    });

    testWidgets('the query fails: a real Pro user is not locked out', (tester) async {
      final native = FakeNative()..failStart = true;
      addTearDown(native.dispose);
      final e = _Engine();
      final state = await makeState(tester, e, pro: true, store: IosStoreService.new);
      unawaited(state.purchase.init());
      await openPreview(tester, state, 100, _iges);
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(1));
    });

    testWidgets('the query never answers: Pro continues after the time limit', (tester) async {
      final native = FakeNative()..startGate = Completer();
      addTearDown(native.dispose);
      final e = _Engine();
      final state = await makeState(tester, e, pro: true, store: IosStoreService.new);
      unawaited(state.purchase.init());
      await openPreview(tester, state, 100, _iges);
      await tester.tap(convert);
      await tester.tap(convert); // a second tap while waiting starts nothing extra
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(1));
    });

    testWidgets('revoked between the tap and the first frame: the engine is not started', (tester) async {
      final e = _Engine();
      final state = await makeState(tester, e, pro: true);
      await openPreview(tester, state, 100, _iges);
      await tester.tap(convert);
      await (state.purchase as MockPurchaseService).reset();
      await tester.pumpAndSettle();
      expect(e.requests, isEmpty);
      expect(convert, findsOneWidget, reason: 'back on the preview');
      expect(find.textContaining('Pro status changed'), findsOneWidget);
    });

    testWidgets('revoked, but the settings are free: runs with the free face limit', (tester) async {
      final e = _Engine();
      final state = await makeState(tester, e, pro: true);
      await openPreview(tester, state, 100, const ConvertSettings());
      await tester.tap(convert);
      await (state.purchase as MockPurchaseService).reset();
      await tester.pumpAndSettle();
      expect(e.requests.single.maxFaces, FreeTierLimits.freeMaxTriangles);
    });
  });

  group('4. a finished file is never lost', () {
    testWidgets('the page was replaced (iPad): the result is in the history', (tester) async {
      final e = _Engine()..gate = Completer();
      final state = await makeState(tester, e);
      await openPreview(tester, state, 100, const ConvertSettings());
      await tester.tap(convert);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      unawaited(navigatorKey.currentState!
          .pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => const Scaffold()), (_) => false));
      await tester.pumpAndSettle();
      e.gate!.complete();
      await tester.pumpAndSettle();
      expect(state.history, hasLength(1));
      expect(state.history.single.exists, isTrue);
    });

    testWidgets('the history cannot be written: the result page still opens', (tester) async {
      final state = await makeState(tester, _Engine());
      Directory('${state.outputDir.path}/history.json').createSync();
      await openPreview(tester, state, 100, const ConvertSettings());
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doneTitle')), findsOneWidget);
      expect(state.history, hasLength(1));
    });

    testWidgets('the engine throws: error page, not an endless progress page', (tester) async {
      final state = await makeState(tester, _Engine()..throws = StateError('boom'));
      await openPreview(tester, state, 100, const ConvertSettings());
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('errorTitle')), findsOneWidget);
    });

    test('a failed write leaves the previous history file intact', () {
      final dir = Directory.systemTemp.createTempSync('stl2stp_hist');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = HistoryStore(File('${dir.path}/history.json'));
      HistoryEntry entry(String name) => HistoryEntry(
          outputPath: '/o/$name', format: ExportFormat.step, bytes: 1, time: DateTime(2026), sourceName: name,
          settings: const ConvertSettings());
      store.save([entry('old.step')]);
      Directory('${dir.path}/history.json.tmp').createSync(); // the new file cannot be written
      expect(() => store.save([entry('new.step')]), throwsA(isA<FileSystemException>()));
      expect(store.load().single.fileName, 'old.step');
    });
  });

  group('6. the result page says what was written', () {
    Future<void> openDone(WidgetTester tester, ConvertSettings s, ConvertResult r) async {
      await tester.pumpWidget(Stl2StpApp(
          state: await makeState(tester, _Engine()),
          homeOverride: DoneScreen(
              request: ConvertRequest(inputPath: '/a.stl', outputPath: r.outputPath, settings: s, faces: 12),
              result: r,
              bytes: 1)));
      await tester.pumpAndSettle();
    }

    testWidgets('skipped triangles: no "?" for a number the core does not report', (tester) async {
      await openDone(tester, const ConvertSettings(),
          const ConvertResult(status: 1, outputPath: '/o/a.step', warnings: [CoreStatus.warningPartial]));
      expect(find.textContaining('?'), findsNothing);
      expect(find.textContaining('were skipped'), findsOneWidget);
    });

    testWidgets('closed IGES is a solid', (tester) async {
      await openDone(tester, _iges,
          const ConvertResult(status: 0, outputPath: '/o/a.igs', topology: Topology(solids: 7, faces: 12)));
      expect(find.text('7'), findsOneWidget);
      expect(find.textContaining('surfaces'), findsNothing);
    });

    testWidgets('open IGES is surfaces', (tester) async {
      await openDone(
          tester,
          _iges,
          const ConvertResult(
              status: 3, outputPath: '/o/a.igs', topology: Topology(faces: 10), warnings: [CoreStatus.warningNotSolid]));
      expect(find.textContaining('surfaces'), findsOneWidget);
    });
  });
}
