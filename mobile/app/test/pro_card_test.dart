// Pro on the main pages: who sees it, where, with which price, and when it goes.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:stl2stp_app/screens/converting_screen.dart';
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/error_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/home_screen.dart';
import 'package:stl2stp_app/screens/preview_screen.dart';
import 'package:stl2stp_app/screens/settings_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/widgets/pro_card.dart';

import 'tip_test.dart' show FakeNative;

class _Engine extends DemoEngine {
  _Engine() : super(stepDelay: Duration.zero);
  final requests = <ConvertRequest>[];
  Completer<void>? gate;

  /// Faces of every file; null = unreadable.
  int? faces = 100;
  @override
  Future<MeshInfo> inspect(String path) async =>
      faces == null ? throw LoadException(CoreStatus.errorFormat, 'x') : _model(faces!).info;
  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    requests.add(request);
    await gate?.future;
    File(request.outputPath).writeAsStringSync('x');
    return ConvertResult(status: CoreStatus.ok, outputPath: request.outputPath, verified: true);
  }
}

LoadedModel _model(int faces) => LoadedModel(
    MeshInfo(
        path: '/tmp/x.stl', fileName: 'x.stl', fileSize: 1, faces: faces, vertices: 1, edges: 1,
        min: const [0, 0, 0], max: const [1, 1, 1], isAscii: false),
    null);

const _iges = ConvertSettings(format: ExportFormat.iges);

DoneScreen _done() => DoneScreen(
    request: const ConvertRequest(inputPath: '/tmp/x.stl', outputPath: '/tmp/x.step', settings: ConvertSettings(), faces: 28),
    result: const ConvertResult(status: CoreStatus.ok, outputPath: '/tmp/x.step', verified: true),
    bytes: 1);

