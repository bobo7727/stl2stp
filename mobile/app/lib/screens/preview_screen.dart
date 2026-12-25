import 'package:flutter/material.dart';

import '../core/estimate.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../purchase/free_tier.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/mesh_viewer.dart';
import '../widgets/pro_card.dart';
import 'converting_screen.dart';
import 'paywall_screen.dart';
import 'flow.dart';
import 'help_screen.dart';

/// Preview + conversion settings (ui-spec §4.5/§4.6).
class PreviewScreen extends StatefulWidget {
  const PreviewScreen({super.key, required this.model, this.forceSimplifyPercent, this.initialSettings});
  final LoadedModel model;

  /// Set when coming from "too big" / "out of memory" (simplify forced on).
  final int? forceSimplifyPercent;
  final ConvertSettings? initialSettings;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  late ConvertSettings _s;
  bool _advanced = false;
  bool _wire = false;
  final _viewer = MeshViewerController();
  late final List<TextEditingController> _meta;

  @override
  void initState() {
    super.initState();
    _s = widget.initialSettings ?? AppScope.read(context).initialSettings();
    if (widget.forceSimplifyPercent != null) {
      _s = _s.copyWith(simplify: true, keepPercent: widget.forceSimplifyPercent);
      _advanced = true;
    }
    _meta = [
      TextEditingController(text: _s.author),
      TextEditingController(text: _s.organization),
      TextEditingController(text: _s.product),
      TextEditingController(text: _s.description),
    ];
  }

  @override
  void dispose() {
    for (final c in _meta) {
      c.dispose();
    }
    _viewer.dispose();
    super.dispose();
  }

  MeshInfo get info => widget.model.info;

  void _set(ConvertSettings s) => setState(() => _s = s);

  void _syncMeta() => _s = _s.copyWith(
      author: _meta[0].text, organization: _meta[1].text, product: _meta[2].text, description: _meta[3].text);

  bool _checking = false;

