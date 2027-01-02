import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models.dart';

class HistoryEntry {
  HistoryEntry({
    required this.outputPath,
    required this.format,
    required this.bytes,
    required this.time,
    required this.sourceName,
    required this.settings,
    this.sourceSize,
  });

  final String outputPath;
  final ExportFormat format;
  final int bytes;
  final DateTime time;
  final String sourceName;
  final ConvertSettings settings;

  /// Size of the STL along X, Y and Z; null in records of earlier versions.
  final List<double>? sourceSize;

  String get fileName => p.basename(outputPath);
  bool get exists => File(outputPath).existsSync();

  Map<String, Object?> toJson() => {
        'outputPath': outputPath,
        'format': format.name,
        'bytes': bytes,
        'time': time.toUtc().toIso8601String(),
        'sourceName': sourceName,
        'settings': settings.toJson(),
        // JSON has no NaN or infinity; one of them would keep the whole list from being saved.
        if (sourceSize != null && sourceSize!.every((v) => v.isFinite)) 'sourceSize': sourceSize,
      };

  static HistoryEntry fromJson(Map<String, Object?> j) => HistoryEntry(
        outputPath: j['outputPath'] as String,
        format: ExportFormat.values.firstWhere((f) => f.name == j['format'], orElse: () => ExportFormat.step),
        bytes: (j['bytes'] as num).toInt(),
        time: DateTime.parse(j['time'] as String).toLocal(),
        sourceName: (j['sourceName'] as String?) ?? '',
        settings: ConvertSettings.fromJson((j['settings'] as Map).cast<String, Object?>()),
        sourceSize: switch (j['sourceSize']) {
          [final num x, final num y, final num z] => [x.toDouble(), y.toDouble(), z.toDouble()],
          _ => null,
        },
      );
}

/// History persisted as JSON next to the outputs (ui-spec §4.12), newest first, max 50.
class HistoryStore {
  HistoryStore(this.file);
  final File file;
  static const maxEntries = 50;

  List<HistoryEntry> load() {
    try {
      if (!file.existsSync()) return [];
      final list = jsonDecode(file.readAsStringSync()) as List;
      return [for (final e in list) HistoryEntry.fromJson((e as Map).cast<String, Object?>())];
    } catch (_) {
      return [];
    }
  }

  /// [saved] made to agree with the files in [outputs]: a record follows its file
  /// when the app container moved (iOS update), only the newest record per path
  /// stays, and finished files without a record (the list could not be written)
  /// get one. Returns the same entries when nothing had to change.
  static List<HistoryEntry> matchFiles(List<HistoryEntry> saved, Directory outputs) {
    final byPath = <String, HistoryEntry>{};
    for (final e in saved) {
      final here = p.join(outputs.path, p.basename(e.outputPath));
      final moved = e.outputPath != here && !e.exists && File(here).existsSync();
      final entry = moved ? HistoryEntry.fromJson({...e.toJson(), 'outputPath': here}) : e;
      byPath.putIfAbsent(entry.outputPath, () => entry);
    }
    final found = [
      for (final e in finishedFiles(outputs))
        if (!byPath.containsKey(e.outputPath)) e,
    ];
    if (found.isEmpty) return byPath.values.toList();
    return ([...byPath.values, ...found]..sort((a, b) => b.time.compareTo(a.time))).take(maxEntries).toList();
  }

  /// A record for every complete STEP/IGES file directly in [outputs]. The core
  /// writes in a temporary folder beside it and renames, so that is normally all
  /// of them; the end marker rules out anything cut short.
  static List<HistoryEntry> finishedFiles(Directory outputs) {
    try {
      return [
        for (final f in outputs.listSync(followLinks: false).whereType<File>())
          for (final format in ExportFormat.values)
            if (p.extension(f.path) == '.${format.extension}' && _isComplete(f, format))
              HistoryEntry(
                  outputPath: f.path,
                  format: format,
                  bytes: f.lengthSync(),
                  time: f.lastModifiedSync(),
                  sourceName: '${p.basenameWithoutExtension(f.path)}.stl',
                  settings: ConvertSettings(format: format)),
      ];
    } on FileSystemException {
      return [];
    }
  }

  static bool _isComplete(File f, ExportFormat format) {
    final raf = f.openSync();
    try {
      final size = raf.lengthSync();
      raf.setPositionSync(size > 200 ? size - 200 : 0);
      final tail = latin1.decode(raf.readSync(200)).trimRight();
      return switch (format) {
        ExportFormat.step => tail.endsWith('END-ISO-10303-21;'),
        // The last 80-column line of an IGES file is its one T(erminate) record (OCCT: T0000001).
        ExportFormat.iges => RegExp(r'T[ 0]{6}1$').hasMatch(tail),
      };
    } finally {
      raf.closeSync();
    }
  }

  /// Written beside the old file and then swapped in, so a failed write (storage
  /// full) never destroys the list already saved. Throws when it cannot be written.
  void save(List<HistoryEntry> entries) {
    file.parent.createSync(recursive: true);
    File('${file.path}.tmp')
      ..writeAsStringSync(jsonEncode([for (final e in entries.take(maxEntries)) e.toJson()]), flush: true)
      ..renameSync(file.path);
  }
}
