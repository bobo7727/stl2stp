import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'camera.dart';
import 'size_check.dart';
import 'step_controller.dart';
import 'step_parts_panel.dart';
import 'step_screen.dart' show floating;

/// Outline of the model or the selected part, with the unit switch.
class StepSizeCard extends StatelessWidget {
  const StepSizeCard({super.key, required this.controller});
  final StepController controller;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final size = controller.size;
    if (size == null) return const SizedBox();
    final inches = controller.inches;
    final v = [for (final d in [size.x, size.y, size.z]) formatLength(d, inches: inches)];
    final unit = s.t(inches ? 'step.unit.in' : 'step.unit.mm');
    final check = controller.selected == null ? controller.sizeCheck : null;
    final title = s.t(controller.selected == null ? 'step.size.model' : 'step.size.part');
    return Container(
      constraints: const BoxConstraints(maxWidth: 440),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: floating(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: check != null
                ? _SizeComparison(check: check, inches: inches)
                : Semantics(
                    label: '$title: ${s.t('step.size.read', {'x': v[0], 'y': v[1], 'z': v[2], 'unit': unit})}',
                    excludeSemantics: true,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: TextStyle(fontSize: 12, color: t.label2)),
                      const SizedBox(height: 2),
                      Text('${controller.info.curved ? '≈ ' : ''}${v.join(' × ')} ${inches ? 'in' : 'mm'}',
                          key: const Key('stepSize'),
                          style:
                              TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.label, fontFeatures: tabular)),
                    ]),
                  ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: s.t('step.unit.switch'),
            container: true,
            explicitChildNodes: true,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.4,
              child: SegmentedButton<bool>(
                key: const Key('stepUnit'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
                    tapTargetSize: MaterialTapTargetSize.padded),
                segments: [
                  ButtonSegment(value: false, label: Text('mm', semanticsLabel: s.t('step.unit.mm'))),
                  ButtonSegment(value: true, label: Text('in', semanticsLabel: s.t('step.unit.in'))),
                ],
                selected: {inches},
                onSelectionChanged: (v) => controller.inches = v.first,
              ),
            ),
          ),
        ]),
        if (check != null) _SizeVerdict(check: check, inches: inches),
      ]),
    );
  }
}

/// The size of the STL above that of the STEP file made from it, and the verdict.
class _SizeComparison extends StatelessWidget {
  const _SizeComparison({required this.check, required this.inches});
  final SizeCheck check;
  final bool inches;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final spoken = s.t(inches ? 'step.unit.in' : 'step.unit.mm');
    final unit = inches ? 'in' : 'mm';
    List<String> text(List<double> size) => [for (final v in size) formatLength(v, inches: inches)];
    Widget row(String name, List<double> size) {
      final v = text(size);
      return Semantics(
        container: true,
        label: '$name: ${s.t('step.size.read', {'x': v[0], 'y': v[1], 'z': v[2], 'unit': spoken})}',
        excludeSemantics: true,
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: '$name  ', style: TextStyle(fontSize: 12, color: t.label2)),
            TextSpan(text: '${v.join(' × ')} $unit'),
          ]),
          key: Key('stepSize$name'),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.label, fontFeatures: tabular),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      row('STL', check.stl),
      const SizedBox(height: 2),
      row('STEP', check.step),
    ]);
  }
}

class _SizeVerdict extends StatelessWidget {
  const _SizeVerdict({required this.check, required this.inches});
  final SizeCheck check;
  final bool inches;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final ok = check.matches;
    final color = ok ? t.success : t.danger;
    final unit = inches ? 'in' : 'mm';
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(ok ? Icons.check_circle : Icons.warning_amber_rounded, size: 18, color: color),
      const SizedBox(width: 4),
      Expanded(
        child: Text(
          ok
              ? s.t('step.compare.ok')
              : s.t('step.compare.differs', {
                  'd': '${formatDifference(check.difference, inches: inches)} $unit',
                  'max': '${formatDifference(check.tolerance, inches: inches)} $unit',
                }),
          key: const Key('stepSizeVerdict'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ok ? t.label2 : color),
        ),
      ),
    ]);
  }
}

/// The four things people need all the time; everything else is one tap away.
class StepToolbar extends StatelessWidget {
  const StepToolbar({super.key, required this.controller, required this.partsOpen, this.onParts});
  final StepController controller;
  final bool partsOpen;

