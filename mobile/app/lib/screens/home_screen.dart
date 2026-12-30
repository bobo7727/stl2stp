import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart' show ExportFormat;
import '../core/sample_mesh.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/history.dart';
import '../step/step_screen.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/history_list.dart';
import '../widgets/pro_card.dart';
import '../widgets/stl_drop.dart';
import 'batch_screen.dart';
import 'flow.dart';
import 'help_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';

/// Split layout (ui-spec §4.16) from this width, or on tablets (shortest side
/// ≥ 600) from [splitTabletWidth]; narrower windows (iPhone, Split View /
/// Slide Over) fall back to the phone layout.
const splitMinWidth = 900.0;
const splitTabletWidth = 700.0;

/// Width of the left (home) column in the split layout.
const splitLeftWidth = 340.0;

bool useSplitLayout(Size size) =>
    size.width >= splitMinWidth || (size.shortestSide >= 600 && size.width >= splitTabletWidth);

/// Home (ui-spec §4.3): open a STEP file, import an STL, recent conversions. On wide screens
/// (iPad) a two-pane layout: home + full history on the left, preview /
/// converting / result in a nested navigator on the right (§4.16).
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (useSplitLayout(size)) return _SplitHome(size: size);
    return _phone(context);
  }

  Widget _phone(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final state = AppScope.of(context);
    final recent = state.history.take(3).toList();
    return Scaffold(
      appBar: AppBar(actions: [
        IconButton(
          key: const Key('helpButton'),
          tooltip: s.t('help.open'),
          icon: Icon(Icons.help_outline, color: t.accent),
          onPressed: () => openHelp(context),
        ),
        IconButton(
          key: const Key('settingsButton'),
          tooltip: s.t('home.settings'),
          icon: Icon(Icons.settings_outlined, color: t.accent),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
      ]),
      body: StlDropTarget(
        onFile: (path) => openModel(context, path),
        child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          _Title(size: 34),
          Text(s.t('app.tagline'), style: TextStyle(fontSize: 15, color: t.label2)),
          const SizedBox(height: 16),
          if (!state.engine.isReal) ...[
            InfoBanner(kind: BannerKind.warn, text: s.t('x.demo_banner')),
            const SizedBox(height: 12),
          ],
          const _StepNote(),
          const _StepCard(),
          const SizedBox(height: 12),
          const _ImportCard(),
          const SizedBox(height: 12),
          const _BatchButton(),
          const ProCard(id: 'home', titleKey: 'pro.card.title', bodyKey: 'pro.card.body', margin: EdgeInsets.only(top: 12)),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              icon: const Icon(Icons.help_outline, size: 18),
              label: Text(s.t('home.other_ways'), textAlign: TextAlign.center),
              onPressed: () => _showImportHelp(context),
            ),
          ),
          if (Platform.isLinux || Platform.isWindows || Platform.isMacOS)
            Center(
              child: TextButton(
                key: const Key('sampleButton'),
                onPressed: () async {
                  final path = await writeSampleStl(
                      p.join(Directory.systemTemp.path, s.isZh ? '示例_支架.stl' : 'sample_bracket.stl'));
                  if (context.mounted) await openModel(context, path);
                },
                child: Text(s.t('x.sample')),
              ),
            ),
          SectionHeader(
            s.t('home.recent'),
            trailing: recent.isEmpty
                ? null
                : TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HistoryScreen())),
                    child: Text(s.t('home.see_all'))),
          ),
          if (recent.isEmpty)
            Surface(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Column(children: [
                Icon(Icons.history, size: 40, color: t.label3),
                const SizedBox(height: 8),
                Text(s.t('home.empty.title'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.label)),
                const SizedBox(height: 4),
                Text(s.t('home.empty.body'), textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: t.label2)),
              ]),
            )
          else
            Surface(padding: EdgeInsets.zero, child: HistoryList(entries: recent)),
        ],
      ),
      ),
    );
  }

  static void showImportHelp(BuildContext context) => const HomeScreen()._showImportHelp(context);

  void _showImportHelp(BuildContext context) {
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final t = Tokens.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text(s.t('import.help.title'),
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
                TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.t('common.done'))),
              ]),
              const SizedBox(height: 8),
              for (var i = 1; i <= 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    CircleAvatar(radius: 13, backgroundColor: t.accent, child: Text('$i', style: const TextStyle(color: Colors.white, fontSize: 13))),
                    const SizedBox(width: 12),
                    Expanded(child: Text(s.t('import.help.step$i'), style: const TextStyle(fontSize: 16))),
                  ]),
                ),
              const SizedBox(height: 8),
              Text(s.t('import.help.files'), style: TextStyle(fontSize: 13, color: t.label2)),
            ]),
          ),
        );
      },
    );
  }
}

