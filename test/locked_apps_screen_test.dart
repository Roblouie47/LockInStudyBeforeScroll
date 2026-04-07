import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';
import 'package:lockin_study_before_scroll/features/locked_apps/presentation/locked_apps_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    final exception = tester.takeException();
    if (exception == null) {
      return;
    }
    expect(
      exception.toString(),
      isNot(contains('overflowed')),
      reason: exception.toString(),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await SyncQueueService.instance.clearQueueForTesting();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('Locked Apps screen removes the header reload button', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
              ];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'syncLockedApps':
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Locked apps manager'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byTooltip('Refresh installed apps'), findsNothing);
  });

  testWidgets('Locked Apps supports pull-to-refresh and reloads app data', (
    tester,
  ) async {
    var launchableAppsCalls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              launchableAppsCalls += 1;
              if (launchableAppsCalls > 1) {
                await Future<void>.delayed(const Duration(milliseconds: 120));
              }
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
              ];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'syncLockedApps':
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    expect(launchableAppsCalls, 1);
    expect(find.text('Alpha'), findsOneWidget);

    final listFinder = find.byType(ListView).first;
    await tester.fling(listFinder, const Offset(0, 450), 1200);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(launchableAppsCalls, greaterThanOrEqualTo(2));
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('Locked and Available filters are clickable and accurate', (
    tester,
  ) async {
    final lockedRows = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'package_name': 'com.example.alpha',
        'app_name': 'Alpha',
        'is_locked': 1,
        'temporary_unlock_until': null,
      },
    ];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
                <String, Object?>{
                  'package_name': 'com.example.beta',
                  'app_name': 'Beta',
                },
                <String, Object?>{
                  'package_name': 'com.example.gamma',
                  'app_name': 'Gamma',
                },
              ];
            case 'getLockedApps':
              return List<Map<String, Object?>>.from(lockedRows);
            case 'syncLockedApps':
              return null;
            case 'upsertLockedApp':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final lockedApp = Map<Object?, Object?>.from(
                args['lockedApp'] as Map<Object?, Object?>,
              );
              final packageName = '${lockedApp['package_name'] ?? ''}';
              final appName = '${lockedApp['app_name'] ?? packageName}';
              final isLocked =
                  ((lockedApp['is_locked'] as num?)?.toInt() ?? 0) == 1;

              lockedRows.removeWhere(
                (row) => '${row['package_name'] ?? ''}' == packageName,
              );
              if (isLocked) {
                lockedRows.add(<String, Object?>{
                  'id': lockedRows.length + 1,
                  'package_name': packageName,
                  'app_name': appName,
                  'is_locked': 1,
                  'temporary_unlock_until': null,
                });
              }
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    final allFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-all'),
    );
    final lockedFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-locked'),
    );
    final availableFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-available'),
    );

    expect(allFilter, findsOneWidget);
    expect(lockedFilter, findsOneWidget);
    expect(availableFilter, findsOneWidget);
    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Locked (1)'), findsOneWidget);
    expect(find.text('Available (2)'), findsOneWidget);

    ChoiceChip chipFromFilter(Finder filterFinder) {
      final chipFinder = find.descendant(
        of: filterFinder,
        matching: find.byType(ChoiceChip),
      );
      return tester.widget<ChoiceChip>(chipFinder);
    }

    expect(chipFromFilter(allFilter).selected, isTrue);
    expect(chipFromFilter(lockedFilter).selected, isFalse);
    expect(chipFromFilter(availableFilter).selected, isFalse);

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(lockedFilter);
    await tester.pump();

    expect(chipFromFilter(lockedFilter).selected, isTrue);
    expect(chipFromFilter(availableFilter).selected, isFalse);

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Gamma'), findsNothing);

    await tester.tap(availableFilter);
    await tester.pump();

    expect(chipFromFilter(availableFilter).selected, isTrue);
    expect(chipFromFilter(lockedFilter).selected, isFalse);

    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);

    await SyncQueueService.instance.clearQueueForTesting();
  });

  testWidgets('locking still works while Available filter is active', (
    tester,
  ) async {
    final lockedRows = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'package_name': 'com.example.alpha',
        'app_name': 'Alpha',
        'is_locked': 1,
        'temporary_unlock_until': null,
      },
    ];
    var upsertCalls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
                <String, Object?>{
                  'package_name': 'com.example.beta',
                  'app_name': 'Beta',
                },
              ];
            case 'getLockedApps':
              return List<Map<String, Object?>>.from(lockedRows);
            case 'syncLockedApps':
              return null;
            case 'upsertLockedApp':
              upsertCalls += 1;
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final lockedApp = Map<Object?, Object?>.from(
                args['lockedApp'] as Map<Object?, Object?>,
              );
              final packageName = '${lockedApp['package_name'] ?? ''}';
              final appName = '${lockedApp['app_name'] ?? packageName}';
              final isLocked =
                  ((lockedApp['is_locked'] as num?)?.toInt() ?? 0) == 1;

              lockedRows.removeWhere(
                (row) => '${row['package_name'] ?? ''}' == packageName,
              );
              if (isLocked) {
                lockedRows.add(<String, Object?>{
                  'id': lockedRows.length + 1,
                  'package_name': packageName,
                  'app_name': appName,
                  'is_locked': 1,
                  'temporary_unlock_until': null,
                });
              }
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    final availableFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-available'),
    );
    await tester.tap(availableFilter);
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);

    final betaSwitch = find.byType(Switch);
    expect(betaSwitch, findsOneWidget);

    await tester.tap(betaSwitch);
    await tester.pumpAndSettle();

    expect(upsertCalls, 1);
    expect(find.text('Beta'), findsNothing);

    final lockedFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-locked'),
    );
    await tester.tap(lockedFilter);
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await SyncQueueService.instance.clearQueueForTesting();
  });

  testWidgets(
    'Locked Apps stays overflow-free on compact screens and in the rule editor',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'file_name':
                        'Very long communication lecture reviewer set for locked app practice.txt',
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                  <String, Object?>{
                    'id': 2,
                    'file_name':
                        'Extended biology process and classification reviewer source set.txt',
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                ];
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.extremely.long.package',
                    'app_name':
                        'A Very Long Example App Name For Compact Locked Screens',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'package_name': 'com.example.extremely.long.package',
                    'app_name':
                        'A Very Long Example App Name For Compact Locked Screens',
                    'is_locked': 1,
                    'temporary_unlock_until': null,
                  },
                ];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final editButton = find.widgetWithText(OutlinedButton, 'Edit');
      await tester.ensureVisible(editButton);
      await tester.pumpAndSettle();
      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final saveButton = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'Locked Apps search stays usable and overflow-free when keyboard opens',
    (tester) async {
      tester.view.physicalSize = const Size(430, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[];
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                  },
                  <String, Object?>{
                    'package_name': 'com.example.beta',
                    'app_name': 'Beta',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final searchField = find.byType(TextField).first;
      expect(searchField, findsOneWidget);

      await tester.tap(searchField);
      await tester.pump();

      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      await expectNoOverflow(tester);

      await tester.enterText(searchField, 'beta');
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.ensureVisible(searchField);
      await tester.pump();

      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);
    },
  );
}
