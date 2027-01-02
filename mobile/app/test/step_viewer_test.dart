// The STEP viewer without the engine: a made-up scene stands in for it, so that
// every state of a load can be shown exactly when a test wants it.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/step/camera.dart';
import 'package:stl2stp_app/step/opening_marker.dart';
import 'package:stl2stp_app/step/step_controller.dart';
import 'package:stl2stp_app/step/step_scene.dart';
import 'package:stl2stp_app/step/step_screen.dart';
import 'package:stl2stp_app/step/step_toolbar.dart';

/// A box from the origin, 12 triangles.
StepMesh box(double x, double y, double z) {
  final corners = [
    for (var i = 0; i < 8; i++) ...[i & 1 == 0 ? 0.0 : x, i & 2 == 0 ? 0.0 : y, i & 4 == 0 ? 0.0 : z]
  ];
  final indices = Uint32List.fromList([
    0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, //
    2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5
  ]);
  return StepMesh(
    positions: Float32List.fromList(corners),
    normals: Float32List.fromList(corners),
    indices: indices,
    ranges: [StepRange(0, indices.length, null)],
    edges: Float32List.fromList([...corners.sublist(0, 6)]),
  );
}

/// Boxes of 10 x 20 x 30 in a row along X, 40 apart, under one assembly.
class FakeScene implements StepScene {
  FakeScene({this.count = 3, this.unit = 'millimetre', this.names = const ['Lid', '', 'Foot']});
  final int count;
  final String unit;
  final List<String> names;

  final done = Completer<StepLoadResult>();
  StepLoadOptions? options;
  int ready = 0, activity = 0;
  Set<int> failed = {};
  bool nodesKnown = false, closed = false;
  int facesMissing = 0, externalFilesMissing = 0;
  StepStage stage = StepStage.reading;

  void finish([int status = StepStatus.ok]) {
    if (StepStatus.usable(status)) {
      nodesKnown = true;
      ready = count;
    }
    stage = StepStage.finished;
    done.complete(StepLoadResult(status, 'text'));
  }

  @override
  Future<StepLoadResult> load(String path, StepLoadOptions options) {
    this.options = options;
    return done.future;
  }

  @override
  StepInfo info() => StepInfo(
        stage: stage,
        progress: 0.4,
        activity: activity,
        nodes: nodesKnown ? count + 1 : 0,
        parts: nodesKnown ? count : 0,
        partsReady: ready,
        partsFailed: failed.length,
        facesMissing: facesMissing,
        externalFilesMissing: externalFilesMissing,
        min: nodesKnown ? const [0, 0, 0] : null,
        max: nodesKnown ? [40.0 * count - 30, 20, 30] : null,
        unit: unit,
        schema: 'AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }',
      );

