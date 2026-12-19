import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';
import '../../../core/platform/window_manager_service.dart';
import 'windows_fluent_theme.dart';
import 'windows_title_bar_widgets.dart';

/// Authentic Windows 11 Custom Window Titlebar with caption controls,
/// Mica/Acrylic tint, drag region, double-click maximize, and app branding.
class WindowsTitleBar extends StatefulWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget>? customActions;
  final double height;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final VoidCallback? onOpenRepository;
  final VoidCallback? onCommandSearch;
  final VoidCallback? onToggleSidebar;
  final String? userInitials;
  final bool isSessionLauncher;
  final ValueChanged<bool>? onModeChanged;
  final String? sessionTitle;
  final bool showSessionTitle;
  final ValueChanged<String>? onMenuAction;

  const WindowsTitleBar({
    super.key,
    this.title = 'Otto',
    this.subtitle,
    this.leading,
    this.customActions,
    this.height = 32.0,
    this.onBack,
    this.onForward,
    this.onOpenRepository,
    this.onCommandSearch,
    this.onToggleSidebar,
    this.userInitials = 'OS',
    this.isSessionLauncher = true,
    this.onModeChanged,
    this.sessionTitle,
    this.showSessionTitle = true,
    this.onMenuAction,
  });

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  State<WindowsTitleBar> createState() => _WindowsTitleBarState();
}

class _WindowsTitleBarState extends State<WindowsTitleBar> with WindowListener {
  bool _isMaximized = false;
  final WindowManagerService _wm = WindowManagerService.instance;

  @override
  void initState() {
    super.initState();
    if (_wm.isDesktop) {
      windowManager.addListener(this);
      _checkMaximizedState();
    }
  }

  @override
  void dispose() {
    if (_wm.isDesktop) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _checkMaximizedState() async {
    if (!_wm.isDesktop) return;
    try {
      final isMax = await windowManager.isMaximized();
      if (mounted) setState(() => _isMaximized = isMax);
    } catch (_) {}
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _isMaximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _isMaximized = false);
  }

