// The engine must never start a conversion while the previous worker still
// holds native memory, and must never hang when that cleanup does not end.
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stl2stp_app/app.dart';
import 'package:stl2stp_app/batch/batch_runner.dart';
import 'package:stl2stp_app/core/demo_engine.dart';
import 'package:stl2stp_app/core/engine.dart';
import 'package:stl2stp_app/core/ffi_engine.dart';
import 'package:stl2stp_app/core/memory_guard.dart';
import 'package:stl2stp_app/core/models.dart';
import 'package:stl2stp_app/l10n/strings.dart';
import 'package:stl2stp_app/screens/converting_screen.dart';
import 'package:stl2stp_app/screens/flow.dart';
import 'package:stl2stp_app/state/app_state.dart';

/// Stands in for the native worker: records its start, reports the status named
/// in the input path, then "cleans up" until `<in>.release` exists (blocked
/// like a long stl2stp_destroy).
void _slowCleanupWorker(Map<String, Object?> a) {
  final input = a['in'] as String;
  File('$input.started').writeAsStringSync('x');
  final fail = input.contains('fail');
  if (!fail) File(a['out'] as String).writeAsStringSync('ISO-10303-21;');
  if (input.contains('throw')) throw StateError('boom');
  (a['port'] as SendPort).send({
    't': 'done',
    'status': fail ? CoreStatus.errorOcct : CoreStatus.ok,
    'error': '',
    'failed': null,
    'warnings': <int>[],
    'facesAfter': null,
    'verified': null,
    'topo': [1, 1, 12, 1, 1],
  });
  while (!File('$input.release').existsSync()) {
    sleep(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;
  final inputs = <String>{};
  setUp(() => dir = Directory.systemTemp.createTempSync('stl2stp_cleanup'));
  tearDown(() async {
    for (final i in inputs) {
      File(i).parent.createSync(recursive: true);
      File('$i.release').writeAsStringSync('x');
    }
    inputs.clear();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    dir.deleteSync(recursive: true);
  });

  String input(String name) {
    final path = '${dir.path}/$name';
    inputs.add(path);
    return path;
  }

  void release(String path) => File('$path.release').writeAsStringSync('x');
  bool started(String path) => File('$path.started').existsSync();

  Future<ConvertResult> convert(FfiEngine e, String path) async {
    final token = e.newCancelToken();
    try {
      return await e.convert(
          ConvertRequest(inputPath: path, outputPath: '$path.step', settings: const ConvertSettings(), faces: 12),
          onProgress: (_) {},
          cancel: token);
    } finally {
      token.dispose();
    }
  }

  FfiEngine engine([Duration limit = const Duration(milliseconds: 300)]) =>
      FfiEngine.testInstance(worker: _slowCleanupWorker, cleanupLimit: limit);

  const soon = Timeout(Duration(seconds: 10));

  test('normal case: finished only after cleanup, then the next one runs', () async {
    final e = engine(const Duration(seconds: 30));
    final a = input('a.stl'), b = input('b.stl');
    var finished = false;
    final f = convert(e, a).whenComplete(() => finished = true);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(started(a), isTrue);
    expect(finished, isFalse, reason: 'cleanup is still running');
    release(a);
    expect((await f).ok, isTrue);
    release(b);
    expect((await convert(e, b)).ok, isTrue);
  }, timeout: soon);

  for (final name in ['ok.stl', 'fail.stl']) {
    test('cleanup never ends ($name): returns, and the next conversion is refused, not started', () async {
      final e = engine();
      final a = input(name), b = input('b.stl');
      final first = await convert(e, a);
      expect(first.ok, name == 'ok.stl');
      expect(File('$a.step').existsSync(), first.ok, reason: 'a good result is kept');

      final second = await convert(e, b);
      expect(second.status, CoreStatus.errorBusy);
      expect(started(b), isFalse);

      // As soon as the old worker is really gone the engine works again.
      release(a);
      release(b);
      var retry = await convert(e, b);
      for (var i = 0; i < 50 && retry.status == CoreStatus.errorBusy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        retry = await convert(e, b);
      }
      expect(retry.ok, isTrue);
    }, timeout: soon);
  }

  test('a refused conversion leaves an existing output file alone', () async {
    final e = engine();
    final a = input('a.stl');
    await convert(e, a);
    final again = await convert(e, a); // same output path
    expect(again.status, CoreStatus.errorBusy);
    expect(File('$a.step').existsSync(), isTrue);
  }, timeout: soon);

  test('a second conversion cannot start while the first one is still running', () async {
    final e = engine(const Duration(seconds: 30));
    final a = input('a.stl'), b = input('b.stl');
    final f = convert(e, a);
    expect((await convert(e, b)).status, CoreStatus.errorBusy);
    expect(started(b), isFalse);
    release(a);
    expect((await f).ok, isTrue);
  }, timeout: soon);

  test('a crashed worker does not block the engine', () async {
    final e = engine();
    final a = input('throw.stl'), b = input('b.stl');
    expect((await convert(e, a)).status, CoreStatus.errorInternal);
    release(b);
    expect((await convert(e, b)).ok, isTrue);
  }, timeout: soon);

  test('batch: cleanup never ends → the queue stops with a clear reason, nothing else starts', () async {
    final a = input('a.stl'), b = input('b.stl'), c = input('c.stl');
    final r = BatchRunner(
      engine: engine(),
      inputs: [for (final i in [a, b, c]) BatchInput(path: i, name: i.split('/').last, size: 1, faces: 12)],
      settings: const ConvertSettings(),
      memoryGuard: const MemoryGuard(),
      budgetBytes: 1 << 40,
      outputPathFor: (src, f) => '$src.${f.extension}',
      onFileDone: (_, _) {},
    );
    await r.run();
    expect([for (final i in r.items) i.state], [BatchItemState.done, BatchItemState.notRun, BatchItemState.notRun]);
    expect([for (final i in r.items.skip(1)) i.stopReason], everyElement(BatchStopReason.cleanup));
    expect(started(b) || started(c), isFalse);
    expect(r.summary.total, 3);
  }, timeout: soon);

  group('UI', () {
    const model = MeshInfo(
        path: 'x', fileName: 'x.stl', fileSize: 1, faces: 12, vertices: 8, edges: 18, min: [0, 0, 0], max: [1, 1, 1], isAscii: false);

    Future<AppState> pump(WidgetTester tester, ConversionEngine e) async {
      await S.preload();
      SharedPreferences.setMockInitialValues({'onboardingSeen': true, 'language': 'zh'});
      final st = AppState(engine: e, prefs: await SharedPreferences.getInstance(), outputDir: dir);
      await tester.pumpWidget(Stl2StpApp(
          state: st,
          homeOverride: ConvertingScreen(
              request: ConvertRequest(
                  inputPath: 'x', outputPath: '${dir.path}/x.step', settings: const ConvertSettings(), faces: 12),
              model: LoadedModel(model, null))));
      return st;
    }

    testWidgets('busy engine: a clear page with Try Again, not a generic error', (tester) async {
      await pump(tester, DemoEngine(stepDelay: Duration.zero, failWith: CoreStatus.errorBusy));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('上一次转换还在收尾'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a STEP file that cannot be stopped blocks the conversion: says to restart the app', (tester) async {
      await pump(tester, DemoEngine(stepDelay: Duration.zero, failWith: CoreStatus.errorStuck));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('请重新启动 App'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving the converting page (iPad: another file opened) cancels the conversion', (tester) async {
      final e = _TokenEngine();
      await pump(tester, e);
      await tester.pump(const Duration(milliseconds: 50));
      expect(e.token!.isCancelled, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(e.token!.isCancelled, isTrue);
      await tester.pump(const Duration(seconds: 1));
    });
  });
}

class _TokenEngine extends DemoEngine {
  _TokenEngine() : super(stepDelay: const Duration(milliseconds: 10));
  CancelToken? token;
  @override
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) {
    token = cancel;
    return super.convert(request, onProgress: onProgress, cancel: cancel);
  }
}
