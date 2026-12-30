// The STEP viewer with the real engine: real files, real triangles.
// Needs STL2STP_CORE_LIB=<libstl2stp-core.so built with OCCT>; CI sets it, and
// also STL2STP_CORE_REQUIRED=1, so that a missing engine cannot pass unnoticed.
// STEP_SHOTS=<folder> writes pictures of the pages, STEP_FILES=<a.step:b.step>
// opens more files.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/step/camera.dart';
import 'package:stl2stp_app/step/step_controller.dart';
import 'package:stl2stp_app/step/step_scene.dart';
import 'package:stl2stp_app/step/step_screen.dart';

final _data = p.join(Directory.current.parent.path, 'core', 'tests', 'step', 'data');
final _winch = p.join(_data, 'winch.step');
final _shots = Platform.environment['STEP_SHOTS'];

Future<void> _loadFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<void> font(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await font('Roboto', [for (final w in ['Regular', 'Medium', 'Bold']) '$dir/Roboto-$w.ttf']);
  await font('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
}

void main() {
  final required = Platform.environment['STL2STP_CORE_REQUIRED'] == '1';
  var available = true;
  try {
    NativeStepScene.open().close();
  } catch (_) {
    available = false;
  }
  test('the engine is there when it has to be', () => expect(available || !required, isTrue));
  if (!available) return;

  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
    await _loadFonts();
  });
  setUp(() => tmp = Directory.systemTemp.createTempSync('stl2stp_step'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<StepController> open(String path, {bool lowDetail = false}) async {
    final c = StepController(path: path)..setViewport(const Size(400, 400));
    addTearDown(c.dispose);
    await c.start(lowDetail: lowDetail);
    while (c.phase == StepPhase.loading) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return c;
  }

  group('files', () {
    test('assembly: names, repeated parts, colours, size', () async {
      final c = await open(_winch);
      expect(c.phase, StepPhase.ready);
      expect(c.result!.status, StepStatus.ok);
      expect(c.parts.map((n) => n.name), [
        'Base plate', 'Side plate', 'Side plate', 'Shaft', 'Drum', 'Gear, 24 teeth', 'Crank arm', 'Handle', //
        'Bolt M8', 'Bolt M8', 'Bolt M8', 'Bolt M8'
      ]);
      expect(c.parts.map((n) => n.mesh).toSet(), hasLength(8), reason: 'repeated parts share their triangles');
      expect(c.parts.first.color, 0xFF5B6B7F);
      expect(c.size!.y, closeTo(100, 0.1));
      final plate = c.boundsOf(c.parts.first.index)!;
      expect([plate.size.x, plate.size.y, plate.size.z], [160, 100, 10]);
      expect(c.unitUnknown, isFalse);
      expect(c.inches, isFalse);
    });

    test('an inch file: sizes stay exact and start in inches', () async {
      final c = await open(p.join(_data, 'gear.step'));
      expect(c.parts, hasLength(1));
      expect(c.inches, isTrue);
      expect(c.size!.x, closeTo(10, 1e-3));
      expect(formatLength(c.size!.x, inches: true), '0.394');
    });

    test('each part is found where it is drawn, and only the front one', () async {
      final c = await open(_winch);
      // The middle of a face that is free in this direction.
      for (final (view, name, at) in [
        (StandardView.top, 'Base plate', vec(80, 8, 10)),
        (StandardView.top, 'Drum', vec(80, 50, 90)),
        (StandardView.right, 'Handle', vec(212, 50, 125)),
        (StandardView.front, 'Side plate', vec(35, 15, 40)),
        (StandardView.bottom, 'Base plate', vec(80, 50, 0)),
      ]) {
        c
          ..select(null)
          ..lookFrom(view);
        c.tapAt(c.camera.value.project(at, c.viewport));
        expect(c.selected, isNotNull, reason: '$view $name');
        expect(c.nodes[c.selected!].name, name, reason: '$view');
      }
      c.tapAt(const Offset(1, 1));
      expect(c.selected, isNull, reason: 'the background selects nothing');
    });

    test('a file without its end, and one with a damaged face', () async {
      final text = File(_winch).readAsStringSync();
      final cut = File(p.join(tmp.path, 'cut.step'))..writeAsStringSync(text.substring(0, text.length ~/ 2));
      final c = await open(cut.path);
      expect(c.phase, StepPhase.failed);
      expect(c.result!.status, StepStatus.truncated);
      expect(c.lessDetailHelps, isFalse);
      final damaged = await open(damageFaces(tmp, 2).path);
      expect(damaged.phase, StepPhase.ready);
      expect(damaged.info.facesMissing, 2);
    });

    test('less detail gives fewer triangles, also for the same controller', () async {
      final c = await open(_winch);
      final full = c.info.triangles;
      await c.start(lowDetail: true);
      while (c.phase == StepPhase.loading) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(c.phase, StepPhase.ready);
      expect(c.info.triangles, lessThan(full));
      expect(c.parts, hasLength(12));
    });

    test('opened, left and cancelled 30 times', () async {
      final base = ProcessInfo.currentRss;
      for (var i = 0; i < 30; i++) {
        final c = StepController(path: _winch);
        final loading = c.start();
        await Future<void>.delayed(Duration(milliseconds: i * 12));
        final clock = Stopwatch()..start();
        c.dispose();
        expect(clock.elapsedMilliseconds, lessThan(100), reason: 'leaving must not wait for the engine');
        await loading;
      }
      expect((await open(_winch)).phase, StepPhase.ready, reason: 'the engine is free again');
      expect(ProcessInfo.currentRss - base, lessThan(150e6));
    });

    for (final path in (Platform.environment['STEP_FILES'] ?? '').split(':').where((f) => f.isNotEmpty)) {
      test(p.basename(path), () async {
        final c = await open(path);
        // ignore: avoid_print
        print('${c.diagnostics()}\n${c.parts.length} parts: ${c.parts.map((n) => n.name).take(20).toList()}');
        expect(c.phase, StepPhase.ready);
        if (c.parts.length < 2) return;
        // Every part that can be drawn: a tap on a visible point of it selects it.
        final random = math.Random(1);
        var hits = 0;
        for (final part in c.parts) {
          final mesh = c.meshOf(part.index);
          if (mesh == null) continue;
          c.isolate(part.index);
          for (var tries = 0; tries < 20 && c.selected == part.index; tries++) {
            final t = random.nextInt(mesh.indices.length ~/ 3) * 3;
            var at = vec(0, 0, 0);
            for (var k = 0; k < 3; k++) {
              final v = mesh.indices[t + k] * 3, m = part.transform;
              final x = mesh.positions[v], y = mesh.positions[v + 1], z = mesh.positions[v + 2];
              at = at +
                  vec(m[0] * x + m[1] * y + m[2] * z + m[3], m[4] * x + m[5] * y + m[6] * z + m[7],
                          m[8] * x + m[9] * y + m[10] * z + m[11]) *
                      (1 / 3);
            }
            c.select(null);
            c.tapAt(c.camera.value.project(at, c.viewport));
            if (c.selected == part.index) {
              hits++;
              break;
            }
          }
        }
        expect(hits, c.shownParts);
      }, timeout: const Timeout(Duration(minutes: 3)));
    }
  });

  group('screen', () {
    Future<AppState> pump(WidgetTester tester, String path,
        {Size size = const Size(393, 852), String language = 'en', bool dark = false, double text = 1, List<double>? stlSize}) async {
      SharedPreferences.setMockInitialValues(
          {'onboardingSeen': true, 'language': language, 'themeMode': dark ? 'dark' : 'light'});
      final prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final state = AppState(engine: DemoEngine(), prefs: prefs, outputDir: tmp);
      await tester.pumpWidget(Stl2StpApp(state: state, homeOverride: StepScreen(path: path, stlSize: stlSize)));
      final key = find.byType(StepScreen);
      for (var i = 0; i < 400; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 130));
        if (tester.state<StepScreenState>(key).controller.phase != StepPhase.loading) break;
      }
      return state;
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(WidgetTester tester, String name) async {
      await settle(tester);
      expect(tester.takeException(), isNull, reason: name);
      if (_shots == null) return;
      await tester.runAsync(() async {
        final page = screenshotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await page.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory(_shots!).createSync(recursive: true);
        File(p.join(_shots!, '$name.png')).writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    testWidgets('assembly: list and model belong together', (tester) async {
      await pump(tester, _winch);
      final c = tester.state<StepScreenState>(find.byType(StepScreen)).controller;
      expect(c.phase, StepPhase.ready);
      await shot(tester, 'assembly');
      await tester.tap(find.byKey(const Key('stepParts')));
      await shot(tester, 'parts');

      // From the model to the list ...
      final canvas = tester.getRect(find.byKey(const Key('stepCanvas')));
      final drum = c.parts.firstWhere((n) => n.name == 'Handle');
      await tester.tapAt(canvas.topLeft + c.camera.value.project(c.boundsOf(drum.index)!.center, c.viewport));
      await shot(tester, 'selected');
      expect(c.selected, drum.index);
      expect(find.byKey(Key('stepPart-${drum.index}')).hitTestable(), findsOneWidget, reason: 'scrolled into view');
      expect(tester.widget<Text>(find.byKey(const Key('stepSelected'))).data, 'Handle');

      // ... and back.
      await tester.tap(find.byKey(const Key('stepOnlyThis')));
      await shot(tester, 'only-this');
      expect(c.visibleParts, 1);
      await tester.tap(find.byKey(const Key('stepShowAll')));
      await settle(tester);
      expect(c.allVisible, isTrue);
      await tester.tap(find.byKey(const Key('stepHide')));
      await shot(tester, 'hidden');
      expect(c.isVisible(drum.index), isFalse);
      await tester.tap(find.byKey(const Key('stepViews')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stepView-front')));
      await shot(tester, 'views');
      expect(c.camera.value.pitch, 0);
    });

    testWidgets('errors and missing parts', (tester) async {
      final text = File(_winch).readAsStringSync();
      final cut = File(p.join(tmp.path, 'winch.step'))..writeAsStringSync(text.substring(0, text.length ~/ 2));
      await pump(tester, cut.path);
      expect(find.byKey(const Key('stepErrorTitle')), findsOneWidget);
      await shot(tester, 'error');
    });

    testWidgets('missing faces', (tester) async {
      await pump(tester, damageFaces(tmp, 3).path);
      expect(find.textContaining('damaged faces (3)'), findsOneWidget);
      await shot(tester, 'missing');
    });

    for (final (name, off, size, language, scale) in [
      ('compare-ok', 0.0, const Size(393, 852), 'en', 1.0),
      ('compare-differs', 3.0, const Size(393, 852), 'zh', 1.0),
      ('compare-small-large-text', 3.0, const Size(320, 568), 'en', 2.6),
    ]) {
      testWidgets(name, (tester) async {
        await pump(tester, p.join(_data, 'gear.step'), stlSize: [10, 71.92 + off, 71.92], size: size, language: language, text: scale);
        final c = tester.state<StepScreenState>(find.byType(StepScreen)).controller..inches = false;
        await shot(tester, name);
        expect(c.sizeCheck!.matches, off == 0);
      });
    }

    for (final (name, size, language, dark, scale, file) in [
      ('dark', const Size(393, 852), 'en', true, 1.0, _winch),
      ('zh', const Size(393, 852), 'zh', false, 1.0, _winch),
      ('small-large-text', const Size(375, 667), 'en', false, 2.6, _winch),
      ('small-landscape', const Size(667, 375), 'en', false, 1.0, _winch),
      ('ipad', const Size(1032, 1376), 'en', false, 1.0, _winch),
      ('ipad-landscape', const Size(1376, 1032), 'en', true, 1.0, _winch),
      ('one-part', const Size(393, 852), 'en', false, 1.0, p.join(_data, 'gear.step')),
    ]) {
      testWidgets('layout $name', (tester) async {
        await pump(tester, file, size: size, language: language, dark: dark, text: scale);
        await shot(tester, name);
        final list = find.byKey(const Key('stepParts'));
        if (list.evaluate().isEmpty) return;
        await tester.tap(list);
        await settle(tester);
        await tester.tap(find.byKey(const Key('stepPart-1')));
        await shot(tester, '$name-parts');
      });
    }
  });
}

/// The winch with [count] faces that point to nothing.
File damageFaces(Directory dir, int count) {
  var left = count;
  final text = File(_winch).readAsStringSync().replaceAllMapped(RegExp(r"(ADVANCED_FACE\('',\(#\d+\)),#\d+"),
      (m) => left-- > 0 ? '${m[1]},\$' : m[0]!);
  return File(p.join(dir.path, 'damaged-winch.step'))..writeAsStringSync(text);
}
