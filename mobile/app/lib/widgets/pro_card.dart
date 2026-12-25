import 'package:flutter/material.dart';

import '../core/estimate.dart' show formatCount;
import '../l10n/strings.dart';
import '../purchase/free_tier.dart';
import '../screens/flow.dart' show maxBatchFiles;
import '../screens/paywall_screen.dart';
import '../state/app_state.dart';

/// White text on these is at least 5:1, in light and dark mode.
const _proBlue = Color(0xFF0A4FB3);
const _proBlueLight = Color(0xFF1D63D8);

/// What Pro adds, with the store's price, on the page where it is useful. It
/// opens the purchase page only when tapped. Nothing at all unless
/// [AppState.hasProCards]; an empty space of the same size while
/// [AppState.showProCards] is false.
class ProCard extends StatelessWidget {
  const ProCard({
    super.key,
    this.id,
    required this.titleKey,
    required this.bodyKey,
    this.params = const {},
    this.reason,
    this.onOpen,
    this.margin = EdgeInsets.zero,
  });

  /// One of [AppState.closableProCards]: the user can close the card for good.
  final String? id;

  /// String keys. `{max}` (files per batch) and `{limit}` (free faces) are filled in here.
  final String titleKey;
  final String bodyKey;
  final Map<String, Object?> params;

  /// Named on the purchase page.
  final LimitHit? reason;

  /// Replaces simply opening the purchase page.
  final VoidCallback? onOpen;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final id = this.id;
    if (!st.hasProCards || (id != null && st.proCardClosed(id))) return const SizedBox.shrink();
    final s = S.of(context);
    final all = {
      'max': maxBatchFiles,
      'limit': formatCount(st.limits.maxTriangles ?? FreeTierLimits.freeMaxTriangles),
      ...params,
    };
    final price = st.purchase.product?.priceLabel;
    return Visibility(
      visible: st.showProCards,
      maintainState: true,
      maintainAnimation: true,
      maintainSize: true,
      child: Padding(
      padding: margin,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: DecoratedBox(
          key: Key('proCard.${id ?? titleKey}'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: const LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_proBlueLight, _proBlue]),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const SizedBox(width: 16, height: 48),
              const Icon(Icons.workspace_premium, color: Colors.white, size: 20),
              const SizedBox(width: 6),
              Expanded(child: Text(s.t('x.pro_name'), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))),
              if (id != null)
                IconButton(
                  key: Key('proCardClose.$id'),
                  tooltip: s.t('pro.card.close'),
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: const Icon(Icons.close, color: Colors.white, size: 20),
                  onPressed: () => st.closeProCard(id),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(
                  header: true,
                  child: Text(s.t(titleKey, all),
                      style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 4),
                Text(s.t(bodyKey, all), style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.3)),
                const SizedBox(height: 8),
                Text(price == null ? s.t('pro.card.no_price') : s.t('pro.card.price', {'price': price}),
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                FilledButton(
                  key: Key('proCardOpen.${id ?? titleKey}'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _proBlue,
                    minimumSize: const Size.fromHeight(46),
                    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  onPressed: onOpen ??
                      () => Navigator.push(
                          context, MaterialPageRoute<void>(builder: (_) => PaywallScreen(reason: reason))),
                  child: Text(s.t('pro.card.action'), textAlign: TextAlign.center),
                ),
              ]),
            ),
          ]),
        ),
      ),
      ),
    );
  }
}

/// Small solid "Pro" label on a feature that needs Pro.
class ProTag extends StatelessWidget {
  const ProTag({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: _proBlue, borderRadius: BorderRadius.circular(6)),
        child: Text(S.of(context).t('batch.entry.pro'),
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
      );
}
