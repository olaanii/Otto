import 'package:flutter/material.dart';

/// Confirmation dialog for irreversible or destructive actions.
///
/// Callers provide the exact action label, a human-readable target, and the
/// operation callbacks. The dialog never executes or implies success itself.
class DestructiveConfirmationDialog extends StatelessWidget {
  const DestructiveConfirmationDialog({
    super.key,
    required this.title,
    required this.description,
    required this.targetDetails,
    required this.actionLabel,
    required this.onCancel,
    required this.onConfirm,
    this.isBusy = false,
    this.reviewLabel,
  });

  final String title;
  final String description;
  final String targetDetails;
  final String actionLabel;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final bool isBusy;
  final String? reviewLabel;

  static const _primary = Color(0xFFF3F3F3);
  static const _secondary = Color(0xFFB8B8B8);
  static const _accent = Color(0xFFFF8980);

  /// Presents the dialog with the safe action focused and Escape/back mapped
  /// to cancellation. Dismissal from the modal barrier is also safe.
  static Future<void> show(
    BuildContext context, {
    required String title,
    required String description,
    required String targetDetails,
    required String actionLabel,
    required VoidCallback onCancel,
    required VoidCallback onConfirm,
    bool isBusy = false,
    String? reviewLabel,
  }) async {
    await showDialog<bool>(
      context: context,
      barrierDismissible: !isBusy,
      builder: (context) => DestructiveConfirmationDialog(
        title: title,
        description: description,
        targetDetails: targetDetails,
        actionLabel: actionLabel,
        onCancel: onCancel,
        onConfirm: onConfirm,
        isBusy: isBusy,
        reviewLabel: reviewLabel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: !isBusy,
      onPopInvokedWithResult: (didPop, confirmed) {
        if (didPop && confirmed != true) onCancel();
      },
      child: Semantics(
        container: true,
        child: Dialog(
          backgroundColor: const Color(0xFF2B2B2B),
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          constraints: const BoxConstraints(maxWidth: 546),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF363636)),
          ),
          child: SizedBox(
            width: 546,
            height: 310,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: _primary,
                      fontSize: 20,
                      height: 28 / 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    description,
                    style: const TextStyle(
                        color: _secondary, fontSize: 11, height: 16 / 11),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xff222425),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(targetDetails,
                            style: const TextStyle(
                                color: _primary, fontSize: 12, height: 1.5)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        autofocus: true,
                        onPressed: isBusy
                            ? null
                            : () => Navigator.of(context).pop(false),
                        style: TextButton.styleFrom(
                          foregroundColor: _primary,
                          backgroundColor: const Color(0xFF2F2F2F),
                          side: const BorderSide(color: Color(0xFF454545)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6)),
                          minimumSize: const Size(76, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('Cancel',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      if (reviewLabel != null)
                        TextButton(
                          onPressed: isBusy
                              ? null
                              : () => Navigator.of(context).pop(false),
                          style: TextButton.styleFrom(
                              foregroundColor: const Color(0xff60cdff)),
                          child: Text(reviewLabel!),
                        ),
                      FilledButton(
                        onPressed: isBusy
                            ? null
                            : () {
                                onConfirm();
                                Navigator.of(context).pop(true);
                              },
                        style: FilledButton.styleFrom(
                          foregroundColor: const Color(0xFF17232A),
                          backgroundColor: _accent,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6)),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: isBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Color(0xFF17232A)))
                            : Text(actionLabel,
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
