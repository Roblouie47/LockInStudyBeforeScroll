import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/ad_consent_service.dart';
import '../services/banner_ad_service.dart';
import '../services/billing_service.dart';
import '../services/operational_event_service.dart';

bool _isWidgetTestEnvironment() {
  final bindingName = WidgetsBinding.instance.runtimeType.toString();
  return bindingName.contains('AutomatedTestWidgetsFlutterBinding') ||
      bindingName.contains('LiveTestWidgetsFlutterBinding') ||
      bindingName.contains('TestWidgetsFlutterBinding');
}

enum BannerAdPlacement {
  homeTop,
  notesTop,
  lockedAppsTop,
  statisticsTop,
  trustTop,
}

class InlineBannerAdSlot extends StatefulWidget {
  const InlineBannerAdSlot({
    super.key,
    required this.placement,
    this.bottomSpacing = 12,
    this.horizontalInset = 0,
    this.maxBannerWidth = 520,
  });

  final BannerAdPlacement placement;
  final double bottomSpacing;
  final double horizontalInset;
  final double maxBannerWidth;

  @override
  State<InlineBannerAdSlot> createState() => _InlineBannerAdSlotState();
}

class _InlineBannerAdSlotState extends State<InlineBannerAdSlot>
    with WidgetsBindingObserver {
  BannerAd? _bannerAd;
  BannerAd? _loadingBannerAd;
  AdSize? _adSize;

  bool _eligibilityResolved = false;
  bool _shouldShow = false;
  bool _isLoading = false;
  bool _loadFailed = false;
  bool _refreshingEligibility = false;
  bool _billingListenerAttached = false;
  bool? _lastKnownAdFreeActive;

  int _loadTicket = 0;
  int? _adaptiveSizeRequestTicket;
  int _lastRequestedWidth = 0;
  DateTime? _nextRetryAt;
  Timer? _loadTimeoutTimer;

  static const Duration _loadTimeout = Duration(seconds: 20);

  void _logLifecycle(String message) {
    if (!kDebugMode) {
      return;
    }
    debugPrint(
      'InlineBannerAdSlot '
      '[placement=${widget.placement.name}] '
      '$message',
    );
  }

  void _logBannerLoadFailure({
    required LoadAdError error,
    required int requestedWidth,
    required AdSize? requestedSize,
  }) {
    if (!kDebugMode) {
      return;
    }

    final requestedSizeLabel = requestedSize == null
        ? 'unknown'
        : '${requestedSize.width}x${requestedSize.height}';
    debugPrint(
      'InlineBannerAdSlot load failed '
      '[placement=${widget.placement.name}] '
      '[adUnit=${BannerAdService.bannerAdUnitId}] '
      '[requestedWidth=$requestedWidth] '
      '[requestedSize=$requestedSizeLabel] '
      '[code=${error.code}] '
      '[domain=${error.domain}] '
      '[message=${error.message}] '
      '[responseInfo=${error.responseInfo}]',
    );
  }

  @override
  void initState() {
    super.initState();
    if (_isWidgetTestEnvironment()) {
      _eligibilityResolved = true;
      _shouldShow = false;
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    BillingService.snapshotListenable.addListener(
      _handleBillingSnapshotChanged,
    );
    _billingListenerAttached = true;
    AdConsentService.privacyRevision.addListener(_handlePrivacyChanged);
    _logLifecycle('init');
    _handleBillingSnapshotChanged();
    unawaited(_refreshEligibility());
  }

  @override
  void dispose() {
    if (_billingListenerAttached) {
      BillingService.snapshotListenable.removeListener(
        _handleBillingSnapshotChanged,
      );
      _billingListenerAttached = false;
      AdConsentService.privacyRevision.removeListener(_handlePrivacyChanged);
    }
    WidgetsBinding.instance.removeObserver(this);
    _disposeAd(reason: 'widget_dispose');
    _logLifecycle('dispose');
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshEligibility());
    }
  }

  void _handlePrivacyChanged() {
    _loadTicket += 1;
    _disposeAd(reason: 'privacy_updated');
    setState(() {
      _shouldShow = false;
      _eligibilityResolved = false;
    });
    unawaited(_refreshEligibility());
  }

  void _handleBillingSnapshotChanged() {
    final adFreeActive = BillingService.adFreeEntitlementActive;
    if (_lastKnownAdFreeActive == adFreeActive) {
      return;
    }
    _lastKnownAdFreeActive = adFreeActive;

    unawaited(
      OperationalEventService.logEvent(
        'ad_enforcement_banner_transition',
        fields: {
          'placement': widget.placement.name,
          'ad_free_active': adFreeActive,
          'is_loading': _isLoading,
          'has_banner': _bannerAd != null,
        },
      ),
    );

    if (!mounted) {
      return;
    }

    if (adFreeActive) {
      _loadTicket += 1;
      _disposeAd(reason: 'entitlement_activated');
      unawaited(
        OperationalEventService.logEvent(
          'ad_enforcement_banner_suppressed',
          fields: {'placement': widget.placement.name},
        ),
      );
      setState(() {
        _eligibilityResolved = true;
        _shouldShow = false;
        _isLoading = false;
        _loadFailed = false;
      });
      return;
    }

    unawaited(_refreshEligibility());
    unawaited(
      OperationalEventService.logEvent(
        'ad_enforcement_banner_unsuppressed_refresh_requested',
        fields: {'placement': widget.placement.name},
      ),
    );
  }

  Future<void> _refreshEligibility() async {
    if (_refreshingEligibility) {
      return;
    }

    _refreshingEligibility = true;
    try {
      final canShow = await BannerAdService.canShowBannerAds(
        refreshEntitlement: false,
      );
      if (!mounted) {
        return;
      }

      if (!canShow) {
        _loadTicket += 1;
        _disposeAd(reason: 'eligibility_false');
        setState(() {
          _eligibilityResolved = true;
          _shouldShow = false;
          _isLoading = false;
          _loadFailed = false;
        });
        return;
      }

      setState(() {
        _eligibilityResolved = true;
        _shouldShow = true;
        _isLoading = _bannerAd == null;
        _loadFailed = false;
      });
    } finally {
      _refreshingEligibility = false;
    }
  }

  Future<void> _ensureBannerForWidth(double maxWidth) async {
    if (!_eligibilityResolved || !_shouldShow) {
      return;
    }

    final requestedWidth = maxWidth.clamp(0.0, widget.maxBannerWidth).floor();
    if (requestedWidth < 200) {
      if (requestedWidth != _lastRequestedWidth) {
        _logLifecycle(
          'ad_load_skipped_small_width [requestedWidth=$requestedWidth]',
        );
      }
      _lastRequestedWidth = requestedWidth;
      return;
    }

    if (_loadFailed &&
        _bannerAd == null &&
        _nextRetryAt != null &&
        DateTime.now().isBefore(_nextRetryAt!)) {
      return;
    }

    final hasLoadingBanner = _loadingBannerAd != null;
    final hasBanner = _bannerAd != null && _adSize != null;
    final hasAdaptiveSizeRequestInFlight = _adaptiveSizeRequestTicket != null;
    final widthDelta = (requestedWidth - _lastRequestedWidth).abs();
    if (hasAdaptiveSizeRequestInFlight && widthDelta < 24) {
      return;
    }
    if (_isLoading && hasLoadingBanner && widthDelta < 24) {
      return;
    }
    if (hasBanner && widthDelta < 24) {
      return;
    }

    if (hasLoadingBanner) {
      _disposeLoadingAd(reason: 'restart_for_width_change:$requestedWidth');
    }

    _lastRequestedWidth = requestedWidth;
    final previousAd = _bannerAd;
    final ticket = ++_loadTicket;

    if (!_isLoading || _loadFailed) {
      _isLoading = true;
      _loadFailed = false;
    }

    _logLifecycle(
      'ad_load_start [ticket=$ticket] [requestedWidth=$requestedWidth]',
    );

    AdSize? size;
    _adaptiveSizeRequestTicket = ticket;
    try {
      size = await BannerAdService.adaptiveSizeForWidth(
        requestedWidth.toDouble(),
      );
    } finally {
      if (_adaptiveSizeRequestTicket == ticket) {
        _adaptiveSizeRequestTicket = null;
      }
    }
    if (!mounted || ticket != _loadTicket) {
      return;
    }

    if (size == null) {
      if (previousAd == null) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
          _adSize = null;
          _bannerAd = null;
        });
      } else {
        setState(() {
          _isLoading = false;
        });
      }
      _nextRetryAt = DateTime.now().add(const Duration(seconds: 25));
      _logLifecycle(
        'ad_load_skipped_invalid_size [ticket=$ticket] [requestedWidth=$requestedWidth]',
      );
      return;
    }

    final requestedSize = size;

    _logLifecycle(
      'ad_create [ticket=$ticket] [requestedWidth=$requestedWidth] '
      '[requestedSize=${requestedSize.width}x${requestedSize.height}]',
    );

    final ad = BannerAd(
      adUnitId: BannerAdService.bannerAdUnitId,
      size: requestedSize,
      request: AdRequest(keywords: <String>['lockin', widget.placement.name]),
      listener: BannerAdListener(
        onAdLoaded: (loadedAd) {
          final loadedBanner = loadedAd as BannerAd;
          if (!identical(_loadingBannerAd, loadedBanner)) {
            loadedBanner.dispose();
            _logLifecycle('ad_loaded_disposed_stale [ticket=$ticket]');
            return;
          }

          if (!mounted || ticket != _loadTicket) {
            _loadingBannerAd = null;
            _cancelLoadTimeout();
            loadedBanner.dispose();
            _logLifecycle(
              'ad_loaded_disposed_unmounted_or_stale [ticket=$ticket]',
            );
            return;
          }

          _loadingBannerAd = null;
          _cancelLoadTimeout();

          if (previousAd != null && !identical(previousAd, loadedBanner)) {
            _logLifecycle('ad_dispose_previous_after_load [ticket=$ticket]');
            previousAd.dispose();
          }

          setState(() {
            _bannerAd = loadedBanner;
            _adSize = requestedSize;
            _isLoading = false;
            _loadFailed = false;
            _nextRetryAt = null;
          });

          _logLifecycle(
            'onAdLoaded [ticket=$ticket] '
            '[size=${requestedSize.width}x${requestedSize.height}]',
          );
        },
        onAdFailedToLoad: (failedAd, error) {
          if (identical(_loadingBannerAd, failedAd)) {
            _loadingBannerAd = null;
            _cancelLoadTimeout();
          }
          failedAd.dispose();
          if (!mounted || ticket != _loadTicket) {
            return;
          }

          _logBannerLoadFailure(
            error: error,
            requestedWidth: requestedWidth,
            requestedSize: requestedSize,
          );
          _logLifecycle(
            'onAdFailedToLoad [ticket=$ticket] '
            '[code=${error.code}] [domain=${error.domain}] [message=${error.message}]',
          );

          setState(() {
            _isLoading = false;
            _loadFailed = _bannerAd == null;
            if (_bannerAd == null) {
              _adSize = null;
            }
          });
          _nextRetryAt = DateTime.now().add(const Duration(seconds: 25));
        },
        onAdOpened: (ad) {
          _logLifecycle('onAdOpened [ticket=$ticket]');
        },
        onAdClosed: (ad) {
          _logLifecycle('onAdClosed [ticket=$ticket]');
        },
      ),
    );

    _loadingBannerAd = ad;
    _startLoadTimeout(
      ticket: ticket,
      loadingAd: ad,
      requestedWidth: requestedWidth,
      requestedSize: requestedSize,
    );
    ad.load();
    _logLifecycle(
      'ad_load_invoked [ticket=$ticket] '
      '[requestedWidth=$requestedWidth] [requestedSize=${requestedSize.width}x${requestedSize.height}]',
    );
  }

  void _cancelLoadTimeout() {
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
  }

  void _startLoadTimeout({
    required int ticket,
    required BannerAd loadingAd,
    required int requestedWidth,
    required AdSize requestedSize,
  }) {
    _cancelLoadTimeout();
    _loadTimeoutTimer = Timer(_loadTimeout, () {
      if (!mounted || ticket != _loadTicket) {
        return;
      }
      if (!identical(_loadingBannerAd, loadingAd)) {
        return;
      }

      _logLifecycle(
        'ad_load_timeout [ticket=$ticket] '
        '[requestedWidth=$requestedWidth] '
        '[requestedSize=${requestedSize.width}x${requestedSize.height}]',
      );

      _loadingBannerAd = null;
      _cancelLoadTimeout();
      loadingAd.dispose();

      setState(() {
        _isLoading = false;
        _loadFailed = _bannerAd == null;
        if (_bannerAd == null) {
          _adSize = null;
        }
      });
      _nextRetryAt = DateTime.now().add(const Duration(seconds: 25));
    });
  }

  void _disposeLoadingAd({required String reason}) {
    final loadingAd = _loadingBannerAd;
    if (loadingAd == null) {
      _cancelLoadTimeout();
      return;
    }
    _loadingBannerAd = null;
    _cancelLoadTimeout();
    _logLifecycle('ad_dispose_loading [reason=$reason]');
    loadingAd.dispose();
  }

  void _disposeAd({required String reason}) {
    _disposeLoadingAd(reason: '$reason:inflight');
    _adaptiveSizeRequestTicket = null;
    final loadedAd = _bannerAd;
    if (loadedAd != null) {
      _logLifecycle('ad_dispose_loaded [reason=$reason]');
      loadedAd.dispose();
    }
    _bannerAd = null;
    _adSize = null;
  }

  double _placeholderHeight(double width) {
    if (width >= 728) {
      return 90;
    }
    if (width >= 468) {
      return 60;
    }
    return 50;
  }

  @override
  Widget build(BuildContext context) {
    if (_isWidgetTestEnvironment()) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final clampedWidth = availableWidth.clamp(0.0, widget.maxBannerWidth);

        if (_eligibilityResolved && _shouldShow) {
          unawaited(_ensureBannerForWidth(clampedWidth));
        }

        final hasLoadedBanner = _bannerAd != null && _adSize != null;
        final canRequestBannerForWidth = clampedWidth >= 200;
        final showPlaceholder =
            _shouldShow &&
            canRequestBannerForWidth &&
            _isLoading &&
            !hasLoadedBanner &&
            !_loadFailed;

        if (!hasLoadedBanner && !showPlaceholder) {
          return const SizedBox.shrink();
        }

        final slotHeight = hasLoadedBanner
            ? _adSize!.height.toDouble()
            : _placeholderHeight(clampedWidth);

        return Padding(
          padding: EdgeInsets.fromLTRB(
            widget.horizontalInset,
            0,
            widget.horizontalInset,
            widget.bottomSpacing,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: clampedWidth),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Theme.of(
                        context,
                      ).colorScheme.outlineVariant.withValues(alpha: 0.72),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: SizedBox(
                      width: double.infinity,
                      height: slotHeight,
                      child: hasLoadedBanner
                          ? Center(
                              child: SizedBox(
                                width: _adSize!.width.toDouble(),
                                height: _adSize!.height.toDouble(),
                                child: AdWidget(ad: _bannerAd!),
                              ),
                            )
                          : const _BannerLoadingPlaceholder(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BannerLoadingPlaceholder extends StatelessWidget {
  const _BannerLoadingPlaceholder();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.56),
        ),
      ),
      child: Align(
        alignment: Alignment.center,
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
