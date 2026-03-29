import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/services/operational_event_service.dart';
import 'core/services/theme_mode_service.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  await runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await ThemeModeService.instance.load();
      FlutterError.onError = (details) {
        unawaited(
          OperationalEventService.logEvent(
            'flutter_error',
            fields: {
              'library': details.library,
              'error': details.exceptionAsString(),
              'stack': details.stack?.toString(),
            },
          ),
        );
        FlutterError.presentError(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        unawaited(
          OperationalEventService.logEvent(
            'platform_dispatcher_error',
            fields: {
              'library': 'platform dispatcher',
              'error': error.toString(),
              'stack': stack.toString(),
            },
          ),
        );
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'platform dispatcher',
          ),
        );
        return true;
      };
      ErrorWidget.builder = (details) => const _LockInFriendlyErrorView();
      runApp(const LockInApp());
    },
    (error, stack) {
      unawaited(
        OperationalEventService.logEvent(
          'zoned_guard_error',
          fields: {
            'library': 'runZonedGuarded',
            'error': error.toString(),
            'stack': stack.toString(),
          },
        ),
      );
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'runZonedGuarded',
        ),
      );
    },
  );
}

class _LockInFriendlyErrorView extends StatelessWidget {
  const _LockInFriendlyErrorView();

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ThemeModeService.instance.isDarkMode;
    final backgroundColor = isDarkMode
        ? AppTheme.darkBackgroundColor
        : AppTheme.backgroundColor;
    final surfaceColor = isDarkMode
        ? AppTheme.darkSurfaceColor
        : AppTheme.surfaceColor;
    final titleColor = isDarkMode
        ? const Color(0xFFF2EEE7)
        : AppTheme.primaryColor;
    final bodyColor = isDarkMode
        ? const Color(0xFFCAC3B9)
        : const Color(0xFF5E635D);

    return Material(
      color: backgroundColor,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surfaceColor,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: isDarkMode
                        ? Colors.black.withValues(alpha: 0.24)
                        : AppTheme.primaryColor.withValues(alpha: 0.1),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 38,
                      color: AppTheme.errorColor,
                    ),
                    SizedBox(height: 14),
                    Text(
                      'Something went wrong',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: titleColor,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Something went wrong. Please try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: bodyColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
