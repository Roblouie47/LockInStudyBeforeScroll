import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'achievement_service.dart';

class AchievementUnlockFeedbackService {
  static const Key debugOverlayKey = ValueKey<String>(
    'achievement_unlock_overlay_card',
  );
  static final List<AchievementBadgeSnapshot> _notificationQueue =
      <AchievementBadgeSnapshot>[];
  static bool _isDrainingQueue = false;
  static OverlayEntry? _activeOverlayEntry;
  static const Duration _notificationDuration = Duration(milliseconds: 2400);
  static const Duration _entryAnimationDuration = Duration(milliseconds: 260);
  static const Duration _exitAnimationDuration = Duration(milliseconds: 220);

  static Future<List<AchievementBadgeSnapshot>> checkAndNotify(
    BuildContext context, {
    AchievementService? achievementService,
    String? trigger,
  }) async {
    if (!context.mounted) {
      return const <AchievementBadgeSnapshot>[];
    }

    final service = achievementService ?? AchievementService.instance;
    final newlyUnlocked = await service.checkForNewUnlocks();
    if (newlyUnlocked.isEmpty || !context.mounted) {
      return newlyUnlocked;
    }

    _notificationQueue.addAll(newlyUnlocked);
    _drainQueue(context);

    return newlyUnlocked;
  }

  static void _drainQueue(BuildContext context) {
    if (_isDrainingQueue) {
      return;
    }

    _isDrainingQueue = true;
    unawaited(_drainQueueAsync(context));
  }

  static Future<void> _drainQueueAsync(BuildContext context) async {
    try {
      while (_notificationQueue.isNotEmpty) {
        if (!context.mounted) {
          _notificationQueue.clear();
          return;
        }

        final badge = _notificationQueue.removeAt(0);
        await _showSingleUnlockPopup(context, badge);
      }
    } finally {
      _isDrainingQueue = false;
      if (_notificationQueue.isNotEmpty && context.mounted) {
        _drainQueue(context);
      }
    }
  }

  static Future<void> _showSingleUnlockPopup(
    BuildContext context,
    AchievementBadgeSnapshot badge,
  ) async {
    if (!context.mounted) {
      return;
    }

    final overlay = Overlay.of(context, rootOverlay: true);

    _activeOverlayEntry?.remove();
    _activeOverlayEntry = null;

    final shownCompleter = Completer<void>();
    late final OverlayEntry entry;

    void completeAndDispose() {
      if (!shownCompleter.isCompleted) {
        shownCompleter.complete();
      }
      entry.remove();
      if (_activeOverlayEntry == entry) {
        _activeOverlayEntry = null;
      }
    }

    entry = OverlayEntry(
      builder: (overlayContext) {
        return _AchievementUnlockTopNotification(
          key: debugOverlayKey,
          badge: badge,
          visibleDuration: _notificationDuration,
          entryAnimationDuration: _entryAnimationDuration,
          exitAnimationDuration: _exitAnimationDuration,
          onFinished: completeAndDispose,
        );
      },
    );

    _activeOverlayEntry = entry;
    overlay.insert(entry);

    await shownCompleter.future;
  }

  @visibleForTesting
  static void resetForTesting() {
    _activeOverlayEntry?.remove();
    _activeOverlayEntry = null;
    _notificationQueue.clear();
    _isDrainingQueue = false;
  }
}

class _AchievementUnlockTopNotification extends StatefulWidget {
  const _AchievementUnlockTopNotification({
    super.key,
    required this.badge,
    required this.visibleDuration,
    required this.entryAnimationDuration,
    required this.exitAnimationDuration,
    required this.onFinished,
  });

  final AchievementBadgeSnapshot badge;
  final Duration visibleDuration;
  final Duration entryAnimationDuration;
  final Duration exitAnimationDuration;
  final VoidCallback onFinished;

  @override
  State<_AchievementUnlockTopNotification> createState() =>
      _AchievementUnlockTopNotificationState();
}

class _AchievementUnlockTopNotificationState
    extends State<_AchievementUnlockTopNotification>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;
  Timer? _dismissTimer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.entryAnimationDuration,
      reverseDuration: widget.exitAnimationDuration,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.24),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );

    unawaited(_controller.forward());
    _dismissTimer = Timer(widget.visibleDuration, _dismiss);
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (_closing) {
      return;
    }
    _closing = true;
    _dismissTimer?.cancel();
    if (mounted) {
      await _controller.reverse();
    }
    if (!mounted) {
      return;
    }
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final topInset = MediaQuery.of(context).padding.top;

    return Positioned(
      top: topInset + 8,
      left: 12,
      right: 12,
      child: IgnorePointer(
        ignoring: false,
        child: SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: Material(
              color: Colors.transparent,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppTheme.tint(colorScheme.primary, 0.86),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.primary.withValues(alpha: 0.72),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 320;
                          final closeButton = IconButton(
                            tooltip: 'Dismiss',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 34,
                              height: 34,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: _dismiss,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: AppTheme.shade(colorScheme.primary, 0.28),
                            ),
                          );

                          if (compact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildLeadingBadgeVisual(
                                      colorScheme: colorScheme,
                                      badge: widget.badge,
                                      size: 36,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Achievement unlocked',
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: AppTheme.shade(
                                                colorScheme.primary,
                                                0.36,
                                              ),
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                    ),
                                    closeButton,
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  widget.badge.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: AppTheme.shade(
                                      colorScheme.primary,
                                      0.28,
                                    ),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (widget.badge.description.trim().isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      widget.badge.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: AppTheme.shade(
                                              colorScheme.primary,
                                              0.18,
                                            ),
                                          ),
                                    ),
                                  ),
                              ],
                            );
                          }

                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildLeadingBadgeVisual(
                                colorScheme: colorScheme,
                                badge: widget.badge,
                                size: 40,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Achievement unlocked',
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            color: AppTheme.shade(
                                              colorScheme.primary,
                                              0.36,
                                            ),
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      widget.badge.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: AppTheme.shade(
                                              colorScheme.primary,
                                              0.28,
                                            ),
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (widget.badge.description
                                        .trim()
                                        .isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          widget.badge.description,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: AppTheme.shade(
                                                  colorScheme.primary,
                                                  0.18,
                                                ),
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              closeButton,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _buildLeadingBadgeVisual({
  required ColorScheme colorScheme,
  required AchievementBadgeSnapshot badge,
  required double size,
}) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: colorScheme.surface,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: colorScheme.primary.withValues(alpha: 0.36)),
    ),
    alignment: Alignment.center,
    child: Image.asset(
      badge.assetPath,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        return Icon(
          Icons.emoji_events_rounded,
          color: colorScheme.primary,
          size: 22,
        );
      },
    ),
  );
}
