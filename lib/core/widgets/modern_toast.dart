import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum ToastType { success, info, warning, error }

class ModernToast {
  static void show(
    BuildContext context, {
    required String message,
    ToastType type = ToastType.info,
    Duration duration = const Duration(milliseconds: 1800),
  }) {
    final messenger = ScaffoldMessenger.of(context);
    final scheme = Theme.of(context).colorScheme;
    final style = _styleFor(type, scheme);

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: duration,
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          backgroundColor: Colors.transparent,
          elevation: 0,
          content: Container(
            decoration: BoxDecoration(
              color: style.background,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: style.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(style.icon, size: 18, color: style.foreground),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: TextStyle(
                        color: style.foreground,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
  }

  static _ToastStyle _styleFor(ToastType type, ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;

    switch (type) {
      case ToastType.success:
        return _ToastStyle(
          icon: Icons.check_circle_rounded,
          background: isDark
              ? AppTheme.successColor.withValues(alpha: 0.18)
              : AppTheme.tint(AppTheme.successColor, 0.76),
          border: AppTheme.successColor.withValues(alpha: isDark ? 0.72 : 0.9),
          foreground: isDark
              ? scheme.onSurface
              : AppTheme.shade(AppTheme.successColor, 0.42),
        );
      case ToastType.warning:
        return _ToastStyle(
          icon: Icons.warning_rounded,
          background: isDark
              ? AppTheme.highlightColor.withValues(alpha: 0.18)
              : AppTheme.tint(AppTheme.highlightColor, 0.76),
          border: AppTheme.highlightColor.withValues(
            alpha: isDark ? 0.72 : 0.9,
          ),
          foreground: isDark
              ? scheme.onSurface
              : AppTheme.shade(AppTheme.highlightColor, 0.4),
        );
      case ToastType.error:
        return _ToastStyle(
          icon: Icons.error_rounded,
          background: isDark
              ? AppTheme.errorColor.withValues(alpha: 0.2)
              : AppTheme.tint(AppTheme.errorColor, 0.74),
          border: AppTheme.errorColor.withValues(alpha: isDark ? 0.76 : 0.9),
          foreground: isDark
              ? scheme.onSurface
              : AppTheme.shade(AppTheme.errorColor, 0.36),
        );
      case ToastType.info:
        return _ToastStyle(
          icon: Icons.info_rounded,
          background: isDark
              ? scheme.primary.withValues(alpha: 0.18)
              : AppTheme.tint(scheme.primary, 0.82),
          border: scheme.primary.withValues(alpha: isDark ? 0.72 : 0.86),
          foreground: isDark
              ? scheme.onSurface
              : AppTheme.shade(scheme.primary, 0.34),
        );
    }
  }
}

class _ToastStyle {
  const _ToastStyle({
    required this.icon,
    required this.background,
    required this.border,
    required this.foreground,
  });

  final IconData icon;
  final Color background;
  final Color border;
  final Color foreground;
}
