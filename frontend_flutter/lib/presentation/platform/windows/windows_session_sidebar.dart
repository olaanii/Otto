import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../core/storage/local_prompt_session_history.dart';
import 'windows_fluent_theme.dart';
import 'windows_session_search.dart';

/// Session entry rendered in [WindowsSessionSidebar].
class LauncherSessionItem {
  final String id;
  final String title;
  final String subtitle;
  final String group;
  final String timeLabel;
  final bool isRunning;
  final String? repositoryPath;
  final String? branch;
  final String? prompt;
  final List<String> promptHistory;
  final LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot;
  final String searchText;
  const LauncherSessionItem({
    required this.id,
    required this.title,
    required this.subtitle,
    this.group = 'Today',
    this.timeLabel = '',
    this.isRunning = false,
    this.repositoryPath,
    this.branch,
    this.prompt,
    this.promptHistory = const [],
    this.selectedScopeSnapshot,
    this.searchText = '',
  });
}

/// Left session sidebar matching Figma frames 254:181, 254:310, 259:1741.
class WindowsSessionSidebar extends StatefulWidget {
  final String userName;
  final String? selectedSessionId;
  final String? currentRepositoryPath;
  final String? currentBranch;
  final String activeNav;
  final List<LauncherSessionItem> sessions;
  final ValueChanged<LauncherSessionItem>? onSelectSession;
  final Future<void> Function()? onSearch;
  final VoidCallback onNewSession;
  final VoidCallback onOpenSettings;
  final ValueChanged<String>? onMoreAction;
  final VoidCallback? onAccountTap;
  final Set<String> visibleShortcuts;

  const WindowsSessionSidebar({
    super.key,
    required this.userName,
    this.selectedSessionId,
    this.currentRepositoryPath,
    this.currentBranch,
    this.activeNav = 'new',
    this.sessions = const [],
    this.onSelectSession,
    this.onSearch,
    required this.onNewSession,
    required this.onOpenSettings,
    this.onMoreAction,
    this.onAccountTap,
    this.visibleShortcuts = const {
      'diffs',
      'stacks',
      'checks',
      'publish',
      'sync',
      'agents'
    },
  });

  @override
  State<WindowsSessionSidebar> createState() => _WindowsSessionSidebarState();
}

Future<LauncherSessionItem?> showSessionSearch(BuildContext context,
    List<LauncherSessionItem> sessions, String? path, String? branch) {
  return showDialog<LauncherSessionItem>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.59),
    builder: (_) => WindowsSessionSearch(
      sessions: sessions,
      currentRepositoryPath: path,
      currentBranch: branch,
    ),
  );
}

class _WindowsSessionSidebarState extends State<WindowsSessionSidebar> {
  bool _searching = false;
  bool? _historyExpandedOverride;

  bool _historyExpandedForHeight(double height) =>
      _historyExpandedOverride ?? height >= 660;

