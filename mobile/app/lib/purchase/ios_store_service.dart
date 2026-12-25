import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'purchase_service.dart';
import 'tip_service.dart';

/// iOS backend: native StoreKit 2 (ios/Runner/StoreCoordinator.swift) for the
/// voluntary tip and the Pro non-consumable.
///
/// Pro truth lives natively (`Transaction.currentEntitlements`). `store.proActive`
/// is only a cache of the last native answer. It fills the screen until the first
/// native recompute, which replaces it, true or false (a refund while the app was
/// closed turns it off). Nothing is converted on the cache alone unless the store
/// cannot answer ([confirmEntitlement]), so an offline Pro user is not locked out.
class IosStoreService extends PurchaseService implements TipService {
  IosStoreService(this._prefs, {MethodChannel? method, EventChannel? events})
      : _method = method ?? const MethodChannel('stl2stp/store'),
        _events = events ?? const EventChannel('stl2stp/store/events');

  static const _kPro = 'store.proActive';

  final SharedPreferences _prefs;
  final MethodChannel _method;
  final EventChannel _events;

  StreamSubscription<dynamic>? _sub;
  final _background = StreamController<TipOutcome>.broadcast();
  bool _started = false;

  /// StoreKit has answered at least once since launch.
  bool _confirmed = false;

  /// The first `start` has ended, with an answer or an error.
  bool _asked = false;
  Future<void>? _starting;

  /// One wait for StoreKit has run out since launch: nobody waits again.
  bool _waitedOut = false;
  Future<void> _mirror = Future.value();

  /// Pro right now: the last native answer (the saved cache until the first one).
  late bool _active = _prefs.getBool(_kPro) ?? false;

  /// What is known to be on disk; null = the last write failed, so write again.
  late bool? _saved = _prefs.getBool(_kPro);
  ProductInfo? _pro;
  bool _buying = false;
  TipLoad _load = TipLoad.idle;
  List<TipProduct> _products = const [];

  @override
  bool get isPro => _active;
  @override
  bool get available => _started;
  @override
  ProductInfo? get product => _pro;
  @override
  bool get proForSale => true;
  @override
  bool get entitlementSettled => _confirmed || _asked;
  @override
  bool get supported => true;
  @override
  TipLoad get loadState => _load;
  @override
  List<TipProduct> get products => _products;
  @override
  Stream<TipOutcome> get background => _background.stream;

  @override
  Future<void> init() async {
    await _start();
    notifyListeners();
    await loadProducts();
  }

  /// StoreKit reads entitlements on the device, so an answer is normally immediate.
  static const _startLimit = Duration(seconds: 5);

  /// Restoring may ask for the Apple Account password.
  static const _restoreLimit = Duration(seconds: 60);

  /// Callers share one `start`, for a limited time: after that the next call
  /// asks again. An answer that comes late is still applied.
  Future<void> _start() => _starting ??= _callStart()
      .timeout(_startLimit, onTimeout: () => _waitedOut = true)
      .whenComplete(() => _starting = null);

  Future<void> _callStart() async {
    _sub ??= _events.receiveBroadcastStream().listen(_onEvent, onError: (Object _) {});
    try {
      final snap = await _method.invokeMapMethod<String, Object?>('start');
      _started = true;
      if (snap != null) _applyPro(snap);
    } catch (_) {
      // Store trouble must never block conversion.
    }
    if (_asked) return;
    _asked = true;
    notifyListeners();
  }

  @override
  Future<void> confirmEntitlement() async {
    if (_confirmed) return;
    final answer = _start();
    if (!_waitedOut) await answer;
  }

  @override
  Future<void> loadProducts() async {
    _load = TipLoad.loading;
    notifyListeners();
    try {
      final r = await _method.invokeMapMethod<String, Object?>('loadProducts');
      final canPay = r?['canPay'] != false;
      final list = <TipProduct>[
        for (final p in (r?['tips'] as List? ?? const []))
          if (p is Map && p['id'] is String && p['price'] is String)
            TipProduct(
                id: p['id'] as String,
                title: '${p['title'] ?? ''}',
                description: '${p['description'] ?? ''}',
                priceLabel: p['price'] as String),
      ];
      _products = list;
      final pro = r?['pro'];
      _pro = pro is Map && pro['id'] is String && pro['price'] is String
          ? ProductInfo(
              id: pro['id'] as String,
              title: '${pro['title'] ?? ''}',
              description: '${pro['description'] ?? ''}',
              priceLabel: pro['price'] as String)
          : null;
      _load = canPay && list.isNotEmpty ? TipLoad.ready : TipLoad.unavailable;
    } catch (_) {
      _products = const [];
      _pro = null;
      _load = TipLoad.unavailable;
    }
    notifyListeners();
  }