  Future<void> _convert() async {
    if (_checking) return; // a second tap while the store is still answering
    _syncMeta();
    _checking = true;
    final ConvertSettings? checked;
    try {
      // May hand back changed settings (reduced, or a free alternative).
      checked = await ensureConvertible(context, info.faces, _s);
    } finally {
      _checking = false;
    }
    if (checked == null || !mounted) return;
    final state = AppScope.read(context);
    if (checked != _s) _set(checked);
    state.rememberSettings(_s);
    final req = state.requestFor(info, _s);
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ConvertingScreen(request: req, model: widget.model)));
  }

  /// The purchase page for [hit]; its free alternative converts, as it says.
  Future<void> _openPro(LimitHit hit) async {
    final r = await Navigator.push<PaywallResult>(
        context, MaterialPageRoute(builder: (_) => PaywallScreen(reason: hit, faces: info.faces, settings: _s)));
    if (r is! PaywallUseFree || !mounted) return;
    _set(r.settings);
    await _convert();
  }

  /// Faces from which the card above the numbers explains the free limit.
  static const _nearLimit = 0.8;

  /// Over the free face limit, or close to it. This and [_igesCard] depend on
  /// the file only, never on the reduce settings: a card that came or went with
  /// them would move the slider away from the finger.
  Widget _facesCard(AppState st) {
    final max = st.limits.maxTriangles;
    if (max == null || info.faces < max * _nearLimit || !st.fitsDevice(info.faces)) return const SizedBox.shrink();
    final over = info.faces > max;
    final hit = st.limitFor(info.faces, _s);
    return ProCard(
      id: over ? null : 'near',
      titleKey: over ? 'pro.card.large.title' : 'pro.card.near.title',
      bodyKey: over ? 'pro.reason.triangles' : 'pro.card.near.body',
      params: {'faces': formatCount(info.faces)},
      margin: const EdgeInsets.only(bottom: 12),
      onOpen: hit == null ? null : () => _openPro(hit),
    );
  }

  /// Under the format, for files too small for [_facesCard]: never two cards.
  Widget _igesCard(AppState st) {
    final max = st.limits.maxTriangles;
    final hit = st.limitFor(info.faces, _s);
    if (hit?.kind != LimitKind.iges ||
        (max != null && info.faces >= max * _nearLimit) ||
        !st.fitsDevice(info.faces)) {
      return const SizedBox.shrink();
    }
    return ProCard(
      titleKey: 'pro.card.iges.title',
      bodyKey: 'pro.card.iges.body',
      margin: const EdgeInsets.only(top: 12),
      onOpen: () => _openPro(hit!),
    );
  }

  String _time(S s, Range r) {
    final (key, params) = timeRangeKey(r);
    return s.t(key, params);
  }

  Estimate _estimate(ConvertSettings settings) => AppScope.read(context)
      .estimator
      .estimate(MeshStats(info.faces, planeGroups: widget.model.preview?.planeGroups), settings);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 760; // also the right pane of the iPad split layout
    final est = _estimate(_s);
    final st = AppScope.of(context);
    final viewer = _viewerCard(s, t, wide ? 420 : 250);
    final stats = [_facesCard(st), ..._statsSection(s, t)];
    final options = _optionsSection(s, t, st);
    return Scaffold(
      appBar: AppBar(
        title: Text(info.fileName, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            key: const Key('previewHelp'),
            tooltip: s.t('help.open'),
            icon: Icon(Icons.help_outline, color: t.accent),
            onPressed: () => openHelp(context),
          ),
          IconButton(
            tooltip: s.t('preview.replace'),
            icon: Icon(Icons.description_outlined, color: t.accent),
            onPressed: () async {
              final path = await pickStl(context);
              if (path != null && context.mounted) await openModel(context, path, replace: true);
            },
          ),
        ],
      ),
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                  flex: 5,
                  child: ListView(padding: const EdgeInsets.all(16), children: [viewer, const SizedBox(height: 12), ...stats])),
              Expanded(flex: 4, child: ListView(padding: const EdgeInsets.fromLTRB(0, 0, 16, 16), children: options)),
            ])
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: [viewer, const SizedBox(height: 12), ...stats, ...options],
            ),
      // The colour goes under the home indicator too: list tiles paint on the
      // page itself and would otherwise show below the button.
      bottomNavigationBar: Container(
        decoration: BoxDecoration(color: t.bg, border: Border(top: BorderSide(color: t.separator, width: 0.5))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // Wrap: with large text the note moves below instead of overflowing.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      s.t('estimate.line', {'time': _time(s, est.seconds), 'size': formatBytesRange(est.bytes)}),
                      key: const Key('estimateLine'),
                      style: TextStyle(fontSize: 12, color: t.label2, fontFeatures: tabular),
                    ),
                    Text(s.t('estimate.note'), style: TextStyle(fontSize: 11, color: t.label3)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('convertButton'),
                onPressed: _convert,
                icon: const Icon(Icons.bolt),
                label: Text(s.t('convert.button', {'fmt': _s.format.label})),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _viewerCard(S s, Tokens t, double height) {
    final preview = widget.model.preview;
    return Semantics(
      label: s.t('a11y.viewer', {'name': info.fileName}),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [t.viewerTop, t.viewerBottom]),
          ),
          child: Stack(children: [
            if (preview != null)
              Positioned.fill(child: MeshViewer(positions: preview.positions, wireframe: _wire, controller: _viewer)),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: t.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(8)),
                child: Text(info.isAscii ? s.t('preview.format.ascii') : s.t('preview.format.binary'),
                    style: TextStyle(fontSize: 12, color: t.label2)),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Column(children: [
                _floatBtn(t, Icons.restart_alt, s.t('preview.reset_view'), _viewer.reset, false),
                const SizedBox(height: 8),
                _floatBtn(t, Icons.grid_on, s.t('preview.wireframe'), () => setState(() => _wire = !_wire), _wire),
              ]),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: IgnorePointer(
                child: Text(s.t('preview.gesture_hint'),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: t.label2)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _floatBtn(Tokens t, IconData icon, String tip, VoidCallback onTap, bool active) => Material(
        color: active ? t.accent : t.surface.withValues(alpha: 0.9),
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tip,
          iconSize: 20,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          icon: Icon(icon, color: active ? Colors.white : t.label),
          onPressed: onTap,
        ),
      );

  List<Widget> _statsSection(S s, Tokens t) {
    final sz = info.size;
    return [
      StatGrid(cells: [
        StatCell(label: s.t('preview.stats.triangles'), value: formatCount(info.faces)),
        StatCell(label: s.t('preview.stats.vertices'), value: formatCount(info.vertices)),
        StatCell(label: s.t('preview.stats.size'), value: sz.map(formatDim).join(' × ')),
        StatCell(label: s.t('preview.stats.file_size'), value: formatBytes(info.fileSize)),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Text(s.t('preview.stats.unit_note'), style: TextStyle(fontSize: 12, color: t.label2)),
      ),
      if (info.faces > AppState.largeFaces && !_s.simplify) ...[
        const SizedBox(height: 12),
        InfoBanner(
          kind: BannerKind.warn,
          text: s.t('warn.large.body', {
            'faces': formatCount(info.faces),
            'size': formatBytesRange(_estimate(const ConvertSettings()).bytes),
            'time': _time(s, _estimate(const ConvertSettings()).seconds),
          }),
          action: s.t('warn.large.action'),
          onAction: () => setState(() {
            _s = _s.copyWith(simplify: true, keepPercent: 50);
            _advanced = true;
          }),
        ),
      ],
    ];
  }

  List<Widget> _optionsSection(S s, Tokens t, AppState st) {
    final preset = _s.preset;
    final iges = _s.format == ExportFormat.iges;
    return [
      SectionHeader(s.t('export.format'), trailing: const HelpButton(topic: 'step_iges')),
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<ExportFormat>(
          key: const Key('formatSegment'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ExportFormat.step, label: Text(s.t('export.format.step'))),
            ButtonSegment(
              value: ExportFormat.iges,
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(s.t('export.format.iges')),
                  if (st.limits.igesRequiresPro && st.showProTags) ...[const SizedBox(width: 6), const ProTag()],
                ]),
              ),
            ),
          ],
          selected: {_s.format},
          onSelectionChanged: (v) => _set(_s.copyWith(format: v.first)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Text(s.t(iges ? 'export.format.iges.desc' : 'export.format.step.desc'),
            style: TextStyle(fontSize: 13, color: t.label2)),
      ),
      _igesCard(st),
      if (iges) ...[
        const SizedBox(height: 8),
        InfoBanner(kind: BannerKind.info, text: s.t('warn.iges.surfaces')),
      ],
      SectionHeader(
        s.t('preset.title'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (preset == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(8)),
              child: Text(s.t('preset.custom'), style: TextStyle(fontSize: 12, color: t.label2)),
            ),
          const HelpButton(topic: 'presets'),
        ]),
      ),
      LayoutBuilder(builder: (context, box) {
        // Three across only while a third of the width holds the names at a
        // readable size; otherwise (large text, very narrow) one per row.
        final stacked = box.maxWidth < 320 || MediaQuery.textScalerOf(context).scale(15) > 18;
        return Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          mainAxisSize: stacked ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: stacked ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
          children: [
            for (final (i, p) in Preset.values.indexed) ...[
              if (i > 0) const SizedBox(width: 8, height: 8),
              if (stacked) _presetCard(s, t, p, preset == p) else Expanded(child: _presetCard(s, t, p, preset == p)),
            ],
          ],
        );
      }),
      const SizedBox(height: 12),
      Surface(
        padding: EdgeInsets.zero,
        child: Column(children: [
          InkWell(
            key: const Key('advancedToggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _advanced = !_advanced),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(children: [
                AnimatedRotation(
                    turns: _advanced ? 0.25 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: Icon(Icons.chevron_right, color: t.label2)),
                const SizedBox(width: 6),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      _oneLine(s.t('advanced.title'), TextStyle(fontSize: 17, color: t.label)),
                      _oneLine(preset == null ? s.t('preset.custom') : s.t('preset.${preset.name}'),
                          TextStyle(fontSize: 15, color: t.label2)),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          if (_advanced) _advancedBody(s, t),
        ]),
      ),
    ];
  }

  /// One line, scaled down if needed: a name never breaks inside a word.
  Widget _oneLine(String text, TextStyle style) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(text, maxLines: 1, softWrap: false, style: style),
      );

  Widget _presetCard(S s, Tokens t, Preset p, bool selected) {
    final icon = switch (p) {
      Preset.recommended => Icons.star_outline,
      Preset.smaller => Icons.compress,
      Preset.strict => Icons.verified_user_outlined,
    };
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: Key('preset_${p.name}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _set(_s.withPreset(p)),
          child: Container(
            constraints: const BoxConstraints(minHeight: 104),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? t.accent : t.separator, width: selected ? 2 : 0.5),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 18, color: selected ? t.accent : t.label2),
              const SizedBox(height: 4),
              _oneLine(s.t('preset.${p.name}'),
                  TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: selected ? t.accent : t.label)),
              const SizedBox(height: 4),
              Text(s.t('preset.${p.name}.desc'), style: TextStyle(fontSize: 12, color: t.label2)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _advancedBody(S s, Tokens t) {
    final iges = _s.format == ExportFormat.iges;
    final small = TextStyle(fontSize: 12, color: t.label2);
    Widget group(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text(title, style: TextStyle(fontSize: 13, color: t.label2))),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      group(s.t('advanced.simplify')),
      SwitchListTile(
        key: const Key('simplifySwitch'),
        title: Text(s.t('advanced.simplify')),
        value: _s.simplify,
        onChanged: (v) => _set(_s.copyWith(simplify: v)),
      ),
      if (_s.simplify) ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
              s.t('advanced.simplify.keep',
                  {'pct': _s.keepPercent, 'faces': formatCount(_s.targetFaces(info.faces))}),
              style: TextStyle(fontSize: 15, color: t.label, fontFeatures: tabular)),
        ),
        Slider(
          value: _s.keepPercent.toDouble(),
          min: 5,
          max: 95,
          divisions: 18,
          label: '${_s.keepPercent}%',
          onChanged: (v) => _set(_s.copyWith(keepPercent: v.round())),
        ),
      ],
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(s.t('advanced.simplify.desc'), style: small)),
      group(s.t('advanced.mode')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SegmentedButton<ConvertMode>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ConvertMode.original, label: Text(s.t('advanced.mode.original'))),
            ButtonSegment(value: ConvertMode.sewing, label: Text(s.t('advanced.mode.sewing'))),
          ],
          selected: {_s.mode},
          onSelectionChanged: (v) => _set(_s.copyWith(mode: v.first)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: Text(s.t('advanced.mode.${_s.mode.name}.desc'), style: small),
      ),
      SwitchListTile(
        key: const Key('weldSwitch'),
        title: Text(s.t('x.weld')),
        subtitle: Text(s.t('x.weld.desc'), style: small),
        value: _s.weld,
        onChanged: (v) => _set(_s.copyWith(weld: v)),
      ),
      SwitchListTile(
        title: Text(s.t('advanced.merge')),
        subtitle: Text(s.t('advanced.merge.desc'), style: small),
        value: _s.mergeCoplanar,
        onChanged: (v) => _set(_s.copyWith(mergeCoplanar: v)),
      ),
      SwitchListTile(
        title: Text(s.t('advanced.verify')),
        subtitle: Text(iges ? s.t('advanced.verify.iges_na') : s.t('advanced.verify.desc'), style: small),
        value: _s.verify && !iges,
        onChanged: iges ? null : (v) => _set(_s.copyWith(verify: v)),
      ),
      group(s.t('advanced.meta')),
      for (final (i, key) in ['author', 'org', 'product', 'description'].indexed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: TextField(
            controller: _meta[i],
            maxLength: 200,
            onChanged: (_) => setState(_syncMeta),
            decoration: InputDecoration(
              labelText: s.t('advanced.meta.$key'),
              hintText: s.t('advanced.meta.placeholder'),
              counterText: '',
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
      if (iges && _s.hasNonAsciiMeta)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: InfoBanner(kind: BannerKind.warn, text: s.t('advanced.meta.iges_warn')),
        ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text(s.t('advanced.meta.desc'), style: small)),
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: TextButton(
            onPressed: () => setState(() {
              for (final c in _meta) {
                c.clear();
              }
              _s = ConvertSettings.forPreset(Preset.recommended, format: _s.format);
            }),
            child: Text(s.t('advanced.reset')),
          ),
        ),
      ),
    ]);
  }
}
