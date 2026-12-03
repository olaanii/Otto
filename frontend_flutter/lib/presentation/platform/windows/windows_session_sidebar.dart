import 'package:flutter/material.dart';

/// Session entry rendered in [WindowsSessionSidebar].
class LauncherSessionItem {
  final String id;
  final String title;
  final String subtitle;
  final String group;
  final String timeLabel;
  final bool isRunning;
  const LauncherSessionItem({required this.id, required this.title, required this.subtitle, this.group = 'Today', this.timeLabel = '', this.isRunning = false});
}

/// Left session sidebar for Figma node 210:422 ("3 · Session launcher").
class WindowsSessionSidebar extends StatelessWidget {
  final String userName;
  final String? selectedSessionId;
  final List<LauncherSessionItem> sessions;
  final ValueChanged<LauncherSessionItem>? onSelectSession;
  final VoidCallback onNewSession;
  final VoidCallback onOpenRules;
  final VoidCallback onOpenSettings;
  final ValueChanged<String>? onMoreAction;
  final VoidCallback? onAccountTap;

  const WindowsSessionSidebar({
    super.key,
    required this.userName,
    this.selectedSessionId,
    this.sessions = const [],
    this.onSelectSession,
    required this.onNewSession,
    required this.onOpenRules,
    required this.onOpenSettings,
    this.onMoreAction,
    this.onAccountTap,
  });

  @override
  Widget build(BuildContext context) {
    final initial = userName.isNotEmpty ? userName[0].toUpperCase() : 'O';
    return Container(
      width: 284,
      decoration: const BoxDecoration(color: Color(0xFF1B1B1B), border: Border(right: BorderSide(color: Color(0xFF3A3A3A)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 15),
          _navItem(Icons.add_rounded, 'New', active: selectedSessionId == null, onTap: onNewSession),
          _navItem(Icons.search_rounded, 'Search', onTap: () => onMoreAction?.call('search')),
          _navItem(Icons.layers_outlined, 'Slicing rules', onTap: onOpenRules),
          _navItem(Icons.more_horiz_rounded, 'More', onTap: () => onMoreAction?.call('more')),
          const Padding(padding: EdgeInsets.fromLTRB(15, 18, 15, 6), child: Text('Sessions', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 12, fontWeight: FontWeight.w500))),
          Expanded(child: _buildSessionList(sessions)),
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF3A3A3A)))),
            child: Row(children: [
              CircleAvatar(radius: 13, backgroundColor: const Color(0xFF7C3AED), child: Text(initial, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))),
              const SizedBox(width: 8),
              Expanded(child: InkWell(onTap: onAccountTap, child: Row(children: [
                Flexible(child: Text.rich(TextSpan(children: [TextSpan(text: userName, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)), const TextSpan(text: ' · Local daemon', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 12))]), maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: Color(0xFF8A8A8A)),
              ]))),
              IconButton(icon: const Icon(Icons.settings_outlined, size: 16, color: Color(0xFF8A8A8A)), tooltip: 'Settings', onPressed: onOpenSettings, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 28, minHeight: 28)),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionList(List<LauncherSessionItem> items) {
    if (items.isEmpty) return const Padding(padding: EdgeInsets.symmetric(horizontal: 15, vertical: 8), child: Text('No stack sessions yet', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 11)));
    final groups = items.map((s) => s.group).toSet().toList();
    return ListView(padding: EdgeInsets.zero, children: [
      for (final g in groups) ...[
        Padding(padding: const EdgeInsets.fromLTRB(15, 8, 15, 6), child: Text(g, style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 11))),
        for (final s in items.where((i) => i.group == g)) _sessionTile(s),
      ],
    ]);
  }

  Widget _sessionTile(LauncherSessionItem s) {
    final selected = selectedSessionId == s.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      child: InkWell(onTap: () => onSelectSession?.call(s), borderRadius: BorderRadius.circular(8), child: Container(
        height: 46, padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: selected ? const Color(0xFF2B2B2B) : Colors.transparent, borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title, style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: selected ? FontWeight.w500 : FontWeight.w400), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(s.subtitle, style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: 8),
          if (s.isRunning) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8, color: Color(0xFF60CDFF)))
          else if (s.timeLabel.isNotEmpty) Text(s.timeLabel, style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 11)),
        ]),
      )),
    );
  }

  Widget _navItem(IconData icon, String label, {bool active = false, VoidCallback? onTap}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: Container(
          height: 32, padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: active ? const Color(0xFF2B2B2B) : Colors.transparent, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [Icon(icon, size: 16, color: active ? Colors.white : const Color(0xFFB3B3B3)), const SizedBox(width: 12), Text(label, style: TextStyle(color: active ? Colors.white : const Color(0xFFB3B3B3), fontSize: 13, fontWeight: active ? FontWeight.w500 : FontWeight.w400))]),
        )),
      );
}
