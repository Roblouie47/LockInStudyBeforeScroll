import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/theme_mode_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ThemeModeService.instance.debugReset();
  });

  tearDown(() {
    SharedPreferences.setMockInitialValues({});
    ThemeModeService.instance.debugReset();
  });

  test('defaults to light mode when no preference is saved', () async {
    await ThemeModeService.instance.load();

    expect(ThemeModeService.instance.isDarkMode, isFalse);
    expect(ThemeModeService.instance.themeMode, ThemeMode.light);
  });

  test('loads saved preference and persists updates', () async {
    SharedPreferences.setMockInitialValues({
      ThemeModeService.preferenceKey: true,
    });
    ThemeModeService.instance.debugReset();

    await ThemeModeService.instance.load();
    expect(ThemeModeService.instance.themeMode, ThemeMode.dark);

    await ThemeModeService.instance.setDarkMode(false);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(ThemeModeService.preferenceKey), isFalse);
    expect(ThemeModeService.instance.themeMode, ThemeMode.light);
  });
}
