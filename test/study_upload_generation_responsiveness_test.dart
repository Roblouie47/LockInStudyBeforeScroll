import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_mode_service.dart';
import 'package:lockin_study_before_scroll/core/services/referral_coupon_service.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

const _generationOverlayKey = ValueKey<String>(
  'create-quiz-generating-overlay',
);

Future<void> _pumpUntilGenerationOverlayClears(WidgetTester tester) async {
  var overlayAppeared = false;
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (find.byKey(_generationOverlayKey).evaluate().isNotEmpty) {
      overlayAppeared = true;
      break;
    }
  }

  if (!overlayAppeared) {
    await tester.pumpAndSettle();
    return;
  }

  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (find.byKey(_generationOverlayKey).evaluate().isEmpty) {
      return;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    QuizActionAdService.debugResetForTesting();
    ReferralCouponService.instance.debugResetForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    QuizActionAdService.debugResetForTesting();
    ReferralCouponService.instance.debugResetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('generated quiz appears in Upload immediately after generation', (
    tester,
  ) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    final studyFiles = <Map<String, Object?>>[];
    final requestedActions = <QuizAdAction>[];

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              await Future<void>.delayed(const Duration(milliseconds: 180));
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async {
            requestedActions.add(action);
            return true;
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Instant Upload Quiz',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''');
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);
    final generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNotNull);
    await tester.tap(generateFinder);
    await tester.pump();
    await _pumpUntilGenerationOverlayClears(tester);
    await tester.pump(const Duration(milliseconds: 200));

    final successTitleFinder = find.text('Quiz created successfully.');
    if (successTitleFinder.evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
    }

    // Upload should reflect the generated quiz source immediately after generation.
    final generatedFileFinder = find.text('Instant Upload Quiz.txt');
    var appeared = generatedFileFinder.evaluate().isNotEmpty;
    for (var i = 0; i < 8 && !appeared; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      appeared = generatedFileFinder.evaluate().isNotEmpty;
    }
    expect(appeared, isTrue);
    expect(find.text('Instant Upload Quiz.txt'), findsOneWidget);
    expect(find.text('Start Quiz'), findsNothing);
    expect(
      requestedActions,
      containsAllInOrder(<QuizAdAction>[
        QuizAdAction.createQuiz,
        QuizAdAction.generateQuiz,
      ]),
    );
  });

  testWidgets('coupon consumes at Step1 before ad fallback', (tester) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    var adAttemptCount = 0;
    final studyFiles = <Map<String, Object?>>[];
    final consumedPurposes = <CouponConsumePurpose>[];

    QuizActionAdService.debugSetSkipSdkInitialization(true);
    QuizActionAdService.debugSetAndroidPlatformOverride(true);
    QuizActionAdService.debugSetOnlineOverride(() async => true);
    QuizActionAdService.debugSetEntitlementAccessOverride(
      ({required bool forceRefresh}) async => false,
    );
    QuizActionAdService.debugSetRewardedAttemptOverride(({
      required QuizAdAction action,
      required int attemptIndex,
      required int requiredCompletions,
    }) async {
      adAttemptCount += 1;
      return const QuizAdGateResult(
        granted: true,
        usedFallback: false,
        message: 'Test gate granted.',
        completedAds: 1,
        requiredAds: 1,
      );
    });

    ReferralCouponService.instance.debugSetConsumeOverride(({
      required CouponConsumePurpose purpose,
      String? quizDraftId,
    }) async {
      consumedPurposes.add(purpose);
      if (purpose == CouponConsumePurpose.createQuizStep1) {
        return const CouponConsumeResult(
          consumed: true,
          remainingBalance: 1,
          transactionId: 'step1-consumed',
        );
      }
      return CouponConsumeResult.notConsumed(remainingBalance: 1);
    });

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    expect(consumedPurposes, contains(CouponConsumePurpose.createQuizStep1));
    expect(adAttemptCount, 0);

    // Drain the ad-prime timeout timer started during environment refresh.
    await tester.pump(const Duration(seconds: 13));
  });

  testWidgets('coupon consumes at Step4 before ad fallback', (tester) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    final studyFiles = <Map<String, Object?>>[];
    final consumedPurposes = <CouponConsumePurpose>[];
    final requestedAdActions = <QuizAdAction>[];

    ReferralCouponService.instance.debugSetConsumeOverride(({
      required CouponConsumePurpose purpose,
      String? quizDraftId,
    }) async {
      consumedPurposes.add(purpose);
      if (purpose == CouponConsumePurpose.generateQuizStep4) {
        return const CouponConsumeResult(
          consumed: true,
          remainingBalance: 0,
          transactionId: 'step4-consumed',
        );
      }
      return CouponConsumeResult.notConsumed(remainingBalance: 1);
    });

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async {
              requestedAdActions.add(action);
              return true;
            },
            forceCouponCheckBeforeQuizActionOverride: true,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createFinder = find.widgetWithText(
      FilledButton,
      'Watch Ad to Create Quiz',
    );
    expect(createFinder, findsOneWidget);
    await tester.tap(createFinder);
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump();

    Finder resolveTitleFieldFinder() {
      final textFieldFinder = find.widgetWithText(
        TextField,
        'Study file title',
      );
      if (textFieldFinder.evaluate().isNotEmpty) {
        return textFieldFinder;
      }
      return find.widgetWithText(TextFormField, 'Study file title');
    }

    var titleFieldFinder = resolveTitleFieldFinder();
    var titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
    for (var i = 0; i < 150 && !titleFieldVisible; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      titleFieldFinder = resolveTitleFieldFinder();
      titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
    }
    expect(consumedPurposes, contains(CouponConsumePurpose.createQuizStep1));
    expect(requestedAdActions, contains(QuizAdAction.createQuiz));
    expect(titleFieldVisible, isTrue);
    await tester.enterText(titleFieldFinder, 'Step4 Coupon Quiz');
    await tester.pumpAndSettle();

    Future<void> tapEnabledNextStep() async {
      final nextButtons = tester
          .widgetList<FilledButton>(find.widgetWithText(FilledButton, 'Next'))
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(nextButtons, isNotEmpty);
      nextButtons.first.onPressed!.call();
      await tester.pumpAndSettle();
    }

    await tapEnabledNextStep();
    await tapEnabledNextStep();

    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '''
Sender encodes messages.
Receivers decode messages.
Feedback helps improve clarity.
''');
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);
    await tester.tap(generateFinder);
    await tester.pump();
    await _pumpUntilGenerationOverlayClears(tester);
    await tester.pump(const Duration(milliseconds: 200));

    final successTitleFinder = find.text('Quiz created successfully.');
    if (successTitleFinder.evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
    }

    expect(
      consumedPurposes,
      containsAllInOrder(<CouponConsumePurpose>[
        CouponConsumePurpose.createQuizStep1,
        CouponConsumePurpose.generateQuizStep4,
      ]),
    );
    expect(requestedAdActions, contains(QuizAdAction.createQuiz));
    expect(
      requestedAdActions.where((action) => action == QuizAdAction.generateQuiz),
      isEmpty,
    );

    // Drain any ad-prime timeout timers started by environment refresh.
    await tester.pump(const Duration(seconds: 13));
  });

  testWidgets(
    'back before completion requests one refund for consumed Step1 session',
    (tester) async {
      final refundCalls = <Map<String, Object?>>[];
      final completionCalls = <Map<String, Object?>>[];

      ReferralCouponService.instance.debugSetConsumeOverride(({
        required CouponConsumePurpose purpose,
        String? quizDraftId,
      }) async {
        if (purpose == CouponConsumePurpose.createQuizStep1) {
          return const CouponConsumeResult(
            consumed: true,
            remainingBalance: 1,
            transactionId: 'step1-consumed-refund-test',
          );
        }
        return const CouponConsumeResult(consumed: false, remainingBalance: 1);
      });

      ReferralCouponService.instance.debugSetRefundOverride(({
        required CouponConsumePurpose purpose,
        required String creationSessionId,
        required String reason,
        required String requestId,
      }) async {
        refundCalls.add({
          'purpose': purpose,
          'creationSessionId': creationSessionId,
          'reason': reason,
          'requestId': requestId,
        });
        return CouponCreationRefundResult(
          refunded: true,
          status: 'refunded',
          balance: 2,
          requestId: requestId,
          transactionId: 'refund-step1-test',
        );
      });

      ReferralCouponService.instance.debugSetCompletionOverride(({
        required CouponConsumePurpose purpose,
        required String creationSessionId,
        required String reason,
        required String requestId,
      }) async {
        completionCalls.add({
          'purpose': purpose,
          'creationSessionId': creationSessionId,
          'reason': reason,
          'requestId': requestId,
        });
        return CouponCreationCompletionResult(
          completed: false,
          status: 'not_eligible',
          requestId: requestId,
        );
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
              case 'getNotes':
              case 'getStudyStatsRange':
              case 'getLockedApps':
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudyUploadScreen(
              internetCheckOverride: () async =>
                  const QuizInternetConnectionStatus(
                    isOnline: true,
                    checkFailed: false,
                  ),
              forceCouponCheckBeforeQuizActionOverride: true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final createButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(createButtons, isNotEmpty);
      createButtons.first.onPressed!.call();
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pump();

      Finder resolveTitleFieldFinder() {
        final textFieldFinder = find.widgetWithText(
          TextField,
          'Study file title',
        );
        if (textFieldFinder.evaluate().isNotEmpty) {
          return textFieldFinder;
        }
        return find.widgetWithText(TextFormField, 'Study file title');
      }

      var titleFieldFinder = resolveTitleFieldFinder();
      var titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
      for (var i = 0; i < 120 && !titleFieldVisible; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        titleFieldFinder = resolveTitleFieldFinder();
        titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
      }
      expect(titleFieldVisible, isTrue);

      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();

      expect(resolveTitleFieldFinder(), findsNothing);
      expect(refundCalls, hasLength(1));
      expect(
        refundCalls.single['purpose'],
        CouponConsumePurpose.createQuizStep1,
      );
      expect(refundCalls.single['reason'], 'quiz_creation_abandoned');
      final creationSessionId =
          refundCalls.single['creationSessionId'] as String? ?? '';
      expect(creationSessionId.isNotEmpty, isTrue);
      expect(completionCalls, isEmpty);
    },
  );

  testWidgets(
    'successful generation completes consumed session and does not request refund',
    (tester) async {
      var nextStudyFileId = 1;
      var nextNoteId = 100;
      final studyFiles = <Map<String, Object?>>[];
      final consumedPurposes = <CouponConsumePurpose>[];
      final completionCalls = <Map<String, Object?>>[];
      final refundCalls = <Map<String, Object?>>[];

      ReferralCouponService.instance.debugSetConsumeOverride(({
        required CouponConsumePurpose purpose,
        String? quizDraftId,
      }) async {
        consumedPurposes.add(purpose);
        return CouponConsumeResult(
          consumed: true,
          remainingBalance: purpose == CouponConsumePurpose.createQuizStep1
              ? 1
              : 0,
          transactionId: '${purpose.apiValue}-consumed-success-test',
        );
      });

      ReferralCouponService.instance.debugSetCompletionOverride(({
        required CouponConsumePurpose purpose,
        required String creationSessionId,
        required String reason,
        required String requestId,
      }) async {
        completionCalls.add({
          'purpose': purpose,
          'creationSessionId': creationSessionId,
          'reason': reason,
          'requestId': requestId,
        });
        return CouponCreationCompletionResult(
          completed: true,
          status: 'completed',
          requestId: requestId,
        );
      });

      ReferralCouponService.instance.debugSetRefundOverride(({
        required CouponConsumePurpose purpose,
        required String creationSessionId,
        required String reason,
        required String requestId,
      }) async {
        refundCalls.add({
          'purpose': purpose,
          'creationSessionId': creationSessionId,
          'reason': reason,
          'requestId': requestId,
        });
        return CouponCreationRefundResult(
          refunded: false,
          status: 'already_completed',
          balance: 0,
          requestId: requestId,
        );
      });

      Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
        return {
          'id': (raw['id'] as num?)?.toInt(),
          'file_name': '${raw['file_name'] ?? ''}',
          'file_type': '${raw['file_type'] ?? 'text'}',
          'extracted_text': '${raw['extracted_text'] ?? ''}',
          'extracted_images': raw['extracted_images'] ?? const <Object?>[],
          'created_at':
              '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
        };
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'insertStudyFile':
                final args = Map<Object?, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final rawStudyFile = Map<Object?, Object?>.from(
                  args['studyFile'] as Map<Object?, Object?>,
                );
                final normalized = normalizeStudyFile(rawStudyFile);
                final fileName = (normalized['file_name'] as String)
                    .trim()
                    .toLowerCase();
                final existingIndex = studyFiles.indexWhere(
                  (entry) =>
                      (entry['file_name'] as String).trim().toLowerCase() ==
                      fileName,
                );
                if (existingIndex >= 0) {
                  final existingId =
                      (studyFiles[existingIndex]['id'] as int?) ?? 0;
                  studyFiles[existingIndex] = {
                    ...studyFiles[existingIndex],
                    ...normalized,
                    'id': existingId,
                  };
                  return existingId;
                }
                final assignedId = nextStudyFileId++;
                studyFiles.add({...normalized, 'id': assignedId});
                return assignedId;
              case 'insertNote':
                return nextNoteId++;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                return null;
              case 'getStudyStatsRange':
                return <Map<String, Object?>>[];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudyUploadScreen(
              internetCheckOverride: () async =>
                  const QuizInternetConnectionStatus(
                    isOnline: true,
                    checkFailed: false,
                  ),
              quizActionAccessOverride: (action) async => true,
              forceCouponCheckBeforeQuizActionOverride: true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final createButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(createButtons, isNotEmpty);
      createButtons.first.onPressed!.call();
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pump();

      Finder resolveTitleFieldFinder() {
        final textFieldFinder = find.widgetWithText(
          TextField,
          'Study file title',
        );
        if (textFieldFinder.evaluate().isNotEmpty) {
          return textFieldFinder;
        }
        return find.widgetWithText(TextFormField, 'Study file title');
      }

      var titleFieldFinder = resolveTitleFieldFinder();
      var titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
      for (var i = 0; i < 120 && !titleFieldVisible; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        titleFieldFinder = resolveTitleFieldFinder();
        titleFieldVisible = titleFieldFinder.evaluate().isNotEmpty;
      }
      expect(titleFieldVisible, isTrue);

      await tester.enterText(titleFieldFinder, 'Completion Session Quiz');
      await tester.pumpAndSettle();

      Future<void> tapEnabledNextStep() async {
        final nextButtons = tester
            .widgetList<FilledButton>(find.widgetWithText(FilledButton, 'Next'))
            .where((button) => button.onPressed != null)
            .toList(growable: false);
        expect(nextButtons, isNotEmpty);
        nextButtons.first.onPressed!.call();
        await tester.pumpAndSettle();
      }

      await tapEnabledNextStep();
      await tapEnabledNextStep();

      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tapEnabledNextStep();

      await tester.enterText(find.byType(TextField).last, '''
Sender encodes messages.
Receivers decode messages.
Feedback improves clarity.
''');
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      await tester.tap(generateFinder);
      await tester.pump();
      await _pumpUntilGenerationOverlayClears(tester);
      await tester.pump(const Duration(milliseconds: 200));

      for (var i = 0; i < 80 && completionCalls.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final successTitleFinder = find.text('Quiz created successfully.');
      if (successTitleFinder.evaluate().isNotEmpty) {
        await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
        await tester.pumpAndSettle();
      }

      final prefs = await SharedPreferences.getInstance();
      final persistedCreationSession = prefs.getString(
        'upload_active_creation_coupon_session_v1',
      );
      final generatedFileVisible = find
          .text('Completion Session Quiz.txt')
          .evaluate()
          .isNotEmpty;
      final overlayVisible = find
          .byKey(_generationOverlayKey)
          .evaluate()
          .isNotEmpty;
      final successVisible = find
          .text('Quiz created successfully.')
          .evaluate()
          .isNotEmpty;
      final generateButtonVisible = find
          .widgetWithText(FilledButton, 'Watch ad to generate')
          .evaluate()
          .isNotEmpty;
      final setupChangedWarningVisible = find
          .text(
            'Quiz setup changed while the ad was open. Add a valid title and usable source text, then try again.',
          )
          .evaluate()
          .isNotEmpty;
      final typeChangedWarningVisible = find
          .text(
            'Quiz type selection changed while the ad was open. Select at least one quiz type and try again.',
          )
          .evaluate()
          .isNotEmpty;

      // Temporary diagnostic to inspect coupon session outcomes in CI logs.
      // ignore: avoid_print
      print(
        'completion_test_state consumed=$consumedPurposes completion=$completionCalls refund=$refundCalls persisted=$persistedCreationSession generatedFileVisible=$generatedFileVisible overlayVisible=$overlayVisible successVisible=$successVisible generateButtonVisible=$generateButtonVisible setupChangedWarningVisible=$setupChangedWarningVisible typeChangedWarningVisible=$typeChangedWarningVisible',
      );

      expect(
        consumedPurposes,
        containsAllInOrder(<CouponConsumePurpose>[
          CouponConsumePurpose.createQuizStep1,
          CouponConsumePurpose.generateQuizStep4,
        ]),
      );
      expect(completionCalls, hasLength(2));
      expect(
        completionCalls.map((entry) => entry['purpose']).toSet(),
        equals(<CouponConsumePurpose>{
          CouponConsumePurpose.createQuizStep1,
          CouponConsumePurpose.generateQuizStep4,
        }),
      );
      expect(refundCalls, isEmpty);
    },
  );

  testWidgets(
    'Step 4 revalidates latest source text after rewarded access completes',
    (tester) async {
      var nextStudyFileId = 1;
      var nextNoteId = 100;
      final studyFiles = <Map<String, Object?>>[];
      final insertedNoteContents = <String>[];
      final requestedActions = <QuizAdAction>[];

      Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
        return {
          'id': (raw['id'] as num?)?.toInt(),
          'file_name': '${raw['file_name'] ?? ''}',
          'file_type': '${raw['file_type'] ?? 'text'}',
          'extracted_text': '${raw['extracted_text'] ?? ''}',
          'extracted_images': raw['extracted_images'] ?? const <Object?>[],
          'created_at':
              '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
        };
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'insertStudyFile':
                final args = Map<Object?, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final rawStudyFile = Map<Object?, Object?>.from(
                  args['studyFile'] as Map<Object?, Object?>,
                );
                final normalized = normalizeStudyFile(rawStudyFile);
                final fileName = (normalized['file_name'] as String)
                    .trim()
                    .toLowerCase();
                final existingIndex = studyFiles.indexWhere(
                  (entry) =>
                      (entry['file_name'] as String).trim().toLowerCase() ==
                      fileName,
                );
                if (existingIndex >= 0) {
                  final existingId =
                      (studyFiles[existingIndex]['id'] as int?) ?? 0;
                  studyFiles[existingIndex] = {
                    ...studyFiles[existingIndex],
                    ...normalized,
                    'id': existingId,
                  };
                  return existingId;
                }
                final assignedId = nextStudyFileId++;
                studyFiles.add({...normalized, 'id': assignedId});
                return assignedId;
              case 'insertNote':
                final args = Map<Object?, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final note = Map<Object?, Object?>.from(
                  args['note'] as Map<Object?, Object?>,
                );
                insertedNoteContents.add('${note['content'] ?? ''}');
                return nextNoteId++;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                return null;
              case 'getStudyStatsRange':
                return <Map<String, Object?>>[];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async {
              requestedActions.add(action);
              if (action == QuizAdAction.generateQuiz) {
                await Future<void>.delayed(const Duration(milliseconds: 180));
              }
              return true;
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      final createButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(createButtons, isNotEmpty);
      createButtons.first.onPressed!.call();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Live Step 4 Text',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).last,
        'OLD SOURCE: sender only.',
      );
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      final enabledGenerateButtons = tester
          .widgetList<FilledButton>(generateFinder)
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(enabledGenerateButtons, isNotEmpty);
      enabledGenerateButtons.first.onPressed!.call();
      await tester.pump(const Duration(milliseconds: 40));

      // Invalidate Step 4 data while access is still pending to verify
      // post-ad revalidation uses the latest source state.
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pumpAndSettle();

      expect(requestedActions, contains(QuizAdAction.generateQuiz));
      expect(insertedNoteContents, isEmpty);
      expect(
        find.textContaining('Quiz setup changed while the ad was open'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'generated quiz stays visible immediately even when study-file refresh is briefly stale',
    (tester) async {
      var nextStudyFileId = 1;
      var nextNoteId = 100;
      var staleStudyFileReadsRemaining = 0;
      final studyFiles = <Map<String, Object?>>[];

      Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
        return {
          'id': (raw['id'] as num?)?.toInt(),
          'file_name': '${raw['file_name'] ?? ''}',
          'file_type': '${raw['file_type'] ?? 'text'}',
          'extracted_text': '${raw['extracted_text'] ?? ''}',
          'extracted_images': raw['extracted_images'] ?? const <Object?>[],
          'created_at':
              '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
        };
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                if (staleStudyFileReadsRemaining > 0) {
                  staleStudyFileReadsRemaining -= 1;
                  return <Map<String, Object?>>[];
                }
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'insertStudyFile':
                final args = Map<Object?, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final rawStudyFile = Map<Object?, Object?>.from(
                  args['studyFile'] as Map<Object?, Object?>,
                );
                final normalized = normalizeStudyFile(rawStudyFile);
                final fileName = (normalized['file_name'] as String)
                    .trim()
                    .toLowerCase();
                final existingIndex = studyFiles.indexWhere(
                  (entry) =>
                      (entry['file_name'] as String).trim().toLowerCase() ==
                      fileName,
                );
                if (existingIndex >= 0) {
                  final existingId =
                      (studyFiles[existingIndex]['id'] as int?) ?? 0;
                  studyFiles[existingIndex] = {
                    ...studyFiles[existingIndex],
                    ...normalized,
                    'id': existingId,
                  };
                  staleStudyFileReadsRemaining = 2;
                  return existingId;
                }
                final assignedId = nextStudyFileId++;
                studyFiles.add({...normalized, 'id': assignedId});
                staleStudyFileReadsRemaining = 2;
                return assignedId;
              case 'insertNote':
                return nextNoteId++;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                return null;
              case 'getStudyStatsRange':
                return <Map<String, Object?>>[];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
          ),
        ),
      );

      await tester.pumpAndSettle();

      final createButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(createButtons, isNotEmpty);
      createButtons.first.onPressed!.call();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Lag Proof Upload Quiz',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''');
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      await tester.tap(generateFinder);
      await tester.pump();
      await _pumpUntilGenerationOverlayClears(tester);
      await tester.pump(const Duration(milliseconds: 200));

      final successTitleFinder = find.text('Quiz created successfully.');
      if (successTitleFinder.evaluate().isNotEmpty) {
        await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
        await tester.pumpAndSettle();
      }

      expect(find.text('Lag Proof Upload Quiz.txt'), findsOneWidget);
    },
  );

  testWidgets('step 4 directly enables generate CTA when source text is ready', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async => true,
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Direct Generate Quiz',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Identification'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);
    var generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNull);

    await tester.enterText(
      find.byType(TextField).last,
      'Sender - source of the message\nReceiver - person who gets the message',
    );
    await tester.pumpAndSettle();

    generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNotNull);

    await tester.enterText(
      find.byType(TextField).last,
      'Sender - source\nReceiver - destination\nFeedback - response',
    );
    await tester.pumpAndSettle();

    generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNotNull);
  });

  testWidgets('step 4 blocks repeated generate taps while generating', (
    tester,
  ) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    var generateAccessRequests = 0;
    final studyFiles = <Map<String, Object?>>[];

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              await Future<void>.delayed(const Duration(milliseconds: 220));
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async {
            if (action == QuizAdAction.generateQuiz) {
              generateAccessRequests += 1;
              await Future<void>.delayed(const Duration(milliseconds: 120));
            }
            return true;
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Loader Guard Quiz',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '''
Communication requires sender and receiver.
Feedback confirms understanding.
Noise can reduce clarity.
''');
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);

    final generateActionFinder = find.widgetWithIcon(
      FilledButton,
      Icons.auto_awesome_rounded,
    );
    expect(generateActionFinder, findsOneWidget);

    await tester.tap(generateActionFinder);
    await tester.pump(const Duration(milliseconds: 20));

    final stillEnabledGenerateButtons = tester
        .widgetList<FilledButton>(generateActionFinder)
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(stillEnabledGenerateButtons, isEmpty);

    await tester.tap(generateActionFinder, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 180));

    expect(generateAccessRequests, 1);

    await _pumpUntilGenerationOverlayClears(tester);
    await tester.pump(const Duration(milliseconds: 200));

    final successTitleFinder = find.text('Quiz created successfully.');
    if (successTitleFinder.evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
    }

    expect(find.byKey(_generationOverlayKey), findsNothing);
  });

  testWidgets(
    'Source file quiz sets search filters in real time and keeps actions visible',
    (tester) async {
      final studyFiles = <Map<String, Object?>>[
        {
          'id': 3,
          'file_name': 'Biology_Chapter_1.pdf',
          'file_type': 'pdf',
          'extracted_text': 'Cells are the basic unit of life.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 20).toIso8601String(),
        },
        {
          'id': 2,
          'file_name': 'Communication_Basics.txt',
          'file_type': 'txt',
          'extracted_text': 'Sender and receiver are key communication roles.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 19).toIso8601String(),
        },
        {
          'id': 1,
          'file_name': 'Chemistry Notes.docx',
          'file_type': 'docx',
          'extracted_text': 'Atoms and molecules define matter.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 18).toIso8601String(),
        },
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'getNotes':
              case 'getStudyStatsRange':
              case 'getLockedApps':
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final searchField = find.byKey(
        const ValueKey<String>('source-file-search-input'),
      );
      expect(searchField, findsOneWidget);

      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.textContaining('Showing 3 quiz sets'), findsOneWidget);

      await tester.enterText(searchField, 'biology');
      await tester.pumpAndSettle();

      expect(find.text('Showing 1 of 3 quiz sets'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsNothing);

      await tester.enterText(searchField, 'communication basics');
      await tester.pumpAndSettle();

      expect(find.text('Showing 1 of 3 quiz sets'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      expect(find.text('Showing 3 quiz sets'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsOneWidget);

      expect(find.widgetWithText(OutlinedButton, 'Manage'), findsWidgets);
      expect(find.byTooltip('Remove source quiz set'), findsWidgets);
    },
  );
}
