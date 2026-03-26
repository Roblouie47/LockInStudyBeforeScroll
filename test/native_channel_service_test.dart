import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/native_channel_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');
  final methodCalls = <MethodCall>[];

  setUp(() {
    methodCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      methodCalls.add(call);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('moveTaskToBack uses the native channel', () async {
    final moved = await NativeChannelService.moveTaskToBack();

    expect(moved, isTrue);
    expect(methodCalls, hasLength(1));
    expect(methodCalls.single.method, 'moveTaskToBack');
  });
}
