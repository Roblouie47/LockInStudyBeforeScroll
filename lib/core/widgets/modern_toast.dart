import 'package:flutter/material.dart';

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
    switch (type) {
      case ToastType.success:
        return _ToastStyle(
          icon: Icons.check_circle_rounded,
          background: const Color(0xFFE8F5E9),
          border: const Color(0xFF66BB6A),
          foreground: const Color(0xFF1B5E20),
        );
      case ToastType.warning:
        return _ToastStyle(
          icon: Icons.warning_rounded,
          background: const Color(0xFFFFF8E1),
          border: const Color(0xFFFFCA28),
          foreground: const Color(0xFF8D6E00),
        );
      case ToastType.error:
        return _ToastStyle(
          icon: Icons.error_rounded,
          background: const Color(0xFFFFEBEE),
          border: const Color(0xFFEF5350),
          foreground: const Color(0xFFB71C1C),
        );
      case ToastType.info:
        return _ToastStyle(
          icon: Icons.info_rounded,
          background: scheme.surface,
          border: scheme.outlineVariant,
          foreground: scheme.onSurface,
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
