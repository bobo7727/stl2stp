// App Store pictures of the STEP viewer, in both languages: the real app, the
// real engine and our own models. Test-only; nothing here ships.
//
// Run by `CHECK=step-store bash tool/ios/store_screenshots.sh`, in the same way
// as store_screenshots_test.dart.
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
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/step/step_canvas.dart';
import 'package:stl2stp_app/step/step_controller.dart';
import 'package:stl2stp_app/step/step_screen.dart';
import 'package:stl2stp_app/step/step_test_info.dart';

/// Shared with the script and the XCTest (simulator apps see the Mac's /tmp).
const _dir = '/tmp/stl2stp-shots';

/// Names in winch.step and what they are called in the Chinese pictures.
const _chinese = {
  'Hand winch': '手摇绞车',
  'Base plate': '底板',
  'Side plate': '侧板',
  'Shaft': '轴',
  'Drum': '卷筒',
  'Gear, 24 teeth': '24 齿齿轮',
  'Crank arm': '摇臂',
  'Handle': '手柄',
  'Bolt M8': '螺栓 M8',
};

void main() {
  final enabled = File('$_dir/enabled');
  if (!enabled.existsSync()) return; // app launched for the plain RunnerTests

  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  // The simulator may turn accessibility on in the middle of a test, which
  // flutter_test reports as a leaked SemanticsHandle.
  binding.platformDispatcher.semanticsEnabledTestValue = false;
  final taken = <String>{};
  // On the smallest iPhone with large text: only the home page, not for the store.
  final homeOnly = enabled.readAsStringSync() == 'home';

  tearDownAll(() {
    final problems = [
      for (final f in binding.failureMethodsDetails) '${f.methodName}: ${f.details}',
      if (taken.length != (homeOnly ? 4 : 10)) 'only $taken',
    ];
    // Renamed into place so the XCTest never reads half a file.
    File('$_dir/result.tmp')
      ..writeAsStringSync(problems.isEmpty ? 'ok' : problems.join('\n'))
      ..renameSync('$_dir/result.txt');
  });

  Finder key(String k) => find.byKey(Key(k));

  Future<void> settle(WidgetTester tester, [int tenths = 15]) async {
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

  Future<void> tap(WidgetTester tester, String k) async {
    // On a slow simulator the page may still be sliding in.
    await until(tester, () => key(k).hitTestable().evaluate().isNotEmpty, k);
    await tester.tap(key(k));
    await settle(tester);
  }

  Future<StepController> viewer(WidgetTester tester) async {
    await until(tester, () => find.byType(StepScreen).evaluate().isNotEmpty, 'the viewer');
    final c = tester.state<StepScreenState>(find.byType(StepScreen)).controller;
    await until(tester, () => c.phase != StepPhase.loading, 'the file');
    expect(c.phase, StepPhase.ready);
    // A fresh simulator first compiles its shaders.
    var drawn = 0;
    final clock = Stopwatch()..start();
    while (drawn == 0 && clock.elapsed.inSeconds < 60) {
      await settle(tester, 2);
      drawn = (await tester.state<SceneKitCanvasState>(find.byType(SceneKitCanvas)).takeStats()).frames;
    }
    expect(drawn, greaterThan(0), reason: 'SceneKit has drawn nothing');
    return c;
  }

  for (final language in ['en', 'zh']) {
    testWidgets('store pictures: $language', (tester) async {
      final zh = language == 'zh';
      Future<void> shot(String page) async {
        await settle(tester);
        // Neither the page for testers nor the explanation of the gestures.
        expect(key('stepTestInfo'), findsNothing);
        expect(find.byIcon(Icons.pinch_outlined), findsNothing);
        final request = File('$_dir/$language-$page.request')..writeAsStringSync('');
        await until(tester, () => !request.existsSync(), 'the picture $page', seconds: 240);
        taken.add('$language-$page');
      }

      stepTestInfo = false;
      SharedPreferences.setMockInitialValues({
        'onboardingSeen': true,
        'stepHintSeen': true,
        'language': language,
        'themeMode': 'light',
        // Store pictures must not show prices (App Review Guideline 2.3.7).
        if (!homeOnly) for (final id in AppState.closableProCards) 'proCardClosed.$id': true,
      });
      await S.preload();
      final prefs = await SharedPreferences.getInstance();
      final purchase = createPurchaseService(prefs);
      unawaited(purchase.init());
      final state = AppState(
          engine: createEngine(releaseMode: true), // the real core or an error, never the demo
          prefs: prefs,
          outputDir: Directory('$_dir/out-$language')..createSync(recursive: true),
          purchase: purchase,
          limits: limitsFor(purchase),
          memoryBudgetBytes: await MemoryBudget.detect());
      expect(state.engine.isReal, isTrue, reason: state.engine.name);

      var winch = File('$_dir/in/winch.step').readAsStringSync();
      if (zh) _chinese.forEach((from, to) => winch = winch.replaceAll("'$from'", "'$to'"));
      final assembly = File('$_dir/in/${zh ? '手摇绞车' : 'hand-winch'}.step')..writeAsStringSync(winch);
      final stl = File('$_dir/in/gear.stl').copySync('$_dir/in/${zh ? '齿轮' : 'spur-gear'}.stl');

      await tester.pumpWidget(Stl2StpApp(key: UniqueKey(), state: state));
      await until(tester, () => key('stepCard').evaluate().isNotEmpty, 'the home page');
      if (homeOnly) {
        await shot('home-top');
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
        await shot('home-below');
        await tester.pumpWidget(const SizedBox());
        return;
      }
      unawaited(openStep(navigatorKey.currentContext!, assembly.path));
      final c = await viewer(tester);
      expect(c.parts, hasLength(12));
      expect(c.parts.map((n) => n.name).toSet(), (zh ? _chinese.values : _chinese.keys).skip(1).toSet());
      int part(String name) => c.parts.firstWhere((n) => n.name == (zh ? _chinese[name] : name)).index;
      await shot('1-assembly');

      c.select(part('Handle'));
      await tap(tester, 'stepParts');
      await shot('2-part-and-list');

      await tap(tester, 'stepParts');
      c.select(part('Gear, 24 teeth'));
      await settle(tester);
      await tap(tester, 'stepOnlyThis');
      await shot('3-only-this-part');
      navigatorKey.currentState!.popUntil((r) => r.isFirst);
      await settle(tester);

      unawaited(openModel(tester.element(key('stepCard')), stl.path));
      await until(tester, () => key('convertButton').evaluate().isNotEmpty, 'the preview');
      await settle(tester);
      await tap(tester, 'convertButton');
      await until(tester, () => key('doneTitle').evaluate().isNotEmpty, 'the conversion', seconds: 240);
      final page = find.descendant(of: find.byType(DoneScreen), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(key('viewResult'), 120, scrollable: page);
      await tap(tester, 'viewResult');
      final result = await viewer(tester);
      expect(result.sizeCheck?.matches, isTrue);
      await shot('4-same-size');

      // On iPad the finished conversion stays beside the home page.
      navigatorKey.currentState!.popUntil((r) => r.isFirst);
      await settle(tester);
      expect(state.history, hasLength(1));
      await shot('5-home');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
