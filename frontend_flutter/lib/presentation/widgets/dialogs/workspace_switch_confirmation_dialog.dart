import 'package:flutter/material.dart';

/// Caller-provided facts about a workspace. The dialog does not inspect Git
/// state or infer whether the workspace has unsaved changes.
class WorkspaceSwitchDetails {
  const WorkspaceSwitchDetails({required this.title, required this.details});

  final String title;
  final List<String> details;
}

/// Safe, explicit confirmation before moving work to another repository or
/// branch. [changedWorktreeWarnings] must come from live caller state.
class WorkspaceSwitchConfirmationDialog extends StatelessWidget {
  const WorkspaceSwitchConfirmationDialog({
    super.key,
    required this.currentWorkspace,
    required this.targetWorkspace,
    required this.switchImpactSummary,
    required this.changedWorktreeWarnings,
    required this.onStay,
    required this.onSwitch,
    this.targetValidationMessage,
    this.onChooseRepository,
    this.isBusy = false,
  });

  final WorkspaceSwitchDetails currentWorkspace;
  final WorkspaceSwitchDetails targetWorkspace;
  final String switchImpactSummary;
  final List<String> changedWorktreeWarnings;
  final VoidCallback onStay;
  final VoidCallback onSwitch;
  final String? targetValidationMessage;
  final VoidCallback? onChooseRepository;
  final bool isBusy;

  static Future<void> show(
    BuildContext context, {
    required WorkspaceSwitchDetails currentWorkspace,
    required WorkspaceSwitchDetails targetWorkspace,
    required String switchImpactSummary,
    required List<String> changedWorktreeWarnings,
    required VoidCallback onStay,
    required VoidCallback onSwitch,
    String? targetValidationMessage,
    VoidCallback? onChooseRepository,
    bool isBusy = false,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: !isBusy,
      builder: (context) => WorkspaceSwitchConfirmationDialog(
        currentWorkspace: currentWorkspace,
        targetWorkspace: targetWorkspace,
        switchImpactSummary: switchImpactSummary,
        changedWorktreeWarnings: changedWorktreeWarnings,
        onStay: onStay,
        onSwitch: onSwitch,
        targetValidationMessage: targetValidationMessage,
        onChooseRepository: onChooseRepository,
        isBusy: isBusy,
      ),
    );
  }

  static const _text = Color(0xFFF2F5F7);
  static const _muted = Color(0xFFA8B0B5);
  static const _accent = Color(0xFF60CDFF);

  @override
  Widget build(BuildContext context) {
    final invalidTarget = targetValidationMessage != null;
    return PopScope(
      canPop: !isBusy,
      child: Dialog(
        backgroundColor: const Color(0xFF222527),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF3B4045)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  invalidTarget
                      ? 'Choose a valid repository'
                      : 'Switch repository?',
                  style: const TextStyle(
                      color: _text, fontSize: 23, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  invalidTarget
                      ? targetValidationMessage!
                      : switchImpactSummary,
                  style:
                      const TextStyle(color: _muted, fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 20),
                _WorkspaceCard(
                  title: 'Current workspace',
                  workspace: currentWorkspace,
                  icon: Icons.folder_open_outlined,
                  accent: const Color(0xFF54C7F2),
                ),
                const SizedBox(height: 12),
                _WorkspaceCard(
                  title: 'Target workspace',
                  workspace: targetWorkspace,
                  icon: Icons.account_tree_outlined,
                  accent: _accent,
                  isInvalid: invalidTarget,
                ),
                if (changedWorktreeWarnings.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF30281D),
                      border: Border.all(color: const Color(0xFF73592F)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(children: [
                          Icon(Icons.warning_amber_rounded,
                              color: Color(0xFFF0B95C), size: 18),
                          SizedBox(width: 8),
                          Text('Worktree changes',
                              style: TextStyle(
                                  color: Color(0xFFF0B95C),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                        ]),
                        const SizedBox(height: 8),
                        ...changedWorktreeWarnings.map((warning) => Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('•  $warning',
                                  style: const TextStyle(
                                      color: _text, fontSize: 12, height: 1.4)),
                            )),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      autofocus: true,
                      onPressed: isBusy
                          ? null
                          : () {
                              onStay();
                              Navigator.of(context).maybePop();
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _text,
                        side: const BorderSide(color: Color(0xFF8F8F8F)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        minimumSize: const Size(160, 44),
                      ),
                      child: Text('Stay on ${currentWorkspace.title}',
                          textAlign: TextAlign.center),
                    ),
                    if (invalidTarget && onChooseRepository != null)
                      TextButton(
                        onPressed: isBusy
                            ? null
                            : () {
                                onChooseRepository!();
                                Navigator.of(context).maybePop();
                              },
                        child: const Text('Choose repository'),
                      )
                    else
                      FilledButton(
                        onPressed: isBusy || invalidTarget
                            ? null
                            : () {
                                onSwitch();
                                Navigator.of(context).maybePop();
                              },
                        style: FilledButton.styleFrom(
                          foregroundColor: const Color(0xFF17232A),
                          backgroundColor: _accent,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                          minimumSize: const Size(180, 44),
                        ),
                        child: isBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Color(0xFF17232A)))
                            : const Text('Switch repository'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceCard extends StatelessWidget {
  const _WorkspaceCard(
      {required this.title,
      required this.workspace,
      required this.icon,
      required this.accent,
      this.isInvalid = false});

  final String title;
  final WorkspaceSwitchDetails workspace;
  final IconData icon;
  final Color accent;
  final bool isInvalid;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2224),
        border: Border.all(
            color:
                isInvalid ? const Color(0xFF8A4B45) : const Color(0xFF3B4045)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: accent, size: 18),
        const SizedBox(width: 10),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: Color(0xFFBFC7CC),
                  fontSize: 11,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 5),
          Text(workspace.title,
              style: const TextStyle(
                  color: _WorkspaceCard.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          for (final detail in workspace.details)
            Padding(
                padding: const EdgeInsets.only(top: 3),
                child: SelectableText(detail,
                    style: const TextStyle(
                        color: Color(0xFFA8B0B5), fontSize: 12, height: 1.4))),
        ])),
      ]),
    );
  }

  static const text = Color(0xFFF2F5F7);
}
