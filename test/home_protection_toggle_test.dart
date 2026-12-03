import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/issue_report_service.dart';
import 'package:lockin_study_before_scroll/core/services/referral_coupon_service.dart';
import 'package:lockin_study_before_scroll/core/theme/app_theme.dart';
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
    return find.byKey(const ValueKey<String>('home-protection-mascot-frame'));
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
    ReferralCouponService.instance.debugResetForTesting();
    ReferralCouponService.instance.debugSetServiceEnabledOverride(true);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
    await IssueReportService.debugResetRateLimitForTesting();
    ReferralCouponService.instance.debugResetForTesting();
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

      for (var i = 0; i < 90 && mascotFrameNumber(tester) != 39; i++) {
        await tester.pump(const Duration(milliseconds: 90));
      }
      expect(mascotFrameNumber(tester), 39);

      await tester.pump(const Duration(milliseconds: 90));
      expect(mascotFrameNumber(tester), 38);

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

  testWidgets(
    'Home shows Invite Friends quick action and opens referral flow without changing other actions',
    (tester) async {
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

      final inviteFinder = find.text('Invite Friends');
      await tester.scrollUntilVisible(
        inviteFinder.first,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Create Quiz'), findsOneWidget);
      expect(find.text('Take a Quiz'), findsOneWidget);
      expect(find.text('Support'), findsOneWidget);
      expect(inviteFinder, findsOneWidget);
      expect(
        find.text('Share your referral link. You +2, friend +2 coupons.'),
        findsOneWidget,
      );
      final inviteInkFinder = find
          .ancestor(of: inviteFinder.first, matching: find.byType(Ink))
          .first;
      final inviteIcon = tester.widget<Icon>(
        find.descendant(
          of: inviteInkFinder,
          matching: find.byIcon(Icons.group_add_rounded),
        ),
      );
      expect(inviteIcon.semanticLabel, 'Invite Friends');

      await tester.tap(inviteFinder.first);
      await tester.pumpAndSettle();

      expect(find.text('Share with Friends'), findsOneWidget);
      expect(find.textContaining('both of you earn 2 coupons'), findsOneWidget);
      expect(
        find.textContaining('You +2 coupons, your friend +2 coupons.'),
        findsOneWidget,
      );
      expect(
        find.text('Sign in with Google').evaluate().isNotEmpty ||
            find.text('Share referral link').evaluate().isNotEmpty,
        isTrue,
      );
    },
  );

  testWidgets(
    'Invite Friends card uses the same quick-action card style pattern as neighboring Home actions',
    (tester) async {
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

      final inviteFinder = find.text('Invite Friends').first;
      await tester.scrollUntilVisible(
        inviteFinder,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final inviteInkFinder = find
          .ancestor(
            of: find.text('Invite Friends').first,
            matching: find.byType(Ink),
          )
          .first;
      final supportInkFinder = find
          .ancestor(of: find.text('Support').first, matching: find.byType(Ink))
          .first;

      final inviteInk = tester.widget<Ink>(inviteInkFinder);
      final supportInk = tester.widget<Ink>(supportInkFinder);
      expect(inviteInk.padding, supportInk.padding);

      final inviteDecoration = inviteInk.decoration! as BoxDecoration;
      final supportDecoration = supportInk.decoration! as BoxDecoration;
      expect(inviteDecoration.borderRadius, supportDecoration.borderRadius);
      expect(
        inviteDecoration.border.runtimeType,
        supportDecoration.border.runtimeType,
      );
      expect(
        inviteDecoration.boxShadow?.length,
        supportDecoration.boxShadow?.length,
      );

      final inviteIcon = tester.widget<Icon>(
        find.descendant(
          of: inviteInkFinder,
          matching: find.byIcon(Icons.group_add_rounded),
        ),
      );
      final supportIcon = tester.widget<Icon>(
        find.descendant(
          of: supportInkFinder,
          matching: find.byIcon(Icons.support_agent_rounded),
        ),
      );
      expect(inviteIcon.size, supportIcon.size);
    },
  );

  testWidgets(
    'Invite Friends quick-action follows the same light and dark theme adaptation as other Home action cards',
    (tester) async {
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

      Future<Map<String, BoxDecoration>> pumpAndCaptureDecorations(
        ThemeMode mode,
      ) async {
        final tabIndex = ValueNotifier<int>(0);
        addTearDown(tabIndex.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: mode,
            home: HomeDashboardScreen(
              activeTabIndexListenable: tabIndex,
              showUploadHint: false,
              onTapUploadCta: () {},
              onStartGuidedSetup: () async {},
            ),
          ),
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 400));

        await tester.scrollUntilVisible(
          find.text('Invite Friends').first,
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        final inviteInkFinder = find
            .ancestor(
              of: find.text('Invite Friends').first,
              matching: find.byType(Ink),
            )
            .first;
        final supportInkFinder = find
            .ancestor(
              of: find.text('Support').first,
              matching: find.byType(Ink),
            )
            .first;

        final inviteDecoration =
            tester.widget<Ink>(inviteInkFinder).decoration! as BoxDecoration;
        final supportDecoration =
            tester.widget<Ink>(supportInkFinder).decoration! as BoxDecoration;
        return {'invite': inviteDecoration, 'support': supportDecoration};
      }

      final lightDecorations = await pumpAndCaptureDecorations(ThemeMode.light);
      final darkDecorations = await pumpAndCaptureDecorations(ThemeMode.dark);

      expect(lightDecorations['invite']!.color, isNotNull);
      expect(darkDecorations['invite']!.color, isNotNull);
      expect(
        lightDecorations['invite']!.borderRadius,
        lightDecorations['support']!.borderRadius,
      );
      expect(
        darkDecorations['invite']!.borderRadius,
        darkDecorations['support']!.borderRadius,
      );
      expect(
        darkDecorations['invite']!.color,
        isNot(equals(lightDecorations['invite']!.color)),
      );
    },
  );

  testWidgets(
    'Home referral entry and referral screen stay overflow-free on compact portrait and landscape sizes',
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

      final inviteFinder = find.text('Invite Friends').first;
      await tester.scrollUntilVisible(
        inviteFinder,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.tap(inviteFinder);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'Home Invite Friends entry remains overflow-free and accessible on high-density tablet layouts',
    (tester) async {
      tester.view.physicalSize = const Size(2048, 2732);
      tester.view.devicePixelRatio = 2.0;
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

      final inviteFinder = find.text('Invite Friends').first;
      await tester.scrollUntilVisible(
        inviteFinder,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final inviteTapTarget = find
          .ancestor(of: inviteFinder, matching: find.byType(InkWell))
          .first;
      expect(tester.getSize(inviteTapTarget).height, greaterThanOrEqualTo(48));

      await tester.tap(inviteFinder);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      expect(find.text('Share with Friends'), findsOneWidget);
    },
  );

  testWidgets(
    'Home shows Top Referrers leaderboard card near top with icon semantics and English copy',
    (tester) async {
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

      ReferralCouponService.instance.debugSetSnapshot(
        const ReferralCouponSnapshot(
          initializing: false,
          authenticated: true,
          userId: 'home_user_1',
          googleSub: 'home_sub_1',
          displayName: 'You',
          referralCode: 'HOME1234',
          referralLink: 'https://lockin.app/invite/HOME1234',
          couponBalance: 4,
          invites: 2,
          successfulReferrals: 2,
        ),
      );
      ReferralCouponService.instance.debugSetLeaderboardFetchOverride(({
        required period,
        required limit,
      }) async {
        return ReferralLeaderboardSnapshot(
          period: period,
          updatedAt: DateTime.utc(2026, 4, 20, 11, 30),
          top: const [
            ReferralLeaderboardEntry(
              rank: 1,
              userId: 'u1',
              displayName: 'Alex',
              avatarUrl: null,
              score: 8,
              isCurrentUser: false,
            ),
            ReferralLeaderboardEntry(
              rank: 2,
              userId: 'u2',
              displayName: 'Ben',
              avatarUrl: null,
              score: 6,
              isCurrentUser: false,
            ),
            ReferralLeaderboardEntry(
              rank: 3,
              userId: 'home_user_1',
              displayName: 'You',
              avatarUrl: null,
              score: 5,
              isCurrentUser: true,
            ),
          ],
          me: const ReferralLeaderboardMe(
            rank: 3,
            userId: 'home_user_1',
            displayName: 'You',
            avatarUrl: null,
            score: 5,
            percentile: 88,
          ),
        );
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
      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      expect(find.text('Top Referrers'), findsOneWidget);
      expect(
        find.text('Invite friends and climb the leaderboard.'),
        findsOneWidget,
      );
      final leaderboardIcon = tester.widget<Icon>(
        find.byIcon(Icons.emoji_events_rounded).first,
      );
      expect(leaderboardIcon.semanticLabel, 'Top Referrers icon');
      expect(find.text('Your rank: #3'), findsOneWidget);
      expect(find.text('Referrals: 5'), findsAtLeastNWidgets(1));

      final topReferrersTop = tester.getTopLeft(find.text('Top Referrers')).dy;
      final protectionBannerTop = tester
          .getTopLeft(
            find.byKey(const ValueKey<String>('home-protection-hero')),
          )
          .dy;
      expect(topReferrersTop, lessThan(protectionBannerTop));
    },
  );

  testWidgets('Home leaderboard card tap opens full leaderboard screen', (
    tester,
  ) async {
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

    ReferralCouponService.instance.debugSetSnapshot(
      const ReferralCouponSnapshot(
        initializing: false,
        authenticated: true,
        userId: 'home_user_2',
        googleSub: 'home_sub_2',
        displayName: 'Casey',
        referralCode: 'HOME5678',
        referralLink: 'https://lockin.app/invite/HOME5678',
        couponBalance: 2,
        invites: 1,
        successfulReferrals: 1,
      ),
    );
    ReferralCouponService.instance.debugSetLeaderboardFetchOverride(({
      required period,
      required limit,
    }) async {
      return ReferralLeaderboardSnapshot(
        period: period,
        updatedAt: DateTime.utc(2026, 4, 20, 12, 0),
        top: const [
          ReferralLeaderboardEntry(
            rank: 1,
            userId: 'u9',
            displayName: 'Mia',
            avatarUrl: null,
            score: 10,
            isCurrentUser: false,
          ),
          ReferralLeaderboardEntry(
            rank: 2,
            userId: 'home_user_2',
            displayName: 'Casey',
            avatarUrl: null,
            score: 7,
            isCurrentUser: true,
          ),
        ],
        me: const ReferralLeaderboardMe(
          rank: 2,
          userId: 'home_user_2',
          displayName: 'Casey',
          avatarUrl: null,
          score: 7,
          percentile: 95,
        ),
      );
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
    await tester.pumpAndSettle(const Duration(milliseconds: 500));

    await tester.tap(find.text('Top Referrers').first);
    await tester.pumpAndSettle();

    expect(find.text('All Time'), findsOneWidget);
    expect(find.text('Weekly'), findsOneWidget);
  });
}
