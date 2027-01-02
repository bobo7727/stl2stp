import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'step_controller.dart';
import 'step_scene.dart';

/// Name in the file, or "Part N" in the order of the list.
String partName(S s, StepController c, StepNode part) =>
    part.name.trim().isNotEmpty ? part.name.trim() : s.t('step.part_n', {'n': c.parts.indexOf(part) + 1});

class ColorDot extends StatelessWidget {
  const ColorDot(this.color, {super.key});
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
            color: color.withValues(alpha: 1),
            shape: BoxShape.circle,
            border: Border.all(color: Tokens.of(context).separator)),
      );
}

/// Every part of the file in one flat list. The list and the model show the same
/// selection; a part picked in the model is scrolled into view.
class StepPartsPanel extends StatefulWidget {
  const StepPartsPanel({super.key, required this.controller, required this.onClose});
  final StepController controller;
  final VoidCallback onClose;

  @override
  State<StepPartsPanel> createState() => _StepPartsPanelState();
}

class _StepPartsPanelState extends State<StepPartsPanel> {
  final _scroll = ScrollController();
  int? _shown;
  double _extent = 56;

  StepController get _c => widget.controller;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    final selected = _c.selected;
    if (selected == _shown) return;
    _shown = selected;
    if (selected == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final at = _c.parts.indexWhere((n) => n.index == selected) * _extent;
      final view = _scroll.position;
      if (at < view.pixels || at + _extent > view.pixels + view.viewportDimension) {
        final goal = (at - (view.viewportDimension - _extent) / 2).clamp(0.0, view.maxScrollExtent);
        _scroll.animateTo(goal, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2);
    _extent = math.max(56, (scaler.scale(16) + scaler.scale(13)) * 1.35 + 12);
    _follow();
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 2, child: Material(
      color: t.surface,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
          child: Row(children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text('${s.t('step.parts')} (${_c.parts.length})',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.label)),
              ),
            ),
            IconButton(
                key: const Key('stepPartsClose'),
                tooltip: s.t('common.close'),
                icon: Icon(Icons.close, color: t.label2),
                onPressed: widget.onClose),
          ]),
        ),
        Divider(color: t.separator),
        Expanded(
          child: ListView.builder(
            key: const Key('stepPartsList'),
            controller: _scroll,
            itemExtent: _extent,
            itemCount: _c.parts.length,
            itemBuilder: (context, i) => _row(context, _c.parts[i]),
          ),
        ),
      ]),
    ));
  }

  Widget _row(BuildContext context, StepNode part) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final name = partName(s, _c, part);
    final failed = _c.isFailed(part.index);
    final ready = _c.meshOf(part.index) != null;
    final visible = _c.isVisible(part.index);
    final selected = part.index == _c.selected;
    final group = part.parent < 0 || _c.nodes[part.parent].parent < 0 ? '' : _c.nodes[part.parent].name;
    final second = failed ? s.t('step.part.failed') : (ready ? group : s.t('step.part.pending'));
    return Material(
      color: selected ? t.accent.withValues(alpha: 0.16) : Colors.transparent,
      child: Row(children: [
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              selected: selected,
              button: ready,
              child: InkWell(
                key: Key('stepPart-${part.index}'),
                onTap: ready
                    ? () {
                        if (!visible && _c.isolated == null) _c.toggleHidden(part.index);
                        _c.select(selected ? null : part.index);
                      }
                    : null,
                child: SizedBox(
                  height: _extent,
                  child: Row(children: [
                    const SizedBox(width: 16),
                    ColorDot(Color(part.color)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 16, color: visible && ready ? t.label : t.label2)),
                          if (second.isNotEmpty)
                            Text(second,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: failed ? t.warnFg : t.label2)),
                        ],
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
        if (ready)
          IconButton(
            key: Key('stepEye-${part.index}'),
            tooltip: s.t(visible ? 'step.part.hide' : 'step.part.show', {'name': name}),
            icon: Icon(visible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                color: visible ? t.accent : t.label2),
            onPressed: () => _c.toggleHidden(part.index),
          ),
        const SizedBox(width: 4),
      ]),
    );
  }
}
