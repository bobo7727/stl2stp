import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/engine.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import 'done_screen.dart';
import 'error_screen.dart';
import 'flow.dart';
import 'paywall_screen.dart';
import 'preview_screen.dart';

/// Full-screen progress (ui-spec §4.7), not dismissible; cancel asks first (§4.8).
class ConvertingScreen extends StatefulWidget {
  const ConvertingScreen({super.key, required this.request, required this.model});
  final ConvertRequest request;
  final LoadedModel model;
  @override
  State<ConvertingScreen> createState() => _ConvertingScreenState();
}

class _ConvertingScreenState extends State<ConvertingScreen> with WidgetsBindingObserver {
  late final CancelToken _cancel;
  late final AppState _state;

  /// Why the conversion was cancelled by the app itself (not the user).
  String? _autoCancelKey;
  bool _running = true;
  int? _backgroundTask;
  late final VoidCallback _releaseIncoming;

  /// Time spent with the app in the background during this conversion.
  final _backgroundClock = Stopwatch();
  late final List<Stage> _stages = widget.request.stages;
  ConvertProgress? _progress;
  final _sw = Stopwatch();
  Timer? _tick;
  DateTime _lastUi = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    final state = _state = AppScope.read(context);
    _cancel = state.engine.newCancelToken();
    _releaseIncoming = state.incoming.hold();
    WidgetsBinding.instance.addObserver(this);
    state.haptics.start();
    // iOS: keep running for a while if the user leaves the app (no-op elsewhere).
    state.background
        .begin('stl2stp-convert', onExpire: () => _autoCancel('x.background.expired'))
        .then((id) => _running ? _backgroundTask = id : state.background.end(id));
    _sw.start();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) => _run(state));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // iPad split layout: another file was opened over a running conversion.
    if (_running) _cancel.cancel();
    _tick?.cancel();
    _endBackgroundTask();
    _releaseIncoming(); // the next page is there by now
    super.dispose();
  }

  void _endBackgroundTask() {
    final id = _backgroundTask;
    _backgroundTask = null;
    if (id != null) _state.background.end(id);
  }

  /// Cancels the running conversion for an app-side reason ([reasonKey] is the
  /// message shown on the error screen).
  void _autoCancel(String reasonKey) {
    if (!_running || _cancel.isCancelled) return;
    _autoCancelKey = reasonKey;
    _cancel.cancel();
  }

  @override
  void didHaveMemoryPressure() {
    // iOS memory warning / Android onTrimMemory: stop cleanly before the OS kills the app.
    _autoCancel('x.memory.pressure');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (!_backgroundClock.isRunning) _backgroundClock.start();
    } else if (state == AppLifecycleState.resumed) {
      _backgroundClock.stop();
    }
  }

  void _stopped() {
    _running = false;
    _cancel.dispose();
    _sw.stop();
    _endBackgroundTask();
  }

  Future<void> _run(AppState state) async {
    // Pro may have been revoked or bought since the request was made: what
    // applies now decides, not what applied then.
    final request = widget.request.withMaxFaces(state.maxFacesNow);
    if (state.limitFor(request.faces, request.settings) != null) {
      _stopped();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(S.of(context).t('batch.stop.entitlement'))));
      Navigator.of(context).pop();
      return;
    }
    ConvertResult r;
    try {
      r = await state.convert(request, cancel: _cancel, onProgress: (pr) {
        // Throttle UI updates to ≤ 20 per second.
        final now = DateTime.now();
        if (now.difference(_lastUi).inMilliseconds >= 50 || pr.stage != _progress?.stage) {
          _lastUi = now;
          if (mounted) setState(() => _progress = pr);
        }
      });
    } catch (e) {
      // This page cannot be left by hand, so it must always reach a next one.
      r = ConvertResult(status: CoreStatus.errorInternal, outputPath: request.outputPath, message: '$e');
    }
    _stopped();
    if (r.ok) {
      state.haptics.success();
    } else if (r.status != CoreStatus.errorCancelled || _autoCancelKey != null) {
      state.haptics.failure();
    }
    var bytes = 0;
    if (r.ok) {
      bytes = File(r.outputPath).existsSync() ? File(r.outputPath).lengthSync() : 0;
      state.recordConversion();
    }
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (r.ok) {
      nav.pushReplacement(MaterialPageRoute(builder: (_) => DoneScreen(request: widget.request, result: r, bytes: bytes)));
      return;
    }
    final auto = _autoCancelKey;
    final kind = switch (r.status) {
      CoreStatus.errorCancelled when auto == 'x.memory.pressure' => ErrorKind.memory,
      CoreStatus.errorCancelled when auto != null => ErrorKind.generic,
      CoreStatus.errorCancelled => ErrorKind.cancelled,
      CoreStatus.errorFreeLimit => ErrorKind.freeLimit,
      CoreStatus.errorBusy => ErrorKind.busy,
      CoreStatus.errorStuck => ErrorKind.restart,
      CoreStatus.errorMemory => ErrorKind.memory,
      CoreStatus.errorEmpty => ErrorKind.empty,
      CoreStatus.errorFormat => ErrorKind.format,
      CoreStatus.errorIo => r.failedStage == Stage.read ? ErrorKind.format : ErrorKind.io,
      _ => ErrorKind.generic,
    };
    final model = widget.model;
    final settings = widget.request.settings;
    nav.pushReplacement(MaterialPageRoute(
      builder: (_) => ErrorScreen(
        kind: kind,
        code: r.status,
        details: auto != null ? S.of(context).t(auto) : r.message,
        notice: auto != null ? S.of(context).t(auto) : null,
        faces: kind == ErrorKind.freeLimit ? (r.facesAfterSimplify ?? model.info.faces) : model.info.faces,
        limit: kind == ErrorKind.freeLimit ? request.maxFaces : null,
        onPrimary: (ctx) {
          switch (kind) {
            case ErrorKind.cancelled:
            case ErrorKind.freeLimit:
              Navigator.of(ctx).pop();
            case ErrorKind.memory:
              Navigator.of(ctx).pushReplacement(MaterialPageRoute(
                  builder: (_) => PreviewScreen(model: model, initialSettings: settings, forceSimplifyPercent: 50)));
            case ErrorKind.io:
            case ErrorKind.generic:
            case ErrorKind.busy:
            case ErrorKind.restart:
              _retry(ctx, model, settings);
            default:
              pickStl(ctx).then((path) {
                if (path != null && ctx.mounted) openModel(ctx, path, replace: true);
              });
          }
        },
      ),
    ));
  }

  /// Checked like a first start: Pro may have been revoked while the error page
  /// was open, so neither the old permission nor the old request is reused.
  static Future<void> _retry(BuildContext ctx, LoadedModel model, ConvertSettings settings) async {
    final allowed = await ensureConvertible(ctx, model.info.faces, settings);
    if (allowed == null || !ctx.mounted) return;
    final request = AppScope.read(ctx).requestFor(model.info, allowed);
    await Navigator.of(ctx)
        .pushReplacement(MaterialPageRoute(builder: (_) => ConvertingScreen(request: request, model: model)));
  }

  Future<void> _askCancel() async {
    final s = S.of(context);
    final t = Tokens.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('cancel.confirm.title')),
        content: Text(s.t('cancel.confirm.body')),
        actions: [
          TextButton(
              key: const Key('cancelYes'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('cancel.confirm.yes'), style: TextStyle(color: t.danger))),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel.confirm.no'))),
        ],
      ),
    );
    if (yes == true) _cancel.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final pr = _progress;
    final secs = _sw.elapsed.inSeconds;
    final elapsed = secs < 60
        ? (s.isZh ? '$secs 秒' : '$secs s')
        : '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    final currentIdx = pr == null ? 0 : _stages.indexOf(pr.stage);
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: Text(s.t('converting.title')), automaticallyImplyLeading: false),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              // With large text on a small screen the stages need more than there is.
              child: SingleChildScrollView(
                child: SizedBox(
                  width: double.infinity,
                  child: Column(children: [
                    const SizedBox(height: 24),
                    ProgressRing(value: pr?.overall ?? 0),
                    const SizedBox(height: 16),
                    Text(p.basename(widget.request.outputPath),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.label)),
                    Text(s.t('converting.elapsed', {'t': elapsed}),
                        style: TextStyle(fontSize: 13, color: t.label2, fontFeatures: tabular)),
                    const SizedBox(height: 24),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final (i, st) in _stages.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(children: [
                              if (i < currentIdx)
                                Icon(Icons.check_circle, color: t.success, size: 22)
                              else if (i == currentIdx)
                                Icon(Icons.radio_button_checked, color: t.accent, size: 22)
                              else
                                Icon(Icons.radio_button_unchecked, color: t.label3, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(s.t('converting.stage.${st.name}'),
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: i == currentIdx ? FontWeight.w600 : FontWeight.normal,
                                        color: i > currentIdx ? t.label3 : t.label)),
                              ),
                            ]),
                          ),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
            Text(s.t(_state.background.enabled ? 'x.converting.background' : 'converting.keep_open'),
                style: TextStyle(fontSize: 12, color: t.label2)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  key: const Key('cancelButton'),
                  style: TextButton.styleFrom(
                      foregroundColor: t.danger, backgroundColor: t.fill, minimumSize: const Size.fromHeight(50)),
                  onPressed: _askCancel,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(s.t('converting.cancel')),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
