import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/engine.dart';
import '../core/estimate.dart';
import '../core/memory_guard.dart';
import '../core/models.dart';
import '../platform/background_task.dart';
import '../platform/haptics.dart';
import '../purchase/free_tier.dart';
import '../purchase/mock_purchase_service.dart';
import '../purchase/purchase.dart' show tipServiceFor;
import '../purchase/purchase_service.dart';
import '../purchase/tip_service.dart';
import '../step/incoming_files.dart';
import '../step/opening_marker.dart';
import 'history.dart';

/// App-wide state: preferences, history, the conversion engine and output dir.
class AppState extends ChangeNotifier {
  AppState({
    required this.engine,
    required this.prefs,
    required this.outputDir,
    PurchaseService? purchase,
    TipService? tips,
    this.limits = FreeTierLimits.none,
    this.estimator = const Estimator(),
    this.memoryGuard = const MemoryGuard(),
    int? memoryBudgetBytes,
    BackgroundTasks? background,
    Haptics? haptics,
    IncomingFiles? incoming,
  })  : purchase = purchase ?? MockPurchaseService(prefs),
        _tipsOverride = tips,
        detectedMemoryBudget = memoryBudgetBytes ?? MemoryBudget.fallbackBytes,
        background = background ?? BackgroundTasks(),
        haptics = haptics ?? Haptics(),
        incoming = incoming ?? IncomingFiles() {
    _deleteWork(_inProgress); // the app was closed during a conversion
    _stepClosedLastTime = openingMarker.take();
    _history = HistoryStore(File(p.join(outputDir.path, 'history.json')));
    final saved = _history.load();
    history = HistoryStore.matchFiles(saved, _outputs);
    if (!listEquals(history, saved)) _saveHistory();
    this.purchase.addListener(_purchaseChanged);
  }

  final ConversionEngine engine;
  final SharedPreferences prefs;
  final Directory outputDir;
  late final HistoryStore _history;

  /// Finished files only. The history, delete and clear work on this folder.
  late final Directory _outputs = Directory(p.join(outputDir.path, 'Outputs'));

  /// One subfolder per running conversion, on the same volume as [_outputs].
  late final Directory _inProgress = Directory(p.join(outputDir.path, 'InProgress'));
  late List<HistoryEntry> history;

  /// Which STEP file is being opened right now, in case the app does not survive it.
  late final OpeningMarker openingMarker = OpeningMarker(outputDir);

  /// The STEP file during which the app ended last time. It is never opened again
  /// by itself; the home page says what happened until the user closes the note.
  String? get stepClosedLastTime => _stepClosedLastTime;
  String? _stepClosedLastTime;
  void closeStepNote() {
    _stepClosedLastTime = null;
    notifyListeners();
  }

  /// Store backend (mock on Linux/desktop, in_app_purchase on iOS).
  final PurchaseService purchase;

  /// Voluntary tips (iOS only; [NoTipService] elsewhere). Never affects [isPro] or limits.
  late final TipService tips = _tipsOverride ?? tipServiceFor(purchase);
  final TipService? _tipsOverride;

  /// Free-tier limits; [FreeTierLimits.none] (default) = no restrictions.
  final FreeTierLimits limits;

  /// Time/size estimate model (coefficients + device factor, see estimate.dart).
  final Estimator estimator;

  /// Peak-memory model for the pre-conversion check.
  final MemoryGuard memoryGuard;

  /// Device memory budget found at startup ([MemoryBudget.detect]).
  final int detectedMemoryBudget;

  /// iOS background task bridge (no-op elsewhere).
  final BackgroundTasks background;

  /// Haptic feedback (no-op on desktop).
  final Haptics haptics;

  /// STEP files that other apps hand over (iOS).
  final IncomingFiles incoming;

