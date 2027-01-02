// After a conversion: open the STEP file and compare its size with the STL.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/core/engine.dart';
import 'package:stl2stp_app/core/ffi_engine.dart';
import 'package:stl2stp_app/core/models.dart';
import 'package:stl2stp_app/core/sample_mesh.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/state/history.dart';
import 'package:stl2stp_app/step/size_check.dart';
import 'package:stl2stp_app/step/step_controller.dart';
import 'package:stl2stp_app/step/step_screen.dart';
import 'package:stl2stp_app/step/step_toolbar.dart';

import 'step_viewer_test.dart' show FakeScene;

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
  });
  setUp(() => tmp = Directory.systemTemp.createTempSync('stl2stp_size'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<AppState> makeState([ConversionEngine? engine]) async {
    SharedPreferences.setMockInitialValues({'onboardingSeen': true, 'language': 'en'});
    return AppState(engine: engine ?? DemoEngine(), prefs: await SharedPreferences.getInstance(), outputDir: tmp);
  }

  Finder key(String k) => find.byKey(Key(k));

  test('tolerance: 0.1 % of the longest side, 0.01 mm at least, less for tiny models', () {
    SizeCheck check(double size, double off) => SizeCheck([size, 1, 1], [size + off, 1, 1]);
    expect(check(200, 0.19).matches, isTrue);
    expect(check(200, -0.21).matches, isFalse);
    expect(check(5, 0.009).matches, isTrue);
    expect(check(5, 0.011).matches, isFalse);
    expect(const SizeCheck([0.1, 0.1, 0.1], [0.1, 0.1, 0.102]).matches, isFalse);
    expect(const SizeCheck([10, 20, 30], [20, 10, 30]).matches, isFalse, reason: 'each axis for itself');
    expect(const SizeCheck([10, 20, 30], [10, 20, double.nan]).matches, isFalse);
    expect(const SizeCheck([10, 0, 30], [10, 0, 30]).matches, isTrue, reason: 'flat');
  });

  test('a difference is never shown as nothing', () {
    expect(formatDifference(0.0123, inches: false), '0.012');
    expect(formatDifference(0.0123, inches: true), '0.00048');
    expect(formatDifference(12.345, inches: false), formatLength(12.345, inches: false));
    expect(formatDifference(0, inches: false), '0');
  });

  group('viewer', () {
    Future<StepController> open(WidgetTester tester, List<double>? stl,
        {Size size = const Size(390, 844), double text = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final scene = FakeScene();
      await tester.pumpWidget(Stl2StpApp(
          state: await makeState(),
          homeOverride: StepScreen(path: '/files/Model.step', stlSize: stl, openScene: () => scene)));
      await tester.pump(const Duration(milliseconds: 150));
      expect(key('stepSizeVerdict'), findsNothing, reason: 'nothing is compared before the file is complete');
      scene.finish();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      return tester.state<StepScreenState>(find.byType(StepScreen)).controller;
    }

    String shown(WidgetTester tester, String k) => tester.widget<Text>(key(k)).textSpan!.toPlainText();

    testWidgets('same size', (tester) async {
      final handle = tester.ensureSemantics();
      final c = await open(tester, [90, 20, 30.004]);
      expect(shown(tester, 'stepSizeSTL'), 'STL  90 × 20 × 30 mm');
      expect(shown(tester, 'stepSizeSTEP'), 'STEP  90 × 20 × 30 mm');
      expect(tester.widget<Text>(key('stepSizeVerdict')).data, 'Same size as the STL');
      expect(find.bySemanticsLabel(RegExp('^STL: X 90, Y 20, Z 30 mill')), findsOneWidget);
      c.select(1);
      await tester.pump();
      expect(key('stepSizeVerdict'), findsNothing, reason: 'now it is the size of a part');
      expect(key('stepSize'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('another size is pointed out, in the chosen unit', (tester) async {
      final c = await open(tester, [90, 20, 32]);
      expect(tester.widget<Text>(key('stepSizeVerdict')).data, 'Differs from the STL by 2 mm (0.09 mm allowed)');
      c.inches = true;
      await tester.pump();
      expect(tester.widget<Text>(key('stepSizeVerdict')).data, contains('0.079 in'));
    });

    testWidgets('any other file has nothing to compare with', (tester) async {
      await open(tester, null);
      expect(key('stepSize'), findsOneWidget);
    });

    for (final (size, text) in [(const Size(320, 568), 3.1), (const Size(568, 320), 1.0), (const Size(1024, 1366), 1.0)]) {
      testWidgets('fits, and the model stays below it: $size, text $text', (tester) async {
        final c = await open(tester, [90, 20, 32], size: size, text: text);
        expect(tester.takeException(), isNull);
        final canvas = tester.getRect(key('stepCanvas')), card = tester.getRect(find.byType(StepSizeCard));
        for (final corner in c.visibleBounds!.corners) {
          expect(c.camera.value.project(corner, canvas.size).dy + canvas.top,
              inInclusiveRange(card.bottom.clamp(0, canvas.top + canvas.height * 0.65), canvas.bottom));
        }
      });
    }
  });

  group('ways to it', () {
    HistoryEntry entry(String name, {ExportFormat format = ExportFormat.step, List<double>? size}) => HistoryEntry(
        outputPath: (File(p.join(tmp.path, 'Outputs', name))..createSync(recursive: true)).path,
        format: format,
        bytes: 1,
        time: DateTime.now(),
        sourceName: 'a.stl',
        settings: ConvertSettings(format: format),
        sourceSize: size);

    test('the record keeps the size; older and damaged ones open without', () {
      Map<String, Object?> json(HistoryEntry e) => (jsonDecode(jsonEncode(e.toJson())) as Map).cast();
      final e = entry('a.step', size: [1, 2.5, 3]);
      expect(HistoryEntry.fromJson(json(e)).sourceSize, [1, 2.5, 3]);
      expect(HistoryEntry.fromJson(json(entry('b.step'))).sourceSize, isNull);
      expect(HistoryEntry.fromJson({...json(e), 'sourceSize': 'x'}).sourceSize, isNull);
      expect(HistoryEntry.fromJson(json(entry('c.step', size: [1, double.nan, 3]))).sourceSize, isNull);
    });

    testWidgets('history: STEP files that still exist', (tester) async {
      final state = await makeState();
      state
        ..addHistory(entry('old.step'))
        ..addHistory(entry('new.step', size: [1, 2, 3]))
        ..addHistory(entry('part.igs', format: ExportFormat.iges))
        ..addHistory(entry('gone.step'));
      File(p.join(tmp.path, 'Outputs', 'gone.step')).deleteSync();
      tester.view.physicalSize = const Size(1100, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(Stl2StpApp(state: state));
      await tester.pumpAndSettle();
      expect(key('historyView'), findsNWidgets(2));
      for (final (name, size) in [('new.step', [1.0, 2.0, 3.0]), ('old.step', null)]) {
        await tester.tap(find.byTooltip('View $name'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final viewer = tester.widget<StepScreen>(find.byType(StepScreen));
        expect((p.basename(viewer.path), viewer.stlSize?.join(',')), (name, size?.join(',')));
        navigatorKey.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(File(viewer.path).existsSync(), isTrue, reason: 'a result is never deleted by looking at it');
      }
    });

    for (final format in ExportFormat.values) {
      testWidgets('result page: ${format.label}', (tester) async {
        tester.view.physicalSize = const Size(390, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final request = ConvertRequest(
            inputPath: '/a.stl', outputPath: '/a.${format.extension}', settings: ConvertSettings(format: format), //
            faces: 1, sourceSize: const [1, 2, 3]);
        await tester.pumpWidget(Stl2StpApp(
            state: await makeState(),
            homeOverride: DoneScreen(
                request: request, bytes: 1, result: ConvertResult(status: 0, outputPath: request.outputPath))));
        await tester.pumpAndSettle();
        if (format == ExportFormat.iges) return expect(key('viewResult'), findsNothing);
        await tester.tap(key('viewResult'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.widget<StepScreen>(find.byType(StepScreen)).stlSize, [1, 2, 3]);
      });
    }
  });

  group('real conversions', () {
    final engine = FfiEngine.tryCreate();
    final required = Platform.environment['STL2STP_CORE_REQUIRED'] == '1';
    test('the engine is there when it has to be', () => expect(engine != null || !required, isTrue));
    if (engine == null) return;

    for (final preset in Preset.values) {
      test('$preset: the sizes agree', () async {
        final state = await makeState(engine);
        final info = await engine.inspect(await writeSampleStl(p.join(tmp.path, 'sample.stl')));
        final result = await state.convert(state.requestFor(info, ConvertSettings.forPreset(preset)),
            onProgress: (_) {}, cancel: engine.newCancelToken());
        expect(result.ok, isTrue, reason: result.message);
        expect(state.history.single.sourceSize, info.size);
        final c = StepController(path: result.outputPath, stlSize: state.history.single.sourceSize);
        addTearDown(c.dispose);
        await c.start();
        while (c.phase == StepPhase.loading) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(c.sizeCheck!.matches, isTrue, reason: '${c.sizeCheck!.stl} ${c.sizeCheck!.step}');
        expect(c.sizeCheck!.difference, lessThan(1e-3));
      });
    }
  });
}
