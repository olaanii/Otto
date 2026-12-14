import 'package:flutter/material.dart';

/// The four recovery states shown in Journey 15, “Validate a commit”.
enum CommitValidationState {
  testsUnavailable,
  overLocLimit,
  tooManyFiles,
  invalidPrefix,
}

/// Focused inspector content for a commit that cannot yet be approved.
///
/// This widget deliberately owns presentation only. The host chooses the
/// current state and supplies callbacks for the recovery actions.
class CommitValidationStatePanel extends StatelessWidget {
  final CommitValidationState state;
  final int changedLines;
  final int maxLoc;
  final int changedFileCount;
  final int maxFiles;
  final String selectedSliceNumber;
  final String invalidPrefix;
  final VoidCallback? onViewWorkingChanges;
  final VoidCallback? onReviewSlicingRules;
  final VoidCallback? onEditSlicingInstructions;
  final VoidCallback? onReviewChangedFiles;
  final VoidCallback? onEditMessage;

  const CommitValidationStatePanel({
    super.key,
    required this.state,
    this.changedLines = 193,
    this.maxLoc = 80,
    this.changedFileCount = 5,
    this.maxFiles = 3,
    this.selectedSliceNumber = '#42',
    this.invalidPrefix = 'update',
    this.onViewWorkingChanges,
    this.onReviewSlicingRules,
    this.onEditSlicingInstructions,
    this.onReviewChangedFiles,
    this.onEditMessage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final background = dark ? const Color(0xff242424) : const Color(0xfff3f6f8);
    final border = dark ? const Color(0xff3a3a3a) : const Color(0xffdbe3e8);
    final primary = dark ? const Color(0xfff3f3f3) : const Color(0xff121e26);
    final secondary = dark ? const Color(0xffb8b8b8) : const Color(0xff4a5963);
    final accent = dark ? const Color(0xff60cdff) : const Color(0xff1684a0);
    final error = dark ? const Color(0xffff8a80) : const Color(0xffb42318);

    final limitExceeded = state == CommitValidationState.overLocLimit ||
        state == CommitValidationState.tooManyFiles;
    final warning = dark ? const Color(0xfffce100) : const Color(0xff785500);
    final title = switch (state) {
      CommitValidationState.testsUnavailable => 'Test results unavailable',
      CommitValidationState.overLocLimit =>
        '$changedLines / $maxLoc changed lines',
      CommitValidationState.tooManyFiles =>
        '$changedFileCount / $maxFiles files',
      CommitValidationState.invalidPrefix =>
        'Choose a conventional commit prefix',
    };
    final detail = switch (state) {
      CommitValidationState.testsUnavailable =>
        'No test run linked to selected slice $selectedSliceNumber',
      CommitValidationState.overLocLimit =>
        '${_overBy(changedLines, maxLoc)} ${_overBy(changedLines, maxLoc) == 1 ? "line" : "lines"} over the limit',
      CommitValidationState.tooManyFiles =>
        '${_overBy(changedFileCount, maxFiles)} ${_overBy(changedFileCount, maxFiles) == 1 ? "file" : "files"} over the limit',
      CommitValidationState.invalidPrefix =>
        'Return to the commit message, select a supported conventional prefix, then review it again.',
    };
    final recovery = switch (state) {
      CommitValidationState.testsUnavailable =>
        'Run checks on this slice before approving the commit.',
      CommitValidationState.overLocLimit =>
        'Edit the slicing instructions to regroup these changes, or adjust the line limit in slicing rules.',
      CommitValidationState.tooManyFiles =>
        'Review the changed files and move some to another slice.',
      CommitValidationState.invalidPrefix =>
        'The prefix “$invalidPrefix” is not supported. Edit the message, choose a supported prefix, then review it again.',
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(_iconFor(state),
                  color: limitExceeded
                      ? warning
                      : _iconColor(state, accent, error),
                  size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(detail,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: limitExceeded ? warning : secondary)),
          const SizedBox(height: 12),
          Text(recovery,
              style: theme.textTheme.bodySmall?.copyWith(color: secondary)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _actions(accent),
          ),
        ],
      ),
    );
  }

  int _overBy(int actual, int limit) => (actual - limit).clamp(0, actual);

  IconData _iconFor(CommitValidationState value) => switch (value) {
        CommitValidationState.testsUnavailable => Icons.info_outline,
        CommitValidationState.overLocLimit ||
        CommitValidationState.tooManyFiles =>
          Icons.warning_amber_rounded,
        CommitValidationState.invalidPrefix => Icons.error_outline,
      };

  Color _iconColor(CommitValidationState value, Color accent, Color error) =>
      value == CommitValidationState.invalidPrefix ? error : accent;

  List<Widget> _actions(Color accent) => switch (state) {
        CommitValidationState.testsUnavailable => [
            _action('View working changes', onViewWorkingChanges, accent),
          ],
        CommitValidationState.overLocLimit => [
            _action('Review slicing rules', onReviewSlicingRules, accent),
            _action(
                'Edit slicing instructions', onEditSlicingInstructions, accent,
                primary: true),
          ],
        CommitValidationState.tooManyFiles => [
            _action('Review slicing rules', onReviewSlicingRules, accent),
            _action('Review changed files', onReviewChangedFiles, accent,
                primary: true),
          ],
        CommitValidationState.invalidPrefix => [
            _action('Edit message', onEditMessage, accent, primary: true),
          ],
      };

  Widget _action(String label, VoidCallback? onPressed, Color accent,
      {bool primary = false}) {
    if (primary) {
      return FilledButton.tonal(onPressed: onPressed, child: Text(label));
    }
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(foregroundColor: accent),
      child: Text(label),
    );
  }
}
