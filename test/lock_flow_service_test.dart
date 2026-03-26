import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/lock_flow_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');
  final methodCalls = <MethodCall>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    methodCalls.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      methodCalls.add(call);
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('completeUnlock rejects insufficient answers', () async {
    final unlocked = await LockFlowService.completeUnlock(
      packageName: 'com.example.app',
      requiredCorrectAnswers: 3,
      providedCorrectAnswers: 2,
    );

    expect(unlocked, isFalse);
    expect(
      methodCalls.where((c) => c.method == 'setTemporaryUnlock'),
      isEmpty,
    );
  });

  test('completeUnlock stores temporary unlock with configured minutes', () async {
    final before = DateTime.now();
    final unlocked = await LockFlowService.completeUnlock(
      packageName: 'com.example.app',
      requiredCorrectAnswers: 3,
      providedCorrectAnswers: 3,
      temporaryUnlockMinutes: 15,
    );

    expect(unlocked, isTrue);

    final tempUnlockCall = methodCalls.firstWhere(
      (c) => c.method == 'setTemporaryUnlock',
    );
    final args = Map<String, dynamic>.from(tempUnlockCall.arguments as Map);
    expect(args['packageName'], 'com.example.app');
    expect((args['until'] as String).endsWith('Z'), isTrue);

    final until = DateTime.parse(args['until'] as String);
    final unlockWindow = until.difference(before).inMinutes;
    expect(unlockWindow, inInclusiveRange(14, 16));

    final savedInterval = await LockFlowService.getUnlockIntervalMinutes();
    expect(savedInterval, 15);
  });

  test('emergency unlock enforces cooldown window', () async {
    final first = await LockFlowService.useEmergencyUnlock('com.example.app');
    final second = await LockFlowService.useEmergencyUnlock('com.example.app');
    final remaining = await LockFlowService.emergencyUnlockCooldownRemaining();

    expect(first, isTrue);
    expect(second, isFalse);
    expect(remaining, isNotNull);
    expect(remaining!.inHours, inInclusiveRange(23, 24));
  });
}
