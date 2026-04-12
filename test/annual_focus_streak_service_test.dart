import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/annual_focus_streak_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AnnualFocusStreakService.resetForTesting();
  });

  tearDown(() {
    AnnualFocusStreakService.resetForTesting();
  });

  test('seeds Annual Focus streak on first app open and persists it', () async {
    final firstOpenAt = DateTime.utc(2026, 1, 1, 8);

    final first = await AnnualFocusStreakService.syncOnAppOpen(
      now: firstOpenAt,
    );

    expect(first.streak, 1);
    expect(first.didIncrement, isTrue);
    expect(first.lastIncrementAt, firstOpenAt);

    AnnualFocusStreakService.resetForTesting();
    final restored = await AnnualFocusStreakService.getSnapshot();

    expect(restored.streak, 1);
    expect(restored.lastIncrementAt, firstOpenAt);
  });

  test('increments only once per eligible 24 hour app-open window', () async {
    final firstOpenAt = DateTime.utc(2026, 1, 1, 8);
    await AnnualFocusStreakService.syncOnAppOpen(now: firstOpenAt);

    final before24Hours = await AnnualFocusStreakService.syncOnAppOpen(
      now: firstOpenAt.add(const Duration(hours: 23, minutes: 59)),
    );
    expect(before24Hours.streak, 1);
    expect(before24Hours.didIncrement, isFalse);

    final after24Hours = await AnnualFocusStreakService.syncOnAppOpen(
      now: firstOpenAt.add(const Duration(hours: 24)),
    );
    expect(after24Hours.streak, 2);
    expect(after24Hours.didIncrement, isTrue);

    final duplicateOpen = await AnnualFocusStreakService.syncOnAppOpen(
      now: firstOpenAt.add(const Duration(hours: 24, minutes: 5)),
    );
    expect(duplicateOpen.streak, 2);
    expect(duplicateOpen.didIncrement, isFalse);

    final muchLater = await AnnualFocusStreakService.syncOnAppOpen(
      now: firstOpenAt.add(const Duration(hours: 72)),
    );
    expect(muchLater.streak, 3);
    expect(muchLater.didIncrement, isTrue);
  });
}