  Future<void> _openSearch() async {
    if (_searching) return;
    setState(() => _searching = true);
    try {
      final search = widget.onSearch;
      if (search != null) {
        await search();
        return;
      }
      final selected = await showSessionSearch(context, widget.sessions,
          widget.currentRepositoryPath, widget.currentBranch);
      if (mounted && selected != null) widget.onSelectSession?.call(selected);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial =
        widget.userName.isNotEmpty ? widget.userName[0].toUpperCase() : 'O';
    final filtered = widget.sessions;
    final groups = <String>[];
    for (final session in filtered) {
      if (!groups.contains(session.group)) groups.add(session.group);
    }

    return Container(
      width: 272,
      decoration: const BoxDecoration(
        color: OttoColors.windowBg,
        border: Border(right: BorderSide(color: OttoColors.border, width: 1)),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final compactHeight = constraints.maxHeight < 620;
        final historyExpanded =
            _historyExpandedForHeight(constraints.maxHeight);
        final footerHeight = compactHeight ? 50.0 : 54.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  // Keep product identity in the window bar. Core workspace
                  // destinations stay together at the top of the sidebar.
                  SizedBox(height: compactHeight ? 7 : 11),
                  _NavItemButton(
                    svgAsset: 'assets/icons/icon_plus.svg',
                    label: 'New',
                    active: widget.activeNav == 'new',
                    boldWhenActive: true,
                    onTap: widget.onNewSession,
                  ),
                  SizedBox(height: compactHeight ? 0 : 4),
                  _NavItemButton(
                    svgAsset: 'assets/icons/icon_search.svg',
                    label: 'Search',
                    active: _searching,
                    onTap: _openSearch,
                  ),
                  const SizedBox(height: 5),
                  for (final entry in const {
                    'diffs': 'Working changes',
                    'stacks': 'Commit stack',
                    'checks': 'Checks',
                    'publish': 'Review & publish',
                    'sync': 'Sync & recovery',
                    'agents': 'Connected editors',
                  }.entries.where(
                      (entry) => widget.visibleShortcuts.contains(entry.key)))
                    _workspaceShortcut(entry.key, entry.value),
                  if (widget.onMoreAction != null) _moreNavMenu(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 3),
                    child: Container(height: 1, color: OttoColors.border),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        10, compactHeight ? 3 : 6, 10, compactHeight ? 2 : 4),
                    child: _SidebarAction(
                      label: 'Session history, ${filtered.length} sessions',
                      selected: historyExpanded,
                      onTap: () => setState(
                          () => _historyExpandedOverride = !historyExpanded),
                      child: SizedBox(
                        height: 30,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Row(children: [
                            SvgPicture.asset('assets/icons/icon_term.svg',
                                width: 14,
                                height: 14,
                                colorFilter: const ColorFilter.mode(
                                    OttoColors.textMuted, BlendMode.srcIn)),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text('Recent sessions',
                                    style: OttoTypography.inter(
                                        size: 11,
                                        weight: FontWeight.w600,
                                        color: OttoColors.textMuted))),
                            Text('${filtered.length}',
                                style: OttoTypography.inter(
                                    size: 10,
                                    weight: FontWeight.w500,
                                    color: OttoColors.textMuted)),
                            const SizedBox(width: 5),
                            SvgPicture.asset(
                                historyExpanded
                                    ? 'assets/icons/icon_back.svg'
                                    : 'assets/icons/icon_fwd.svg',
                                width: 12,
                                height: 12,
                                colorFilter: const ColorFilter.mode(
                                    OttoColors.textMuted, BlendMode.srcIn)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  if (historyExpanded)
                    if (filtered.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 15, vertical: 8),
                        child: Text(
                          'No previous sessions yet',
                          style: OttoTypography.inter(
                              size: 11, color: OttoColors.textMuted),
                        ),
                      )
                    else
                      for (var gi = 0; gi < groups.length; gi++) ...[
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            15,
                            gi == 0 ? 0 : (compactHeight ? 6 : 12),
                            15,
                            compactHeight ? 3 : 6,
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
                        for (final s
                            in filtered.where((i) => i.group == groups[gi]))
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
              height: footerHeight,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: const BoxDecoration(
                border:
                    Border(top: BorderSide(color: OttoColors.border, width: 1)),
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
                    child: Semantics(
                      button: widget.onAccountTap != null,
                      label: '${widget.userName}, Local daemon, account menu',
                      child: _SidebarAction(
                        onTap: widget.onAccountTap,
                        label: '${widget.userName}, Local daemon account menu',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 5, horizontal: 4),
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
                    ),
                  ),
                  const SizedBox(width: 3),
                  Tooltip(
                    message: 'Settings',
                    child: _SidebarAction(
                      label: 'Settings',
                      onTap: widget.onOpenSettings,
                      child: SizedBox(
                        width: 30,
                        height: 30,
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/icons/icon_gear.svg',
                            width: 15,
                            height: 15,
                            colorFilter: const ColorFilter.mode(
                                OttoColors.textMuted, BlendMode.srcIn),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _workspaceShortcut(String route, String label) {
    final selected = !_searching && widget.activeNav == route;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: _SidebarAction(
        onTap: () => widget.onMoreAction?.call(route),
        selected: selected,
        label: label,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: selected ? const Color(0xff26343a) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? const Border(
                    left: BorderSide(color: OttoColors.accentCyan, width: 2))
                : null,
          ),
          child: Row(children: [
            SvgPicture.asset(_workspaceIcon(route),
                width: 16,
                height: 16,
                colorFilter: ColorFilter.mode(
                    selected ? OttoColors.accentCyan : OttoColors.textMuted,
                    BlendMode.srcIn)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OttoTypography.inter(
                  size: 12,
                  weight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected
                      ? OttoColors.textPrimary
                      : OttoColors.textSecondary,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  String _workspaceIcon(String route) => switch (route) {
        'diffs' => 'assets/icons/icon_inspect_diff.svg',
        'stacks' => 'assets/icons/icon_layers_nav.svg',
        'checks' => 'assets/icons/icon_check.svg',
        'publish' => 'assets/icons/icon_fwd.svg',
        'sync' => 'assets/icons/icon_back.svg',
        'sessions' => 'assets/icons/icon_term.svg',
        'agents' => 'assets/icons/icon_laptop.svg',
        'settings' => 'assets/icons/icon_gear.svg',
        _ => 'assets/icons/icon_info.svg',
      };

  Widget _moreNavMenu() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: _SidebarMoreMenu(
          active: widget.activeNav == 'more',
          onSelected: widget.onMoreAction,
          child: Semantics(
            button: true,
            label: 'More actions',
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                  color: widget.activeNav == 'more'
                      ? OttoColors.surface
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(OttoRadii.navItem)),
              child: Row(
                children: [
                  SvgPicture.asset('assets/icons/icon_more.svg',
                      width: 16, height: 16),
                  const SizedBox(width: 12),
                  Text(
                    'More',
                    style: OttoTypography.inter(
                      size: 13,
                      weight: FontWeight.w400,
                      color: widget.activeNav == 'more'
                          ? OttoColors.textPrimary
                          : OttoColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _SidebarMoreMenu extends StatefulWidget {
  const _SidebarMoreMenu(
      {required this.child, required this.active, required this.onSelected});
  final Widget child;
  final bool active;
  final ValueChanged<String>? onSelected;

  @override
  State<_SidebarMoreMenu> createState() => _SidebarMoreMenuState();
}

class _SidebarMoreMenuState extends State<_SidebarMoreMenu> {
  final _anchor = GlobalKey();
  bool _open = false;
  bool _focused = false;

  Future<void> _toggle() async {
    if (_open || widget.onSelected == null) return;
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    const panelWidth = 212.0;
    // Four compact actions and one divider. Keep the flyout aligned with the
    // More row without reserving space for entries that are not present.
    const panelHeight = 210.0;
    setState(() => _open = true);
    final route = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss more workspace views',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 90),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          alignment: Alignment.topLeft,
          scale: Tween<double>(begin: .97, end: 1).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
      pageBuilder: (context, _, __) {
        final size = MediaQuery.sizeOf(context);
        final opensToRight = size.width - rect.right >= panelWidth + 18;
        final left = opensToRight
            ? rect.right + 8
            : rect.left.clamp(10.0, size.width - panelWidth - 10);
        final top = opensToRight
            ? (rect.top - 4).clamp(8.0, size.height - panelHeight - 8)
            : (rect.bottom + 5).clamp(8.0, size.height - panelHeight - 8);
        return Stack(children: [
          Positioned(
            left: left,
            top: top,
            width: panelWidth,
            child: _SidebarMenuPanel(
              entries: const [
                ('sessions', 'Agent chat', 'assets/icons/icon_term.svg'),
                ('rebase', 'Rebase Playground', 'assets/icons/icon_layers.svg'),
                ('', '', ''),
                (
                  'switch-branch',
                  'Switch branch…',
                  'assets/icons/launcher_branch_figma.svg'
                ),
                ('open', 'Open Repository…', 'assets/icons/icon_folder.svg'),
                ('', '', ''),
                (
                  'customize-sidebar',
                  'Customize sidebar',
                  'assets/icons/icon_gear.svg'
                ),
              ],
            ),
          ),
        ]);
      },
    );
    if (mounted) setState(() => _open = false);
    if (route != null) widget.onSelected?.call(route);
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: _open,
        label: 'More actions',
        child: FocusableActionDetector(
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
              _toggle();
              return null;
            }),
          },
          child: MouseRegion(
            onEnter: (_) => setState(() {}),
            child: GestureDetector(
              key: _anchor,
              behavior: HitTestBehavior.opaque,
              onTap: _toggle,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(OttoRadii.navItem),
                  color: _focused || _open
                      ? OttoColors.mainBg
                      : widget.active
                          ? OttoColors.surface
                          : Colors.transparent,
                  border: _focused
                      ? Border.all(color: OttoColors.accentCyan)
                      : null,
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      );
}

class _SidebarMenuPanel extends StatelessWidget {
  const _SidebarMenuPanel({required this.entries});
  final List<(String, String, String)> entries;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: const Color(0xff232427),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xff414348)),
          boxShadow: const [
            BoxShadow(
                color: Color(0x65000000), blurRadius: 24, offset: Offset(0, 8))
          ],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final entry in entries)
            if (entry.$1.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Divider(height: 1, color: OttoColors.border),
              )
            else
              _SidebarAction(
                label: entry.$2,
                onTap: () => Navigator.pop(context, entry.$1),
                child: SizedBox(
                  height: 36,
                  child: Row(children: [
                    SvgPicture.asset(entry.$3,
                        width: 16,
                        height: 16,
                        colorFilter: const ColorFilter.mode(
                            OttoColors.textMuted, BlendMode.srcIn)),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(entry.$2,
                          overflow: TextOverflow.ellipsis,
                          style: OttoTypography.inter(
                              size: 12, color: OttoColors.textPrimary)),
                    ),
                  ]),
                ),
              ),
        ]),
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
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final fg =
        widget.active ? OttoColors.textPrimary : OttoColors.textSecondary;

    return Semantics(
      button: true,
      selected: widget.active,
      label: widget.label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: FocusableActionDetector(
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
              widget.onTap();
              return null;
            }),
          },
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Container(
                height: widget.boldWhenActive ? 36 : 34,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: widget.active
                      ? const Color(0xff292d34)
                      : (_hovered ? OttoColors.mainBg : Colors.transparent),
                  borderRadius: BorderRadius.circular(OttoRadii.navItem),
                  border: Border.all(
                      color: _focused
                          ? OttoColors.accentCyan
                          : widget.active
                              ? const Color(0xff424752)
                              : Colors.transparent),
                ),
                child: Row(
                  children: [
                    SvgPicture.asset(widget.svgAsset,
                        width: 16,
                        height: 16,
                        colorFilter: ColorFilter.mode(
                            widget.active ? OttoColors.accentCyan : fg,
                            BlendMode.srcIn)),
                    const SizedBox(width: 12),
                    Text(widget.label,
                        style: OttoTypography.inter(
                            size: 13,
                            weight: widget.active && widget.boldWhenActive
                                ? FontWeight.w500
                                : FontWeight.w400,
                            color: fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A low chrome, keyboard reachable interaction surface for Otto navigation.
class _SidebarAction extends StatefulWidget {
  const _SidebarAction({
    required this.child,
    required this.label,
    this.onTap,
    this.selected = false,
  });

  final Widget child;
  final String label;
  final VoidCallback? onTap;
  final bool selected;

  @override
  State<_SidebarAction> createState() => _SidebarActionState();
}

class _SidebarActionState extends State<_SidebarAction> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      button: enabled,
      enabled: enabled,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor:
            enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            decoration: BoxDecoration(
              color: widget.selected
                  ? const Color(0xff26343a)
                  : (_hovered || _focused
                      ? OttoColors.mainBg
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(OttoRadii.navItem),
              border:
                  _focused ? Border.all(color: OttoColors.accentCyan) : null,
            ),
            child: widget.child,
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
  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Padding(
      padding: const EdgeInsets.fromLTRB(7, 0, 7, 4),
      child: _SidebarAction(
        onTap: widget.onTap,
        selected: widget.selected,
        label: '${s.title}, ${s.subtitle}',
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: widget.selected ? OttoColors.surface : Colors.transparent,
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
                        weight:
                            widget.selected ? FontWeight.w500 : FontWeight.w400,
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
    );
  }
}
