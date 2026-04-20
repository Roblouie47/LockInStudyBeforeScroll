import 'package:flutter/material.dart';

import '../../../core/services/operational_event_service.dart';
import '../../../core/services/referral_coupon_service.dart';

class ReferralLeaderboardScreen extends StatefulWidget {
  const ReferralLeaderboardScreen({super.key});

  @override
  State<ReferralLeaderboardScreen> createState() => _ReferralLeaderboardScreenState();
}

class _ReferralLeaderboardScreenState extends State<ReferralLeaderboardScreen> {
  ReferralLeaderboardPeriod _period = ReferralLeaderboardPeriod.weekly;
  ReferralLeaderboardSnapshot? _snapshot;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _logOpenedEvent();
      _loadLeaderboard();
    });
  }

  Future<void> _logOpenedEvent() {
    return OperationalEventService.logEvent(
      'leaderboard_opened_full',
      fields: {
        'period': _period.apiValue,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );
  }

  Future<void> _loadLeaderboard({bool forceSpinner = false}) async {
    if (forceSpinner || _snapshot == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }

    try {
      final next = await ReferralCouponService.instance.fetchReferralLeaderboard(
        period: _period,
        limit: 50,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _snapshot = next;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = 'Could not load leaderboard right now. Pull to refresh or tap retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _snapshot;

    final showBlockingState = _loading && snapshot == null;
    final showErrorState = !_loading && snapshot == null && _error != null;

    if (showBlockingState) {
      return Scaffold(
        appBar: AppBar(title: const Text('Top Referrers')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (showErrorState) {
      return Scaffold(
        appBar: AppBar(title: const Text('Top Referrers')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => _loadLeaderboard(forceSpinner: true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final top = snapshot?.top ?? const <ReferralLeaderboardEntry>[];
    final me = snapshot?.me;
    final meVisible =
        me != null && top.any((entry) => entry.userId == me.userId);

    return Scaffold(
      appBar: AppBar(title: const Text('Top Referrers')),
      body: RefreshIndicator(
        onRefresh: () => _loadLeaderboard(forceSpinner: false),
        child: ListView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: [
            _buildPeriodHeader(context),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            if (top.isEmpty)
              _buildEmptyState(context)
            else
              ...top.map((entry) => _buildRankRow(context, entry)),
            if (snapshot != null) ...[
              const SizedBox(height: 16),
              Text(
                'Updated ${_formatUpdatedAt(snapshot.updatedAt)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: (me != null && !meVisible)
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Material(
                color: theme.colorScheme.surface,
                elevation: 8,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _buildMeSummary(context, me),
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildPeriodHeader(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Invite friends and climb the leaderboard.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 10),
        SegmentedButton<ReferralLeaderboardPeriod>(
          segments: const [
            ButtonSegment<ReferralLeaderboardPeriod>(
              value: ReferralLeaderboardPeriod.weekly,
              label: Text('Weekly'),
              icon: Icon(Icons.date_range_rounded),
            ),
            ButtonSegment<ReferralLeaderboardPeriod>(
              value: ReferralLeaderboardPeriod.allTime,
              label: Text('All Time'),
              icon: Icon(Icons.public_rounded),
            ),
          ],
          selected: <ReferralLeaderboardPeriod>{_period},
          onSelectionChanged: (selection) {
            final next = selection.first;
            if (_period == next) {
              return;
            }
            setState(() => _period = next);
            _logOpenedEvent();
            _loadLeaderboard(forceSpinner: true);
          },
        ),
      ],
    );
  }

  Widget _buildRankRow(BuildContext context, ReferralLeaderboardEntry entry) {
    final theme = Theme.of(context);
    final isTop3 = entry.rank <= 3;
    final rankColor = isTop3
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;

    return Card(
      color: entry.isCurrentUser
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.42)
          : null,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: SizedBox(
          width: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (entry.rank == 1)
                const Icon(Icons.emoji_events_rounded)
              else if (entry.rank == 2)
                const Icon(Icons.workspace_premium_rounded)
              else if (entry.rank == 3)
                const Icon(Icons.military_tech_rounded)
              else
                Text(
                  '#${entry.rank}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: rankColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ),
        title: Text(
          entry.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: entry.isCurrentUser ? FontWeight.w800 : FontWeight.w700,
          ),
        ),
        subtitle: Text('Referrals: ${entry.score}'),
        trailing: entry.isCurrentUser
            ? const Chip(label: Text('You'))
            : null,
      ),
    );
  }

  Widget _buildMeSummary(BuildContext context, ReferralLeaderboardMe me) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const Icon(Icons.person_rounded),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your rank: #${me.rank}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Referrals: ${me.score} · Percentile: ${me.percentile}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const Icon(Icons.leaderboard_rounded, size: 34),
            const SizedBox(height: 8),
            Text(
              'No referrals yet',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Share your referral link to start climbing the leaderboard.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  String _formatUpdatedAt(DateTime updatedAt) {
    final local = updatedAt.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} $hour:$minute';
  }
}
