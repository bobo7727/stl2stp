// The STEP viewer on a simulator: the real app, the real engine and the real
// SceneKit view. Checks what only a device can show and asks for pictures.
//
// Run by `CHECK=step-viewer bash tool/ios/store_screenshots.sh`, in the same way
// as store_screenshots_test.dart. Test-only; nothing here ships.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/main.dart' show createEngine;
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/flow.dart' show openModel;
import 'package:stl2stp_app/screens/home_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/step/camera.dart';
import 'package:stl2stp_app/step/step_canvas.dart';
import 'package:stl2stp_app/step/step_controller.dart';
import 'package:stl2stp_app/step/step_screen.dart';
import 'package:stl2stp_app/step/step_test_info.dart';

/// Shared with the script and the XCTest (simulator apps see the Mac's /tmp).
const _dir = '/tmp/stl2stp-shots';
const _winch = '$_dir/in/winch.step';

void main() {
  final enabled = File('$_dir/enabled');
  if (!enabled.existsSync()) return; // app launched for the plain RunnerTests
  final device = enabled.readAsStringSync();

  final cold = device == 'cold'; // started by a file, see cold_open in the script

  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late AppState state;
  final measurements = StringBuffer();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'onboardingSeen': true,
      'language': 'en',
      'themeMode': 'light',
      for (final id in AppState.closableProCards) 'proCardClosed.$id': true,
    });
    await S.preload();
    state = AppState(
        engine: createEngine(releaseMode: true),
        prefs: await SharedPreferences.getInstance(),
        outputDir: Directory('$_dir/out')..createSync(recursive: true));
    stepTestInfo = false; // as in the App Store
  });

  tearDownAll(() {
    File('$_dir/measurements.txt').writeAsStringSync('$measurements');
    final problems = [for (final f in binding.failureMethodsDetails) '${f.methodName}: ${f.details}'];
    // Renamed into place so the XCTest never reads half a file.
    File('$_dir/result.tmp')
      ..writeAsStringSync(problems.isEmpty ? 'ok' : problems.join('\n'))
      ..renameSync('$_dir/result.txt');
  });

  Finder key(String k) => find.byKey(Key(k));

  Future<void> settle(WidgetTester tester, [int tenths = 10]) async {
    for (var i = 0; i < tenths; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> until(WidgetTester tester, bool Function() ready, String what, {int seconds = 60}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) throw TestFailure('timeout waiting for $what');
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester);
    final request = File('$_dir/$name.request')..writeAsStringSync('');
    // The first picture after a simulator has started takes about a minute.
    await until(tester, () => !request.existsSync(), 'the picture $name', seconds: 240);
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    await settle(tester, 6);
  }

  /// Long pages build only what is near the screen.
  Future<void> scrollTo(WidgetTester tester, String k, Finder page) async {
    final list = find.descendant(of: page, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(key(k), 120, scrollable: list);
    await tester.ensureVisible(key(k));
    await settle(tester, 6);
  }

  StepController controller(WidgetTester tester) => tester.state<StepScreenState>(find.byType(StepScreen)).controller;

  Future<StepController> open(WidgetTester tester, String path) async {
    navigatorKey.currentState!.popUntil((r) => r.isFirst);
    await settle(tester, 6);
    unawaited(openStep(navigatorKey.currentContext!, path));
    await until(tester, () => find.byType(StepScreen).evaluate().isNotEmpty, 'the viewer');
    final c = controller(tester);
    await until(tester, () => c.phase != StepPhase.loading, path);
    await settle(tester);
    return c;
  }

  Future<FrameStats> frames(WidgetTester tester) =>
      tester.state<SceneKitCanvasState>(find.byType(SceneKitCanvas)).takeStats();

  Future<void> home(WidgetTester tester) async {
    await tester.pumpWidget(Stl2StpApp(state: state));
    await until(tester, () => key('stepCard').evaluate().isNotEmpty, 'the home page');
  }

  Future<void> tapPart(WidgetTester tester, StepController c, String name) async {
    final part = c.parts.firstWhere((n) => n.name == name);
    final corner = tester.getTopLeft(key('stepCanvas'));
    await tester.tapAt(corner + c.camera.value.project(c.boundsOf(part.index)!.center, c.viewport));
    await settle(tester, 8);
    expect(c.nodes[c.selected ?? 0].name, name);
  }

  bool shows(WidgetTester tester, String name) {
    final open = find.byType(StepScreen).evaluate();
    if (open.length != 1) return false;
    return p.basename((open.single.widget as StepScreen).path) == name &&
        controller(tester).phase == StepPhase.ready;
  }

  if (cold) {
    testWidgets('files that iOS itself hands over', (tester) async {
      await tester.pumpWidget(Stl2StpApp(state: state));
      await until(tester, () => shows(tester, 'Cold.STP'), 'the file that started the app');
      await shot(tester, '60-cold-start');
      File('$_dir/cold-ok').writeAsStringSync('');
      await until(tester, () => shows(tester, 'Warm.step'), 'the file that came while the app was in the background');
      await shot(tester, '61-from-the-background');
    });
    return;
  }

  testWidgets('assembly', (tester) async {
    await home(tester);
    expect(state.engine.isReal, isTrue, reason: state.engine.name);
    await shot(tester, '01-home');

    final c = await open(tester, _winch);
    expect(c.phase, StepPhase.ready);
    expect(c.parts, hasLength(12));
    // A fresh simulator first compiles its shaders.
    var drawn = 0;
    final clock = Stopwatch()..start();
    while (drawn == 0 && clock.elapsed.inSeconds < 60) {
      await settle(tester, 2);
      drawn = (await frames(tester)).frames;
    }
    expect(drawn, greaterThan(0), reason: 'SceneKit has drawn nothing');
    measurements.writeln('first frame after ${clock.elapsedMilliseconds} ms');
    await shot(tester, '02-assembly');

    await tapPart(tester, c, 'Handle');
    await shot(tester, '03-picked');
    await tap(tester, 'stepParts');
    await shot(tester, '04-picked-with-list');
    await tap(tester, 'stepOnlyThis');
    await shot(tester, '05-only-this');
    await tap(tester, 'stepShowAll');
    await tap(tester, 'stepHide');
    await shot(tester, '06-hidden');
    await tap(tester, 'stepShowAll');
    await tap(tester, 'stepParts');

    await tap(tester, 'stepViews');
    await tap(tester, 'stepView-front');
    expect(c.camera.value.pitch, closeTo(const OrbitCamera().turnTo(StandardView.front).pitch, 1e-9));
    await shot(tester, '07-views');
    navigatorKey.currentState!.pop();
    await settle(tester, 6);
    await tap(tester, 'stepReset');
    await tap(tester, 'stepEdges');
    await shot(tester, '08-no-edges');
    await tap(tester, 'stepEdges');
    await tap(tester, 'stepInfo');
    await shot(tester, '09-info');
    navigatorKey.currentState!.pop();
    await settle(tester, 6);

    state.themeMode = ThemeMode.dark;
    await shot(tester, '10-dark');
    state.language = 'zh';
    state.themeMode = ThemeMode.light;
    await shot(tester, '11-chinese');
    navigatorKey.currentState!.pop();
    await shot(tester, '12-home-chinese');
    state.language = 'en';
  });

  testWidgets('from another app, through the app delegate', (tester) async {
    await home(tester);
    Future<String> send(String folder, String source) async {
      final file = File('$_dir/in/$folder/Part.STP')..createSync(recursive: true);
      file.writeAsBytesSync(File(source).readAsBytesSync());
      final before = find.byType(StepScreen).evaluate().map((e) => (e.widget as StepScreen).path).toList();
      File('$_dir/open-url.tmp')
        ..writeAsStringSync(file.path)
        ..renameSync('$_dir/open-url');
      await until(tester, () {
        return shows(tester, 'Part.STP') && !before.contains(tester.widget<StepScreen>(find.byType(StepScreen)).path);
      }, 'the file from $folder');
      expect(file.existsSync(), isTrue, reason: 'it belongs to the other app');
      return tester.widget<StepScreen>(find.byType(StepScreen)).path;
    }

    final first = await send('one', _winch);
    expect(controller(tester).parts, hasLength(12));
    await shot(tester, '50-from-another-app');
    final second = await send('two', '$_dir/in/gear.step');
    expect(second, isNot(first), reason: 'same name, another file');
    expect(controller(tester).parts, hasLength(1));
    await until(tester, () => !File(first).existsSync(), 'the first copy to be deleted', seconds: 5);
    navigatorKey.currentState!.pop();
    await until(tester, () => !File(second).parent.existsSync(), 'the second copy to be deleted', seconds: 5);
    expect(key('stepCard'), findsOneWidget, reason: 'one step back');
  });

  testWidgets('convert, open the result, compare the sizes', (tester) async {
    await home(tester);
    unawaited(openModel(tester.element(key('stepCard')), '$_dir/in/gear.stl'));
    await until(tester, () => key('convertButton').evaluate().isNotEmpty, 'the preview');
    await settle(tester);
    await tap(tester, 'convertButton');
    await until(tester, () => key('doneTitle').evaluate().isNotEmpty, 'the conversion', seconds: 240);
    await scrollTo(tester, 'viewResult', find.byType(DoneScreen));
    await shot(tester, '40-result');
    await tap(tester, 'viewResult');
    await until(tester, () => controller(tester).phase != StepPhase.loading, 'the result');
    expect(controller(tester).sizeCheck?.matches, isTrue);
    await shot(tester, '41-same-size');
    final path = tester.widget<StepScreen>(find.byType(StepScreen)).path;
    navigatorKey.currentState!.popUntil((r) => r.isFirst);
    await settle(tester);

    final size = state.history.first.sourceSize!;
    unawaited(openStep(navigatorKey.currentContext!, path, stlSize: [size[0], size[1], size[2] * 1.05]));
    await until(tester, () => find.byType(StepScreen).evaluate().isNotEmpty, 'the viewer');
    await until(tester, () => controller(tester).phase != StepPhase.loading, 'the result');
    expect(controller(tester).sizeCheck?.matches, isFalse);
    await shot(tester, '42-other-size');
    navigatorKey.currentState!.popUntil((r) => r.isFirst);
    await settle(tester);

    await scrollTo(tester, 'historyView', find.byType(HomeScreen));
    await shot(tester, '43-history');
    await tester.tap(key('historyView').first);
    await until(tester, () => find.byType(StepScreen).evaluate().isNotEmpty, 'the viewer');
    await until(tester, () => controller(tester).phase != StepPhase.loading, 'the result');
    expect(controller(tester).sizeCheck?.matches, isTrue);
    navigatorKey.currentState!.pop();
    await settle(tester);
    expect(File(path).existsSync(), isTrue, reason: 'looking at a result never deletes it');
  });

  testWidgets('one part, damaged and incomplete files', (tester) async {
    await home(tester);
    final gear = await open(tester, '$_dir/in/gear.step');
    expect(gear.phase, StepPhase.ready);
    expect(gear.inches, isTrue);
    await shot(tester, '20-one-part');

    final text = File(_winch).readAsStringSync();
    final broken = File('$_dir/in/broken/winch.step')..createSync(recursive: true);
    broken.writeAsStringSync(text.substring(0, text.length ~/ 2));
    expect((await open(tester, broken.path)).phase, StepPhase.failed);
    await shot(tester, '21-broken');

    var left = 3;
    final partial = File('$_dir/in/partial/winch.step')..createSync(recursive: true);
    partial.writeAsStringSync(text.replaceAllMapped(
        RegExp(r"(ADVANCED_FACE\('',\(#\d+\)),#\d+"), (m) => left-- > 0 ? '${m[1]},\$' : m[0]!));
    expect((await open(tester, partial.path)).info.facesMissing, 3);
    await shot(tester, '22-incomplete');
    navigatorKey.currentState!.pop();
    await settle(tester);

    state.openingMarker.set('pump-housing.step');
    final next = AppState(engine: state.engine, prefs: state.prefs, outputDir: state.outputDir);
    await tester.pumpWidget(Stl2StpApp(key: UniqueKey(), state: next));
    await settle(tester);
    expect(key('stepClosedNote'), findsOneWidget);
    await shot(tester, '23-after-a-crash');
  });

  testWidgets('opened and left 30 times, also in the middle of loading', (tester) async {
    await home(tester);
    for (var i = 0; i < 30; i++) {
      unawaited(openStep(navigatorKey.currentContext!, _winch));
      await tester.pump();
      await settle(tester, 3 + i % 10);
      final clock = Stopwatch()..start();
      navigatorKey.currentState!.pop();
      await tester.pump();
      expect(clock.elapsedMilliseconds, lessThan(1000), reason: 'leaving must be immediate');
      await until(tester, () => find.byType(StepScreen).evaluate().isEmpty, 'the viewer to go away ($i)', seconds: 5);
    }
    expect((await open(tester, _winch)).phase, StepPhase.ready);
  });

  testWidgets('test page: measurements', (tester) async {
    stepTestInfo = true;
    await home(tester);
    await open(tester, _winch);
    await tap(tester, 'stepTestInfo');
    await tester.tap(key('stepTestTurn'));
    await settle(tester, 125);
    await shot(tester, '30-test-page');
    final text = tester.widget<SelectableText>(key('stepTestText')).data!;
    measurements.writeln('$device\n$text');
    expect(text, contains('frames/s'));
    expect(text, isNot(contains('turning test: 0.0 ')), reason: 'the model did not turn');
    expect(text, isNot(contains('memory now MB: -')), reason: 'iOS did not report the memory in use');
  });
}
