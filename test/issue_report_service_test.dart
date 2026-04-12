import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/issue_report_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const emailChannel = MethodChannel('flutter_email_sender');
  const nativeChannel = MethodChannel('lockin/native');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, null);
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
  });

  test(
    'issue report email body stays clean and user-friendly by default',
    () async {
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
      expect(
        body,
        contains('When I tap Upload, the screen closes unexpectedly.'),
      );

      expect(body, isNot(contains('Diagnostics:')));
      expect(body, isNot(contains('operational_event_counts')));
      expect(body, isNot(contains('recent_operational_events')));
      expect(body, isNot(contains('RenderFlex overflowed')));
      expect(body, isNot(contains('User ID:')));
      expect(body, isNot(contains('Timestamp (UTC):')));
      expect(body, isNot(contains('Platform:')));

      final subject = '${args['subject'] ?? ''}';
      expect(subject, '[LockIn Issue Report] Upload crashes');

      final recipients = ((args['recipients'] as List?) ?? const <Object?>[])
          .map((entry) => '$entry')
          .toList(growable: false);
      expect(recipients, contains(IssueReportService.targetEmail));
    },
  );

  test(
    'issue report body keeps attachment note without exposing technical dumps',
    () async {
      MethodCall? sentCall;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(emailChannel, (call) async {
            sentCall = call;
            return null;
          });

      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_issue_report_test',
      );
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
    },
  );

  test(
    'issue report blocks rapid repeat submit attempts with clear message',
    () async {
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
    },
  );

  test(
    'issue report applies temporary block after repeated attempts in window',
    () async {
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
    },
  );

  test(
    'issue report treats non-launch platform exceptions as successful handoff',
    () async {
      var sendCallCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(emailChannel, (_) async {
            sendCallCount += 1;
            throw PlatformException(
              code: 'canceled',
              message:
                  'Composer closed before plugin could verify send status.',
            );
          });

      await IssueReportService.submitIssueReport(
        title: 'Handoff success',
        description: 'The email composer opened and then returned.',
      );

      expect(sendCallCount, 1);
    },
  );

  test(
    'issue report treats successful native email launch as successful handoff',
    () async {
      MethodCall? nativeCall;
      var emailSendCallCount = 0;
      IssueReportService.debugSetPreferNativeEmailLauncherForTesting(true);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
            nativeCall = call;
            return true;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(emailChannel, (_) async {
            emailSendCallCount += 1;
            return null;
          });

      await IssueReportService.submitIssueReport(
        title: 'Native launch',
        description:
            'The native launcher should count as a successful handoff.',
      );

      expect(nativeCall, isNotNull);
      expect(nativeCall!.method, 'launchIssueReportEmail');
      expect(emailSendCallCount, 0);

      final args = Map<Object?, Object?>.from(nativeCall!.arguments as Map);
      final recipients = ((args['recipients'] as List?) ?? const <Object?>[])
          .map((entry) => '$entry')
          .toList(growable: false);
      expect(recipients, contains(IssueReportService.targetEmail));
      expect('${args['subject'] ?? ''}', contains('Native launch'));
      expect('${args['body'] ?? ''}', contains('successful handoff'));
    },
  );

  test(
    'issue report native launcher still fails on real launch failure',
    () async {
      IssueReportService.debugSetPreferNativeEmailLauncherForTesting(true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (_) async {
            throw PlatformException(
              code: 'not_available',
              message: 'No email clients found!',
            );
          });

      await expectLater(
        IssueReportService.submitIssueReport(
          title: 'Native no client',
          description: 'Native launch should fail when no email app exists.',
        ),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'not_available',
          ),
        ),
      );
    },
  );

  test('issue report still fails when no email client is available', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(emailChannel, (_) async {
          throw PlatformException(
            code: 'not_available',
            message: 'No email clients found!',
          );
        });

    await expectLater(
      IssueReportService.submitIssueReport(
        title: 'No client',
        description: 'No email client installed.',
      ),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'not_available',
        ),
      ),
    );
  });
}