  @override
  StepNode node(int index) => index == 0
      ? const StepNode(
          index: 0, name: 'All', parent: -1, mesh: -1, transform: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0], color: 0xFF888888)
      : StepNode(
          index: index,
          name: names[(index - 1) % names.length],
          parent: 0,
          mesh: 0,
          transform: [1, 0, 0, 40.0 * (index - 1), 0, 1, 0, 0, 0, 0, 1, 0],
          color: 0xFF888888,
          state: failed.contains(index)
              ? StepPartState.failed
              : (index <= ready ? StepPartState.ready : StepPartState.pending));

  final _box = box(10, 20, 30);
  @override
  StepMesh? mesh(int index) => _box;
  @override
  void hold() {}
  @override
  void release() {}
  @override
  void close() => closed = true;
}

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
  });
  setUp(() => tmp = Directory.systemTemp.createTempSync('stl2stp_step'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<AppState> makeState([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues({'onboardingSeen': true, 'language': 'en', ...prefs});
    return AppState(engine: DemoEngine(), prefs: await SharedPreferences.getInstance(), outputDir: tmp);
  }

  /// Opens the viewer on top of the home page, as the app does.
  Future<AppState> open(WidgetTester tester, List<FakeScene> scenes,
      {Size size = const Size(390, 844), double text = 1, String language = 'en'}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final state = await makeState({'language': language});
    var next = 0;
    await tester.pumpWidget(Stl2StpApp(state: state));
    await tester.pumpAndSettle();
    unawaited(navigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => StepScreen(path: '/files/Model.STP', openScene: () => scenes[next++]))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return state;
  }

  Future<void> poll(WidgetTester tester, [int times = 3]) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  StepController controller(WidgetTester tester) => tester.state<StepScreenState>(find.byType(StepScreen)).controller;
  Finder key(String k) => find.byKey(Key(k));
  String textOf(WidgetTester tester, String k) => tester.widget<Text>(key(k)).data!;

  group('camera', () {
    const size = Size(300, 600);
    const cube = Bounds((x: 0, y: 0, z: 0), (x: 10, y: 20, z: 30));

    test('standard views look along the axes, with the right side up', () {
      for (final (view, x, y) in [
        (StandardView.front, (1, 0, 0), (0, 0, 1)),
        (StandardView.back, (-1, 0, 0), (0, 0, 1)),
        (StandardView.right, (0, 1, 0), (0, 0, 1)),
        (StandardView.left, (0, -1, 0), (0, 0, 1)),
        (StandardView.top, (1, 0, 0), (0, 1, 0)),
        (StandardView.bottom, (1, 0, 0), (0, -1, 0)),
      ]) {
        final c = const OrbitCamera().turnTo(view);
        expect((c.right - vec(x.$1 + 0.0, x.$2 + 0.0, x.$3 + 0.0)).length, closeTo(0, 1e-9), reason: '$view right');
        expect((c.up - vec(y.$1 + 0.0, y.$2 + 0.0, y.$3 + 0.0)).length, closeTo(0, 1e-9), reason: '$view up');
      }
    });

    test('fit: everything is visible below the covered top, from every side', () {
      for (final view in StandardView.values) {
        final c = const OrbitCamera().turnTo(view).fit(cube, size, top: 80);
        for (final corner in cube.corners) {
          final at = c.project(corner, size);
          expect(at.dx, inInclusiveRange(0, 300), reason: '$view');
          expect(at.dy, inInclusiveRange(80, 600), reason: '$view');
        }
      }
    });

    test('zoom keeps the point under the fingers, turning keeps the middle of the model', () {
      final c = const OrbitCamera().fit(cube, size, top: 80);
      const at = Offset(210, 420);
      final point = c.unproject(at, size);
      final closer = c.zoom(3, at, size, min: 0.01, max: 1000);
      expect((closer.project(point, size) - at).distance, lessThan(1e-6));
      expect(closer.halfHeight, closeTo(c.halfHeight / 3, 1e-9));
      final turned = c.orbit(const Offset(140, -60));
      expect((turned.project(cube.center, size) - c.project(cube.center, size)).distance, lessThan(1e-6));
      expect(c.orbit(const Offset(0, 5000)).pitch, math.pi / 2, reason: 'never upside down');
    });

    test('a turn takes the short way and ends exactly', () {
      final from = const OrbitCamera().copyWith(yaw: 3), to = const OrbitCamera().copyWith(yaw: -3, halfHeight: 10);
      expect(from.towards(to, 0.5).yaw, closeTo(math.pi, 1e-9));
      expect(from.towards(to, 1), to);
    });
  });

  test('lengths: one inch is 1 in and 25.4 mm', () {
    expect(formatLength(25.4, inches: true), '1');
    expect(formatLength(25.4, inches: false), '25.4');
    expect(formatLength(100, inches: false), '100');
    expect(formatLength(2.54, inches: true), '0.1');
    expect(formatLength(-0.0001, inches: false), '0');
    expect(formatLength(1234.567, inches: false), '1234.57');
  });

  test('schema names', () {
    expect(schemaName('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'), 'AP214');
    expect(schemaName('CONFIG_CONTROL_DESIGN'), 'AP203');
    expect(schemaName('AP242_MANAGED_MODEL_BASED_3D_ENGINEERING_MIM_LF { 1 0 10303 442 1 1 4 }'), 'AP242');
    expect(schemaName(''), '–');
  });

  test('file names: .step and .stp in any case', () {
    for (final name in ['a.step', 'a.STP', 'b.c.Step']) {
      expect(isStepFile(name), isTrue, reason: name);
    }
    for (final name in ['a.stl', 'step', 'a.stpz', 'a.step.zip']) {
      expect(isStepFile(name), isFalse, reason: name);
    }
  });

  group('loading', () {
    testWidgets('parts appear one by one, counted', (tester) async {
      final scene = FakeScene();
      await open(tester, [scene]);
      expect(textOf(tester, 'stepStage'), 'Reading the file…');
      expect(key('stepCanvas'), findsNothing);
      scene
        ..nodesKnown = true
        ..stage = StepStage.meshing
        ..ready = 1;
      await poll(tester);
      expect(key('stepCanvas'), findsOneWidget);
      expect(textOf(tester, 'stepShown'), '1 of 3 parts shown');
      scene.ready = 2;
      await poll(tester);
      expect(textOf(tester, 'stepShown'), '2 of 3 parts shown');
      scene.finish();
      await poll(tester);
      expect(key('stepShown'), findsNothing);
      expect(controller(tester).phase, StepPhase.ready);
    });

    testWidgets('cancel leaves at once, the engine is told to stop', (tester) async {
      final scene = FakeScene();
      await open(tester, [scene]);
      await tester.tap(key('stepCancel'));
      await tester.pumpAndSettle();
      expect(key('stepCard'), findsOneWidget);
      expect(scene.closed, isTrue);
      expect(File('${tmp.path}/opening-step.txt').existsSync(), isFalse, reason: 'leaving is no crash');
      scene.finish(); // late result of a page that is gone
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('no progress: give up or keep waiting', (tester) async {
      final scene = FakeScene();
      await tester.runAsync(() async {});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = await makeState();
      await tester.pumpWidget(Stl2StpApp(
          state: state,
          homeOverride: StepScreen(path: '/a.step', openScene: () => scene, stallAfter: const Duration(milliseconds: 80))));
      Future<void> wait() async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
        await poll(tester, 1);
      }

      scene.activity++;
      await poll(tester, 1);
      expect(key('stepStalled'), findsNothing);
      await wait();
      expect(key('stepStalled'), findsOneWidget);
      expect(key('stepGiveUp'), findsOneWidget);
      await tester.tap(key('stepKeepWaiting'));
      await tester.pump();
      expect(key('stepStalled'), findsNothing);
      await wait();
      expect(key('stepStalled'), findsOneWidget);
      scene.activity++; // it goes on after all
      await poll(tester, 1);
      expect(key('stepStalled'), findsNothing);
      scene.finish();
      await poll(tester);
      expect(controller(tester).phase, StepPhase.ready);
    });
  });

  group('trouble', () {
    for (final (status, title) in [
      (StepStatus.truncated, 'The file is incomplete'),
      (StepStatus.format, 'This file cannot be read'),
      (StepStatus.empty, 'Nothing to show'),
      (StepStatus.io, 'The file cannot be opened'),
      (StepStatus.tooLarge, 'The file is too large'),
      (StepStatus.memory, 'Not enough memory'),
      (StepStatus.occt, 'This model cannot be shown'),
      (StepStatus.busy, 'Restart the app'),
    ]) {
      testWidgets('reason for error $status', (tester) async {
        final scene = FakeScene();
        await open(tester, [scene]);
        scene.finish(status);
        await poll(tester);
        expect(textOf(tester, 'stepErrorTitle'), title);
        expect(key('stepChooseOther'), findsOneWidget);
        expect(key('stepRetryLow'), findsNothing, reason: 'less detail does not help a file that was never read');
        expect(scene.closed, isTrue, reason: 'memory is given back');
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(key('stepCard'), findsOneWidget);
      });
    }

    testWidgets('a file whose parts are all in other files says so', (tester) async {
      final scene = FakeScene()..externalFilesMissing = 2;
      await open(tester, [scene]);
      scene.finish(StepStatus.empty);
      await poll(tester);
      expect(textOf(tester, 'stepErrorTitle'), 'The parts are in other files');
      expect(key('stepChooseOther'), findsOneWidget);
    });

    testWidgets('the same for a file that ends before the first look at the counts', (tester) async {
      await open(tester, [FakeScene()..externalFilesMissing = 1..finish(StepStatus.empty)]);
      await tester.pump(const Duration(milliseconds: 1)); // less than one poll
      expect(textOf(tester, 'stepErrorTitle'), 'The parts are in other files');
    });

    testWidgets('small iPhone, large text: the way out of an error is on the screen', (tester) async {
      final scene = FakeScene();
      await open(tester, [scene], size: const Size(375, 667), text: 2.35);
      scene.finish(StepStatus.truncated);
      await poll(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(key('stepChooseOther')).bottom, lessThan(667));
      expect(tester.getRect(find.byType(TextButton).last).bottom, lessThanOrEqualTo(667));
    });

    testWidgets('over the limit while drawing: once more with less detail', (tester) async {
      final first = FakeScene(), second = FakeScene();
      await open(tester, [first, second]);
      first
        ..nodesKnown = true
        ..ready = 1;
      await poll(tester);
      first.finish(StepStatus.memory);
      await poll(tester);
      expect(textOf(tester, 'stepErrorTitle'), 'Not enough memory');
      expect(first.options!.lowDetail, isFalse);
      await tester.tap(key('stepRetryLow'));
      await poll(tester);
      expect(second.options!.lowDetail, isTrue);
      second.finish();
      await poll(tester);
      expect(find.textContaining('Shown with less detail'), findsOneWidget);
    });

    testWidgets('what is missing is counted, and can be read again later', (tester) async {
      final scene = FakeScene()
        ..facesMissing = 4
        ..failed = {2};
      await open(tester, [scene]);
      scene.finish(StepStatus.partial);
      await poll(tester);
      const text = 'Not everything in this file is shown. Missing: damaged faces (4), parts (1).';
      expect(find.text(text), findsOneWidget);
      await tester.tap(find.descendant(of: key('stepMissing'), matching: find.byType(IconButton)));
      await tester.pump();
      expect(find.text(text), findsNothing);
      await tester.tap(key('stepInfo'));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(find.text('AP214'), findsOneWidget);
      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.tap(key('stepParts'));
      await tester.pump();
      expect(find.text('Cannot be shown'), findsOneWidget);
      expect(key('stepEye-2'), findsNothing);
    });

    test('the app ended while opening: the next start names the file, once', () async {
      OpeningMarker(tmp).set('/private/var/Inbox/压缩机 v2.STEP');
      final state = await makeState();
      expect(state.stepClosedLastTime, '压缩机 v2.STEP');
      expect((await makeState()).stepClosedLastTime, isNull);
    });

    testWidgets('... and says so on the home page without opening it again', (tester) async {
      OpeningMarker(tmp).set('/tmp/pump.step');
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = await makeState();
      await tester.pumpWidget(Stl2StpApp(state: state));
      await tester.pumpAndSettle();
      expect(find.textContaining('while opening “pump.step”'), findsOneWidget);
      expect(find.byType(StepScreen), findsNothing);
      await tester.tap(find.descendant(of: key('stepClosedNote'), matching: find.text('OK')));
      await tester.pumpAndSettle();
      expect(key('stepClosedNote'), findsNothing);
    });

    testWidgets('the mark is there while reading and gone afterwards', (tester) async {
      final scene = FakeScene();
      await open(tester, [scene]);
      final mark = File('${tmp.path}/opening-step.txt');
      expect(mark.readAsStringSync(), 'Model.STP');
      scene.finish(StepStatus.format);
      await poll(tester);
      expect(mark.existsSync(), isFalse);
    });
  });

  group('units', () {
    test('the unit of the file is shown in the language of the app', () async {
      final zh = await S.load('zh'), en = await S.load('en');
      expect(unitName(zh, 'millimetre'), '毫米');
      expect(unitName(en, 'inch'), 'Inches');
      expect(unitName(zh, 'millimetre+inch'), '毫米 + 英寸');
      expect(unitName(zh, 'furlong'), 'furlong', reason: 'better than nothing');
      expect(unitName(zh, ''), '没有写');
    });

    testWidgets('unknown unit: millimetres, and said so', (tester) async {
      final scene = FakeScene(unit: '');
      await open(tester, [scene]);
      scene.finish();
      await poll(tester);
      expect(textOf(tester, 'stepSize'), '90 × 20 × 30 mm');
      expect(key('stepUnitUnknown'), findsOneWidget);
    });

    testWidgets('an inch file starts in inches; the switch changes it', (tester) async {
      final scene = FakeScene(unit: 'inch');
      await open(tester, [scene]);
      scene.finish();
      await poll(tester);
      expect(textOf(tester, 'stepSize'), '3.543 × 0.787 × 1.181 in');
      expect(key('stepUnitUnknown'), findsNothing);
      await tester.tap(find.descendant(of: key('stepUnit'), matching: find.text('mm')));
      await tester.pump();
      expect(textOf(tester, 'stepSize'), '90 × 20 × 30 mm');
    });
  });

  group('parts', () {
    Future<StepController> ready(WidgetTester tester, {FakeScene? scene, Size size = const Size(390, 844), double text = 1}) async {
      final s = scene ?? FakeScene();
      await open(tester, [s], size: size, text: text);
      s.finish();
      await poll(tester);
      return controller(tester);
    }

    testWidgets('list, model and size show the same part', (tester) async {
      final c = await ready(tester);
      await tester.tap(key('stepParts'));
      await tester.pump();
      expect(find.text('Lid'), findsOneWidget);
      expect(find.text('Part 2'), findsOneWidget, reason: 'no name in the file');
      final canvas = tester.getTopLeft(key('stepCanvas'));
      await poll(tester);
      await tester.tapAt(canvas + c.camera.value.project(c.boundsOf(3)!.center, c.viewport));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.selected, 3);
      expect(textOf(tester, 'stepSelected'), 'Foot');
      expect(textOf(tester, 'stepSize'), '10 × 20 × 30 mm');
      await tester.tap(key('stepPart-2'));
      await tester.pump();
      expect(textOf(tester, 'stepSelected'), 'Part 2');
      await tester.tap(key('stepDeselect'));
      await tester.pump();
      expect(c.selected, isNull);
      expect(textOf(tester, 'stepSize'), '90 × 20 × 30 mm');
    });

    testWidgets('the selected part keeps its colour, the others fade', (tester) async {
      await open(tester, [FakeScene()..finish()]);
      await poll(tester);
      final c = controller(tester);
      List<int> where(bool Function(int) test) => [for (final n in c.parts) if (test(n.index)) n.index];
      expect([where(c.isMarked), where(c.isFaded)], [[], []]);
      c.select(2);
      expect([where(c.isMarked), where(c.isFaded)], [[2], [1, 3]]);
      c.isolate(2);
      expect([where(c.isMarked), where(c.isFaded)], [[], []], reason: 'alone it needs no mark');
      c.showAll();
      expect([where(c.isMarked), where(c.isFaded)], [[2], [1, 3]]);
      c.toggleHidden(2);
      expect([where(c.isMarked), where(c.isFaded)], [[], []], reason: 'nothing to look at');
      await tester.pump();
    });

    for (final (name, size, text, list) in [
      ('iPhone', const Size(390, 844), 1.0, false),
      ('small iPhone, largest text', const Size(320, 568), 3.1, false),
      ('small iPhone, largest text, part list open', const Size(320, 568), 3.1, true),
    ]) {
      testWidgets('the size does not cover the model: $name', (tester) async {
        await open(tester, [FakeScene()..finish()], size: size, text: text);
        await poll(tester);
        if (list) {
          await tester.tap(key('stepParts'));
          await poll(tester);
        }
        final c = controller(tester);
        final canvas = tester.getRect(key('stepCanvas'));
        final card = tester.getRect(find.byType(StepSizeCard));
        for (final corner in c.visibleBounds!.corners) {
          final at = c.camera.value.project(corner, canvas.size) + canvas.topLeft;
          expect(at.dy, inInclusiveRange(card.bottom, canvas.bottom));
          expect(at.dx, inInclusiveRange(canvas.left, canvas.right));
        }
      });
    }

    testWidgets('only this, hide, show all', (tester) async {
      final c = await ready(tester);
      await tester.tap(key('stepParts'));
      await tester.pump();
      await tester.tap(key('stepPart-1'));
      await tester.pump();
      await tester.tap(key('stepOnlyThis'));
      await tester.pumpAndSettle();
      expect([for (final p in c.parts) c.isVisible(p.index)], [true, false, false]);
      await tester.tap(key('stepPart-3')); // look at another one
      await tester.pumpAndSettle();
      expect([for (final p in c.parts) c.isVisible(p.index)], [false, false, true]);
      await tester.tap(key('stepShowAll'));
      await tester.pumpAndSettle();
      expect(c.allVisible, isTrue);
      await tester.tap(key('stepHide'));
      await tester.pump();
      expect(c.isVisible(3), isFalse);
      expect(textOf(tester, 'stepSelected'), 'Showing 2 of 3 parts');
      // A hidden part cannot be hit in the model.
      await poll(tester);
      await tester.tapAt(tester.getTopLeft(key('stepCanvas')) + c.camera.value.project(c.boundsOf(3)!.center, c.viewport));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.selected, isNull);
      await tester.tap(key('stepEye-3'));
      await tester.pump();
      expect(c.allVisible, isTrue);
    });

    testWidgets('a part picked in the model is scrolled into view', (tester) async {
      final c = await ready(tester, scene: FakeScene(count: 60));
      await tester.tap(key('stepParts'));
      await poll(tester);
      expect(key('stepPart-55'), findsNothing);
      c.select(55);
      await tester.pumpAndSettle();
      expect(key('stepPart-55').hitTestable(), findsOneWidget);
    });

    testWidgets('one part: no list, a tap selects nothing', (tester) async {
      final c = await ready(tester, scene: FakeScene(count: 1));
      expect(key('stepParts'), findsNothing);
      await tester.tapAt(tester.getCenter(key('stepCanvas')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.selected, isNull);
    });

    testWidgets('gestures: one finger turns, two move and zoom, Reset undoes it', (tester) async {
      final c = await ready(tester);
      final start = c.camera.value;
      final middle = tester.getCenter(key('stepCanvas'));
      expect(key('stepHint'), findsOneWidget);
      await tester.dragFrom(middle, const Offset(80, 30));
      await tester.pump();
      expect(c.camera.value.yaw, isNot(start.yaw));
      expect(c.camera.value.target, start.target);
      expect(key('stepHint'), findsNothing, reason: 'the user knows now');
      final turned = c.camera.value;
      final a = await tester.startGesture(middle - const Offset(40, 0)), b = await tester.startGesture(middle + const Offset(40, 0));
      await a.moveBy(const Offset(-60, 0));
      await b.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(c.camera.value.halfHeight, lessThan(turned.halfHeight));
      expect(c.camera.value.yaw, turned.yaw, reason: 'two fingers do not turn');
      await a.up();
      await b.up();
      await tester.tap(key('stepReset'));
      await tester.pumpAndSettle();
      expect(c.camera.value, start);
      for (final view in StandardView.values) {
        await tester.tap(key('stepViews'));
        await tester.pumpAndSettle();
        await tester.tap(key('stepView-${view.name}'));
        await tester.pumpAndSettle();
        expect(c.camera.value.pitch, closeTo(const OrbitCamera().turnTo(view).pitch, 1e-9));
        await tester.tapAt(const Offset(195, 300)); // closes the sheet
        await tester.pumpAndSettle();
      }
      expect(c.edges, isTrue);
      await tester.tap(key('stepEdges'));
      expect(c.edges, isFalse);
    });

    testWidgets('every control has a name for VoiceOver and is large enough to hit', (tester) async {
      final handle = tester.ensureSemantics();
      await ready(tester);
      await tester.tap(key('stepParts'));
      await tester.pump();
      await tester.tap(key('stepPart-1'));
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      for (final label in ['Reset', 'Views', 'Edges', 'Parts 3', 'Hide Lid', 'Clear selection', 'File info']) {
        expect(find.bySemanticsLabel(label).evaluate().isNotEmpty || find.byTooltip(label).evaluate().isNotEmpty, isTrue,
            reason: label);
      }
      expect(find.bySemanticsLabel(RegExp('3D model of Model.STP')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Part size: X 10, Y 20, Z 30 millimetres')), findsOneWidget);
      handle.dispose();
    });

    for (final (name, size, text) in [
      ('smallest iPhone, largest text', const Size(320, 568), 3.1),
      ('iPhone SE, large text', const Size(375, 667), 2.0),
      ('iPhone sideways', const Size(667, 375), 1.3),
      ('iPad', const Size(1032, 1376), 1.0),
      ('iPad in a narrow window', const Size(375, 1024), 1.5),
    ]) {
      for (final language in ['en', 'zh']) {
        testWidgets('nothing overflows: $name, $language', (tester) async {
          final scene = FakeScene(unit: '', names: ['A rather long name of a part that does not fit in one line'])
            ..facesMissing = 2;
          await open(tester, [scene], size: size, text: text, language: language);
          await poll(tester);
          scene.finish(StepStatus.partial);
          await poll(tester);
          await tester.tap(key('stepParts'));
          await poll(tester);
          await tester.tap(key('stepPart-1').first, warnIfMissed: false);
          controller(tester).select(1);
          await poll(tester);
          expect(tester.getSize(key('stepCanvas')).height, greaterThan(60), reason: 'the model stays visible');
          await tester.tap(key('stepViews'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  });

  group('home', () {
    for (final (name, size) in [('phone', const Size(390, 844)), ('iPad', const Size(1376, 1032))]) {
      testWidgets('$name: STEP can be opened from the first screen, without a word about Pro', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(Stl2StpApp(state: await makeState()));
        await tester.pumpAndSettle();
        expect(key('stepCard').hitTestable(), findsOneWidget);
        final texts = tester.widgetList<Text>(find.descendant(of: key('stepCard'), matching: find.byType(Text)));
        expect(texts.map((t) => t.data), ['Open STEP File', 'View .step and .stp models']);
        // Viewing first, then converting.
        expect(find.text('STEP Viewer'), findsOneWidget);
        final cards = ['stepCard', 'importCard', 'batchButton'].map((k) => tester.getRect(key(k))).toList();
        for (var i = 1; i < cards.length; i++) {
          expect(cards[i].top, greaterThan(cards[i - 1].bottom));
        }
        expect(cards[0].height, greaterThan(cards[1].height));
      });
    }
  });

  for (final language in ['en', 'zh']) {
    testWidgets('home: the name stays on one line on a small screen with large text ($language)', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final heights = <double>[];
      for (final scale in [1.0, 2.35]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(Stl2StpApp(state: await makeState({'language': language})));
        await tester.pumpAndSettle();
        final title = tester.getRect(find.text(language == 'zh' ? 'STEP查看器' : 'STEP Viewer'));
        expect(title.left, 16);
        expect(title.right, lessThanOrEqualTo(359));
        heights.add(title.height);
      }
      expect(heights[1], inInclusiveRange(heights[0] * 0.9, heights[0] * 2.4));
      expect(tester.takeException(), isNull);
    });
  }

  test('release builds have no test page unless asked for', () {
    final source = File('lib/step/step_test_info.dart').readAsStringSync();
    expect(source, contains("const stepTestInfoBuilt = !kReleaseMode || bool.fromEnvironment('STL2STP_TEST_INFO');"));
    // GitHub adds it for a test tag only, see tool/ios/test_release_signing.py.
    for (final f in ['../../codemagic.yaml', '../../.github/workflows/ios-testflight.yml']) {
      expect(File(f).readAsStringSync(), isNot(contains('STL2STP_TEST_INFO')), reason: f);
    }
  });

  testWidgets('test page copies everything at once', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final scene = FakeScene();
    await open(tester, [scene]);
    scene.finish();
    await poll(tester);
    await tester.tap(key('stepTestInfo'));
    await tester.pumpAndSettle();
    await tester.tap(key('stepTestCopy'));
    await tester.pump();
    for (final part in ['peak memory MB', 'triangles', '"parts": 3', 'first part s', 'all parts s']) {
      expect(copied, contains(part));
    }
  });
}