/// The name of the app, on one line: with large text it is made to fit rather
/// than broken inside a word.
class _Title extends StatelessWidget {
  const _Title({required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(S.of(context).t('home.title'),
            maxLines: 1,
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: Tokens.of(context).label)),
      );
}

/// Opens a STEP file to look at it: what the app is for first. Free, without limits.
class _StepCard extends StatelessWidget {
  const _StepCard();
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    // The smallest iPhones: a low card, so that everything below it still starts
    // on the first screen.
    if (MediaQuery.sizeOf(context).height < 600) {
      return _RowCard(
        cardKey: const Key('stepCard'),
        icon: Icons.view_in_ar,
        title: s.t('step.open'),
        hint: s.t('step.open_hint'),
        onTap: () => pickAndOpenStep(context),
      );
    }
    return Material(
      color: t.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        key: const Key('stepCard'),
        borderRadius: BorderRadius.circular(22),
        onTap: () => pickAndOpenStep(context),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: t.accent.withValues(alpha: 0.35), width: 1.5),
          ),
          child: Column(children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.view_in_ar, color: Colors.white, size: 32),
            ),
            const SizedBox(height: 12),
            Text(s.t('step.open'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: t.label)),
            const SizedBox(height: 4),
            Text(s.t('step.open_hint'),
                textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: t.label2)),
          ]),
        ),
      ),
    );
  }
}

/// Imports an STL file to convert it.
class _ImportCard extends StatelessWidget {
  const _ImportCard();
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return _RowCard(
      cardKey: const Key('importCard'),
      icon: Icons.file_download_outlined,
      title: s.t('home.import'),
      hint: s.t('home.import_hint'),
      onTap: () async {
        final path = await pickStl(context);
        if (path != null && context.mounted) await openModel(context, path);
      },
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.cardKey, required this.icon, required this.title, required this.hint, required this.onTap});
  final Key cardKey;
  final IconData icon;
  final String title;
  final String hint;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Material(
      color: t.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        key: cardKey,
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: t.accent.withValues(alpha: 0.35), width: 1.5),
          ),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, color: Colors.white, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: t.label)),
                const SizedBox(height: 2),
                Text(hint, style: TextStyle(fontSize: 13, color: t.label2)),
              ]),
            ),
            Icon(Icons.chevron_right, color: t.label3),
          ]),
        ),
      ),
    );
  }
}

/// The app ended while it was opening a STEP file: says which one, once.
class _StepNote extends StatelessWidget {
  const _StepNote();
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final state = AppScope.of(context);
    final name = state.stepClosedLastTime;
    if (name == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InfoBanner(
        key: const Key('stepClosedNote'),
        kind: BannerKind.warn,
        text: s.t('step.closed_last_time', {'name': name}),
        action: s.t('common.ok'),
        onAction: state.closeStepNote,
      ),
    );
  }
}

/// Batch conversion, the main Pro feature: a full-width button, tagged "Pro" for free users.
class _BatchButton extends StatelessWidget {
  const _BatchButton();
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final state = AppScope.of(context);
    return OutlinedButton(
      key: const Key('batchButton'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        backgroundColor: t.surface,
        side: BorderSide(color: t.accent.withValues(alpha: 0.35)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      onPressed: () => startBatchFlow(context),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.library_add_outlined, size: 20),
        const SizedBox(width: 8),
        Flexible(child: Text(s.t('batch.entry'), textAlign: TextAlign.center)),
        if (state.limits.batchRequiresPro && state.showProTags) ...[const SizedBox(width: 8), const ProTag()],
      ]),
    );
  }
}

class HistoryTile extends StatelessWidget {
  const HistoryTile({super.key, required this.entry});
  final HistoryEntry entry;
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final exists = entry.exists;
    return ListTile(
      leading: Opacity(opacity: exists ? 1 : 0.4, child: FormatTag(entry.format.label)),
      title: Text(entry.fileName,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: exists ? t.label : t.label3)),
      subtitle: Text(exists ? historySubtitle(context, entry) : s.t('history.missing'),
          style: TextStyle(fontSize: 13, color: t.label2)),
      // Tapping the row shares it, as always.
      trailing: exists && entry.format == ExportFormat.step
          ? IconButton(
              key: const Key('historyView'),
              tooltip: s.t('step.view_named', {'name': entry.fileName}),
              icon: Icon(Icons.view_in_ar_outlined, color: t.accent),
              onPressed: () => openStep(context, entry.outputPath, stlSize: entry.sourceSize),
            )
          : Icon(Icons.chevron_right, color: t.label3),
      onTap: () => shareHistoryEntry(context, entry),
    );
  }
}

