import 'package:flutter/material.dart';

/// Main canvas for Figma node 210:422 ("3 · Session launcher — Claude Code pattern").
class WindowsSessionLauncher extends StatelessWidget {
  final String? selectedRepo;
  final String? selectedBranch;
  final List<String> recentRepos;
  final List<String> branches;
  final ValueChanged<String> onSelectRepo;
  final ValueChanged<String> onSelectBranch;
  final VoidCallback onBrowseFolder;

  const WindowsSessionLauncher({
    super.key,
    this.selectedRepo,
    this.selectedBranch,
    this.recentRepos = const [],
    this.branches = const ['main', 'master', 'develop'],
    required this.onSelectRepo,
    required this.onSelectBranch,
    required this.onBrowseFolder,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF202020),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectorCard({required String label, required Widget trailing, required List<PopupMenuEntry<String>> items, required ValueChanged<String> onSelected}) => PopupMenuButton<String>(
        tooltip: label, color: const Color(0xFF2B2B2B), onSelected: onSelected, itemBuilder: (_) => items,
        child: Container(
          height: 40, padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: const Color(0xFF2B2B2B), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFF3A3A3A))),
          child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis)), trailing]),
        ),
      );
}
