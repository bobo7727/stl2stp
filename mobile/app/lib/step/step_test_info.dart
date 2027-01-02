import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/memory_guard.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'step_canvas.dart';
import 'step_controller.dart';

/// Measurements for testers. Never in the App Store build: release builds need
/// `--dart-define=STL2STP_TEST_INFO=true`. In English only, for that reason.
/// Constant, so that the compiler leaves the page out of other builds;
/// tool/ios/release_signing.py looks for its texts in the finished app.
const stepTestInfoBuilt = !kReleaseMode || bool.fromEnvironment('STL2STP_TEST_INFO');

/// Tests hide the page with this.
bool stepTestInfo = true;

Future<int> _memoryInUse() async {
  if (!Platform.isIOS) return ProcessInfo.currentRss;
  try {
    return await MemoryBudget.channel.invokeMethod<int>('used') ?? -1;
  } catch (_) {
    return -1;
  }
}

Future<void> showStepTestInfo(BuildContext context, StepController controller, GlobalKey canvas) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      barrierColor: Colors.transparent,
      builder: (_) => _TestInfo(controller: controller, canvas: canvas),
    );

class _TestInfo extends StatefulWidget {
  const _TestInfo({required this.controller, required this.canvas});
  final StepController controller;
  final GlobalKey canvas;

  @override
  State<_TestInfo> createState() => _TestInfoState();
}

class _TestInfoState extends State<_TestInfo> {
  Map<String, Object> _values = const {};
  String _spin = 'not run';
  Timer? _turning;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _turning?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final memory = await _memoryInUse();
    if (!mounted) return;
    setState(() => _values = {
          ...widget.controller.diagnostics(),
          'memory now MB': (memory / 1e5).round() / 10,
          'turning test': _spin,
          'system': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        });
  }

  SceneKitCanvasState? get _native {
    SceneKitCanvasState? found;
    void visit(Element e) {
      if (e is StatefulElement && e.state is SceneKitCanvasState) {
        found = e.state as SceneKitCanvasState;
      } else {
        e.visitChildren(visit);
      }
    }

    widget.canvas.currentContext?.visitChildElements(visit);
    return found;
  }

  /// Turns the model for 10 seconds and counts the frames the view really drew.
  Future<void> _turn() async {
    final native = _native;
    await native?.takeStats();
    final clock = Stopwatch()..start();
    final start = widget.controller.camera.value;
    final done = Completer<void>();
    _turning = Timer.periodic(const Duration(milliseconds: 4), (timer) {
      final s = clock.elapsedMicroseconds / 1e6;
      if (s >= 10) {
        timer.cancel();
        done.complete();
      } else {
        widget.controller.camera.value = start.copyWith(yaw: start.yaw + s * 0.6283185307);
      }
    });
    setState(() => _spin = 'running');
    await done.future;
    final stats = await native?.takeStats();
    widget.controller.camera.value = start;
    if (!mounted) return;
    _spin = stats == null
        ? 'no native view'
        : '${(stats.frames / 10).toStringAsFixed(1)} frames/s, longest gap ${stats.longestMs.round()} ms';
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final text = _values.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SelectableText(text,
                  key: const Key('stepTestText'), style: TextStyle(fontSize: 13, height: 1.5, color: t.label)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                child: OutlinedButton(
                    key: const Key('stepTestTurn'),
                    onPressed: _spin == 'running' ? null : _turn,
                    child: const Text('Turn for 10 s')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  key: const Key('stepTestCopy'),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final copied = S.of(context).t('x.copied');
                    await Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent(' ').convert(_values)));
                    messenger.showSnackBar(SnackBar(content: Text(copied)));
                  },
                  child: const Text('Copy'),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