ErrorScreen _overLimit() =>
    ErrorScreen(kind: ErrorKind.freeLimit, faces: 61234, limit: 50000, onPrimary: (_) {});

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
    // Real glyph widths, for the layout checks.
    final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final w in ['Regular', 'Medium', 'Bold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('$dir/Roboto-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  });

  late _Engine engine;

  Future<AppState> makeState(WidgetTester tester,
      {String? price = r'$4.99',
      bool pro = false,
      String lang = 'en',
      Size size = const Size(390, 2400),
      int budget = 1 << 40,
      FreeTierLimits limits = FreeTierLimits.release,
      PurchaseService Function(SharedPreferences)? store}) async {
    SharedPreferences.setMockInitialValues({
      'onboardingSeen': true,
      'language': lang,
      if (pro) ...{'mock.proOwned': true, 'mock.proActive': true},
    });
    final p = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('stl2stp_card');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final purchase = store?.call(p) ?? MockPurchaseService(p, priceLabel: price, delay: Duration.zero);
    if (store == null) await purchase.init();
    engine = _Engine();
    return AppState(
        engine: engine, prefs: p, outputDir: dir, purchase: purchase, limits: limits, memoryBudgetBytes: budget);
  }

  Future<void> show(WidgetTester tester, AppState st, [Widget? page]) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(Stl2StpApp(state: st, homeOverride: page));
    await tester.pumpAndSettle();
  }

  Finder card(String id) => find.byKey(Key('proCard.$id'));
  final anyCard = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('proCard.'));
  final tag = find.byType(ProTag);
  final paywall = find.byKey(const Key('proTitle'));
  Finder open(String id) => find.byKey(Key('proCardOpen.$id'));

  final pages = <String, Widget? Function()>{
    'home': () => null,
    'settings': () => const SettingsScreen(),
    'preview near the limit': () => PreviewScreen(model: _model(45000)),
    'preview over the limit': () => PreviewScreen(model: _model(60000)),
    'preview IGES': () => PreviewScreen(model: _model(100), initialSettings: _iges),
    'result': _done,
    'batch setup': () => const BatchScreen(paths: ['/tmp/a.stl', '/tmp/b.stl']),
    'over the limit after reducing': _overLimit,
  };

  group('who sees it', () {
    for (final MapEntry(key: name, value: page) in pages.entries) {
      testWidgets('$name: free users see benefit, price and one-time purchase; Pro users nothing', (tester) async {
        await show(tester, await makeState(tester), page());
        expect(anyCard, findsOneWidget);
        expect(find.text(r'$4.99 · One-time purchase, not a subscription'), findsOneWidget);
        expect(paywall, findsNothing, reason: 'never opens by itself');

        await show(tester, await makeState(tester, price: null), page());
        expect(anyCard, findsOneWidget, reason: 'no price yet: the entry stays');
        expect(find.text('One-time purchase, not a subscription'), findsOneWidget);

        await show(tester, await makeState(tester, pro: true), page());
        expect(anyCard, findsNothing);
        expect(tag, findsNothing);

        await show(tester, await makeState(tester, limits: FreeTierLimits.none), page());
        expect(anyCard, findsNothing, reason: 'nothing is locked, nothing to sell');
      });
    }

    testWidgets('buying removes cards and tags at once, a refund brings back even closed ones', (tester) async {
      final st = await makeState(tester);
      await show(tester, st);
      await tester.tap(find.byKey(const Key('proCardClose.home')));
      await tester.pumpAndSettle();
      expect(anyCard, findsNothing);
      expect(tag, findsOneWidget);
      final buying = st.purchase.buyPro();
      await tester.pumpAndSettle();
      await buying;
      await tester.pumpAndSettle();
      expect(tag, findsNothing);
      await (st.purchase as MockPurchaseService).reset();
      await tester.pumpAndSettle();
      expect(card('home'), findsOneWidget);
      expect(tag, findsOneWidget);
    });

    testWidgets('buying from the home card', (tester) async {
      final st = await makeState(tester);
      await show(tester, st);
      await tester.tap(open('home'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('buyButton')));
      await tester.pumpAndSettle();
      expect(st.isPro, isTrue);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(anyCard, findsNothing);
    });
  });

  group('not while the purchase state is open', () {
    late FakeNative native;
    setUp(() => native = FakeNative());
    tearDown(() => native.dispose());

    Future<void> event(WidgetTester tester, bool pro) async {
      native.events!.success({'type': 'pro', 'pro': pro});
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
    }

    testWidgets('hidden until StoreKit has answered, however long that takes', (tester) async {
      native.startGate = Completer();
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st);
      await tester.pump(const Duration(seconds: 10));
      expect(anyCard, findsNothing);
      expect(tag, findsNothing);
      native.startGate!.complete();
      await tester.pumpAndSettle();
      expect(card('home'), findsOneWidget);
      expect(find.textContaining(r'$4.99'), findsOneWidget);
    });

    testWidgets('an owner on a new phone never sees it', (tester) async {
      native
        ..startGate = Completer()
        ..startReply = {'type': 'pro', 'pro': true};
      final st = await makeState(tester, store: IosStoreService.new);
      var shown = false;
      st.addListener(() => shown |= st.showProCards);
      unawaited(st.purchase.init());
      await show(tester, st);
      native.startGate!.complete();
      await tester.pumpAndSettle();
      expect(st.isPro, isTrue);
      expect(shown, isFalse);
    });

    testWidgets('store without an answer (error): last known state counts, no price', (tester) async {
      native
        ..failStart = true
        ..failProducts = true;
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st);
      expect(card('home'), findsOneWidget);
      expect(find.text('One-time purchase, not a subscription'), findsOneWidget);
    });

    testWidgets('refund while the app runs brings it back', (tester) async {
      native.startReply = {'type': 'pro', 'pro': true};
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st);
      expect(anyCard, findsNothing);
      await event(tester, false);
      expect(card('home'), findsOneWidget);
    });

    testWidgets('hidden during a restore; back when there was nothing to restore', (tester) async {
      native.restoreGate = Completer();
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st, const SettingsScreen());
      expect(anyCard, findsOneWidget);
      await tester.tap(find.byKey(const Key('settingsRestore')));
      await tester.pump();
      expect(anyCard, findsNothing);
      native.restoreGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('No purchases to restore'), findsOneWidget);
      expect(anyCard, findsOneWidget);
    });

    for (final outcome in ['pending', 'unverified', 'notActive']) {
      testWidgets('$outcome purchase: not offered again; approval and a later refund are followed', (tester) async {
        native.buyProReply = {'outcome': outcome};
        final st = await makeState(tester, store: IosStoreService.new);
        unawaited(st.purchase.init());
        await show(tester, st);
        await tester.tap(open('home'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('buyButton')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('laterButton')));
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(anyCard, findsNothing);
        await event(tester, true);
        expect(st.isPro, isTrue);
        await event(tester, false);
        expect(card('home'), findsOneWidget);
      });
    }

    testWidgets('a cancelled purchase leaves the card', (tester) async {
      native.buyProReply = {'outcome': 'cancelled'};
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st);
      await tester.tap(open('home'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('buyButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('laterButton')));
      await tester.pumpAndSettle();
      expect(card('home'), findsOneWidget);
    });

    testWidgets('settings: the tip comes after Pro and restore', (tester) async {
      final st = await makeState(tester, store: IosStoreService.new);
      unawaited(st.purchase.init());
      await show(tester, st, const SettingsScreen());
      double y(Finder f) => tester.getTopLeft(f).dy;
      final order = [
        y(anyCard),
        for (final k in ['purchaseStatus', 'settingsRestore', 'supportRow']) y(find.byKey(Key(k))),
      ];
      expect(order, [...order]..sort());
    });
  });

  group('closing', () {
    testWidgets('home, near and result cards close one by one and stay closed after a restart', (tester) async {
      final st = await makeState(tester);
      for (final (id, page) in [
        ('home', null),
        ('near', PreviewScreen(model: _model(45000))),
        ('done', _done()),
      ]) {
        await show(tester, st, page);
        expect(card(id), findsOneWidget);
        await tester.tap(find.byKey(Key('proCardClose.$id')));
        await tester.pumpAndSettle();
        expect(anyCard, findsNothing);
      }
      final again = AppState(
          engine: engine, prefs: st.prefs, outputDir: st.outputDir, purchase: st.purchase, limits: st.limits);
      for (final page in [null, PreviewScreen(model: _model(45000)), _done()]) {
        await show(tester, again, page);
        expect(anyCard, findsNothing);
      }
      expect(AppState.closableProCards, ['home', 'near', 'done']);
    });
  });

  group('preview', () {
    testWidgets('within the free limits: only the tag on IGES; choosing IGES shows the card, STEP removes it', (tester) async {
      await show(tester, await makeState(tester), PreviewScreen(model: _model(39999)));
      expect(anyCard, findsNothing);
      expect(tag, findsOneWidget);
      await tester.tap(find.text('IGES'));
      await tester.pumpAndSettle();
      expect(find.text('Export this model as IGES'), findsOneWidget);
      await tester.tap(find.text('STEP').first);
      await tester.pumpAndSettle();
      expect(anyCard, findsNothing);
    });

    testWidgets('free conversions still take one tap', (tester) async {
      await show(tester, await makeState(tester), PreviewScreen(model: _model(50000)));
      expect(card('near'), findsOneWidget);
      await tester.tap(find.byKey(const Key('convertButton')));
      await tester.pumpAndSettle();
      expect(engine.requests, hasLength(1));
      expect(find.byKey(const Key('doneTitle')), findsOneWidget);
    });

    testWidgets('over the limit: the card names the faces and leads to the free way too', (tester) async {
      await show(tester, await makeState(tester), PreviewScreen(model: _model(60000)));
      expect(find.text('This model has 60,000 faces. Free conversion covers up to 50,000.'), findsOneWidget);
      await tester.tap(open('pro.card.large.title'));
      await tester.pumpAndSettle();
      expect(paywall, findsOneWidget);
      await tester.tap(find.byKey(const Key('freeOption')));
      await tester.pumpAndSettle();
      expect(engine.requests.single.settings.keepPercent, 80);
    });

    testWidgets('reducing below the limit removes the card', (tester) async {
      await show(tester, await makeState(tester),
          PreviewScreen(model: _model(60000), initialSettings: const ConvertSettings(simplify: true, keepPercent: 50)));
      expect(anyCard, findsNothing);
    });

    testWidgets('a file this device cannot convert is no reason to buy', (tester) async {
      await show(tester, await makeState(tester, budget: 1500 * 1000 * 1000), PreviewScreen(model: _model(1500000)));
      expect(anyCard, findsNothing);
    });
  });

  group('batch', () {
    testWidgets('files chosen: the card is there before Start; Start still leads to the purchase page', (tester) async {
      await show(tester, await makeState(tester), const BatchScreen(paths: ['/tmp/a.stl', '/tmp/b.stl']));
      expect(card('pro.card.title'), findsOneWidget);
      await tester.tap(open('pro.card.title'));
      await tester.pumpAndSettle();
      expect(find.text('Converting several files at once is part of Pro.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('laterButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('batchStart')));
      await tester.pumpAndSettle();
      expect(paywall, findsOneWidget);
    });

    testWidgets('no file can be converted, or the user has Pro: no card', (tester) async {
      final st = await makeState(tester);
      engine.faces = null;
      await show(tester, st, const BatchScreen(paths: ['/tmp/a.stl']));
      expect(anyCard, findsNothing);
      await show(tester, await makeState(tester, pro: true), const BatchScreen(paths: ['/tmp/a.stl']));
      expect(anyCard, findsNothing);
    });
  });

  testWidgets('nothing on any visible page while a conversion runs (iPad: home stays beside it)', (tester) async {
    final st = await makeState(tester, size: const Size(1180, 1400));
    await show(tester, st);
    expect(card('home'), findsOneWidget);
    engine.gate = Completer();
    final model = _model(100);
    unawaited(detailNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => ConvertingScreen(request: st.requestFor(model.info, const ConvertSettings()), model: model))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ConvertingScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(anyCard, findsNothing);
    engine.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(DoneScreen), findsOneWidget);
    expect(card('home'), findsOneWidget);
    expect(card('done'), findsNothing, reason: 'one card is enough');
  });

  group('layout', () {
    for (final lang in ['en', 'zh']) {
      for (final (size, scale) in [
        (const Size(320, 568), 1.0),
        (const Size(320, 568), 3.1),
        (const Size(375, 667), 1.35),
        (const Size(820, 1180), 1.0),
        (const Size(1180, 820), 3.1),
      ]) {
        testWidgets('$lang ${size.width.toInt()}×${size.height.toInt()} text ×$scale: no overflow, 44 pt buttons, labels', (tester) async {
          final semantics = tester.ensureSemantics();
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          for (final MapEntry(key: name, value: page) in pages.entries) {
            await show(tester, await makeState(tester, lang: lang, size: size), page());
            final button = find.byWidgetPredicate(
                (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('proCardOpen.'),
                skipOffstage: false);
            if (button.evaluate().isEmpty) {
              await tester.scrollUntilVisible(button, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 100);
            }
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: name);
            expect(tester.getSize(button).height, greaterThanOrEqualTo(44), reason: name);
            await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: name);
          }
          semantics.dispose();
        });
      }
    }

    testWidgets('close button is at least 44 pt and named for VoiceOver', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, await makeState(tester));
      final size = tester.getSize(find.byKey(const Key('proCardClose.home')));
      expect(size.width >= 44 && size.height >= 44, isTrue, reason: '$size');
      expect(find.byTooltip('Close and don’t show again'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('smallest iPhone: the home card starts on the first screen', (tester) async {
      await show(tester, await makeState(tester, size: const Size(320, 568)));
      expect(tester.getTopLeft(find.text('Convert up to 50 files at once')).dy, lessThan(568));
    });
  });
}
