import 'package:shared_preferences/shared_preferences.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'launch_metrics_service.dart';

enum BillingPlanType {
  oneTime,
  subscription,
}

enum BillingStatus {
  active,
  trial,
  pending,
  canceled,
  none,
}

class BillingSnapshot {
  const BillingSnapshot({
    required this.planType,
    required this.status,
    required this.trialDays,
    required this.renewalTerm,
    required this.includedFeatures,
    required this.storeAvailable,
    required this.verifiedPurchase,
    required this.productId,
    this.priceLabel,
  });

  final BillingPlanType planType;
  final BillingStatus status;
  final int trialDays;
  final String renewalTerm;
  final List<String> includedFeatures;
  final bool storeAvailable;
  final bool verifiedPurchase;
  final String productId;
  final String? priceLabel;
}

class BillingService {
  BillingService._();

  static const _statusKey = 'billing_status';
  static const _verifiedPurchaseKey = 'billing_verified_purchase';
  static const _storeAvailableKey = 'billing_store_available';
  static const _priceLabelKey = 'billing_price_label';
  static const _productId = 'lockin_premium_lifetime';

  static final InAppPurchase _iap = InAppPurchase.instance;
  static bool _initialized = false;
  static Stream<List<PurchaseDetails>>? _purchaseStream;
  static Stream<List<PurchaseDetails>> get purchaseStream =>
      _purchaseStream ?? _iap.purchaseStream;

  static const BillingPlanType _planType = BillingPlanType.oneTime;
  static const int _trialDays = 7;
  static const String _renewalTerm = 'No renewal for one-time purchase';
  static const List<String> _includedFeatures = [
    'App lock + quiz unlock flow',
    'PDF/DOCX/PPTX/TXT upload and question generation',
    'Difficulty analytics and source-based quiz sets',
    'Offline local data storage',
  ];

  static Future<BillingSnapshot> getSnapshot() async {
    await initialize();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_statusKey) ?? BillingStatus.trial.name;
    final status = BillingStatus.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => BillingStatus.trial,
    );

    final verifiedPurchase = prefs.getBool(_verifiedPurchaseKey) ?? false;
    final storeAvailable = prefs.getBool(_storeAvailableKey) ?? false;
    final priceLabel = prefs.getString(_priceLabelKey);

    return BillingSnapshot(
      planType: _planType,
      status: status,
      trialDays: _trialDays,
      renewalTerm: _renewalTerm,
      includedFeatures: _includedFeatures,
      storeAvailable: storeAvailable,
      verifiedPurchase: verifiedPurchase,
      productId: _productId,
      priceLabel: priceLabel,
    );
  }

  static Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    _purchaseStream = _iap.purchaseStream;
    purchaseStream.listen(_onPurchaseUpdated, onError: (_) async {
      await _setStatus(BillingStatus.canceled);
    });
    await refreshFromStore();
  }

  static Future<void> refreshFromStore() async {
    final prefs = await SharedPreferences.getInstance();
    final available = await _iap.isAvailable();
    await prefs.setBool(_storeAvailableKey, available);

    if (!available) {
      await prefs.setBool(_verifiedPurchaseKey, false);
      return;
    }

    final response = await _iap.queryProductDetails({_productId});
    if (response.productDetails.isNotEmpty) {
      await prefs.setString(_priceLabelKey, response.productDetails.first.price);
    }

    await _iap.restorePurchases();
  }

  static Future<bool> purchasePremium() async {
    await initialize();
    final available = await _iap.isAvailable();
    if (!available) {
      return false;
    }

    final response = await _iap.queryProductDetails({_productId});
    if (response.productDetails.isEmpty) {
      return false;
    }

    final product = response.productDetails.first;
    final param = PurchaseParam(productDetails: product);
    return _iap.buyNonConsumable(purchaseParam: param);
  }

  static Future<void> restorePurchase() async {
    await initialize();
    await _iap.restorePurchases();
  }

  static Future<bool> hasVerifiedPurchase() async {
    final snapshot = await getSnapshot();
    return snapshot.verifiedPurchase;
  }

  static Future<void> _onPurchaseUpdated(List<PurchaseDetails> updates) async {
    for (final purchase in updates) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          await _setStatus(BillingStatus.pending);
          await _setVerified(false);
          break;
        case PurchaseStatus.error:
        case PurchaseStatus.canceled:
          await _setStatus(BillingStatus.canceled);
          await _setVerified(false);
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final verified = _verifyPurchase(purchase);
          await _setStatus(verified ? BillingStatus.active : BillingStatus.none);
          await _setVerified(verified);
          if (verified) {
            await LaunchMetricsService.markBillingStatus(BillingStatus.active);
          }
          break;
      }

      if (purchase.pendingCompletePurchase) {
        await _iap.completePurchase(purchase);
      }
    }
  }

  static bool _verifyPurchase(PurchaseDetails purchase) {
    final hasServerVerification =
        purchase.verificationData.serverVerificationData.isNotEmpty;
    final productMatches = purchase.productID == _productId;
    final purchasedOrRestored =
        purchase.status == PurchaseStatus.purchased ||
        purchase.status == PurchaseStatus.restored;
    return hasServerVerification && productMatches && purchasedOrRestored;
  }

  static Future<void> markPurchasePending() => _setStatus(BillingStatus.pending);

  static Future<void> markPurchaseCanceled() => _setStatus(BillingStatus.canceled);

  static Future<void> markPurchaseActive() => _setStatus(BillingStatus.active);

  static Future<void> markPurchaseVerified(bool verified) => _setVerified(verified);

  static Future<void> _setStatus(BillingStatus status) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusKey, status.name);
  }

  static Future<void> _setVerified(bool verified) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_verifiedPurchaseKey, verified);
  }
}
