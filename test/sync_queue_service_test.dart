import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SyncQueueService', () {
    late SyncQueueService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      service = SyncQueueService.instance;
      service.setTestingHooks(
        onlineProbe: () async => true,
        debounceWindow: const Duration(milliseconds: 20),
      );
      await service.clearQueueForTesting();
      await service.setSyncEndpoint('https://example.com/sync');
    });

    test('debounces multiple enqueue calls into a single network flush', () async {
      var callCount = 0;
      service.setTestingHooks(
        onlineProbe: () async => true,
        debounceWindow: const Duration(milliseconds: 20),
        networkSender: (endpoint, batch) async {
          callCount++;
          return true;
        },
      );

      await service.enqueueChange(
        entityType: 'note',
        action: 'upsert',
        payload: {'id': 'n1', 'title': 'A'},
      );
      await service.enqueueChange(
        entityType: 'note',
        action: 'upsert',
        payload: {'id': 'n2', 'title': 'B'},
      );

      await Future<void>.delayed(const Duration(milliseconds: 120));
      final status = await service.getStatus();

      expect(callCount, 1);
      expect(status.pendingCount, 0);
    });

    test('applies latest-write-wins compaction for same entity', () async {
      List<SyncQueueItem> sent = <SyncQueueItem>[];

      service.setTestingHooks(
        onlineProbe: () async => true,
        debounceWindow: const Duration(milliseconds: 20),
        networkSender: (endpoint, batch) async {
          sent = batch;
          return true;
        },
      );

      await service.enqueueChange(
        entityType: 'note',
        action: 'upsert',
        payload: {'id': 'n1', 'title': 'Old'},
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await service.enqueueChange(
        entityType: 'note',
        action: 'upsert',
        payload: {'id': 'n1', 'title': 'New'},
      );

      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(sent.length, 1);
      expect(sent.first.payload['title'], 'New');
    });
  });
}