  /// Budget used for the memory check: the `memoryBudgetMB` preference when
  /// set (configurable per device), else [detectedMemoryBudget].
  int get memoryBudgetBytes {
    final mb = prefs.getInt('memoryBudgetMB');
    return mb != null && mb > 0 ? mb * 1000 * 1000 : detectedMemoryBudget;
  }

  set memoryBudgetMB(int? mb) {
    if (mb == null || mb <= 0) {
      prefs.remove('memoryBudgetMB');
    } else {
      prefs.setInt('memoryBudgetMB', mb);
    }
    notifyListeners();
  }

  /// Faces above which we suggest simplifying / refuse (placeholders, ui-spec §2.2).
  static const largeFaces = 200000;
  static const limitFaces = 2000000;

  // ---- preferences ----
  ThemeMode get themeMode => ThemeMode.values.byName(prefs.getString('themeMode') ?? 'system');
  set themeMode(ThemeMode m) {
    prefs.setString('themeMode', m.name);
    notifyListeners();
  }

  /// 'system' (default: follow the device language), 'zh' or 'en'.
  String get language => prefs.getString('language') ?? 'system';
  set language(String v) {
    prefs.setString('language', v);
    notifyListeners();
  }

  Locale? get locale => language == 'system' ? null : Locale(language);

  bool get onboardingSeen => prefs.getBool('onboardingSeen') ?? false;
  set onboardingSeen(bool v) {
    prefs.setBool('onboardingSeen', v);
    notifyListeners();
  }

  ExportFormat get defaultFormat => ExportFormat.values.byName(prefs.getString('defaultFormat') ?? 'step');
  set defaultFormat(ExportFormat f) {
    prefs.setString('defaultFormat', f.name);
    notifyListeners();
  }

  /// A preset name or 'last'.
  String get defaultPreset => prefs.getString('defaultPreset') ?? 'last';
  set defaultPreset(String v) {
    prefs.setString('defaultPreset', v);
    notifyListeners();
  }

  /// Default metadata (empty unless set in Settings).
  ConvertSettings get defaultMeta {
    final raw = prefs.getString('defaultMeta');
    if (raw == null) return const ConvertSettings();
    return ConvertSettings.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
  }

  set defaultMeta(ConvertSettings s) {
    prefs.setString('defaultMeta', jsonEncode(s.toJson()));
    notifyListeners();
  }

  /// Initial settings for a new file (ui-spec §4.6 "设置是否记住").
  ConvertSettings initialSettings() {
    final meta = defaultMeta;
    ConvertSettings base;
    if (defaultPreset == 'last' && prefs.getString('lastSettings') != null) {
      base = ConvertSettings.fromJson((jsonDecode(prefs.getString('lastSettings')!) as Map).cast<String, Object?>());
    } else {
      final preset = Preset.values.where((p) => p.name == defaultPreset).firstOrNull ?? Preset.recommended;
      base = ConvertSettings.forPreset(preset, format: defaultFormat);
    }
    return base.copyWith(
        author: meta.author, organization: meta.organization, product: meta.product, description: meta.description);
  }

  void rememberSettings(ConvertSettings s) {
    // Metadata is only prefilled from Settings, so do not remember it here.
    prefs.setString(
        'lastSettings', jsonEncode(s.copyWith(author: '', organization: '', product: '', description: '').toJson()));
  }

  // ---- purchase / free tier ----
  bool get isPro => purchase.isPro;

  String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  int get conversionsToday => prefs.getString('convDay') == _today() ? (prefs.getInt('convCount') ?? 0) : 0;

  /// Called after each successful conversion (for daily limits).
  void recordConversion() {
    final c = conversionsToday + 1;
    prefs.setString('convDay', _today());
    prefs.setInt('convCount', c);
  }

  /// The free-tier limit this conversion would hit, or null if allowed.
  LimitHit? limitFor(int triangles, ConvertSettings s) =>
      isPro ? null : limits.check(triangles: triangles, settings: s, conversionsToday: conversionsToday);

