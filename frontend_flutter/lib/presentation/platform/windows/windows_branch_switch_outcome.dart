import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'windows_fluent_theme.dart';

enum WindowsBranchSwitchOutcomeKind {
  switched,
  invalidRepository,
  error,
}

/// Result surface for the safe branch/workspace switch flow.
///
/// [switched] confirms the branch that is now open. [invalidRepository]
/// returns the user to folder selection without starting a session. [error]
/// is used when a safe switch is blocked, such as when the worktree is dirty.
class WindowsBranchSwitchOutcome extends StatelessWidget {
  final WindowsBranchSwitchOutcomeKind kind;
  final String repositoryName;
  final String branchName;
  final String? errorMessage;
  final VoidCallback? onViewWorkingChanges;
  final VoidCallback? onChooseFolder;

  const WindowsBranchSwitchOutcome({
    super.key,
    required this.kind,
    required this.repositoryName,
    required this.branchName,
    this.errorMessage,
    this.onViewWorkingChanges,
    this.onChooseFolder,
  });

  bool get _isSwitched => kind == WindowsBranchSwitchOutcomeKind.switched;
  bool get _isInvalid =>
      kind == WindowsBranchSwitchOutcomeKind.invalidRepository;

  @override
  Widget build(BuildContext context) {
    final title = _isSwitched
        ? 'Branch switched'
        : (_isInvalid ? 'Not a Git repository' : 'Branch not switched');
    final subtitle = _isSwitched
        ? '$repositoryName · $branchName'
        : (_isInvalid
            ? 'Choose a folder that contains a Git working tree.'
            : (errorMessage ?? 'Review the working tree before switching.'));

    return LayoutBuilder(
      builder: (context, constraints) {
        return Align(
          alignment: const Alignment(0, -0.12),
          child: SizedBox(
            width: (constraints.maxWidth - 32).clamp(0, 380).toDouble(),
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: OttoColors.foundationText,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    height: 22 / 16,
                    letterSpacing: -0.15,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: OttoColors.foundationSecondaryText,
                    fontSize: 12,
                    height: 17 / 12,
                  ),
                ),
                const SizedBox(height: 18),
                _DetailField(
                  icon: 'assets/icons/launcher_folder_figma.svg',
                  label: _isInvalid ? 'Invalid folder' : repositoryName,
                ),
                const SizedBox(height: 12),
                _DetailField(
                  icon: 'assets/icons/launcher_branch_figma.svg',
                  label: _isInvalid ? 'Choose a repository first' : branchName,
                  trailing: false,
                ),
                const SizedBox(height: 18),
                if (_isSwitched || kind == WindowsBranchSwitchOutcomeKind.error)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _AccentButton(
                      label: 'View working changes',
                      onPressed: onViewWorkingChanges,
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _AccentButton(
                      label: 'Choose folder',
                      onPressed: onChooseFolder,
                    ),
                  ),
              ],
            )),
          ),
        );
      },
    );
  }
}

class _DetailField extends StatelessWidget {
  final String icon;
  final String label;
  final bool trailing;

  const _DetailField({
    required this.icon,
    required this.label,
    this.trailing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: OttoDimensions.field,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: OttoColors.raisedRow,
        border: Border.all(color: OttoColors.foundationDivider),
        borderRadius: BorderRadius.circular(OttoRadii.field),
      ),
      child: Row(
        children: [
          SvgPicture.asset(icon, width: 16, height: 16),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: OttoColors.foundationText,
                fontSize: 13,
                height: 19 / 13,
              ),
            ),
          ),
          if (trailing)
            const Icon(Icons.keyboard_arrow_down,
                size: 16, color: OttoColors.foundationSecondaryText),
        ],
      ),
    );
  }
}

class _AccentButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const _AccentButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: OttoDimensions.button,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: OttoColors.accentCyan,
          foregroundColor: OttoColors.textOnAccent,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OttoRadii.button),
          ),
          textStyle: OttoTypography.control,
        ),
        child: Text(label),
      ),
    );
  }
}