  /// Null for a file with one part.
  final VoidCallback? onParts;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    return Container(
      decoration: BoxDecoration(color: t.surface, border: Border(top: BorderSide(color: t.separator, width: 0.5))),
      padding: EdgeInsets.fromLTRB(4, 4, 4, 4 + MediaQuery.paddingOf(context).bottom),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Row(children: [
            _ToolButton(
                key: const Key('stepReset'),
                icon: const Icon(Icons.center_focus_strong_outlined),
                label: s.t('step.reset'),
                onTap: controller.resetView),
            _ToolButton(
                key: const Key('stepViews'),
                icon: const CubeIcon(StandardView.front),
                label: s.t('step.views'),
                onTap: () => _showViews(context)),
            _ToolButton(
                key: const Key('stepEdges'),
                icon: const Icon(Icons.polyline_outlined),
                label: s.t('step.edges'),
                on: controller.edges,
                onTap: () => controller.edges = !controller.edges),
            if (onParts != null)
              _ToolButton(
                  key: const Key('stepParts'),
                  icon: const Icon(Icons.format_list_bulleted),
                  label: '${s.t('step.parts')} ${controller.parts.length}',
                  on: partsOpen,
                  onTap: onParts!),
          ]),
        ),
      ),
    );
  }

  void _showViews(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      barrierColor: Colors.transparent, // see the model turn behind it
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (ctx) {
        final s = S.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final row in const [
                [StandardView.front, StandardView.right, StandardView.top, StandardView.corner],
                [StandardView.back, StandardView.left, StandardView.bottom, null],
              ])
                Row(children: [
                  for (final view in row)
                    if (view == null)
                      const Expanded(child: SizedBox())
                    else
                      _ToolButton(
                        key: Key('stepView-${view.name}'),
                        icon: CubeIcon(view, size: 32),
                        label: s.t('step.view.${view.name}'),
                        onTap: () => controller.lookFrom(view),
                      ),
                ]),
            ]),
          ),
        );
      },
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({super.key, required this.icon, required this.label, required this.onTap, this.on});
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  /// For switches; null for plain buttons.
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final color = t.accent;
    return Expanded(
      child: Semantics(
        button: true,
        toggled: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: on == true
                ? BoxDecoration(color: t.accent.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(12))
                : null,
            // Like a tab bar: grows only a little with the text size, so nothing is cut off.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.35,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconTheme(data: IconThemeData(color: color, size: 24), child: icon),
                  const SizedBox(height: 3),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: color)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A see-through cube with one side filled.
class CubeIcon extends StatelessWidget {
  const CubeIcon(this.view, {super.key, this.size});
  final StandardView view;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    return CustomPaint(size: Size.square(size ?? icon.size ?? 24), painter: _CubePainter(view, icon.color!));
  }
}

class _CubePainter extends CustomPainter {
  _CubePainter(this.view, this.color);
  final StandardView view;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const camera = OrbitCamera(halfHeight: 0.95);
    final corners = [
      for (final c in const Bounds((x: -.5, y: -.5, z: -.5), (x: .5, y: .5, z: .5)).corners) camera.project(c, size)
    ];
    // Corner numbers: bit 0 = +X, bit 1 = +Y, bit 2 = +Z.
    final sides = switch (view) {
      StandardView.front => [const [0, 1, 5, 4]],
      StandardView.back => [const [2, 3, 7, 6]],
      StandardView.left => [const [0, 2, 6, 4]],
      StandardView.right => [const [1, 3, 7, 5]],
      StandardView.top => [const [4, 5, 7, 6]],
      StandardView.bottom => [const [0, 1, 3, 2]],
      StandardView.corner => const <List<int>>[],
    };
    for (final side in sides) {
      canvas.drawPath(Path()..addPolygon([for (final i in side) corners[i]], true), Paint()..color = color.withValues(alpha: 0.75));
    }
    final line = Paint()
      ..color = color
      ..strokeWidth = size.width / 18
      ..strokeCap = StrokeCap.round;
    final behind = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = size.width / 24;
    for (var i = 0; i < 8; i++) {
      for (final bit in const [1, 2, 4]) {
        // Corner 2 (left, back, bottom) is the hidden one.
        if (i & bit == 0) canvas.drawLine(corners[i], corners[i | bit], i == 2 || (i | bit) == 2 ? behind : line);
      }
    }
  }

  @override
  bool shouldRepaint(_CubePainter old) => old.view != view || old.color != color;
}

/// What can be done with the selected part, or how to get hidden parts back.
class StepSelectionBar extends StatelessWidget {
  const StepSelectionBar({super.key, required this.controller, this.nameLines = 2});
  final StepController controller;
  final int nameLines;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final c = controller;
    final selected = c.selected;
    if (selected == null && c.allVisible) return const SizedBox();
    final node = selected == null ? null : c.nodes[selected];
    final buttons = [
      if (node != null && c.isolated != selected)
        TextButton(
            key: const Key('stepOnlyThis'), onPressed: () => c.isolate(node.index), child: Text(s.t('step.only_this'))),
      if (node != null && c.isolated == null)
        TextButton(key: const Key('stepHide'), onPressed: () => c.toggleHidden(node.index), child: Text(s.t('step.hide'))),
      if (!c.allVisible)
        TextButton(key: const Key('stepShowAll'), onPressed: c.showAll, child: Text(s.t('step.show_all'))),
    ];
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: t.surface, border: Border(top: BorderSide(color: t.separator, width: 0.5))),
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.5, child: Row(children: [
        if (node != null) ...[ColorDot(Color(node.color)), const SizedBox(width: 10)],
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                node == null
                    ? s.t('step.visible', {'x': c.visibleParts, 'y': c.parts.length})
                    : partName(s, c, node),
                key: const Key('stepSelected'),
                maxLines: nameLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16, color: t.label, fontWeight: node == null ? FontWeight.w400 : FontWeight.w600),
              ),
              Wrap(children: buttons),
            ],
          ),
        ),
        if (node != null)
          IconButton(
              key: const Key('stepDeselect'),
              tooltip: s.t('step.deselect'),
              icon: Icon(Icons.close, color: t.label2),
              onPressed: () => c.select(null))
        else
          const SizedBox(width: 12, height: 48),
      ])),
    );
  }
}
