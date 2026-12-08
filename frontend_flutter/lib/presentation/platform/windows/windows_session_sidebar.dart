import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';

/// Session entry rendered in [WindowsSessionSidebar].
class LauncherSessionItem {
  final String id;
  final String title;
  final String subtitle;
  final String group;
  final String timeLabel;
  final bool isRunning;
  const LauncherSessionItem({
    required this.id,
    required this.title,
    required this.subtitle,
    this.group = 'Today',
    this.timeLabel = '',
    this.isRunning = false,
  });
}

/// Left session sidebar matching Figma frames 254:181, 254:310, 259:1741.
class WindowsSessionSidebar extends StatefulWidget {
  final String userName;
  final String? selectedSessionId;
  final String activeNav; // 'new', 'rules', 'none'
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
    this.activeNav = 'new',
    this.sessions = const [],
    this.onSelectSession,
    required this.onNewSession,
    required this.onOpenRules,
    required this.onOpenSettings,
    this.onMoreAction,
    this.onAccountTap,
  });

  @override
  State<WindowsSessionSidebar> createState() => _WindowsSessionSidebarState();
}

class _WindowsSessionSidebarState extends State<WindowsSessionSidebar> {
  bool _searching = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final initial =
        widget.userName.isNotEmpty ? widget.userName[0].toUpperCase() : 'O';
    final filtered = _query.isEmpty
        ? widget.sessions
        : widget.sessions
            .where((s) => '${s.title} ${s.subtitle}'
                .toLowerCase()
                .contains(_query.toLowerCase()))
            .toList();
    final groups = filtered.map((s) => s.group).toSet().toList();

