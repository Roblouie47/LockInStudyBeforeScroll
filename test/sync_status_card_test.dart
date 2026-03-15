import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/features/home/presentation/home_dashboard_screen.dart';

void main() {
  testWidgets('shows pending changes and retry action', (tester) async {
    var retried = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SyncStatusCard(
            status: const SyncStatusModel(
              pendingCount: 3,
              isOnline: false,
              isSyncEnabled: true,
              isSyncing: false,
              lastSyncedAt: null,
              lastError: 'Sync request failed. Will retry automatically.',
            ),
            syncInProgress: false,
            onRetrySync: () async {
              retried = true;
            },
          ),
        ),
      ),
    );

    expect(find.text('Pending changes: 3'), findsOneWidget);
    expect(find.text('Connection: Offline'), findsOneWidget);
    expect(find.text('Retry sync'), findsOneWidget);

    await tester.tap(find.text('Retry sync'));
    await tester.pump();

    expect(retried, isTrue);
  });
}
