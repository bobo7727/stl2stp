import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/estimate.dart' show formatCount;
import '../l10n/strings.dart';
import '../screens/flow.dart' show askPath;
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import 'step_canvas.dart';
import 'step_controller.dart';
import 'step_parts_panel.dart';
import 'step_scene.dart';
import 'step_test_info.dart';
import 'step_toolbar.dart';

bool isStepFile(String path) => const {'.step', '.stp'}.contains(p.extension(path).toLowerCase());

/// Lets the user pick a STEP file and shows it. Free, like looking at an STL.
Future<void> pickAndOpenStep(BuildContext context) async {
  final s = S.of(context);
  String? path;
  try {
    final f = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: const ['step', 'stp', 'STEP', 'STP']);
    path = f?.path;
  } catch (e) {
    debugPrint('file picker failed: $e');
    if (context.mounted) path = await askPath(context, s.t('x.open_path.picker_failed'));
  }
  if (path == null || !context.mounted) return;
  if (!isStepFile(path)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('step.wrong_type'))));
    return;
  }
  await openStep(context, path, deleteCopy: true);
}

/// The viewer that is open; there is never more than one.
Route<void>? _viewer;

/// The viewer takes the whole window, on iPad too. An open one is replaced, with
/// whatever it shows on top of itself. [stlSize] is the size of the STL that the
/// file was made from; the viewer compares both.
Future<void> openStep(BuildContext context, String path, {bool deleteCopy = false, List<double>? stlSize}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final open = _viewer;
  final route = _viewer = MaterialPageRoute<void>(builder: (_) => StepScreen(path: path, stlSize: stlSize));
  if (open != null && open.isActive && open.navigator == nav) {
    nav.popUntil((r) => identical(r, open));
    await nav.pushReplacement(route);
  } else {
    await nav.push(route);
  }
  if (identical(_viewer, route)) _viewer = null;
  if (deleteCopy) deleteStepCopy(path);
}

/// Only iOS hands over copies; elsewhere the path is the user's own file.
@visibleForTesting
bool stepCopies = Platform.isIOS;

/// iOS hands over a copy in the temporary folder that nothing else uses. One from
/// another app has a folder of its own there (OpenedFiles.swift).
void deleteStepCopy(String path) {
  if (!stepCopies || path.isEmpty) return;
  try {
    File(path).deleteSync();
    final folder = File(path).parent;
    if (p.basename(folder.parent.path) == 'opened') folder.deleteSync(); // only when empty
  } catch (_) {}
}

class StepScreen extends StatefulWidget {
  const StepScreen({super.key, required this.path, this.stlSize, this.openScene, this.stallAfter = const Duration(seconds: 20)});
  final String path;
  final List<double>? stlSize;

  /// Tests: stands in for the engine.
  final StepScene Function()? openScene;
  final Duration stallAfter;

  @override
  State<StepScreen> createState() => StepScreenState();
}

class StepScreenState extends State<StepScreen> {
  late final StepController controller;
  bool _partsOpen = false, _noticeClosed = false, _hint = false;

  /// Keeps the drawing alive when the layout around it changes.
  final _canvasKey = GlobalKey();

  /// The model is fitted below this card, however many lines the text needs.
  final _sizeKey = GlobalKey();
  double _coveredBySize() {
    final box = _sizeKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize && box.size.height > 0 ? 12 + box.size.height + 8 : 0;
  }

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _hint = !(state.prefs.getBool('stepHintSeen') ?? false);
    controller = StepController(
        path: widget.path, stlSize: widget.stlSize, openScene: widget.openScene, marker: state.openingMarker, stallAfter: widget.stallAfter);
    controller
      ..start()
      ..addListener(_changed)
      ..camera.addListener(_moved);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _changed() {
    if (controller.selected != null) _closeHint();
    setState(() {});
  }

  void _moved() {
    if (controller.userMoved) _closeHint();
  }

