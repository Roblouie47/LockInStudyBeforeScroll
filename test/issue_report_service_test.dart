import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/issue_report_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const emailChannel = MethodChannel('flutter_email_sender');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, null);
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
  });

  test('issue report email body stays clean and user-friendly by default', () async {
    MethodCall? sentCall;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, (call) async {
      sentCall = call;
      return null;
    });

    await IssueReportService.submitIssueReport(
      title: 'Upload crashes',
      description: 'When I tap Upload, the screen closes unexpectedly.',
    );

    expect(sentCall, isNotNull);
    expect(sentCall!.method, 'send');

    final args = Map<Object?, Object?>.from(sentCall!.arguments as Map);
    final body = '${args['body'] ?? ''}';

    expect(body, contains('Issue title:'));
    expect(body, contains('What happened:'));
    expect(body, contains('What I expected:'));
    expect(body, contains('Steps to reproduce:'));
    expect(body, contains('When I tap Upload, the screen closes unexpectedly.'));

    expect(body, isNot(contains('Diagnostics:')));
    expect(body, isNot(contains('operational_event_counts')));
    expect(body, isNot(contains('recent_operational_events')));
    expect(body, isNot(contains('RenderFlex overflowed')));
    expect(body, isNot(contains('User ID:')));
    expect(body, isNot(contains('Timestamp (UTC):')));
    expect(body, isNot(contains('Platform:')));

    final subject = '${args['subject'] ?? ''}';
    expect(subject, '[LockIn Issue Report] Upload crashes');

    final recipients =
        ((args['recipients'] as List?) ?? const <Object?>[])
            .map((entry) => '$entry')
            .toList(growable: false);
    expect(recipients, contains(IssueReportService.targetEmail));
  });

  test('issue report body keeps attachment note without exposing technical dumps', () async {
    MethodCall? sentCall;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, (call) async {
      sentCall = call;
      return null;
    });

    final tempDir = await Directory.systemTemp.createTemp('lockin_issue_report_test');
    final screenshot = File('${tempDir.path}/issue.png');
    await screenshot.writeAsBytes(const <int>[1, 2, 3], flush: true);

    await IssueReportService.submitIssueReport(
      title: 'Layout issue',
      description: 'The card overlaps with the footer on small screens.',
      screenshotPath: screenshot.path,
    );

    expect(sentCall, isNotNull);
    final args = Map<Object?, Object?>.from(sentCall!.arguments as Map);
    final body = '${args['body'] ?? ''}';

    expect(body, contains('Attachment: Screenshot included.'));
    expect(body, isNot(contains('Diagnostics:')));

    final serializedArgs = args.toString();
    expect(serializedArgs, contains(screenshot.path));
  });

  test('issue report blocks rapid repeat submit attempts with clear message', () async {
    var sendCallCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, (_) async {
      sendCallCount += 1;
      return null;
    });

    final baseTime = DateTime.utc(2025, 1, 1, 9, 0, 0);
    IssueReportService.debugSetNowOverride(() => baseTime);
    await IssueReportService.submitIssueReport(
      title: 'First report',
      description: 'The first report should send normally.',
    );
    expect(sendCallCount, 1);

    IssueReportService.debugSetNowOverride(
      () => baseTime.add(const Duration(seconds: 2)),
    );
    await expectLater(
      IssueReportService.submitIssueReport(
        title: 'Second report',
        description: 'This should be blocked as a rapid tap spam attempt.',
      ),
      throwsA(
        isA<IssueReportRateLimitException>().having(
          (error) => error.message,
          'message',
          contains('Please wait'),
        ),
      ),
    );
    expect(sendCallCount, 1);
  });

  test('issue report applies temporary block after repeated attempts in window', () async {
    var sendCallCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, (_) async {
      sendCallCount += 1;
      return null;
    });

    final baseTime = DateTime.utc(2025, 2, 1, 10, 0, 0);
    for (var index = 0; index < 4; index += 1) {
      IssueReportService.debugSetNowOverride(
        () => baseTime.add(Duration(minutes: index)),
      );
      await IssueReportService.submitIssueReport(
        title: 'Window report $index',
        description: 'Normal report within allowed rate limit window.',
      );
    }
    expect(sendCallCount, 4);

    IssueReportService.debugSetNowOverride(
      () => baseTime.add(const Duration(minutes: 4)),
    );
    await expectLater(
      IssueReportService.submitIssueReport(
        title: 'Blocked report',
        description: 'This should trigger the temporary support cooldown.',
      ),
      throwsA(
        isA<IssueReportRateLimitException>().having(
          (error) => error.message,
          'message',
          contains('Too many support requests were sent in a short time.'),
        ),
      ),
    );
    expect(sendCallCount, 4);

    IssueReportService.debugSetNowOverride(
      () => baseTime.add(const Duration(minutes: 10)),
    );
    await expectLater(
      IssueReportService.submitIssueReport(
        title: 'Still blocked report',
        description: 'This remains blocked until the cooldown has expired.',
      ),
      throwsA(isA<IssueReportRateLimitException>()),
    );
    expect(sendCallCount, 4);

    IssueReportService.debugSetNowOverride(
      () => baseTime.add(const Duration(minutes: 25)),
    );
    await IssueReportService.submitIssueReport(
      title: 'Allowed after cooldown',
      description: 'Support send should recover after cooldown period.',
    );
    expect(sendCallCount, 5);
  });
}
