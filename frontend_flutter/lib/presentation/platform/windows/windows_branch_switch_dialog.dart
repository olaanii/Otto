import 'package:flutter/material.dart';

import 'windows_fluent_theme.dart';

/// Branch picker for an actual checkout change. The caller supplies a fresh
/// workspace snapshot and task warning when opening the dialog.
class WindowsBranchSwitchDialog extends StatefulWidget {
  final String repositoryName;
  final String repositoryPath;
  final String currentBranch;
  final List<String> localBranches;
  final bool isWorktreeStatusVerified;
  final bool hasUncommittedChanges;
  final String? taskWarning;

  const WindowsBranchSwitchDialog({
    super.key,
    required this.repositoryName,
    required this.repositoryPath,
    required this.currentBranch,
    required this.localBranches,
    required this.isWorktreeStatusVerified,
    required this.hasUncommittedChanges,
    this.taskWarning,
  });

  /// Opens the picker and returns a selected local branch, or null on cancel.
  static Future<String?> show(
    BuildContext context, {
    required String repositoryName,
    required String repositoryPath,
    required String currentBranch,
    required List<String> localBranches,
    required bool isWorktreeStatusVerified,
    required bool hasUncommittedChanges,
    String? taskWarning,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => WindowsBranchSwitchDialog(
        repositoryName: repositoryName,
        repositoryPath: repositoryPath,
        currentBranch: currentBranch,
        localBranches: localBranches,
        isWorktreeStatusVerified: isWorktreeStatusVerified,
        hasUncommittedChanges: hasUncommittedChanges,
        taskWarning: taskWarning,
      ),
    );
  }

  @override
  State<WindowsBranchSwitchDialog> createState() =>
      _WindowsBranchSwitchDialogState();
}

class _WindowsBranchSwitchDialogState extends State<WindowsBranchSwitchDialog> {
  String? _selectedBranch;

  List<String> get _choices => widget.localBranches
      .where((branch) => branch.trim().isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  bool get _canConfirm =>
      widget.isWorktreeStatusVerified &&
      !widget.hasUncommittedChanges &&
      _selectedBranch != null &&
      _selectedBranch != widget.currentBranch;

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    return AlertDialog(
      backgroundColor: OttoColors.mainBg,
      title: const Text(
        'Switch branch',
        style: TextStyle(color: OttoColors.foundationText),
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.repositoryName,
              style: const TextStyle(
                color: OttoColors.foundationSecondaryText,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              widget.repositoryPath,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: OttoColors.textMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 16),
            _CurrentBranchRow(branch: widget.currentBranch),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedBranch,
              isExpanded: true,
              dropdownColor: OttoColors.surface,
              style: const TextStyle(
                color: OttoColors.foundationText,
                fontSize: 13,
              ),
              decoration: InputDecoration(
                labelText: 'Switch to',
                labelStyle:
                    const TextStyle(color: OttoColors.foundationSecondaryText),
                filled: true,
                fillColor: OttoColors.raisedRow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: OttoColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide:
                      const BorderSide(color: OttoColors.foundationDivider),
                ),
              ),
              hint: const Text('Choose a local branch'),
              items: [
                for (final branch in choices)
                  if (branch != widget.currentBranch)
                    DropdownMenuItem(value: branch, child: Text(branch)),
              ],
              onChanged: (branch) => setState(() => _selectedBranch = branch),
            ),
            const SizedBox(height: 14),
            if (!widget.isWorktreeStatusVerified)
              const _WarningRow(
                text:
                    'Working tree status is not verified. Refresh it before switching.',
              ),
            if (widget.hasUncommittedChanges)
              const _WarningRow(
                text:
                    'Uncommitted changes remain in this worktree. Review or save them before switching.',
              ),
            if (widget.taskWarning case final warning?)
              _WarningRow(text: warning),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canConfirm
              ? () => Navigator.of(context).pop(_selectedBranch)
              : null,
          style: FilledButton.styleFrom(
            backgroundColor: OttoColors.accentCyan,
            foregroundColor: OttoColors.textOnAccent,
          ),
          child: const Text('Switch branch'),
        ),
      ],
    );
  }
}

class _CurrentBranchRow extends StatelessWidget {
  final String branch;

  const _CurrentBranchRow({required this.branch});

  @override
  Widget build(BuildContext context) => Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: OttoColors.foundationDivider),
        ),
        child: Row(
          children: [
            const Icon(Icons.account_tree_outlined,
                size: 16, color: OttoColors.foundationSecondaryText),
            const SizedBox(width: 10),
            const Text('Current branch',
                style: TextStyle(
                    color: OttoColors.foundationSecondaryText, fontSize: 12)),
            const Spacer(),
            Text(branch.isEmpty ? 'Not verified' : branch,
                style: const TextStyle(
                    color: OttoColors.foundationText, fontSize: 13)),
          ],
        ),
      );
}

class _WarningRow extends StatelessWidget {
  final String text;

  const _WarningRow({required this.text});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline,
                size: 16, color: OttoColors.statusYellow),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: OttoColors.foundationSecondaryText,
                  fontSize: 12,
                  height: 17 / 12,
                ),
              ),
            ),
          ],
        ),
      );
}