  void _closeHint() {
    if (!_hint) return;
    AppScope.read(context).prefs.setBool('stepHintSeen', true);
    setState(() => _hint = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final showing = controller.phase != StepPhase.failed && controller.shownParts > 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(p.basename(widget.path), key: const Key('stepTitle'), overflow: TextOverflow.ellipsis),
        actions: [
          if (stepTestInfoBuilt && stepTestInfo)
            IconButton(
              key: const Key('stepTestInfo'),
              tooltip: 'Test info',
              icon: Icon(Icons.speed, color: t.accent),
              onPressed: () => showStepTestInfo(context, controller, _canvasKey),
            ),
          if (showing)
            IconButton(
              key: const Key('stepInfo'),
              tooltip: s.t('step.info'),
              icon: Icon(Icons.info_outline, color: t.accent),
              onPressed: () => _showInfo(context),
            ),
        ],
      ),
      body: SafeArea(
        bottom: !showing, // the toolbar reaches down to the edge of the screen
        child: controller.phase == StepPhase.failed
            ? _Failed(controller: controller)
            : showing
                ? _viewer(context)
                : _Loading(controller: controller),
      ),
    );
  }

  Widget _viewer(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // A list beside the model on iPad and on a phone held sideways, else below.
        final beside = box.maxWidth >= 700 || (box.maxWidth > box.maxHeight && box.maxWidth >= 560);
        final many = controller.parts.length > 1;
        final panel = many && _partsOpen
            ? StepPartsPanel(controller: controller, onClose: () => setState(() => _partsOpen = false))
            : null;
        final low = box.maxHeight < 560;
        final main = Column(children: [
          Expanded(child: _model(context)),
          if (many) StepSelectionBar(controller: controller, nameLines: low ? 1 : 2),
          if (panel != null && !beside) SizedBox(
              height: box.maxHeight * (low ? 0.34 : 0.42),
              child: MediaQuery.removePadding(context: context, removeBottom: true, child: panel),
            ),
          StepToolbar(
            controller: controller,
            partsOpen: _partsOpen,
            onParts: many ? () => setState(() => _partsOpen = !_partsOpen) : null,
          ),
        ]);
        return Row(children: [
          Expanded(child: main),
          if (panel != null && beside) ...[
            VerticalDivider(width: 1, thickness: 1, color: Tokens.of(context).separator),
            SizedBox(width: math.min(360, box.maxWidth * 0.42), child: panel),
          ],
        ]);
      });

  Widget _model(BuildContext context) {
    final s = S.of(context);
    final name = p.basename(widget.path);
    final notice = _noticeClosed ? null : missingText(s, controller);
    final loading = controller.phase == StepPhase.loading;
    // What lies over the model grows with the text size only as far as the model
    // stays visible; the same texts are in the file info at full size.
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: LayoutBuilder(
      builder: (context, box) => Stack(children: [
        Positioned.fill(
          child: Semantics(
            image: true,
            container: true,
            label: s.t(controller.parts.length > 1 ? 'step.canvas' : 'step.canvas.one', {'name': name}),
            child: StepCanvas(key: _canvasKey, controller: controller, covered: _coveredBySize),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: ConstrainedBox(
            // The model stays visible, however large the text is.
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Little room (large text with the part list open): the card gives way.
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: box.maxHeight < 260
                      ? 1
                      : widget.stlSize != null && box.maxHeight < 480
                          ? 1.15 // two sizes instead of one
                          : 1.4,
                  child: KeyedSubtree(key: _sizeKey, child: StepSizeCard(controller: controller)),
                ),
                if (loading) ...[const SizedBox(height: 8), _LoadingStrip(controller: controller)],
                if (controller.unitUnknown) ...[
                  const SizedBox(height: 8),
                  _Notice(key: const Key('stepUnitUnknown'), text: s.t('step.unit.unknown')),
                ],
                if (!loading && notice != null) ...[
                  const SizedBox(height: 8),
                  _Notice(
                      key: const Key('stepMissing'),
                      text: notice,
                      onClose: () => setState(() => _noticeClosed = true)),
                ],
              ]),
            ),
          ),
        ),
        if (_hint && !loading && !_partsOpen && box.maxHeight > 260)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Center(
              // Small on a low screen: it lies over the model.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: box.maxHeight < 480 ? 1 : 1.4,
                child: _Hint(parts: controller.parts.length > 1),
              ),
            ),
          ),
      ]),
    ));
  }

  void _showInfo(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) {
        final s = S.of(ctx);
        final t = Tokens.of(ctx);
        final i = controller.info;
        final notes = [
          ?missingText(s, controller),
          if (controller.unitUnknown) s.t('step.unit.unknown'),
          if (i.curved) s.t('step.info.approx'),
        ];
        final size = [i.min, i.max].contains(null)
            ? null
            : [for (var a = 0; a < 3; a++) formatLength(i.max![a] - i.min![a], inches: controller.inches)].join(' × ');
        Widget row(String label, String value) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 2, child: Text(label, style: TextStyle(fontSize: 15, color: t.label2))),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: Text(value, style: TextStyle(fontSize: 15, color: t.label, fontFeatures: tabular))),
              ]),
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(
                  header: true,
                  child: Text(s.t('step.info'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
              const SizedBox(height: 8),
              if (size != null)
                row(s.t('step.size.model'), '${i.curved ? '≈ ' : ''}$size ${controller.inches ? 'in' : 'mm'}'),
              row(s.t('step.info.unit'), unitName(s, i.unit)),
              row(s.t('step.parts'), formatCount(i.parts)),
              row(s.t('step.info.triangles'), formatCount(i.trianglesDisplayed)),
              row(s.t('step.info.schema'), schemaName(i.schema)),
              for (final n in notes)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(n, style: TextStyle(fontSize: 13, color: t.label2))),
            ]),
          ),
        );
      },
    );
  }
}

