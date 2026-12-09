import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_update_provider.dart';
import 'windows_fluent_theme.dart';

/// Subtle, non-intrusive titlebar text button shown only when a verified
/// Otto update is staged and ready to install on restart.
class RestartToUpdateButton extends ConsumerWidget {
  const RestartToUpdateButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(appUpdateProvider);
    if (!updateState.showRestartButton) {
      return const SizedBox.shrink();
    }

    final isApplying = updateState.isApplying;
    final versionLabel = updateState.latestVersion?.isNotEmpty == true
        ? 'v${updateState.latestVersion} ready — click to restart and update'
        : 'Update ready — click to restart and update';

    return Tooltip(
      message: versionLabel,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: TextButton.icon(
          onPressed: isApplying
              ? null
              : () => ref.read(appUpdateProvider.notifier).restartToUpdate(),
          style: TextButton.styleFrom(
            foregroundColor: OttoColors.accentCyan,
            backgroundColor: OttoColors.accentCyan.withValues(alpha: 0.12),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
            minimumSize: const Size(0, 24),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
              side: BorderSide(
                color: OttoColors.accentCyan.withValues(alpha: 0.35),
              ),
            ),
          ),
          icon: isApplying
              ? const SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              : const Icon(Icons.system_update_alt_rounded, size: 13),
          label: Text(
            isApplying ? 'Updating...' : 'Restart to Update',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ),
      ),
    );
  }
}
