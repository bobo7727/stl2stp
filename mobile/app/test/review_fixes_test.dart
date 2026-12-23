// Regression tests for the pre-release review of 7c91b37.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/batch/batch_runner.dart';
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

/// What a finished STEP file looks like to the app.
const _stepText = 'ISO-10303-21;\nEND-ISO-10303-21;\n';

/// Records requests; each conversion ends with [answer] (or throws it).
class _Engine extends DemoEngine {
  _Engine({this.faces = 100}) : super(stepDelay: Duration.zero);
  final int faces;
  final requests = <ConvertRequest>[];
  Completer<void>? gate;

  /// Like [gate], but after the file is written: the engine is reading it back.
  Completer<void>? verifying;

  /// Ends like this instead of ok, leaving what it wrote so far behind.
  int? failStatus;
  Object? throws;

  @override
  Future<MeshInfo> inspect(String path) async => _info(faces, path);

  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    requests.add(request);
    await gate?.future;
    if (failStatus != null || throws != null) {
      File(request.outputPath).writeAsStringSync('cut');
      Directory('${request.outputPath}.stl2stp-1-2').createSync();
      File('${request.outputPath}.stl2stp-1-2/output.tmp').writeAsStringSync('cut');
    }
    if (throws != null) throw throws!;
    if (failStatus != null) return ConvertResult(status: failStatus!, outputPath: request.outputPath);
    File(request.outputPath).writeAsStringSync(_stepText);
    await verifying?.future;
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