  @override
  void onWindowRestore() {
    if (mounted) setState(() => _isMaximized = false);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: widget.height,
      color: OttoColors.windowBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isVeryNarrow = constraints.maxWidth < 650;

          return Row(
            children: [
              // Left: Otto Logo & Titlebar Controls (Figma 254:181 / 254:310)
              Padding(
                padding: const EdgeInsets.only(left: 11.0, right: 5.0),
                child: widget.leading ??
                    SvgPicture.asset(
                      'assets/icons/otto_logo.svg',
                      width: 23,
                      height: 24,
                      fit: BoxFit.contain,
                    ),
              ),

              Semantics(
                button: true,
                label: 'Menu',
                child: Tooltip(
                    message: 'Menu',
                    excludeFromSemantics: true,
                    child: PopupMenuButton<String>(
                      tooltip: '',
                      offset: const Offset(0, 26),
                      color: OttoColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(OttoRadii.chip),
                        side: const BorderSide(color: OttoColors.border),
                      ),
                      onSelected: (value) {
                        if (value == 'open') {
                          widget.onOpenRepository?.call();
                        } else {
                          widget.onMenuAction?.call(value);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: 'open',
                            child: Text('Open Repository...',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'launcher',
                            child: Text('New Stack Session',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'stacks',
                            child: Text('Stacked PRs',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'diffs',
                            child: Text('Working Changes & Diffs',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'rebase',
                            child: Text('Rebase Playground',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'agents',
                            child: Text('AI Agents',
                                style: TextStyle(fontSize: 12))),
                        PopupMenuItem(
                            value: 'settings',
                            child: Text('Settings',
                                style: TextStyle(fontSize: 12))),
                      ],
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/icons/icon_menu.svg',
                            excludeFromSemantics: true,
                            width: 16,
                            height: 16,
                          ),
                        ),
                      ),
                    )),
              ),
              const SizedBox(width: 4),
              TitleNavArrow(
                svgAsset: 'assets/icons/icon_sidebar.svg',
                onPressed: widget.onToggleSidebar,
                tooltip: 'Toggle Sidebar',
              ),
              const SizedBox(width: 4),
              TitleNavArrow(
                svgAsset: 'assets/icons/icon_back.svg',
                onPressed: widget.onBack,
                tooltip: 'Back',
              ),
              const SizedBox(width: 4),
              TitleNavArrow(
                svgAsset: 'assets/icons/icon_fwd.svg',
                onPressed: widget.onForward,
                tooltip: 'Forward',
              ),

              if (widget.onModeChanged != null) ...[
                const SizedBox(width: 16),
                TitleModeSwitch(
                  isSessionLauncher: widget.isSessionLauncher,
                  onChanged: widget.onModeChanged!,
                ),
              ],

              if (!isVeryNarrow && widget.showSessionTitle) ...[
                if (widget.isSessionLauncher) ...[
                  const SizedBox(width: 30),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Text(
                      widget.sessionTitle ?? 'New stack session',
                      style: OttoTypography.inter(
                        size: 12,
                        weight: FontWeight.w400,
                        color: OttoColors.textMuted,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                ] else ...[
                  const SizedBox(width: 54),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            widget.sessionTitle ?? 'DAG model',
                            style: OttoTypography.inter(
                              size: 13,
                              weight: FontWeight.w500,
                              color: OttoColors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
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
                ],
              ],

              // Center: Flexible Draggable Area
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _wm.startDragging(),
                  onDoubleTap: () => _wm.maximizeOrRestore(),
                  child: const SizedBox.expand(),
                ),
              ),

              Padding(
                padding: const EdgeInsets.only(right: 10.0),
                child: TitleNavArrow(
                  svgAsset: 'assets/icons/icon_term_titlebar.svg',
                  onPressed: widget.onCommandSearch,
                  tooltip: 'Command Palette',
                ),
              ),

              // Custom Actions
              if (widget.customActions != null) ...widget.customActions!,

              // Right: Windows 11 Caption Buttons
              if (!kIsWeb &&
                  (Platform.isWindows || Platform.isMacOS || Platform.isLinux))
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CaptionButton(
                      tooltip: 'Minimize',
                      height: widget.height,
                      icon: const _MinimizeIcon(),
                      onPressed: () => _wm.minimize(),
                    ),
                    _CaptionButton(
                      tooltip: _isMaximized ? 'Restore Down' : 'Maximize',
                      height: widget.height,
                      icon: _isMaximized
                          ? const _RestoreIcon()
                          : const _MaximizeIcon(),
                      onPressed: () => _wm.maximizeOrRestore(),
                    ),
                    _CaptionButton(
                      tooltip:
                          _wm.closesToTray ? 'Hide in system tray' : 'Close',
                      height: widget.height,
                      isClose: true,
                      icon: const _CloseIcon(),
                      onPressed: () => _wm.close(),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Windows 11 Caption Button with precise hover physics.
class _CaptionButton extends StatefulWidget {
  final VoidCallback onPressed;
  final Widget icon;
  final double height;
  final bool isClose;
  final String tooltip;

  const _CaptionButton({
    required this.onPressed,
    required this.icon,
    required this.height,
    this.isClose = false,
    required this.tooltip,
  });

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Color bg;
    if (widget.isClose) {
      if (_isPressed) {
        bg = FluentMicaColors.closeButtonPressed;
      } else if (_isHovered) {
        bg = FluentMicaColors.closeButtonHover;
      } else {
        bg = Colors.transparent;
      }
    } else {
      if (_isPressed) {
        bg = isDark ? const Color(0x1AFFFFFF) : const Color(0x14000000);
      } else if (_isHovered) {
        bg = isDark
            ? FluentMicaColors.captionHoverDark
            : FluentMicaColors.captionHoverLight;
      } else {
        bg = Colors.transparent;
      }
    }

    final iconColor = (widget.isClose && _isHovered)
        ? Colors.white
        : (isDark
            ? FluentMicaColors.textPrimaryDark
            : FluentMicaColors.textPrimaryLight);

    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        waitDuration: const Duration(milliseconds: 700),
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() {
            _isHovered = false;
            _isPressed = false;
          }),
          child: GestureDetector(
            onTapDown: (_) => setState(() => _isPressed = true),
            onTapUp: (_) => setState(() => _isPressed = false),
            onTapCancel: () => setState(() => _isPressed = false),
            onTap: widget.onPressed,
            child: Container(
              width: 46,
              height: widget.height,
              color: bg,
              alignment: Alignment.center,
              child: IconTheme(
                data: IconThemeData(color: iconColor, size: 10),
                child: widget.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Segoe Fluent Icons Windows 11 Minimize glyph (`\uE921`).
class _MinimizeIcon extends StatelessWidget {
  const _MinimizeIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? OttoColors.textPrimary;
    return Text(
      '\uE921',
      style: TextStyle(
        fontFamily: 'Segoe Fluent Icons',
        fontSize: 10,
        height: 1.0,
        color: color,
      ),
    );
  }
}

/// Segoe Fluent Icons Windows 11 Maximize glyph (`\uE922`).
class _MaximizeIcon extends StatelessWidget {
  const _MaximizeIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? OttoColors.textPrimary;
    return Text(
      '\uE922',
      style: TextStyle(
        fontFamily: 'Segoe Fluent Icons',
        fontSize: 10,
        height: 1.0,
        color: color,
      ),
    );
  }
}

/// Segoe Fluent Icons Windows 11 Restore glyph (`\uE923`).
class _RestoreIcon extends StatelessWidget {
  const _RestoreIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? OttoColors.textPrimary;
    return Text(
      '\uE923',
      style: TextStyle(
        fontFamily: 'Segoe Fluent Icons',
        fontSize: 10,
        height: 1.0,
        color: color,
      ),
    );
  }
}

/// Segoe Fluent Icons Windows 11 Close glyph (`\uE8BB`).
class _CloseIcon extends StatelessWidget {
  const _CloseIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? OttoColors.textPrimary;
    return Text(
      '\uE8BB',
      style: TextStyle(
        fontFamily: 'Segoe Fluent Icons',
        fontSize: 10,
        height: 1.0,
        color: color,
      ),
    );
  }
}
