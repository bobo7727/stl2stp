import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../l10n/strings.dart';
import 'step_screen.dart';

/// STEP files that other apps hand over ("Open with", share sheet, Files,
/// AirDrop). The native side is ios/Runner/OpenedFiles.swift.
///
/// The viewer opens at once, except while an STL is being read or converted:
/// both use the same engine, and the result of the conversion must not be missed.
/// Then the last file that came opens as soon as that has finished.
class IncomingFiles {
  IncomingFiles({MethodChannel? channel, bool? enabled})
      : _channel = channel ?? const MethodChannel('stl2stp/files'),
        _enabled = enabled ?? Platform.isIOS;

  final MethodChannel _channel;
  final bool _enabled;

  void Function(String path)? _open, _wait;
  String? _next;
  int _holds = 0;

  /// [open] shows a file, [wait] says that it has to wait. Files that came while
  /// the app was starting follow right away.
  Future<void> listen({required void Function(String path) open, required void Function(String path) wait}) async {
    _open = open;
    _wait = wait;
    if (_enabled) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'arrived') await _take();
      });
      await _take();
    }
    _flush();
  }

  void stop() {
    _open = _wait = null;
    if (_enabled) _channel.setMethodCallHandler(null);
  }

  Future<void> _take() async {
    try {
      final paths = await _channel.invokeListMethod<String>('take') ?? const [];
      paths.forEach(add);
    } on MissingPluginException {
      // native side not installed: nothing comes from outside
    } on PlatformException catch (e) {
      debugPrint('incoming files: $e');
    }
  }

  /// [path] is a copy that belongs to the app; empty if iOS could not provide it.
  void add(String path) {
    final replaced = _next;
    if (replaced != null) deleteStepCopy(replaced);
    _next = path;
    if (_holds > 0) {
      _wait?.call(path);
    } else {
      _flush();
    }
  }

  void _flush() {
    final path = _next, open = _open;
    if (path == null || open == null || _holds > 0) return;
    _next = null;
    open(path);
  }

  /// Files wait until the returned function has been called.
  VoidCallback hold() {
    _holds++;
    var held = true;
    return () {
      if (!held) return;
      held = false;
      _holds--;
      // After the page that comes next, so that the viewer lies on top of it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _flush());
      WidgetsBinding.instance.ensureVisualUpdate();
    };
  }
}

/// Shows what [files] brings on top of whatever page is open.
class IncomingFilesOpener extends StatefulWidget {
  const IncomingFilesOpener({super.key, required this.files, required this.navigator, required this.child});
  final IncomingFiles files;
  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<IncomingFilesOpener> createState() => _IncomingFilesOpenerState();
}

class _IncomingFilesOpenerState extends State<IncomingFilesOpener> {
  @override
  void initState() {
    super.initState();
    // The first page has to be there before anything can open on top of it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.files.listen(open: _open, wait: _wait));
    });
  }

  @override
  void dispose() {
    widget.files.stop();
    super.dispose();
  }

  void _open(String path) {
    final context = widget.navigator.currentContext;
    if (context == null) return;
    if (path.isEmpty) return _say(context, S.of(context).t('step.incoming.failed'));
    if (!isStepFile(path)) {
      deleteStepCopy(path);
      return _say(context, S.of(context).t('step.wrong_type'));
    }
    unawaited(openStep(context, path, deleteCopy: true));
  }

  void _wait(String path) {
    final context = widget.navigator.currentContext;
    if (context != null && path.isNotEmpty) {
      _say(context, S.of(context).t('step.incoming.wait', {'name': p.basename(path)}));
    }
  }

  void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) => widget.child;
}
