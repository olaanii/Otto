import 'package:flutter/material.dart';
import 'windows_launcher_composer.dart';

/// Repository status row displayed in [WindowsSessionLauncher].
class LauncherRepoStatus {
  final String name;
  final String path;
  final int changeCount;
  final int additions;
  final int deletions;
  const LauncherRepoStatus({required this.name, required this.path, this.changeCount = 0, this.additions = 0, this.deletions = 0});
}

/// Main canvas for Figma node 210:422 ("3 · Session launcher — Claude Code pattern").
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
      color: const Color(0xFF202020),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: _selectorsAndRepos(),
          ),
          const SizedBox(height: 24),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: LauncherComposer(
              activeModelName: activeModelName, availableModels: availableModels, isAutoEnabled: isAutoEnabled,
              onBrowseFolder: onBrowseFolder, onSubmitPrompt: onSubmitPrompt, onSelectModel: onSelectModel, onToggleAuto: onToggleAuto,
            ),
          ),
        ]),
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
                  child: Image.asset('assets/images/otto_logo.png', width: 40, height: 42, filterQuality: FilterQuality.high, errorBuilder: (_, __, ___) => const SizedBox(width: 40, height: 42)),
                ),
              ),
              _selectorCard(
                label: selectedRepo ?? 'Choose repository',
                trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xFFB3B3B3)),
                items: [for (final r in recentRepos) PopupMenuItem(value: r, child: Text(r, style: const TextStyle(fontSize: 12))), const PopupMenuItem(value: '__browse__', child: Text('Browse folder...', style: TextStyle(fontSize: 12, color: Color(0xFF60CDFF))))],
                onSelected: (v) => v == '__browse__' ? onBrowseFolder() : onSelectRepo(v),
              ),
              const SizedBox(height: 12),
              _selectorCard(
                label: selectedBranch ?? 'Choose base branch',
                trailing: selectedBranch == null ? const Text('Needed to start', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 12)) : const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xFFB3B3B3)),
                items: [for (final b in branches) PopupMenuItem(value: b, child: Text(b, style: const TextStyle(fontSize: 12)))],
                onSelected: onSelectBranch,
              ),
              const SizedBox(height: 42),
              const Text('Ready to slice', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 12, fontWeight: FontWeight.w500)),
              const SizedBox(height: 12),
              if (readyRepos.isEmpty) _emptyRepoRow() else for (final r in readyRepos) _repoRow(r),
            ],
          );

  Widget _emptyRepoRow() => Container(
        height: 52, padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(color: const Color(0xFF2F2F2F), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFF3A3A3A))),
        child: Row(children: [const Icon(Icons.folder_outlined, size: 16, color: Color(0xFFB3B3B3)), const SizedBox(width: 10), const Expanded(child: Text('Open a repository folder', style: TextStyle(color: Color(0xFFB3B3B3), fontSize: 12))), _pillButton('Browse', onBrowseFolder)]),
      );

  Widget _repoRow(LauncherRepoStatus r) {
    final sub = r.changeCount > 0 ? '${r.changeCount} changes · +${r.additions} −${r.deletions}' : 'Up to date';
    return Container(
      height: 52, margin: const EdgeInsets.only(bottom: 4), padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: const Color(0xFF2F2F2F), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFF3A3A3A))),
      child: Row(children: [
        const Icon(Icons.folder_outlined, size: 16, color: Color(0xFFB3B3B3)),
        const SizedBox(width: 10),
        Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis), Text(sub, style: const TextStyle(color: Color(0xFFB3B3B3), fontSize: 11), overflow: TextOverflow.ellipsis)])),
        const SizedBox(width: 8),
        r.changeCount > 0 ? _pillButton('Slice', () => onSliceRepo?.call(r)) : const Icon(Icons.check_rounded, size: 16, color: Color(0xFF6CCB5F)),
      ]),
    );
  }

  Widget _pillButton(String label, VoidCallback onTap) => InkWell(
        onTap: onTap, borderRadius: BorderRadius.circular(6),
        child: Container(width: 64, height: 28, decoration: BoxDecoration(color: const Color(0xFF3A3A3A), borderRadius: BorderRadius.circular(6)), alignment: Alignment.center, child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500))),
      );

  Widget _selectorCard({required String label, required Widget trailing, required List<PopupMenuEntry<String>> items, required ValueChanged<String> onSelected}) => PopupMenuButton<String>(
        tooltip: label, color: const Color(0xFF2B2B2B), onSelected: onSelected, itemBuilder: (_) => items,
        child: Container(
          height: 40, padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: const Color(0xFF2B2B2B), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFF3A3A3A))),
          child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis)), trailing]),
        ),
      );
}