  /// The limit hit by starting a batch (null for Pro, or when batch is not restricted).
  LimitHit? batchLimit() => isPro ? null : limits.checkBatch();

  /// Free-tier face limit to enforce on the real mesh right now (null = none).
  int? get maxFacesNow => isPro ? null : limits.maxTriangles;

  // ---- showing Pro (display only: the limits above decide what is allowed) ----
  int _storeCalls = 0;
  int _converting = 0;

  /// The store took a purchase that is not active yet ("no need to pay again"):
  /// nothing is offered for a while, also after a restart. Not for good, as it
  /// may have been declined. Only for display; what unlocks Pro is the store.
  static const _kUnfinished = 'proPurchaseUnfinishedAt';
  static const _unfinishedFor = Duration(hours: 72);

  bool get _purchaseUnfinished {
    final at = prefs.getInt(_kUnfinished);
    return at != null &&
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)).abs() < _unfinishedFor;
  }

  /// Pro cards have a place on the page: there is something to sell, and it is
  /// certain that this user does not own it.
  bool get hasProCards =>
      !limits.isNone && purchase.proForSale && !isPro && purchase.entitlementSettled && !_purchaseUnfinished;

  /// Locked features carry a "Pro" tag. Not while the store is busy.
  bool get showProTags => hasProCards && _storeCalls == 0;

  /// Pro cards can be seen: as [showProTags], but never during a conversion (on
  /// iPad the home column stays visible beside it). Until then they only keep
  /// their place, so that nothing on the page moves.
  bool get showProCards => showProTags && _converting == 0;

  /// Whether this device could convert [faces] faces unreduced. If not, Pro is
  /// no help and is not offered for them.
  bool fitsDevice(int faces) =>
      memoryGuard.check(faces, const ConvertSettings(), memoryBudgetBytes).level != MemoryLevel.refuse;

  /// Runs a purchase or restore; nothing is offered while the store is busy.
  Future<PurchaseResult> askStore(Future<PurchaseResult> Function() action) async {
    _storeCalls++;
    notifyListeners();
    try {
      final r = await action();
      if (!isPro && const {PurchaseOutcome.pending, PurchaseOutcome.unverified, PurchaseOutcome.notActive}.contains(r.outcome)) {
        prefs.setInt(_kUnfinished, DateTime.now().millisecondsSinceEpoch);
      }
      return r;
    } finally {
      _storeCalls--;
      notifyListeners();
    }
  }

  /// Cards the user can close; closed ones stay closed. 'home' is also the card
  /// on the result page: closing either closes both.
  static const closableProCards = ['home', 'near'];

  bool proCardClosed(String id) => prefs.getBool('proCardClosed.$id') ?? false;

  void closeProCard(String id) {
    prefs.setBool('proCardClosed.$id', true);
    notifyListeners();
  }

  void _purchaseChanged() {
    if (isPro) {
      // Owned now. After a refund the app starts over, with every card.
      if (prefs.containsKey(_kUnfinished)) prefs.remove(_kUnfinished);
      for (final id in closableProCards.where(proCardClosed)) {
        prefs.remove('proCardClosed.$id');
      }
    }
    notifyListeners();
  }

  /// The request for converting [info] with [s] under the limits that apply right now.
  /// Run it with [convert]; its output path is the expected one, not yet reserved.
  ConvertRequest requestFor(MeshInfo info, ConvertSettings s) => ConvertRequest(
        inputPath: info.path,
        outputPath: outputPathFor(info.path, s.format),
        settings: s,
        faces: info.faces,
        maxFaces: maxFacesNow,
        memoryBudgetBytes: memoryBudgetBytes,
        sourceSize: info.size,
      );

  // ---- outputs & history ----
  /// Runs [request] on [engine]. Every conversion of the app goes through here.
  ///
  /// The engine writes and verifies in a private folder that no history action
  /// touches. A successful file then gets its name, its place in the outputs and
  /// its record in one step, whether or not a page still waits for it; the
  /// result has the final path. In every other case nothing is left behind.
  Future<ConvertResult> convert(ConvertRequest request,
      {required void Function(ConvertProgress) onProgress, required CancelToken cancel}) async {
    Directory? work;
    _converting++;
    notifyListeners();
    try {
      work = (_inProgress..createSync(recursive: true)).createTempSync();
      final r = await engine.convert(request.withOutputPath(p.join(work.path, p.basename(request.outputPath))),
          onProgress: onProgress, cancel: cancel);
      return r.ok ? _publish(request, r) : r;
    } on FileSystemException catch (e) {
      // Without e.path: the message is shown to the user.
      return ConvertResult(
          status: CoreStatus.errorIo,
          outputPath: request.outputPath,
          message: e.osError?.message ?? e.message,
          failedStage: Stage.write);
    } finally {
      if (work != null) _deleteWork(work);
      _converting--;
      notifyListeners();
    }
  }

  /// Synchronous on purpose: nothing can delete, clear or take the name in between.
  ConvertResult _publish(ConvertRequest request, ConvertResult r) {
    final file = File(r.outputPath);
    final bytes = file.lengthSync();
    final path = outputPathFor(request.inputPath, request.settings.format);
    file.renameSync(path);
    addHistory(HistoryEntry(
      outputPath: path,
      format: request.settings.format,
      bytes: bytes,
      time: DateTime.now(),
      sourceName: p.basename(request.inputPath),
      settings: request.settings,
      sourceSize: request.sourceSize,
    ));
    return r.withOutputPath(path);
  }

  void _deleteWork(Directory dir) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (e) {
      debugPrint('not deleted: $e'); // tried again at the next launch
    }
  }

  /// A path in the outputs that no file and no record uses. Records count by
  /// name, even without their file: deleting one must never hit another file.
  String outputPathFor(String sourcePath, ExportFormat f) {
    final dir = _outputs..createSync(recursive: true);
    final stem = p.basenameWithoutExtension(sourcePath);
    final recorded = {for (final h in history) h.fileName};
    var name = '$stem.${f.extension}';
    for (var i = 2; recorded.contains(name) || File(p.join(dir.path, name)).existsSync(); i++) {
      name = '$stem ($i).${f.extension}';
    }
    return p.join(dir.path, name);
  }

  /// [history] in memory is what the app shows. A failed write (storage full)
  /// must not stop anything; the next change writes the whole list again.
  void _saveHistory() {
    try {
      _history.save(history);
    } catch (e) {
      debugPrint('history not saved: $e');
    }
  }

  /// One record per file: an old one for the same path describes a file that is gone.
  void addHistory(HistoryEntry e) {
    history = [e, ...history.where((h) => h.outputPath != e.outputPath)].take(HistoryStore.maxEntries).toList();
    _saveHistory();
    notifyListeners();
  }

  void deleteHistory(HistoryEntry e, {bool deleteFile = true}) {
    // Already gone (a message or row that was still open): its name may be in use again.
    if (!history.contains(e)) return;
    history = history.where((h) => h != e).toList();
    if (deleteFile) {
      try {
        File(e.outputPath).deleteSync();
      } catch (_) {}
    }
    _saveHistory();
    notifyListeners();
  }

  void clearHistory() {
    // Also the files beyond the record limit: they would come back at the next launch.
    for (final e in [...history, ...HistoryStore.finishedFiles(_outputs)]) {
      try {
        File(e.outputPath).deleteSync();
      } catch (_) {}
    }
    history = [];
    _saveHistory();
    notifyListeners();
  }

  @override
  void dispose() {
    purchase.removeListener(_purchaseChanged);
    super.dispose();
  }
}

/// Provides [AppState] to the widget tree.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AppScope>()!.widget as AppScope).notifier!;
}
