import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_follow_up_service.dart';

void main() {
  test('continues later follow-up steps after one step fails', () async {
    final executed = <String>[];
    final failed = <String>[];

    await QuizGenerationFollowUpService.runSteps(
      steps: {
        'first': () async {
          executed.add('first');
        },
        'failing': () async {
          executed.add('failing');
          throw StateError('temporary follow-up issue');
        },
        'last': () async {
          executed.add('last');
        },
      },
      onStepError: (step, error, stackTrace) async {
        failed.add(step);
      },
    );

    expect(executed, ['first', 'failing', 'last']);
    expect(failed, ['failing']);
  });
}
