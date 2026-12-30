import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Remembers which STEP file is being read. If the app is gone before the file
/// was read, the next launch can say which one it was. Written at once to a
/// file, because a crash gives no time to finish anything.
class OpeningMarker {
  OpeningMarker(Directory dir) : _file = File(p.join(dir.path, 'opening-step.txt'));
  final File _file;

  void set(String path) {
    try {
      _file.writeAsStringSync(p.basename(path), flush: true);
    } catch (e) {
      debugPrint('marker not written: $e'); // storage full: opening the file matters more
    }
  }

  void clear() {
    try {
      if (_file.existsSync()) _file.deleteSync();
    } catch (e) {
      debugPrint('marker not deleted: $e');
    }
  }

  /// Name of the file that was being read when the app last ended; tells it once.
  String? take() {
    try {
      if (!_file.existsSync()) return null;
      final name = _file.readAsStringSync().trim();
      clear();
      return name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }
}
