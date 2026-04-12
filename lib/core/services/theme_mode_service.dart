import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeModeService extends ChangeNotifier {
  ThemeModeService._();

  static final ThemeModeService instance = ThemeModeService._();
  static const String preferenceKey = 'theme_mode_dark_enabled';

  bool _loaded = false;
  bool _isDarkMode = false;
  bool? _pendingPersistedMode;
  int _persistGeneration = 0;
  Future<void> _activePersistTask = Future<void>.value();

  bool get isDarkMode => _isDarkMode;
  ThemeMode get themeMode => _isDarkMode ? ThemeMode.dark : ThemeMode.light;

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool(preferenceKey) ?? false;
    _pendingPersistedMode = null;
    _loaded = true;
  }

  Future<void> setDarkMode(bool enabled) async {
    final hasStateChange = !_loaded || _isDarkMode != enabled;
    final hasNewPersistTarget = _pendingPersistedMode != enabled;

    if (!hasStateChange && !hasNewPersistTarget) {
      return _activePersistTask;
    }

    _isDarkMode = enabled;
    _loaded = true;
    _pendingPersistedMode = enabled;

    if (hasStateChange) {
      notifyListeners();
    }

    final persistGeneration = ++_persistGeneration;
    final persistTask = _persistThemeMode(
      persistGeneration: persistGeneration,
      enabled: enabled,
    );
    _activePersistTask = persistTask;
    return persistTask;
  }

  Future<void> _persistThemeMode({
    required int persistGeneration,
    required bool enabled,
  }) async {
    await Future<void>.delayed(Duration.zero);
    if (persistGeneration != _persistGeneration) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (persistGeneration != _persistGeneration) {
      return;
    }

    await prefs.setBool(preferenceKey, enabled);
    if (persistGeneration == _persistGeneration &&
        _pendingPersistedMode == enabled) {
      _pendingPersistedMode = null;
    }
  }

  @visibleForTesting
  void debugReset() {
    _loaded = false;
    _isDarkMode = false;
    _pendingPersistedMode = null;
    _persistGeneration = 0;
    _activePersistTask = Future<void>.value();
  }
}