  group('7. nothing scrolls through under the bottom button', () {
    /// Colours of the home-indicator area (34 pt below the bar) on an iPhone.
    Future<Set<int>> bottomColours(WidgetTester tester) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      final colours = <int>{};
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final px = (await image.toByteData())!.buffer.asUint32List();
        for (var y = image.height - 30; y < image.height; y++) {
          colours.addAll(px.sublist(y * image.width, (y + 1) * image.width));
        }
      });
      return colours;
    }

    void iPhone(WidgetTester tester) {
      tester.view.physicalSize = const Size(440, 956);
      tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    }

    testWidgets('preview with the advanced settings open', (tester) async {
      final state = await makeState(tester, _Engine());
      iPhone(tester);
      await openPreview(tester, state, 100, const ConvertSettings());
      final list = find.byType(ListView).last;
      await tester.dragUntilVisible(find.byKey(const Key('advancedToggle')), list, const Offset(0, -100));
      await tester.tap(find.byKey(const Key('advancedToggle')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        expect(await bottomColours(tester), hasLength(1), reason: 'scroll step $i');
        await tester.drag(list, const Offset(0, -60));
        await tester.pump();
      }
    });

    testWidgets('batch setup with a long list', (tester) async {
      final state = await makeState(tester, _Engine());
      iPhone(tester);
      final paths = [
        for (var i = 0; i < 15; i++) (File('${state.outputDir.path}/$i.stl')..writeAsStringSync('$i')).path,
      ];
      await tester.pumpWidget(Stl2StpApp(state: state, homeOverride: BatchScreen(paths: paths)));
      await tester.pumpAndSettle();
      final list = find.byType(ListView).last;
      for (var i = 0; i < 12; i++) {
        expect(await bottomColours(tester), hasLength(1), reason: 'scroll step $i');
        await tester.drag(list, const Offset(0, -60));
        await tester.pump();
      }
    });
  });

  group('8. StoreKit that does not answer', () {
    late FakeNative native;
    late SharedPreferences p;
    IosStoreService open(WidgetTester tester) {
      final store = IosStoreService(p);
      addTearDown(store.dispose);
      addTearDown(native.dispose);
      return store;
    }

    Future<void> setUpStore({bool cached = false}) async {
      native = FakeNative()..startGate = Completer();
      SharedPreferences.setMockInitialValues({if (cached) 'store.proActive': true});
      p = await SharedPreferences.getInstance();
    }

    int starts() => native.calls.where((c) => c.method == 'start').length;

    testWidgets('restore works although start never came back', (tester) async {
      await setUpStore();
      final store = open(tester);
      unawaited(store.init());
      await tester.pump(const Duration(seconds: 6));
      native.restoreReply = {'outcome': 'restored', 'pro': true};
      PurchaseResult? r;
      unawaited(store.restore().then((v) => r = v));
      await tester.pump(const Duration(seconds: 6));
      expect((r?.outcome, store.isPro), (PurchaseOutcome.restored, true));
    });

    testWidgets('restore that hangs ends with a message; a late answer still counts', (tester) async {
      await setUpStore();
      native
        ..startGate = null
        ..restoreGate = Completer()
        ..restoreReply = {'outcome': 'restored', 'pro': true};
      final store = open(tester);
      await store.init();
      PurchaseResult? r;
      unawaited(store.restore().then((v) => r = v));
      await tester.pump(const Duration(seconds: 61));
      expect(r?.outcome, PurchaseOutcome.unavailable);
      expect(store.isPro, isFalse);
      native.restoreGate!.complete();
      await tester.pump();
      expect(store.isPro, isTrue);
    });

    testWidgets('coming back to the foreground asks again', (tester) async {
      await setUpStore();
      final store = open(tester);
      unawaited(store.init());
      await tester.pump(const Duration(seconds: 6));
      native
        ..startGate = null
        ..startReply = {'type': 'pro', 'pro': true};
      unawaited(store.refresh());
      await tester.pump(const Duration(seconds: 6));
      expect(store.isPro, isTrue);
    });

    testWidgets('only the first conversion waits; later ones go on and ask in the background', (tester) async {
      await setUpStore(cached: true);
      final store = open(tester);
      var done = 0;
      unawaited(store.confirmEntitlement().then((_) => done++));
      await tester.pump(const Duration(seconds: 4));
      expect(done, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(done, 1);
      unawaited(store.confirmEntitlement().then((_) => done++));
      await tester.pump(const Duration(milliseconds: 1));
      expect(done, 2, reason: 'no second wait');
      expect(starts(), 2, reason: 'asked again');
      native
        ..startGate = null
        ..startReply = {'type': 'pro', 'pro': false};
      await tester.pump(const Duration(seconds: 6));
      unawaited(store.confirmEntitlement());
      await tester.pump(const Duration(seconds: 1));
      expect(store.isPro, isFalse, reason: 'the refund is seen as soon as StoreKit answers');
    });
  });

  testWidgets('9. upgraded between the tap and the first frame: the free face limit is gone', (tester) async {
    final e = _Engine();
    final state = await makeState(tester, e);
    await openPreview(tester, state, 100, const ConvertSettings());
    await tester.tap(convert);
    await tester.idle(); // the request exists, its page is not built yet
    unawaited((state.purchase as MockPurchaseService).buyPro());
    await tester.pumpAndSettle();
    expect(state.isPro, isTrue);
    expect(e.requests.single.maxFaces, isNull);
  });

  group('10. the history and the files agree after a restart', () {
    late Directory dir;
    late SharedPreferences p;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('stl2stp_sync');
      Directory('${dir.path}/Outputs').createSync();
      SharedPreferences.setMockInitialValues({});
      p = await SharedPreferences.getInstance();
    });
    tearDown(() => dir.deleteSync(recursive: true));

    AppState launch() => AppState(engine: _Engine(), prefs: p, outputDir: dir);
    String out(String name) => '${dir.path}/Outputs/$name';
    void write(String name, String text) => File(out(name)).writeAsStringSync(text);
    HistoryEntry entry(String path, {DateTime? time}) => HistoryEntry(
        outputPath: path, format: ExportFormat.step, bytes: 1, time: time ?? DateTime(2026), sourceName: 'a.stl',
        settings: const ConvertSettings(simplify: true));
    const step = 'ISO-10303-21;\nDATA;\nENDSEC;\nEND-ISO-10303-21;\n';
    final iges = '${'x'.padRight(72)}S0000001\n${'S      1G      2D    170P     85'.padRight(72)}T0000001\n';

    test('a stale record of the same path is replaced; deleting never hits the new file through it', () {
      HistoryStore(File('${dir.path}/history.json')).save([entry(out('a.step'))]); // its file is long gone
      final state = launch();
      write('a.step', step);
      state.addHistory(entry(out('a.step'), time: DateTime(2027)));
      expect(state.history.map((h) => h.time.year), [2027]);
      expect(launch().history, hasLength(1));
    });

    test('duplicates saved by an older version are merged, newest kept', () {
      write('a.step', step);
      HistoryStore(File('${dir.path}/history.json'))
          .save([entry(out('a.step'), time: DateTime(2027)), entry(out('a.step'))]);
      expect(launch().history.map((h) => h.time.year), [2027]);
    });

    test('finished files without a record come back, newest first; unfinished ones do not', () {
      write('old.step', step);
      File(out('old.step')).setLastModifiedSync(DateTime(2025));
      write('known.step', step);
      write('part (2).igs', iges);
      File(out('part (2).igs')).setLastModifiedSync(DateTime(2027));
      write('cut.step', step.substring(0, 20));
      write('cut.igs', iges.substring(0, 90));
      write('empty.step', '');
      write('notes.txt', step);
      Directory(out('b.step.stl2stp-1-2')).createSync();
      File(out('b.step.stl2stp-1-2/output.tmp')).writeAsStringSync(step);
      HistoryStore(File('${dir.path}/history.json')).save([entry(out('known.step'))]);

      final found = launch().history;
      expect(found.map((h) => h.fileName), ['part (2).igs', 'known.step', 'old.step']);
      expect(found.first.format, ExportFormat.iges);
      expect(found.first.bytes, iges.length);
      expect(found[1].settings.simplify, isTrue, reason: 'the known record is untouched');
      expect(launch().history, hasLength(3), reason: 'saved, not found twice');
    });

    test('an app update moved the container: the record follows its file', () {
      write('a.step', step);
      HistoryStore(File('${dir.path}/history.json')).save([entry('/old/container/Outputs/a.step')]);
      final h = launch().history.single;
      expect((h.outputPath, h.exists, h.settings.simplify), (out('a.step'), true, true));
    });

    test('cleared stays cleared, also for files beyond the record limit', () {
      for (var i = 0; i < HistoryStore.maxEntries + 3; i++) {
        write('$i.step', step);
      }
      final state = launch();
      expect(state.history, hasLength(HistoryStore.maxEntries));
      state.clearHistory();
      expect(launch().history, isEmpty);
    });
  });

  group('11. a running conversion is out of reach of the history actions', () {
    HistoryEntry entry(String path) => HistoryEntry(
        outputPath: path, format: ExportFormat.step, bytes: 1, time: DateTime(2026), sourceName: 'x.stl',
        settings: const ConvertSettings());

    /// Every file below the app folder that belongs to a conversion.
    List<String> files(AppState state) => [
          for (final f in state.outputDir.listSync(recursive: true).whereType<File>())
            if (f.path.contains('.step')) f.path.substring(state.outputDir.path.length + 1),
        ]..sort();

    /// The same data after the app was closed and opened again.
    AppState relaunch(AppState state) => AppState(engine: state.engine, prefs: state.prefs, outputDir: state.outputDir);

    /// Opens the preview of /tmp/x.stl and converts until the file is being verified.
    Future<void> startVerifying(WidgetTester tester, AppState state, _Engine e) async {
      e.verifying = Completer();
      await openPreview(tester, state, 100, const ConvertSettings());
      await tester.tap(convert);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(File(e.requests.single.outputPath).existsSync(), isTrue, reason: 'written, not finished');
    }

    void expectDone(AppState state, String name) {
      expect(find.byKey(const Key('doneTitle')), findsOneWidget);
      expect(find.text(name), findsWidgets);
      expect(state.history.first.fileName, name);
      expect(File(state.history.first.outputPath).lengthSync(), _stepText.length);
      expect(state.history.first.bytes, _stepText.length);
    }

    for (final withOld in [false, true]) {
      testWidgets('cleared during verification (${withOld ? 'one old record' : 'no records'}): the new file stays',
          (tester) async {
        final e = _Engine();
        final state = await makeState(tester, e);
        if (withOld) {
          final old = File('${state.outputDir.path}/Outputs/old.step')
            ..createSync(recursive: true)
            ..writeAsStringSync(_stepText);
          state.addHistory(entry(old.path));
        }
        await startVerifying(tester, state, e);
        state.clearHistory();
        e.verifying!.complete();
        await tester.pumpAndSettle();
        expectDone(state, 'x.step');
        expect(files(state), ['Outputs/x.step'], reason: 'the old file is gone');
      });
    }

    testWidgets('an old record without its file, removed during verification, does not take the new file along',
        (tester) async {
      final e = _Engine();
      var state = await makeState(tester, e);
      state.addHistory(entry('${state.outputDir.path}/Outputs/x.step')); // deleted, but that was never saved
      state = relaunch(state);
      await startVerifying(tester, state, e);
      state.deleteHistory(state.history.single);
      e.verifying!.complete();
      await tester.pumpAndSettle();
      expectDone(state, 'x.step');
    });

    testWidgets('a name in the history is never used again, also after the app folder moved', (tester) async {
      final e = _Engine();
      var state = await makeState(tester, e);
      state
        ..addHistory(entry('/old/container/Outputs/x.step'))
        ..addHistory(entry('${state.outputDir.path}/Outputs/x (2).step'));
      state = relaunch(state);
      final old = state.history.toList();
      await startVerifying(tester, state, e);
      e.verifying!.complete();
      await tester.pumpAndSettle();
      expectDone(state, 'x (3).step');
      old.forEach(state.deleteHistory);
      expect(state.history.single.exists, isTrue);
    });

    testWidgets('a removal that comes too late does not hit a newer record of the same name', (tester) async {
      final state = await makeState(tester, _Engine());
      final path = '${state.outputDir.path}/Outputs/x.step';
      state.addHistory(entry(path));
      final stale = state.history.single;
      state.clearHistory();
      File(path)
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      state
        ..addHistory(entry(path))
        ..deleteHistory(stale);
      expect(state.history.single.exists, isTrue);
    });

    testWidgets('the file cannot be moved to the outputs: an error, not a success', (tester) async {
      final e = _Engine();
      final state = await makeState(tester, e);
      await startVerifying(tester, state, e);
      final outputs = Directory('${state.outputDir.path}/Outputs');
      if (outputs.existsSync()) outputs.deleteSync(recursive: true);
      File(outputs.path).createSync();
      e.verifying!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('errorTitle')), findsOneWidget);
      expect(find.textContaining(state.outputDir.path), findsNothing);
      expect(state.history, isEmpty);
      expect(files(state), isEmpty);
    });

    for (final (what, setUpEngine) in <(String, void Function(_Engine))>[
      ('failed', (e) => e.failStatus = CoreStatus.errorIo),
      ('cancelled', (e) => e.failStatus = CoreStatus.errorCancelled),
      ('throws', (e) => e.throws = StateError('boom')),
    ]) {
      testWidgets('$what: nothing is left behind', (tester) async {
        final e = _Engine();
        setUpEngine(e);
        final state = await makeState(tester, e);
        await openPreview(tester, state, 100, const ConvertSettings());
        await tester.tap(convert);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('errorTitle')), findsOneWidget);
        expect(files(state), isEmpty);
      });
    }

    testWidgets('batch: cleared while the second file is verified, third one fails', (tester) async {
      final e = _Engine();
      final state = await makeState(tester, e, pro: true);
      final gates = [Completer<void>(), Completer<void>()];
      e.verifying = gates[0];
      await tester.pumpWidget(Stl2StpApp(
          state: state,
          homeOverride: const BatchRunningScreen(inputs: [
            // Two folders, same name: the second must not meet the first one's file either.
            BatchInput(path: '/tmp/a/x.stl', name: 'x.stl', size: 1, faces: 100),
            BatchInput(path: '/tmp/b/x.stl', name: 'x.stl', size: 1, faces: 100),
            BatchInput(path: '/tmp/c/y.stl', name: 'y.stl', size: 1, faces: 100),
          ], settings: ConvertSettings())));
      await tester.pump();
      expect(e.requests, hasLength(1));
      e.verifying = gates[1];
      gates[0].complete();
      await tester.pump();
      expect((e.requests.length, state.history.length), (2, 1));
      expect(File(e.requests.last.outputPath).existsSync(), isTrue);
      state.clearHistory();
      e.failStatus = CoreStatus.errorFormat;
      gates[1].complete();
      await tester.pumpAndSettle();
      expect(e.requests, hasLength(3));
      expect(state.history, hasLength(1));
      expect(File(state.history.single.outputPath).lengthSync(), _stepText.length);
      expect(files(state), hasLength(1), reason: 'the first was cleared, the third left nothing');
      expect(state.conversionsToday, 2);
    });

    testWidgets('closed during a conversion: the next launch removes the leftovers and does not list them',
        (tester) async {
      final e = _Engine();
      var state = await makeState(tester, e);
      await startVerifying(tester, state, e);
      state = relaunch(state);
      expect(state.history, isEmpty, reason: 'never verified');
      expect(files(state), isEmpty);
      // Finish the abandoned page so the test can end.
      e.verifying!.complete();
      await tester.pumpAndSettle();
    });
  });
}
