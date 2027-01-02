// STEP files that other apps hand over, without iOS: a fake of its channel.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/core/engine.dart';
import 'package:stl2stp_app/core/models.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/screens/converting_screen.dart';
import 'package:stl2stp_app/screens/done_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/screens/home_screen.dart';
import 'package:stl2stp_app/screens/onboarding_screen.dart';
import 'package:stl2stp_app/state/app_state.dart';
import 'package:stl2stp_app/step/incoming_files.dart';
import 'package:stl2stp_app/step/step_screen.dart';

const _channel = MethodChannel('stl2stp/files');

/// Finishes a conversion when the test says so.
class HeldEngine extends DemoEngine {
  final gate = Completer<void>();

  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    await gate.future;
    File(request.outputPath).writeAsStringSync('x');
    return ConvertResult(status: CoreStatus.ok, outputPath: request.outputPath);
  }
}

void main() {
  late Directory tmp;
  late List<String> native; // what the native side holds
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await S.preload();
  });
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('stl2stp_incoming');
    native = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'take');
      final all = native;
      native = [];
      return all;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    tmp.deleteSync(recursive: true);
  });

  Future<AppState> start(WidgetTester tester, {ConversionEngine? engine, bool onboarded = true}) async {
    SharedPreferences.setMockInitialValues({'onboardingSeen': onboarded, 'language': 'en'});
    final state = AppState(
        engine: engine ?? DemoEngine(),
        prefs: await SharedPreferences.getInstance(),
        outputDir: tmp,
        incoming: IncomingFiles(enabled: true));
    await tester.pumpWidget(Stl2StpApp(state: state));
    await settle(tester);
    return state;
  }

  Future<void> arrive(WidgetTester tester, List<String> paths) async {
    native.addAll(paths);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name, const StandardMethodCodec().encodeMethodCall(const MethodCall('arrived')), (_) {});
    await settle(tester);
  }

  List<String> viewers(WidgetTester tester) =>
      [for (final v in tester.widgetList<StepScreen>(find.byType(StepScreen, skipOffstage: false))) p.basename(v.path)];

  testWidgets('a file that started the app opens above the home page', (tester) async {
    native = ['/opened/1/Part.STP'];
    await start(tester);
    expect(viewers(tester), ['Part.STP']);
    navigatorKey.currentState!.pop();
    await settle(tester);
    expect(viewers(tester), isEmpty);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('also on the very first start, before the introduction', (tester) async {
    native = ['/opened/1/Part.step'];
    await start(tester, onboarded: false);
    expect(viewers(tester), ['Part.step']);
    navigatorKey.currentState!.pop();
    await settle(tester);
    expect(find.byType(OnboardingScreen), findsOneWidget);
  });

  testWidgets('one more file replaces the open one, whatever lies over it', (tester) async {
    await start(tester);
    await arrive(tester, ['/opened/1/Part.step']);
    unawaited(showDialog<void>(
        context: tester.element(find.byType(StepScreen)), builder: (_) => const AlertDialog(title: Text('over it'))));
    await settle(tester);
    expect(find.text('over it'), findsOneWidget);
    await arrive(tester, ['/opened/2/Part.step']);
    expect(find.text('over it'), findsNothing);
    expect(tester.widget<StepScreen>(find.byType(StepScreen, skipOffstage: false)).path, '/opened/2/Part.step');
    navigatorKey.currentState!.pop();
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget, reason: 'one step back, not two');
  });

  testWidgets('during a conversion: said at once, opened above its result', (tester) async {
    final engine = HeldEngine();
    final state = await start(tester, engine: engine);
    const info = MeshInfo(
        path: '/a.stl', fileName: 'a.stl', fileSize: 1, faces: 12, vertices: 8, edges: 18, //
        min: [0, 0, 0], max: [1, 1, 1], isAscii: false);
    unawaited(navigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => ConvertingScreen(
            request: state.requestFor(info, const ConvertSettings()), model: LoadedModel(info, null)))));
    await settle(tester);
    await arrive(tester, ['/opened/1/First.step']);
    expect(find.textContaining('First.step'), findsOneWidget);
    await arrive(tester, ['/opened/2/Second.step']);
    expect(viewers(tester), isEmpty);
    expect(find.byType(ConvertingScreen), findsOneWidget);

    engine.gate.complete();
    await settle(tester);
    await settle(tester);
    expect(viewers(tester), ['Second.step'], reason: 'the last one');
    navigatorKey.currentState!.pop();
    await settle(tester);
    expect(find.byType(DoneScreen), findsOneWidget, reason: 'the result was not missed');
  });

  testWidgets('a file that did not arrive is reported', (tester) async {
    await start(tester);
    await arrive(tester, ['']);
    expect(viewers(tester), isEmpty);
    expect(find.textContaining('did not arrive'), findsOneWidget);
  });

  test('only the copy and its own folder are removed', () {
    stepCopies = true;
    addTearDown(() => stepCopies = Platform.isIOS);
    File make(String path) => File(p.join(tmp.path, path))
      ..createSync(recursive: true);
    final opened = make('opened/1/a.step'), beside = make('opened/2/a.step');
    deleteStepCopy(opened.path);
    expect([opened.parent.existsSync(), beside.existsSync()], [false, true]);
    final picked = make('picked/a.step');
    deleteStepCopy(picked.path);
    expect([picked.existsSync(), picked.parent.existsSync()], [false, true]);
    final full = make('opened/3/a.step');
    final other = make('opened/3/other.txt');
    deleteStepCopy(full.path);
    expect([full.existsSync(), other.existsSync()], [false, true]);
  });
}

/// The viewer polls the engine, so nothing here ever settles by itself.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