    return Container(
      width: 285,
      decoration: const BoxDecoration(
        color: OttoColors.windowBg,
        border: Border(right: BorderSide(color: OttoColors.border, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 15),
          _NavItemButton(
            svgAsset: 'assets/icons/icon_plus.svg',
            label: 'New',
            active: widget.activeNav == 'new',
            boldWhenActive: true,
            onTap: widget.onNewSession,
          ),
          const SizedBox(height: 10),
          _NavItemButton(
            svgAsset: 'assets/icons/icon_search.svg',
            label: 'Search',
            active: _searching,
            onTap: () => setState(() {
              _searching = !_searching;
              if (!_searching) _query = '';
            }),
          ),
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                style: OttoTypography.inter(size: 12, color: OttoColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Filter sessions...',
                  hintStyle: OttoTypography.inter(size: 12, color: OttoColors.textMuted),
                  isDense: true,
                  filled: true,
                  fillColor: OttoColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OttoRadii.chip),
                    borderSide: const BorderSide(color: OttoColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OttoRadii.chip),
                    borderSide: const BorderSide(color: OttoColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OttoRadii.chip),
                    borderSide: const BorderSide(color: OttoColors.accentCyan),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 2),
          _NavItemButton(
            svgAsset: 'assets/icons/icon_layers_nav.svg',
            label: 'Slicing rules',
            active: widget.activeNav == 'rules',
            onTap: widget.onOpenRules,
          ),
          const SizedBox(height: 2),
          _moreNavMenu(),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 18, 15, 10),
            child: Text(
              'Sessions',
              style: OttoTypography.inter(
                size: 12,
                weight: FontWeight.w500,
                color: OttoColors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                    child: Text(
                      'No stack sessions yet',
                      style: OttoTypography.inter(size: 11, color: OttoColors.textMuted),
                    ),
                  )
                : ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      for (var gi = 0; gi < groups.length; gi++) ...[
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            15,
                            gi == 0 ? 0 : 12,
                            15,
                            6,
                          ),
                          child: Text(
                            groups[gi],
                            style: OttoTypography.inter(
                              size: 11,
                              weight: FontWeight.w400,
                              color: OttoColors.textMuted,
                            ),
                          ),
                        ),
                        for (final s in filtered.where((i) => i.group == groups[gi]))
                          _SessionTile(
                            session: s,
                            selected: widget.selectedSessionId == s.id,
                            onTap: () => widget.onSelectSession?.call(s),
                          ),
                      ],
                    ],
                  ),
          ),
          Container(
            height: 49,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: OttoColors.border, width: 1)),
            ),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(
                    color: OttoColors.avatarPurple,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: OttoTypography.inter(
                      size: 12,
                      weight: FontWeight.w600,
                      color: OttoColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: widget.onAccountTap,
                    borderRadius: BorderRadius.circular(4),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: widget.userName,
                                  style: OttoTypography.inter(
                                    size: 13,
                                    weight: FontWeight.w500,
                                    color: OttoColors.textPrimary,
                                  ),
                                ),
                                TextSpan(
                                  text: ' · Local daemon',
                                  style: OttoTypography.inter(
                                    size: 12,
                                    weight: FontWeight.w400,
                                    color: OttoColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        SvgPicture.asset(
                          'assets/icons/icon_chevd.svg',
                          width: 14,
                          height: 14,
                        ),
                      ],
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Settings',
                  child: InkWell(
                    onTap: widget.onOpenSettings,
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: Center(
                        child: SvgPicture.asset(
                          'assets/icons/icon_gear.svg',
                          width: 16,
                          height: 16,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _moreNavMenu() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: PopupMenuButton<String>(
          tooltip: 'Workspace views',
          offset: const Offset(12, 34),
          color: OttoColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OttoRadii.chip),
            side: const BorderSide(color: OttoColors.border),
          ),
          onSelected: (value) => widget.onMoreAction?.call(value),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'stacks', child: Text('Stacked PRs', style: TextStyle(fontSize: 12))),
            PopupMenuItem(value: 'diffs', child: Text('Working Changes & Diffs', style: TextStyle(fontSize: 12))),
            PopupMenuItem(value: 'rebase', child: Text('Rebase Playground', style: TextStyle(fontSize: 12))),
            PopupMenuItem(value: 'agents', child: Text('AI Agents', style: TextStyle(fontSize: 12))),
            PopupMenuItem(value: 'sync', child: Text('Sync & Recovery', style: TextStyle(fontSize: 12))),
            PopupMenuDivider(),
            PopupMenuItem(value: 'open', child: Text('Open Repository...', style: TextStyle(fontSize: 12, color: OttoColors.accentCyan))),
          ],
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(OttoRadii.navItem)),
            child: Row(
              children: [
                SvgPicture.asset('assets/icons/icon_more.svg', width: 16, height: 16),
                const SizedBox(width: 12),
                Text(
                  'More',
                  style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w400,
                    color: OttoColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _NavItemButton extends StatefulWidget {
  final String svgAsset;
  final String label;
  final bool active;
  final bool boldWhenActive;
  final VoidCallback onTap;

  const _NavItemButton({
    required this.svgAsset,
    required this.label,
    required this.active,
    this.boldWhenActive = false,
    required this.onTap,
  });

  @override
  State<_NavItemButton> createState() => _NavItemButtonState();
}

class _NavItemButtonState extends State<_NavItemButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.active
        ? OttoColors.surface
        : (_hovered ? OttoColors.mainBg : Colors.transparent);
    final fg = widget.active ? OttoColors.textPrimary : OttoColors.textSecondary;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(OttoRadii.navItem),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(OttoRadii.navItem),
            ),
            child: Row(
              children: [
                SvgPicture.asset(
                  widget.svgAsset,
                  width: 16,
                  height: 16,
                  colorFilter: ColorFilter.mode(fg, BlendMode.srcIn),
                ),
                const SizedBox(width: 12),
                Text(
                  widget.label,
                  style: OttoTypography.inter(
                    size: 13,
                    weight: widget.active && widget.boldWhenActive
                        ? FontWeight.w500
                        : FontWeight.w400,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionTile extends StatefulWidget {
  final LauncherSessionItem session;
  final bool selected;
  final VoidCallback onTap;

  const _SessionTile({
    required this.session,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SessionTile> createState() => _SessionTileState();
}

class _SessionTileState extends State<_SessionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final bg = widget.selected
        ? OttoColors.surface
        : (_hovered ? OttoColors.mainBg : Colors.transparent);

    return Padding(
      padding: const EdgeInsets.fromLTRB(7, 0, 7, 4),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(OttoRadii.navItem),
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(OttoRadii.navItem),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.title,
                        style: OttoTypography.inter(
                          size: 13,
                          weight: widget.selected
                              ? FontWeight.w500
                              : FontWeight.w400,
                          color: widget.selected
                              ? OttoColors.textPrimary
                              : OttoColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.subtitle,
                        style: OttoTypography.inter(
                          size: 11,
                          weight: FontWeight.w400,
                          color: OttoColors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (s.isRunning)
                  SvgPicture.asset(
                    'assets/icons/icon_spin.svg',
                    width: 14,
                    height: 14,
                  )
                else if (s.timeLabel.isNotEmpty)
                  Text(
                    s.timeLabel,
                    style: OttoTypography.inter(
                      size: 11,
                      weight: FontWeight.w400,
                      color: OttoColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
