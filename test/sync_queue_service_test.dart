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
        trustedEndpointAllowlist: const <String>['https://example.com/sync'],
      );
      await service.clearQueueForTesting();
      service.setTestingHooks(
        trustedEndpointAllowlist: const <String>['https://example.com/sync'],
      );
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

    test('rejects insecure or malformed sync endpoint values', () async {
      await expectLater(
        service.setSyncEndpoint('http://example.com/sync'),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        service.setSyncEndpoint('https://example.com/sync?token=abc'),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        service.setSyncEndpoint('https://user@example.com/sync'),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        service.setSyncEndpoint('https://localhost/sync'),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        service.setSyncEndpoint('https://127.0.0.1/sync'),
        throwsA(isA<StateError>()),
      );
    });

    test('sanitizes queued payload before transport submission', () async {
      List<SyncQueueItem> sent = <SyncQueueItem>[];
      final oversizedBinary = List<String>.filled(5000, 'a').join();
      final oversizedGeneric = List<String>.filled(2600, 'b').join();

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
        payload: {
          'id': 'n1',
          'title': 'Normal title',
          'access_token': 'should_not_ship',
          'metadata': {
            'password': 'should_not_ship',
            'comment': oversizedGeneric,
          },
          'screenshot_base64': oversizedBinary,
        },
      );

      await service.flushPending(force: true);

      expect(sent.length, 1);
      final payload = sent.first.payload;
      expect(payload.containsKey('access_token'), isFalse);

      final metadata = Map<String, dynamic>.from(
        payload['metadata'] as Map<String, dynamic>,
      );
      expect(metadata.containsKey('password'), isFalse);
      expect((metadata['comment'] as String).length, 2048);
      expect((payload['screenshot_base64'] as String).length, 1024);
    });
  });
}
