import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
    this.isSessionLauncher = false,
    this.onModeChanged,
    this.sessionTitle,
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
      decoration: const BoxDecoration(
        color: Color(0xFF1B1B1B),
        border: Border(
          bottom: BorderSide(
            color: Color(0xFF3A3A3A),
            width: 1,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 950;
          final isVeryNarrow = constraints.maxWidth < 650;

          return Row(
            children: [
              // Left: Otto Logo & Navigation Controls (Figma node 211:249)
              Padding(
                padding: const EdgeInsets.only(left: 11.0, right: 6.0),
                child: widget.leading ??
                    Image.asset(
                      'assets/images/otto_logo.png',
                      width: 23,
                      height: 24,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Container(
                        width: 23,
                        height: 24,
                        decoration: BoxDecoration(
                          color: const Color(0xFF60CDFF),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
              ),

              if (widget.title != 'Otto') ...[
                Text(
                  widget.title,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                ),
                const SizedBox(width: 6),
              ],
              if (widget.subtitle != null) ...[
                Flexible(
                  child: Text(
                    widget.subtitle!,
                    style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 11),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                const SizedBox(width: 6),
              ],

              if (widget.isSessionLauncher) ...[
                PopupMenuButton<String>(
                  tooltip: 'Menu',
                  offset: const Offset(0, 26),
                  color: const Color(0xFF2B2B2B),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'open', onTap: widget.onOpenRepository, child: const Text('Open Repository...', style: TextStyle(fontSize: 12))),
                    if (widget.onModeChanged != null)
                      PopupMenuItem(value: 'studio', onTap: () => widget.onModeChanged!(false), child: const Text('Switch to Studio Workspace', style: TextStyle(fontSize: 12))),
                  ],
                  child: const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.menu_rounded, size: 16, color: Color(0xFFCCCCCC))),
                ),
                TitleNavArrow(icon: Icons.view_sidebar_outlined, onPressed: widget.onToggleSidebar, tooltip: 'Toggle Sidebar'),
              ],

              TitleNavArrow(
                icon: Icons.chevron_left_rounded,
                onPressed: widget.onBack,
                tooltip: 'Back',
              ),
              TitleNavArrow(
                icon: Icons.chevron_right_rounded,
                onPressed: widget.onForward,
                tooltip: 'Forward',
              ),

              if (widget.onModeChanged != null) ...[
                const SizedBox(width: 10),
                TitleModeSwitch(isSessionLauncher: widget.isSessionLauncher, onChanged: widget.onModeChanged!),
              ],

              if (widget.isSessionLauncher) ...[
                const SizedBox(width: 16),
                Flexible(
                  child: Text(widget.sessionTitle ?? 'New stack session', style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 12), overflow: TextOverflow.ellipsis),
                ),
              ] else if (!isNarrow) ...[
                const SizedBox(width: 6),
                TitleMenuButton(
                  title: 'File',
                  items: [
                    PopupMenuItem(
                      value: 'open_repo',
                      onTap: widget.onOpenRepository,
                      child: const Text('Open Repository...', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const TitleMenuButton(
                  title: 'Edit',
                  items: [
                    PopupMenuItem(value: 'undo', child: Text('Undo', style: TextStyle(fontSize: 12))),
                    PopupMenuItem(value: 'redo', child: Text('Redo', style: TextStyle(fontSize: 12))),
                  ],
                ),
                const TitleMenuButton(
                  title: 'View',
                  items: [
                    PopupMenuItem(value: 'stacks', child: Text('Stacks (PRs)', style: TextStyle(fontSize: 12))),
                    PopupMenuItem(value: 'diffs', child: Text('Diffs', style: TextStyle(fontSize: 12))),
                    PopupMenuItem(value: 'agents', child: Text('AI Agents', style: TextStyle(fontSize: 12))),
                  ],
                ),
                const TitleMenuButton(
                  title: 'Help',
                  items: [
                    PopupMenuItem(value: 'docs', child: Text('Documentation', style: TextStyle(fontSize: 12))),
                    PopupMenuItem(value: 'about', child: Text('About Otto', style: TextStyle(fontSize: 12))),
                  ],
                ),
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

              // Centered Command Search Box (Figma node 211:273)
              if (!widget.isSessionLauncher && !isVeryNarrow)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380, minWidth: 120),
                  child: CommandSearchPill(onTap: widget.onCommandSearch),
                ),

              // Flexible Draggable Area
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _wm.startDragging(),
                  onDoubleTap: () => _wm.maximizeOrRestore(),
                  child: const SizedBox.expand(),
                ),
              ),

              if (widget.isSessionLauncher)
                Padding(
                  padding: const EdgeInsets.only(right: 6.0),
                  child: TitleNavArrow(icon: Icons.terminal_rounded, onPressed: widget.onCommandSearch, tooltip: 'Command Palette'),
                ),
              if (!widget.isSessionLauncher && widget.onToggleSidebar != null)
                TitleNavArrow(
                  icon: Icons.view_sidebar_outlined,
                  onPressed: widget.onToggleSidebar,
                  tooltip: 'Toggle Sidebar',
                ),

          // Identity Avatar (Figma node 209:211)
          if (!widget.isSessionLauncher)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                color: Color(0xFF0078D4),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                widget.userInitials ?? 'OS',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),

          // Custom Actions
          if (widget.customActions != null) ...widget.customActions!,

          // Right: Windows 11 Caption Buttons
          if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux))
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
                  tooltip: 'Close',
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
        bg = isDark ? FluentMicaColors.captionHoverDark : FluentMicaColors.captionHoverLight;
      } else {
        bg = Colors.transparent;
      }
    }

    final iconColor = (widget.isClose && _isHovered)
        ? Colors.white
        : (isDark
            ? FluentMicaColors.textPrimaryDark
            : FluentMicaColors.textPrimaryLight);

    return Tooltip(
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
    );
  }
}

