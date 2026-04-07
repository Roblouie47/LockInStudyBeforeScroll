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

  test('getLaunchableApps uses the native channel and maps rows', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methodCalls.add(call);
          if (call.method == 'getLaunchableApps') {
            return [
              {'package_name': 'com.example.reader', 'app_name': 'Reader'},
            ];
          }
          return true;
        });

    final rows = await NativeChannelService.getLaunchableApps();

    expect(rows, hasLength(1));
    expect(rows.single['package_name'], 'com.example.reader');
    expect(rows.single['app_name'], 'Reader');
    expect(methodCalls.single.method, 'getLaunchableApps');
  });

  test('getAppIcon uses the native channel and returns bytes', () async {
    final iconBytes = Uint8List.fromList([1, 2, 3, 4]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methodCalls.add(call);
          if (call.method == 'getAppIcon') {
            return iconBytes;
          }
          return true;
        });

    final result = await NativeChannelService.getAppIcon('com.example.reader');

    expect(result, iconBytes);
    expect(methodCalls.single.method, 'getAppIcon');
    expect(
      methodCalls.single.arguments,
      containsPair('packageName', 'com.example.reader'),
    );
  });

  test('extractTextFromFile skips native call when path is invalid', () async {
    final extracted = await NativeChannelService.extractTextFromFile('   ');

    expect(extracted, isEmpty);
    expect(methodCalls, isEmpty);
  });

  test('generateQuestionsFromText normalizes bounded native args', () async {
    final oversizedText = 'A' * 200000;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methodCalls.add(call);
          if (call.method == 'generateQuestionsFromText') {
            return <Map<String, Object?>>[
              {
                'question': 'Multiple Choice: Example?',
                'options': <String>['A', 'B', 'C', 'D'],
                'correctIndex': 0,
              },
            ];
          }
          return true;
        });

    final rows = await NativeChannelService.generateQuestionsFromText(
      noteId: -42,
      noteText: oversizedText,
      targetCount: 999,
      difficulty: 'not-a-real-level',
      sourceFile: '  source-notes.txt  ',
      exactMode: true,
    );

    expect(rows, hasLength(1));
    expect(methodCalls, hasLength(1));
    expect(methodCalls.single.method, 'generateQuestionsFromText');

    final args = Map<String, Object?>.from(
      methodCalls.single.arguments as Map<Object?, Object?>,
    );
    expect(args['noteId'], 0);
    expect((args['noteText'] as String).length, lessThanOrEqualTo(160000));
    expect(args['targetCount'], 40);
    expect(args['difficulty'], 'medium');
    expect(args['sourceFile'], 'source-notes.txt');
  });
}
