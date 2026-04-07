import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/banner_ad_service.dart';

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
  AdSize? _adSize;

  bool _eligibilityResolved = false;
  bool _shouldShow = false;
  bool _isLoading = false;
  bool _loadFailed = false;
  bool _refreshingEligibility = false;

  int _loadTicket = 0;
  int _lastRequestedWidth = 0;
  DateTime? _nextRetryAt;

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
    unawaited(_refreshEligibility());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeAd();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshEligibility());
    }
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
        _disposeAd();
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
      return;
    }

    if (_loadFailed &&
        _bannerAd == null &&
        _nextRetryAt != null &&
        DateTime.now().isBefore(_nextRetryAt!)) {
      return;
    }

    final hasBanner = _bannerAd != null && _adSize != null;
    final widthDelta = (requestedWidth - _lastRequestedWidth).abs();
    if (_isLoading && widthDelta < 24) {
      return;
    }
    if (hasBanner && widthDelta < 24) {
      return;
    }

    _lastRequestedWidth = requestedWidth;
    final previousAd = _bannerAd;
    final ticket = ++_loadTicket;

    if (mounted) {
      setState(() {
        _isLoading = true;
      });
    }

    final size = await BannerAdService.adaptiveSizeForWidth(
      requestedWidth.toDouble(),
    );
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
      return;
    }

    final ad = BannerAd(
      adUnitId: BannerAdService.bannerAdUnitId,
      size: size,
      request: AdRequest(keywords: <String>['lockin', widget.placement.name]),
      listener: BannerAdListener(
        onAdLoaded: (loadedAd) {
          final loadedBanner = loadedAd as BannerAd;
          if (!mounted || ticket != _loadTicket) {
            loadedBanner.dispose();
            return;
          }

          if (previousAd != null && !identical(previousAd, loadedBanner)) {
            previousAd.dispose();
          }

          setState(() {
            _bannerAd = loadedBanner;
            _adSize = size;
            _isLoading = false;
            _loadFailed = false;
            _nextRetryAt = null;
          });
        },
        onAdFailedToLoad: (failedAd, error) {
          failedAd.dispose();
          if (!mounted || ticket != _loadTicket) {
            return;
          }

          _logBannerLoadFailure(
            error: error,
            requestedWidth: requestedWidth,
            requestedSize: size,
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
      ),
    );

    ad.load();
  }

  void _disposeAd() {
    _bannerAd?.dispose();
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
        final showPlaceholder =
            _shouldShow && _isLoading && !hasLoadedBanner && !_loadFailed;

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
                          ? AdWidget(ad: _bannerAd!)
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
