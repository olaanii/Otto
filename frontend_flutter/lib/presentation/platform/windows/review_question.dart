import 'package:flutter/widgets.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/usecases/review_changes.dart';

/// Only editable text crosses into chat. The user chooses the provider,
/// attaches any additional context and sends the question separately.
class ReviewComposer extends InheritedWidget {
  const ReviewComposer(
      {super.key, required this.prepare, required super.child});
  final ValueChanged<String> prepare;

  static ReviewComposer? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ReviewComposer>();

  @override
  bool updateShouldNotify(ReviewComposer oldWidget) => false;
}

String findingQuestion(ReviewFinding issue) =>
    'Help me verify this local review warning at ${issue.label}. '
    'Explain when it could be a false positive and suggest a minimal fix and regression test. '
    'Ask for missing context before assuming what the code does.';

String checkQuestion(SliceCheckResult result) {
  final failed = result.fileStatuses.entries
      .where((e) => e.value == result.status)
      .map((e) => e.key)
      .toList();
  final targets = failed.isEmpty ? result.checkedFiles : failed;
  return [
    'Help me diagnose a local check that ${result.status == SliceCheckStatus.timedOut ? "timed out" : "failed"}.',
    if (result.exitCode != null) 'Exit code ${result.exitCode}.',
    if (targets.isNotEmpty) 'Test targets: ${targets.take(5).join(", ")}.',
    'Suggest the next debugging step and a way to verify the fix. Ask for any missing output.',
  ].join(' ');
}
