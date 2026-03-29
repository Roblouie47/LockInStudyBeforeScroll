import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeModeService extends ChangeNotifier {
  ThemeModeService._();

  static final ThemeModeService instance = ThemeModeService._();
  static const String preferenceKey = 'theme_mode_dark_enabled';

  bool _loaded = false;
  bool _isDarkMode = false;

  bool get isDarkMode => _isDarkMode;
  ThemeMode get themeMode => _isDarkMode ? ThemeMode.dark : ThemeMode.light;

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool(preferenceKey) ?? false;
    _loaded = true;
  }

  Future<void> setDarkMode(bool enabled) async {
    if (_loaded && _isDarkMode == enabled) {
      return;
    }

    _isDarkMode = enabled;
    _loaded = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(preferenceKey, enabled);
  }

  @visibleForTesting
  void debugReset() {
    _loaded = false;
    _isDarkMode = false;
  }
}