/// Precise custom painted Windows 11 Minimize glyph (`—`).
class _MinimizeIcon extends StatelessWidget {
  const _MinimizeIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.grey;
    return CustomPaint(
      size: const Size(10, 1),
      painter: _SolidLinePainter(color),
    );
  }
}

class _SolidLinePainter extends CustomPainter {
  final Color color;
  _SolidLinePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    canvas.drawLine(const Offset(0, 0.5), Offset(size.width, 0.5), paint);
  }

  @override
  bool shouldRepaint(_SolidLinePainter oldDelegate) => oldDelegate.color != color;
}

/// Precise custom painted Windows 11 Maximize glyph (`□`).
class _MaximizeIcon extends StatelessWidget {
  const _MaximizeIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.grey;
    return CustomPaint(
      size: const Size(10, 10),
      painter: _SquarePainter(color),
    );
  }
}

class _SquarePainter extends CustomPainter {
  final Color color;
  _SquarePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(Rect.fromLTWH(0.5, 0.5, size.width - 1.0, size.height - 1.0), paint);
  }

  @override
  bool shouldRepaint(_SquarePainter oldDelegate) => oldDelegate.color != color;
}

/// Precise custom painted Windows 11 Restore glyph (`🗗` - two overlapping rectangles).
class _RestoreIcon extends StatelessWidget {
  const _RestoreIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.grey;
    return CustomPaint(
      size: const Size(10, 10),
      painter: _RestorePainter(color),
    );
  }
}

class _RestorePainter extends CustomPainter {
  final Color color;
  _RestorePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Background rectangle (top-right)
    canvas.drawRect(const Rect.fromLTWH(2.5, 0.5, 7.0, 7.0), paint);
    // Foreground rectangle (bottom-left)
    canvas.drawRect(const Rect.fromLTWH(0.5, 2.5, 7.0, 7.0), paint);
  }

  @override
  bool shouldRepaint(_RestorePainter oldDelegate) => oldDelegate.color != color;
}

/// Precise custom painted Windows 11 Close glyph (`✕`).
class _CloseIcon extends StatelessWidget {
  const _CloseIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.grey;
    return CustomPaint(
      size: const Size(10, 10),
      painter: _CrossPainter(color),
    );
  }
}

class _CrossPainter extends CustomPainter {
  final Color color;
  _CrossPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), paint);
    canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), paint);
  }

  @override
  bool shouldRepaint(_CrossPainter oldDelegate) => oldDelegate.color != color;
}
