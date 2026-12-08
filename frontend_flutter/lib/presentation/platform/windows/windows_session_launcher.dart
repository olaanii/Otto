import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';
import 'windows_launcher_composer.dart';

/// Repository status row displayed in [WindowsSessionLauncher].
class LauncherRepoStatus {
  final String name;
  final String path;
  final int changeCount;
  final int additions;
  final int deletions;
  const LauncherRepoStatus({
    required this.name,
    required this.path,
    this.changeCount = 0,
    this.additions = 0,
    this.deletions = 0,
  });
}

/// Main canvas for Figma frame 254:181 ("Session launcher — empty state").
class WindowsSessionLauncher extends StatelessWidget {
  final String? selectedRepo;
  final String? selectedBranch;
  final List<String> recentRepos;
  final List<String> branches;
  final List<LauncherRepoStatus> readyRepos;
  final ValueChanged<String> onSelectRepo;
  final ValueChanged<String> onSelectBranch;
  final ValueChanged<LauncherRepoStatus>? onSliceRepo;
  final VoidCallback onBrowseFolder;
  final String activeModelName;
  final List<String> availableModels;
  final bool isAutoEnabled;
  final ValueChanged<String>? onSubmitPrompt;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onToggleAuto;

  const WindowsSessionLauncher({
    super.key,
    this.selectedRepo,
    this.selectedBranch,
    this.recentRepos = const [],
    this.branches = const ['main', 'master', 'develop'],
    this.readyRepos = const [],
    required this.onSelectRepo,
    required this.onSelectBranch,
    this.onSliceRepo,
    required this.onBrowseFolder,
    this.activeModelName = 'Claude 3.5 Sonnet',
    this.availableModels = const [],
    this.isAutoEnabled = true,
    this.onSubmitPrompt,
    this.onSelectModel,
    this.onToggleAuto,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: OttoColors.mainBg,
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 42),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: _selectorsAndRepos(),
            ),
            const SizedBox(height: 26),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: LauncherComposer(
                activeModelName: activeModelName,
                availableModels: availableModels,
                isAutoEnabled: isAutoEnabled,
                showComputerAndFolder: true,
                onBrowseFolder: onBrowseFolder,
                onSubmitPrompt: onSubmitPrompt,
                onSelectModel: onSelectModel,
                onToggleAuto: onToggleAuto,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _selectorsAndRepos() => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12, bottom: 6),
              child: SvgPicture.asset(
                'assets/icons/otto_logo_empty.svg',
                width: 40,
                height: 42,
              ),
            ),
          ),
          _selectorCard(
            label: selectedRepo ?? 'Choose repository',
            trailing: SvgPicture.asset(
              'assets/icons/icon_chevd.svg',
              width: 14,
              height: 14,
            ),
            items: [
              for (final r in recentRepos)
                PopupMenuItem(
                  value: r,
                  child: Text(r, style: const TextStyle(fontSize: 12)),
                ),
              const PopupMenuItem(
                value: '__browse__',
                child: Text(
                  'Browse folder...',
                  style: TextStyle(fontSize: 12, color: OttoColors.accentCyan),
                ),
              ),
            ],
            onSelected: (v) =>
                v == '__browse__' ? onBrowseFolder() : onSelectRepo(v),
          ),
          const SizedBox(height: 12),
          _selectorCard(
            label: selectedBranch ?? 'Choose base branch',
            inlineHint: selectedBranch == null ? 'Needed to start' : null,
            trailing: selectedBranch != null
                ? SvgPicture.asset(
                    'assets/icons/icon_chevd.svg',
                    width: 14,
                    height: 14,
                  )
                : null,
            items: [
              for (final b in branches)
                PopupMenuItem(
                  value: b,
                  child: Text(b, style: const TextStyle(fontSize: 12)),
                ),
            ],
            onSelected: onSelectBranch,
          ),
          const SizedBox(height: 42),
          Text(
            'Ready to slice',
            style: OttoTypography.inter(
              size: 12,
              weight: FontWeight.w500,
              color: OttoColors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          if (readyRepos.isEmpty)
            _emptyRepoRow()
          else
            for (final r in readyRepos) _repoRow(r),
        ],
      );

  Widget _emptyRepoRow() => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: OttoColors.raisedRow,
          borderRadius: BorderRadius.circular(OttoRadii.repoRow),
          border: Border.all(color: OttoColors.border, width: 1),
        ),
        child: Row(
          children: [
            SvgPicture.asset(
              'assets/icons/icon_folder.svg',
              width: 16,
              height: 16,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Open a repository folder',
                style: OttoTypography.inter(
                  size: 12,
                  color: OttoColors.textSecondary,
                ),
              ),
            ),
            _PillButton(label: 'Browse', onTap: onBrowseFolder),
          ],
        ),
      );

  Widget _repoRow(LauncherRepoStatus r) {
    final sub = r.changeCount > 0
        ? '${r.changeCount} changes · +${r.additions} −${r.deletions}'
        : 'Up to date';
    return Container(
      height: 52,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: OttoColors.raisedRow,
        borderRadius: BorderRadius.circular(OttoRadii.repoRow),
        border: Border.all(color: OttoColors.border, width: 1),
      ),
      child: Row(
        children: [
          SvgPicture.asset(
            'assets/icons/icon_folder.svg',
            width: 16,
            height: 16,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.name,
                  style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w500,
                    color: OttoColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: OttoTypography.inter(
                    size: 11,
                    weight: FontWeight.w400,
                    color: OttoColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          r.changeCount > 0
              ? _PillButton(
                  label: 'Slice',
                  onTap: () => onSliceRepo?.call(r),
                )
              : Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SvgPicture.asset(
                    'assets/icons/icon_check.svg',
                    width: 16,
                    height: 16,
                  ),
                ),
        ],
      ),
    );
  }

  Widget _selectorCard({
    required String label,
    String? inlineHint,
    Widget? trailing,
    required List<PopupMenuEntry<String>> items,
    required ValueChanged<String> onSelected,
  }) =>
      PopupMenuButton<String>(
        tooltip: label,
        color: OttoColors.surface,
        onSelected: onSelected,
        itemBuilder: (_) => items,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: OttoColors.surface,
            borderRadius: BorderRadius.circular(OttoRadii.dropdown),
            border: Border.all(color: OttoColors.border, width: 1),
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  label,
                  style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w500,
                    color: OttoColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (inlineHint != null) ...[
                const SizedBox(width: 16),
                Text(
                  inlineHint,
                  style: OttoTypography.inter(
                    size: 12,
                    weight: FontWeight.w400,
                    color: OttoColors.textMuted,
                  ),
                ),
              ],
              const Spacer(),
              if (trailing != null) trailing,
            ],
          ),
        ),
      );
}

class _PillButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const _PillButton({required this.label, required this.onTap});

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
        child: Container(
          width: 64,
          height: 28,
          decoration: BoxDecoration(
            color: _hovered ? OttoColors.hoverSurface : OttoColors.buttonBg,
            borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
          ),
          alignment: Alignment.center,
          child: Text(
            widget.label,
            style: OttoTypography.inter(
              size: 12,
              weight: FontWeight.w500,
              color: OttoColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