/// The unit of the file in the user's language; a rare one as the file says it.
String unitName(S s, String unit) {
  if (unit.isEmpty) return s.t('step.info.unit_none');
  const known = {
    'millimetre': 'mm', 'millimeter': 'mm', 'mm': 'mm', //
    'centimetre': 'cm', 'centimeter': 'cm', 'cm': 'cm', //
    'metre': 'm', 'meter': 'm', 'm': 'm', //
    'micrometre': 'um', 'micrometer': 'um', 'micron': 'um', //
    'inch': 'in', 'inches': 'in', 'in': 'in', //
    'foot': 'ft', 'feet': 'ft', 'ft': 'ft',
  };
  // A file can use more than one.
  return unit.split('+').map((u) {
    final key = known[u.trim().toLowerCase()];
    return key == null ? u : s.t('step.info.unit.$key');
  }).join(' + ');
}

/// "AP214" instead of "AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }".
String schemaName(String schema) {
  // The number after 10303 is that of a module in newer files (442 for AP242).
  final number = RegExp(r'\bAP(\d{3})').firstMatch(schema)?.group(1) ??
      RegExp(r'10303 (2\d{2})').firstMatch(schema)?.group(1) ??
      (schema.startsWith('CONFIG_CONTROL_DESIGN') ? '203' : schema.startsWith('AUTOMOTIVE_DESIGN') ? '214' : null);
  return number == null ? (schema.isEmpty ? '–' : schema) : 'AP$number';
}

/// What the file has but the screen does not; null if nothing is missing.
String? missingText(S s, StepController c) {
  final i = c.info;
  final missing = [
    if (i.facesMissing > 0) s.t('step.missing.faces', {'n': i.facesMissing}),
    if (i.partsFailed > 0) s.t('step.missing.parts', {'n': i.partsFailed}),
    if (i.externalFilesMissing > 0) s.t('step.missing.external', {'n': i.externalFilesMissing}),
    if (i.colorsMissing) s.t('step.missing.colors'),
  ];
  final lines = [
    if (missing.isNotEmpty) s.t('step.missing', {'list': missing.join(s.t('step.missing.sep'))}),
    if (i.hasAnnotations) s.t('step.annotations'),
    if (c.lowDetail) s.t('step.low_detail'),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// Shows through a little, so the model does not end at its edge.
BoxDecoration floating(Tokens t) => BoxDecoration(
      color: t.surface.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(12),
      boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 8, offset: Offset(0, 1))],
    );

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text, this.onClose});
  final String text;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      padding: const EdgeInsets.only(left: 12),
      constraints: const BoxConstraints(minHeight: 44),
      decoration: BoxDecoration(color: t.warnBg, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(Icons.info_outline, color: t.warnFg, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(text, style: TextStyle(color: t.warnFg, fontSize: 14, height: 1.3)),
          ),
        ),
        if (onClose == null)
          const SizedBox(width: 12)
        else
          IconButton(
              tooltip: S.of(context).t('common.close'),
              icon: Icon(Icons.close, color: t.warnFg, size: 20),
              onPressed: onClose),
      ]),
    );
  }
}

String _stageText(S s, StepController c) => switch (c.info.stage) {
      StepStage.finished => s.t('step.stage.meshing'),
      final stage => s.t('step.stage.${stage.name}'),
    };

/// Before the first part can be drawn.
class _Loading extends StatelessWidget {
  const _Loading({required this.controller});
  final StepController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    return CustomScrollView(slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            ProgressRing(value: controller.info.progress, size: 132),
            const SizedBox(height: 20),
            Text(_stageText(s, controller),
                key: const Key('stepStage'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, color: t.label2)),
            const SizedBox(height: 24),
            if (controller.stalled)
              _Stalled(controller: controller)
            else
              OutlinedButton(
                key: const Key('stepCancel'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.t('common.cancel')),
              ),
          ]),
        ),
      ),
    ]);
  }
}

