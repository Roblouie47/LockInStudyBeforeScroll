import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/issue_report_service.dart';
import 'package:lockin_study_before_scroll/features/home/presentation/home_modern_dashboard.dart';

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

  Finder findMascotImage() {
    return find.byWidgetPredicate((widget) {
      if (widget is! Image) {
        return false;
      }
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('home-protection-mascot-');
    });
  }

  Finder findMascotShadow() =>
      find.byKey(const ValueKey<String>('home-protection-mascot-shadow'));

  String mascotAssetName(WidgetTester tester) {
    final image = tester.widget<Image>(findMascotImage());
    final provider = image.image;
    expect(provider, isA<AssetImage>());
    return (provider as AssetImage).assetName;
  }

  int mascotFrameNumber(WidgetTester tester) {
    final match = RegExp(
      r'animation_(\d+)\.png$',
    ).firstMatch(mascotAssetName(tester));
    expect(match, isNotNull);
    return int.parse(match!.group(1)!);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
    IssueReportService.debugSetPreferNativeEmailLauncherForTesting(null);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
  });

  testWidgets('start protection activates on first tap', (tester) async {
    var startMonitoringCalls = 0;
    var monitoringRunning = false;
    var heartbeatMs = 0;
    var healthChecksAfterStart = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'checkPermissions':
              return {
                'usageStats': true,
                'overlay': true,
                'accessibility': true,
              };
            case 'getMonitoringHealth':
              if (monitoringRunning) {
                healthChecksAfterStart += 1;
                if (healthChecksAfterStart >= 2 && heartbeatMs == 0) {
                  heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                }
              }
              return {
                'is_running': monitoringRunning,
                'last_heartbeat_at_ms': heartbeatMs,
              };
            case 'startMonitoring':
              startMonitoringCalls += 1;
              monitoringRunning = true;
              healthChecksAfterStart = 0;
              return true;
            case 'stopMonitoring':
              monitoringRunning = false;
              heartbeatMs = 0;
              return true;
            case 'getMonitoringDiagnostics':
              return {
                'loop_count': 0,
                'avg_poll_delay_ms': 0.0,
                'lock_triggers': 0,
                'used_heap_mb': 0.0,
                'process_pss_mb': 0.0,
                'battery_percent': -1,
                'monitor_profile': 'unknown',
              };
            default:
              return null;
          }
        });

    final tabIndex = ValueNotifier<int>(0);
    addTearDown(tabIndex.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeDashboardScreen(
          activeTabIndexListenable: tabIndex,
          showUploadHint: false,
          onTapUploadCta: () {},
          onStartGuidedSetup: () async {},
        ),
      ),
    );

    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('Start protection'), findsOneWidget);

    await tester.tap(find.text('Start protection'));
    await tester.pump();
    expect(
      find.text('Starting...').evaluate().isNotEmpty ||
          find.text('Starting protection...').evaluate().isNotEmpty,
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 700));

    expect(startMonitoringCalls, 1);
    expect(find.text('Start protection'), findsNothing);
    expect(find.text('Protection on'), findsOneWidget);
  });

  testWidgets(
    'home mascot idles at frame 1, ping-pongs while active, and eases back to frame 1 when turned off',
    (tester) async {
      var startMonitoringCalls = 0;
      var stopMonitoringCalls = 0;
      var monitoringRunning = false;
      var heartbeatMs = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                return {
                  'is_running': monitoringRunning,
                  'last_heartbeat_at_ms': heartbeatMs,
                };
              case 'startMonitoring':
                startMonitoringCalls += 1;
                monitoringRunning = true;
                heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                return true;
              case 'stopMonitoring':
                stopMonitoringCalls += 1;
                monitoringRunning = false;
                heartbeatMs = 0;
                return true;
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      expect(findMascotShadow(), findsOneWidget);
      expect(mascotFrameNumber(tester), 1);

      await tester.tap(find.text('Start protection'));
      await tester.pump(const Duration(milliseconds: 260));

      expect(startMonitoringCalls, 1);

      for (var i = 0; i < 40 && mascotFrameNumber(tester) != 18; i++) {
        await tester.pump(const Duration(milliseconds: 90));
      }
      expect(mascotFrameNumber(tester), 18);

      for (var i = 0; i < 80 && mascotFrameNumber(tester) != 38; i++) {
        await tester.pump(const Duration(milliseconds: 90));
      }
      expect(mascotFrameNumber(tester), 38);

      await tester.pump(const Duration(milliseconds: 90));
      expect(mascotFrameNumber(tester), 37);

      for (var i = 0; i < 80 && mascotFrameNumber(tester) != 6; i++) {
        await tester.pump(const Duration(milliseconds: 90));
      }
      expect(mascotFrameNumber(tester), 6);

      await tester.pump(const Duration(milliseconds: 90));
      expect(mascotFrameNumber(tester), 7);

      await tester.tap(find.text('Protection on').first);
      await tester.pump(const Duration(milliseconds: 140));

      expect(stopMonitoringCalls, 1);

      var previousFrame = mascotFrameNumber(tester);
      for (var i = 0; i < 80 && previousFrame != 1; i++) {
        await tester.pump(const Duration(milliseconds: 90));
        final currentFrame = mascotFrameNumber(tester);
        expect(currentFrame, lessThanOrEqualTo(previousFrame));
        previousFrame = currentFrame;
      }

      expect(mascotFrameNumber(tester), 1);
    },
  );

  testWidgets(
    'report issue treats external email launch as successful handoff and shows the follow-up dialog on return',
    (tester) async {
      IssueReportService.debugSetPreferNativeEmailLauncherForTesting(true);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                return {'is_running': false, 'last_heartbeat_at_ms': 0};
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              case 'launchIssueReportEmail':
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.inactive,
                );
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.hidden,
                );
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.paused,
                );
                return true;
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, -1400),
        3000,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Support').first);
      await tester.tap(find.text('Support').first);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Report issue').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Issue title'),
        'Email handoff',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Describe the issue'),
        'Opened Gmail and sent the message.',
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Report issue').last);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.text('Could not send the issue report. Please try again.'),
        findsNothing,
      );
      expect(
        find.text(
          'Please wait for 24–48 hours for the developer to respond with your email. Thank you.',
        ),
        findsNothing,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Please wait for 24–48 hours for the developer to respond with your email. Thank you.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, 'Continue'), findsOneWidget);
      expect(
        find.text('Could not send the issue report. Please try again.'),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Continue'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Please wait for 24–48 hours for the developer to respond with your email. Thank you.',
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'start protection does not show active state when activation cannot be confirmed',
    (tester) async {
      var startMonitoringCalls = 0;
      var stopMonitoringCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                // Simulate slow native startup where health still reports not
                // running for several seconds.
                return {'is_running': false, 'last_heartbeat_at_ms': 0};
              case 'startMonitoring':
                startMonitoringCalls += 1;
                return true;
              case 'stopMonitoring':
                stopMonitoringCalls += 1;
                return true;
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      expect(find.text('Start protection'), findsOneWidget);

      await tester.tap(find.text('Start protection'));
      await tester.pump();
      expect(
        find.text('Starting...').evaluate().isNotEmpty ||
            find.text('Starting protection...').evaluate().isNotEmpty,
        isTrue,
      );
      await tester.pump(const Duration(seconds: 10));

      expect(startMonitoringCalls, greaterThanOrEqualTo(1));
      expect(stopMonitoringCalls, 0);
      expect(find.text('Protection on'), findsNothing);
      expect(find.text('Start protection'), findsNothing);

      // After the full confirmation window (including an internal retry),
      // startup returns to the off state without requiring extra user taps.
      await tester.pump(const Duration(seconds: 45));

      expect(startMonitoringCalls, 2);
      expect(stopMonitoringCalls, 0);
      expect(find.text('Start protection'), findsOneWidget);

      expect(find.text('Protection is now active.'), findsNothing);
    },
  );

  testWidgets(
    'first tap keeps startup in progress when heartbeat is delayed and does not force a retry tap',
    (tester) async {
      var startMonitoringCalls = 0;
      var stopMonitoringCalls = 0;
      var monitoringRunning = false;
      var heartbeatMs = 0;
      var healthChecksAfterStart = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                if (monitoringRunning) {
                  healthChecksAfterStart += 1;
                  if (healthChecksAfterStart >= 40 && heartbeatMs == 0) {
                    heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                  }
                }
                return {
                  'is_running': monitoringRunning,
                  'last_heartbeat_at_ms': heartbeatMs,
                };
              case 'startMonitoring':
                startMonitoringCalls += 1;
                monitoringRunning = true;
                healthChecksAfterStart = 0;
                return true;
              case 'stopMonitoring':
                stopMonitoringCalls += 1;
                monitoringRunning = false;
                heartbeatMs = 0;
                return true;
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      await tester.tap(find.text('Start protection'));
      await tester.pump();
      expect(
        find.text('Starting...').evaluate().isNotEmpty ||
            find.text('Starting protection...').evaluate().isNotEmpty,
        isTrue,
      );

      // Initial service start should succeed on first tap even if heartbeat
      // confirmation takes longer.
      await tester.pump(const Duration(seconds: 2));
      expect(startMonitoringCalls, 1);
      expect(stopMonitoringCalls, 0);
      expect(find.text('Start protection'), findsNothing);
      expect(
        find.text('Starting...').evaluate().isNotEmpty ||
            find.text('Starting protection...').evaluate().isNotEmpty,
        isTrue,
      );

      // Once delayed heartbeat arrives, the same first tap transitions to
      // active protection without another button press.
      await tester.pump(const Duration(seconds: 10));
      expect(startMonitoringCalls, 1);
      expect(stopMonitoringCalls, 0);
      expect(find.text('Protection on'), findsOneWidget);
    },
  );

  testWidgets(
    'tap while startup state is shown does not stop monitoring and still activates on first tap',
    (tester) async {
      var startMonitoringCalls = 0;
      var stopMonitoringCalls = 0;
      var heartbeatMs = 0;
      var healthChecksAfterStart = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                if (startMonitoringCalls > 0) {
                  healthChecksAfterStart += 1;
                  if (healthChecksAfterStart >= 3 && heartbeatMs == 0) {
                    heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                  }
                }
                return {
                  'is_running': true,
                  'last_heartbeat_at_ms': heartbeatMs,
                };
              case 'startMonitoring':
                startMonitoringCalls += 1;
                return true;
              case 'stopMonitoring':
                stopMonitoringCalls += 1;
                return true;
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      expect(find.text('Starting protection...'), findsOneWidget);

      await tester.tap(find.text('Starting protection...'));
      await tester.pump();

      expect(stopMonitoringCalls, 0);

      await tester.pump(const Duration(seconds: 2));

      expect(startMonitoringCalls, 1);
      expect(stopMonitoringCalls, 0);
      expect(find.text('Protection on'), findsOneWidget);
    },
  );

  testWidgets('first tap activates even when running status is delayed', (
    tester,
  ) async {
    var startMonitoringCalls = 0;
    var stopMonitoringCalls = 0;
    var monitoringRunning = false;
    var heartbeatMs = 0;
    var healthChecksAfterStart = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'checkPermissions':
              return {
                'usageStats': true,
                'overlay': true,
                'accessibility': true,
              };
            case 'getMonitoringHealth':
              if (startMonitoringCalls > 0) {
                healthChecksAfterStart += 1;
                if (!monitoringRunning && healthChecksAfterStart >= 52) {
                  monitoringRunning = true;
                }
                if (monitoringRunning && heartbeatMs == 0) {
                  heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                }
              }
              return {
                'is_running': monitoringRunning,
                'last_heartbeat_at_ms': heartbeatMs,
              };
            case 'startMonitoring':
              startMonitoringCalls += 1;
              healthChecksAfterStart = 0;
              return true;
            case 'stopMonitoring':
              stopMonitoringCalls += 1;
              monitoringRunning = false;
              heartbeatMs = 0;
              return true;
            case 'getMonitoringDiagnostics':
              return {
                'loop_count': 0,
                'avg_poll_delay_ms': 0.0,
                'lock_triggers': 0,
                'used_heap_mb': 0.0,
                'process_pss_mb': 0.0,
                'battery_percent': -1,
                'monitor_profile': 'unknown',
              };
            default:
              return null;
          }
        });

    final tabIndex = ValueNotifier<int>(0);
    addTearDown(tabIndex.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeDashboardScreen(
          activeTabIndexListenable: tabIndex,
          showUploadHint: false,
          onTapUploadCta: () {},
          onStartGuidedSetup: () async {},
        ),
      ),
    );

    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    await tester.tap(find.text('Start protection'));
    await tester.pump();
    expect(
      find.text('Starting...').evaluate().isNotEmpty ||
          find.text('Starting protection...').evaluate().isNotEmpty,
      isTrue,
    );

    await tester.pump(const Duration(seconds: 16));

    expect(startMonitoringCalls, 1);
    expect(stopMonitoringCalls, 0);
    expect(find.text('Protection on'), findsOneWidget);
  });

  testWidgets(
    'first tap stays valid across pause-resume during startup and does not rollback',
    (tester) async {
      var startMonitoringCalls = 0;
      var stopMonitoringCalls = 0;
      var monitoringRunning = false;
      var heartbeatMs = 0;
      var healthChecksAfterStart = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                if (monitoringRunning) {
                  healthChecksAfterStart += 1;
                  if (healthChecksAfterStart >= 6 && heartbeatMs == 0) {
                    heartbeatMs = DateTime.now().millisecondsSinceEpoch;
                  }
                }
                return {
                  'is_running': monitoringRunning,
                  'last_heartbeat_at_ms': heartbeatMs,
                };
              case 'startMonitoring':
                startMonitoringCalls += 1;
                monitoringRunning = true;
                healthChecksAfterStart = 0;
                return true;
              case 'stopMonitoring':
                stopMonitoringCalls += 1;
                monitoringRunning = false;
                heartbeatMs = 0;
                return true;
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      await tester.tap(find.text('Start protection'));
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 500));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pump(const Duration(seconds: 2));

      expect(startMonitoringCalls, 1);
      expect(stopMonitoringCalls, 0);
      expect(find.text('Protection on'), findsOneWidget);
    },
  );

  testWidgets('stop protection still works from active state', (tester) async {
    var stopMonitoringCalls = 0;
    var monitoringRunning = true;
    var heartbeatMs = DateTime.now().millisecondsSinceEpoch;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'checkPermissions':
              return {
                'usageStats': true,
                'overlay': true,
                'accessibility': true,
              };
            case 'getMonitoringHealth':
              if (monitoringRunning && heartbeatMs == 0) {
                heartbeatMs = DateTime.now().millisecondsSinceEpoch;
              }
              return {
                'is_running': monitoringRunning,
                'last_heartbeat_at_ms': heartbeatMs,
              };
            case 'startMonitoring':
              monitoringRunning = true;
              heartbeatMs = DateTime.now().millisecondsSinceEpoch;
              return true;
            case 'stopMonitoring':
              stopMonitoringCalls += 1;
              monitoringRunning = false;
              heartbeatMs = 0;
              return true;
            case 'getMonitoringDiagnostics':
              return {
                'loop_count': 0,
                'avg_poll_delay_ms': 0.0,
                'lock_triggers': 0,
                'used_heap_mb': 0.0,
                'process_pss_mb': 0.0,
                'battery_percent': -1,
                'monitor_profile': 'unknown',
              };
            default:
              return null;
          }
        });

    final tabIndex = ValueNotifier<int>(0);
    addTearDown(tabIndex.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeDashboardScreen(
          activeTabIndexListenable: tabIndex,
          showUploadHint: false,
          onTapUploadCta: () {},
          onStartGuidedSetup: () async {},
        ),
      ),
    );

    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('Protection on'), findsOneWidget);

    await tester.tap(find.text('Protection on'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(stopMonitoringCalls, 1);
    expect(find.text('Start protection'), findsOneWidget);
  });

  testWidgets(
    'Home dashboard and support sheets stay overflow-free on compact sizes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'checkPermissions':
                return {
                  'usageStats': true,
                  'overlay': true,
                  'accessibility': true,
                };
              case 'getMonitoringHealth':
                return {'is_running': false, 'last_heartbeat_at_ms': 0};
              case 'getMonitoringDiagnostics':
                return {
                  'loop_count': 0,
                  'avg_poll_delay_ms': 0.0,
                  'lock_triggers': 0,
                  'used_heap_mb': 0.0,
                  'process_pss_mb': 0.0,
                  'battery_percent': -1,
                  'monitor_profile': 'unknown',
                };
              case 'startMonitoring':
              case 'stopMonitoring':
                return true;
              default:
                return null;
            }
          });

      final tabIndex = ValueNotifier<int>(0);
      addTearDown(tabIndex.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeDashboardScreen(
            activeTabIndexListenable: tabIndex,
            showUploadHint: false,
            onTapUploadCta: () {},
            onStartGuidedSetup: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      await expectNoOverflow(tester);

      final supportCard = find.text('Support').first;
      await tester.ensureVisible(supportCard);
      await tester.pumpAndSettle();
      await tester.tap(supportCard);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final reportIssueButton = find.widgetWithText(
        FilledButton,
        'Report issue',
      );
      await tester.ensureVisible(reportIssueButton);
      await tester.tap(reportIssueButton);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );
}
