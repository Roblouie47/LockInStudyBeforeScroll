import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/issue_report_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const emailChannel = MethodChannel('flutter_email_sender');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, null);
    SharedPreferences.setMockInitialValues({});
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
}