  @override
  Future<TipResult> buyTip(String productId) async {
    if (_buying) return const TipResult(TipOutcome.busy);
    _buying = true;
    try {
      final r = await _method.invokeMapMethod<String, Object?>('buyTip', {'productId': productId});
      final msg = r?['message'] as String?;
      return switch (r?['outcome']) {
        'success' => const TipResult(TipOutcome.thanks),
        'cancelled' => const TipResult(TipOutcome.cancelled),
        'pending' => const TipResult(TipOutcome.pending),
        'unverified' => const TipResult(TipOutcome.unverified),
        'busy' => const TipResult(TipOutcome.busy),
        'unavailable' => const TipResult(TipOutcome.unavailable),
        _ => TipResult(TipOutcome.failed, msg),
      };
    } catch (e) {
      return TipResult(TipOutcome.failed, '$e');
    } finally {
      _buying = false;
    }
  }

  @override
  Future<PurchaseResult> buyPro() async {
    if (_pro == null) await init();
    if (_pro == null) return const PurchaseResult(PurchaseOutcome.unavailable);
    if (_buying) return const PurchaseResult(PurchaseOutcome.busy);
    _buying = true;
    try {
      final r = await _method.invokeMapMethod<String, Object?>('buyPro');
      // The reply carries the recomputed entitlement: the event may come later or never.
      if (r?['pro'] is bool) _applyPro(r!);
      await _mirror;
      return switch (r?['outcome']) {
        'success' when isPro => const PurchaseResult(PurchaseOutcome.success),
        'success' || 'notActive' => const PurchaseResult(PurchaseOutcome.notActive),
        'cancelled' => const PurchaseResult(PurchaseOutcome.cancelled),
        'pending' => const PurchaseResult(PurchaseOutcome.pending),
        'unverified' => const PurchaseResult(PurchaseOutcome.unverified),
        'busy' => const PurchaseResult(PurchaseOutcome.busy),
        'unavailable' => const PurchaseResult(PurchaseOutcome.unavailable),
        _ => PurchaseResult(PurchaseOutcome.failed, r?['message'] as String?),
      };
    } catch (e) {
      return PurchaseResult(PurchaseOutcome.failed, '$e');
    } finally {
      _buying = false;
    }
  }

  /// Explicit restore: sync with the App Store, then Apple's entitlements decide.
  /// Success with no entitlement turns the cache off; a failed sync leaves it alone.
  /// Always ends: does not depend on `start`, and an answer after the limit still counts.
  @override
  Future<PurchaseResult> restore() {
    if (!_started) unawaited(_start()); // also listens for native events
    return _callRestore()
        .timeout(_restoreLimit, onTimeout: () => const PurchaseResult(PurchaseOutcome.unavailable));
  }

  Future<PurchaseResult> _callRestore() async {
    try {
      final r = await _method.invokeMapMethod<String, Object?>('restore');
      if (r?['outcome'] == 'failed') return PurchaseResult(PurchaseOutcome.failed, r?['message'] as String?);
      _applyPro({'pro': r?['pro'] == true});
      await _mirror;
      if (r?['outcome'] != 'restored') return const PurchaseResult(PurchaseOutcome.nothingToRestore);
      return PurchaseResult(isPro ? PurchaseOutcome.restored : PurchaseOutcome.notActive);
    } on MissingPluginException {
      return const PurchaseResult(PurchaseOutcome.unavailable);
    } catch (e) {
      return PurchaseResult(PurchaseOutcome.failed, '$e');
    }
  }

  /// Foreground reconciliation: native recomputes from currentEntitlements.
  /// A failure leaves the cache untouched.
  @override
  Future<void> refresh() async {
    if (!_started) return _start();
    try {
      final snap = await _method.invokeMapMethod<String, Object?>('refresh');
      if (snap != null) _applyPro(snap);
      await _mirror;
    } catch (_) {}
  }

  void _onEvent(dynamic e) {
    if (e is! Map) return;
    if (e['type'] == 'pro') _applyPro(Map<String, Object?>.from(e));
    if (e['type'] != 'tip') return;
    if (e['status'] == 'thanks') _background.add(TipOutcome.thanks);
    if (e['status'] == 'unverified') _background.add(TipOutcome.unverified);
  }

  /// A native answer counts at once. It is then saved in arrival order through
  /// one chain, so a stale `true` can never land after a newer `false`.
  void _applyPro(Map<String, Object?> snap) {
    _confirmed = true;
    final pro = _active = snap['pro'] == true;
    _mirror = _mirror.then((_) => _save(pro));
    notifyListeners();
  }

  /// Never throws: a failed write must not stop later answers from being saved.
  Future<void> _save(bool pro) async {
    if (_saved == pro) return;
    try {
      _saved = await _prefs.setBool(_kPro, pro) ? pro : null;
    } catch (_) {
      _saved = null;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _background.close();
    super.dispose();
  }
}
