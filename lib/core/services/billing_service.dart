import 'package:shared_preferences/shared_preferences.dart';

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
  });

  final BillingPlanType planType;
  final BillingStatus status;
  final int trialDays;
  final String renewalTerm;
  final List<String> includedFeatures;
}

class BillingService {
  BillingService._();

  static const _statusKey = 'billing_status';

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
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_statusKey) ?? BillingStatus.trial.name;
    final status = BillingStatus.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => BillingStatus.trial,
    );
    return BillingSnapshot(
      planType: _planType,
      status: status,
      trialDays: _trialDays,
      renewalTerm: _renewalTerm,
      includedFeatures: _includedFeatures,
    );
  }

  static Future<void> markPurchasePending() => _setStatus(BillingStatus.pending);

  static Future<void> markPurchaseCanceled() => _setStatus(BillingStatus.canceled);

  static Future<void> markPurchaseActive() => _setStatus(BillingStatus.active);

  static Future<void> restorePurchase() => _setStatus(BillingStatus.active);

  static Future<void> _setStatus(BillingStatus status) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusKey, status.name);
  }
}