/// While parts are already on the screen.
class _LoadingStrip extends StatelessWidget {
  const _LoadingStrip({required this.controller});
  final StepController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    if (controller.stalled) return _Stalled(controller: controller);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: floating(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('step.shown', {'x': controller.shownParts, 'y': controller.parts.length}),
            key: const Key('stepShown'),
            style: TextStyle(fontSize: 14, color: t.label, fontFeatures: tabular)),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: controller.info.progress, minHeight: 4, backgroundColor: t.fill),
        ),
      ]),
    );
  }
}

class _Stalled extends StatelessWidget {
  const _Stalled({required this.controller});
  final StepController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    return Container(
      key: const Key('stepStalled'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: t.warnBg, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('step.stalled'), style: TextStyle(fontSize: 15, height: 1.33, color: t.warnFg)),
        const SizedBox(height: 4),
        Wrap(spacing: 8, children: [
          TextButton(
              key: const Key('stepGiveUp'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(s.t('step.give_up'))),
          TextButton(
              key: const Key('stepKeepWaiting'),
              onPressed: controller.keepWaiting,
              child: Text(s.t('step.keep_waiting'))),
        ]),
      ]),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.parts});
  final bool parts;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    Widget item(IconData icon, String key) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 18, color: t.accent),
          const SizedBox(width: 6),
          Flexible(child: Text(s.t(key), style: TextStyle(fontSize: 14, color: t.label))),
        ]);
    // Only a reminder: touches go through to the model.
    return IgnorePointer(
      child: Container(
        key: const Key('stepHint'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: floating(t),
        child: Wrap(spacing: 18, runSpacing: 8, alignment: WrapAlignment.center, children: [
          item(Icons.threed_rotation, 'step.hint.turn'),
          item(Icons.pinch_outlined, 'step.hint.zoom'),
          item(Icons.open_with, 'step.hint.move'),
          if (parts) item(Icons.touch_app_outlined, 'step.hint.tap'),
        ]),
      ),
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.controller});
  final StepController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final result = controller.result!;
    final (kind, icon, color) = switch (result.status) {
      StepStatus.truncated => ('truncated', Icons.insert_page_break_outlined, t.danger),
      StepStatus.format => ('format', Icons.description_outlined, t.danger),
      StepStatus.empty when controller.info.externalFilesMissing > 0 => ('external', Icons.file_copy_outlined, t.warning),
      StepStatus.busy => ('restart', Icons.restart_alt, t.warning),
      StepStatus.empty => ('empty', Icons.view_in_ar_outlined, t.warning),
      StepStatus.io => ('io', Icons.folder_off_outlined, t.danger),
      StepStatus.tooLarge => ('too_large', Icons.zoom_out_map, t.warning),
      StepStatus.memory => ('memory', Icons.memory, t.danger),
      _ => ('generic', Icons.warning_amber_rounded, t.danger),
    };
    Future<void> other() async {
      final navigator = Navigator.of(context);
      navigator.pop();
      await pickAndOpenStep(navigator.context);
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(children: [
                    StatusIcon(icon: icon, color: color),
                    const SizedBox(height: 20),
                    Text(s.t('step.error.$kind.title'),
                        key: const Key('stepErrorTitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: t.label)),
                    const SizedBox(height: 8),
                    Text(s.t('step.error.$kind.body'),
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: t.label2)),
                  ]),
                ),
              ),
            ),
            // Always in view, however long the text above is.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.4,
              child: Column(children: [
                const SizedBox(height: 8),
                if (controller.lessDetailHelps)
                  FilledButton(
                      key: const Key('stepRetryLow'),
                      onPressed: () => controller.start(lowDetail: true),
                      child: Text(s.t('step.retry_low'), textAlign: TextAlign.center))
                else
                  FilledButton(
                      key: const Key('stepChooseOther'),
                      onPressed: other,
                      child: Text(s.t('step.choose_other'), textAlign: TextAlign.center)),
                TextButton(
                  onPressed: controller.lessDetailHelps ? other : () => Navigator.of(context).pop(),
                  child: Text(s.t(controller.lessDetailHelps ? 'step.choose_other' : 'common.back')),
                ),
                const SizedBox(height: 8),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
