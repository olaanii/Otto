import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';

/// Navigation icon button for Windows 11 title bar.
class TitleNavArrow extends StatefulWidget {
  final IconData? icon;
  final String? svgAsset;
  final double size;
  final VoidCallback? onPressed;
  final String tooltip;

  const TitleNavArrow({
    super.key,
    this.icon,
    this.svgAsset,
    this.size = 16,
    this.onPressed,
    required this.tooltip,
  });

  @override
  State<TitleNavArrow> createState() => _TitleNavArrowState();
}

class _TitleNavArrowState extends State<TitleNavArrow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final color = enabled
        ? (_hovered ? OttoColors.textPrimary : OttoColors.textSecondary)
        : const Color(0xFF555555);

    return Semantics(
      container: true,
      button: true,
      focusable: enabled,
      focused: enabled && _focused,
      enabled: enabled,
      label: widget.tooltip,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.tooltip,
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            cursor:
                enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: InkWell(
              canRequestFocus: enabled,
              onFocusChange: (focused) => setState(() => _focused = focused),
              onTap: widget.onPressed,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: (_hovered || _focused) && enabled
                      ? OttoColors.hoverSurface
                      : Colors.transparent,
                  border: Border.all(
                    color: _focused && enabled
                        ? OttoColors.accentCyan
                        : Colors.transparent,
                    width: 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                alignment: Alignment.center,
                child: widget.svgAsset != null
                    ? SvgPicture.asset(
                        widget.svgAsset!,
                        width: widget.size,
                        height: widget.size,
                        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
                      )
                    : Icon(
                        widget.icon ?? Icons.circle,
                        size: widget.size,
                        color: color,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Menu button (File, Edit, View, Help) for Windows 11 title bar.
class TitleMenuButton extends StatelessWidget {
  final String title;
  final List<PopupMenuEntry<String>> items;

  const TitleMenuButton({
    super.key,
    required this.title,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '',
      offset: const Offset(0, 26),
      color: const Color(0xFF2B2B2B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: Color(0xFF3A3A3A)),
      ),
      itemBuilder: (_) => items,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
        child: Text(
          title,
          style: const TextStyle(
              color: Colors.white, fontSize: 12, fontWeight: FontWeight.normal),
        ),
      ),
    );
  }
}

/// Centered search pill for Command Search (Ctrl+K).
class CommandSearchPill extends StatelessWidget {
  final VoidCallback? onTap;

  const CommandSearchPill({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF3A3A3A)),
        ),
        child: const Row(
          children: [
            Icon(Icons.search_rounded, size: 14, color: Color(0xFF8A8A8A)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Search commits, diffs, stacks…',
                style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              'Ctrl+K',
              style: TextStyle(
                  color: Color(0xFF8A8A8A),
                  fontSize: 10,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact Studio vs Session Launcher mode switch pill (Figma node 254:193).
class TitleModeSwitch extends StatelessWidget {
  final bool isSessionLauncher;
  final ValueChanged<bool> onChanged;

  const TitleModeSwitch(
      {super.key, required this.isSessionLauncher, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 68,
      height: 22,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: OttoColors.surface,
        borderRadius: BorderRadius.circular(OttoRadii.modeSwitch),
      ),
      child: Row(
        children: [
          _modeTab('assets/icons/icon_layers.svg', 'Studio Workspace',
              !isSessionLauncher, () => onChanged(false)),
          _modeTab('assets/icons/icon_term.svg', 'Session Launcher',
              isSessionLauncher, () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _modeTab(
      String svgAsset, String tooltip, bool active, VoidCallback onTap) {
    return Semantics(
      button: true,
      selected: active,
      label: tooltip,
      child: Material(
        color: Colors.transparent,
        child: Tooltip(
          excludeFromSemantics: true,
          message: tooltip,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(OttoRadii.modeActive),
            child: Container(
              width: 32,
              height: 18,
              decoration: BoxDecoration(
                color: active ? OttoColors.buttonBg : Colors.transparent,
                borderRadius: BorderRadius.circular(OttoRadii.modeActive),
              ),
              alignment: Alignment.center,
              child: SvgPicture.asset(
                svgAsset,
                excludeFromSemantics: true,
                width: 14,
                height: 14,
                colorFilter: ColorFilter.mode(
                  active ? OttoColors.textPrimary : OttoColors.textMuted,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