/// iPad / wide-window layout: left column = home content + full history
/// (swipe to share/delete), right = nested navigator for preview → converting
/// → done/error. [openModel] targets the right pane via [detailNavigatorKey].
class _SplitHome extends StatelessWidget {
  const _SplitHome({required this.size});
  final Size size;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    final state = AppScope.of(context);
    final mq = MediaQuery.of(context);
    final rightWidth = size.width - splitLeftWidth - 1;
    final left = Scaffold(
      key: const Key('splitLeft'),
      appBar: AppBar(actions: [
        IconButton(
          key: const Key('helpButton'),
          tooltip: s.t('help.open'),
          icon: Icon(Icons.help_outline, color: t.accent),
          onPressed: () => openHelp(context),
        ),
        IconButton(
          key: const Key('settingsButton'),
          tooltip: s.t('home.settings'),
          icon: Icon(Icons.settings_outlined, color: t.accent),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        _Title(size: 30),
        Text(s.t('app.tagline'), style: TextStyle(fontSize: 14, color: t.label2)),
        const SizedBox(height: 16),
        if (!state.engine.isReal) ...[
          InfoBanner(kind: BannerKind.warn, text: s.t('x.demo_banner')),
          const SizedBox(height: 12),
        ],
        const _StepNote(),
        const _StepCard(),
        const SizedBox(height: 12),
        const _ImportCard(),
        const SizedBox(height: 12),
        const _BatchButton(),
        const ProCard(id: 'home', titleKey: 'pro.card.title', bodyKey: 'pro.card.body', margin: EdgeInsets.only(top: 12)),
        const SizedBox(height: 4),
        Center(
          child: TextButton.icon(
            icon: const Icon(Icons.help_outline, size: 18),
            label: Text(s.t('home.other_ways'), textAlign: TextAlign.center),
            onPressed: () => HomeScreen.showImportHelp(context),
          ),
        ),
        if (Platform.isLinux || Platform.isWindows || Platform.isMacOS)
          Center(
            child: TextButton(
              key: const Key('sampleButton'),
              onPressed: () async {
                final path = await writeSampleStl(
                    p.join(Directory.systemTemp.path, s.isZh ? '示例_支架.stl' : 'sample_bracket.stl'));
                if (context.mounted) await openModel(context, path);
              },
              child: Text(s.t('x.sample')),
            ),
          ),
        SectionHeader(s.t('history.title')),
        if (state.history.isEmpty)
          Surface(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            child: Column(children: [
              Icon(Icons.history, size: 36, color: t.label3),
              const SizedBox(height: 8),
              Text(s.t('home.empty.title'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.label)),
            ]),
          )
        else ...[
          Surface(padding: EdgeInsets.zero, child: HistoryList(entries: state.history)),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(s.t('x.history.swipe_hint'),
                textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: t.label2)),
          ),
        ],
      ]),
    );
    return StlDropTarget(
      onFile: (path) => openModel(context, path),
      child: Row(children: [
        SizedBox(width: splitLeftWidth, child: left),
        VerticalDivider(width: 1, thickness: 1, color: t.separator),
        Expanded(
          // Own semantics node: the pane's routes hide what is painted before them
          // from VoiceOver, which would be the whole left column.
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            // Screens in the right pane lay out for the pane's width, not the window's.
            child: MediaQuery(
              data: mq.copyWith(size: Size(rightWidth, size.height)),
              // Own messenger: snack bars raised in the right pane show only there,
              // and the left column's do not appear twice.
              child: ScaffoldMessenger(
                child: HeroControllerScope.none(
                  child: Navigator(
                    key: detailNavigatorKey,
                    onGenerateInitialRoutes: (_, _) => [MaterialPageRoute<void>(builder: (_) => const _DetailPlaceholder())],
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _DetailPlaceholder extends StatelessWidget {
  const _DetailPlaceholder();
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = Tokens.of(context);
    return Scaffold(
      key: const Key('detailPlaceholder'),
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.view_in_ar_outlined, size: 64, color: t.label3),
          const SizedBox(height: 12),
          Text(s.t('x.split.placeholder'), style: TextStyle(fontSize: 17, color: t.label2)),
        ]),
      ),
    );
  }
}
