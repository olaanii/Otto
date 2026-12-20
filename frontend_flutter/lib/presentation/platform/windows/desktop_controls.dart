import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const ink = Color(0xfff0f1f2);
const quiet = Color(0xffa4a8af);
const rule = Color(0xff343639);
const panel = Color(0xff1c1d20);
const leaf = Color(0xff80d8b0);
const ember = Color(0xffefb585);
const accent = Color(0xffa5c5ff);
TextStyle face(double size,
        {Color color = ink, FontWeight weight = FontWeight.w400}) =>
    TextStyle(
        fontFamily: 'Inter',
        fontSize: size,
        height: 1.4,
        color: color,
        fontWeight: weight,
        decoration: TextDecoration.none,
        letterSpacing: 0);

class SurfaceAction extends StatefulWidget {
  const SurfaceAction(
      {super.key,
      required this.onPressed,
      required this.child,
      this.radius = 8,
      this.fill,
      this.primary = false,
      this.bare = false,
      this.icon,
      this.autofocus = false,
      this.selected = false,
      this.padding});
  final VoidCallback? onPressed;
  final Widget child;
  final double radius;
  final Color? fill;
  final bool primary, bare, autofocus, selected;
  final Widget? icon;
  final EdgeInsets? padding;
  @override
  State<SurfaceAction> createState() => _ActionState();
}

class _ActionState extends State<SurfaceAction> {
  bool hot = false, focus = false, down = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final fg = widget.primary
        ? panel
        : widget.selected
            ? accent
            : ink;
    return Semantics(
        button: true,
        enabled: enabled,
        child: FocusableActionDetector(
            enabled: enabled,
            autofocus: widget.autofocus,
            mouseCursor:
                enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            onShowHoverHighlight: (v) => setState(() => hot = v),
            onShowFocusHighlight: (v) => setState(() => focus = v),
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent()
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
                widget.onPressed?.call();
                return null;
              })
            },
            child: GestureDetector(
                excludeFromSemantics: !enabled,
                behavior: HitTestBehavior.opaque,
                onTap: widget.onPressed,
                onTapDown: enabled ? (_) => setState(() => down = true) : null,
                onTapUp: enabled ? (_) => setState(() => down = false) : null,
                onTapCancel:
                    enabled ? () => setState(() => down = false) : null,
                child: Opacity(
                    opacity: enabled ? 1 : .44,
                    child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 90),
                        constraints: const BoxConstraints(minHeight: 32),
                        padding: widget.padding ??
                            EdgeInsets.symmetric(
                                horizontal: widget.bare ? 8 : 12, vertical: 7),
                        decoration: BoxDecoration(
                            color: widget.primary
                                ? (down
                                    ? quiet
                                    : hot
                                        ? Colors.white
                                        : widget.fill ?? ink)
                                : down
                                    ? rule
                                    : hot || focus
                                        ? const Color(0xff35373b)
                                        : widget.selected
                                            ? const Color(0xff29313c)
                                            : widget.bare
                                                ? Colors.transparent
                                                : const Color(0xff282a2e),
                            borderRadius: BorderRadius.circular(widget.radius),
                            border: Border.all(
                                color: focus
                                    ? accent
                                    : widget.bare || widget.primary
                                        ? Colors.transparent
                                        : const Color(0xff404247))),
                        child: IconTheme(
                            data: IconThemeData(color: fg, size: 16),
                            child: DefaultTextStyle(
                                style: face(12.5,
                                    color: fg, weight: FontWeight.w500),
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      if (widget.icon != null) ...[
                                        widget.icon!,
                                        const SizedBox(width: 7)
                                      ],
                                      Flexible(child: widget.child)
                                    ]))))))));
  }
}

/// Compact search field with Otto's own desktop styling and clear action.
class SurfaceSearchField extends StatefulWidget {
  const SurfaceSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
    this.clearTooltip = 'Clear search',
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final String clearTooltip;

  @override
  State<SurfaceSearchField> createState() => _SurfaceSearchFieldState();
}

class _SurfaceSearchFieldState extends State<SurfaceSearchField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_focusChanged);
    widget.controller.addListener(_textChanged);
  }

  @override
  void didUpdateWidget(covariant SurfaceSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_textChanged);
      widget.controller.addListener(_textChanged);
    }
  }

  void _focusChanged() {
    if (mounted) setState(() => _focused = _focusNode.hasFocus);
  }

  void _textChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focusNode.removeListener(_focusChanged);
    widget.controller.removeListener(_textChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xff282a2e),
          borderRadius: BorderRadius.circular(9),
          border:
              Border.all(color: _focused ? accent : const Color(0xff343639)),
        ),
        child: Row(children: [
          const Icon(Icons.search_rounded, size: 17, color: quiet),
          const SizedBox(width: 10),
          Expanded(
            child: Stack(alignment: Alignment.centerLeft, children: [
              if (widget.controller.text.isEmpty)
                IgnorePointer(
                  child: Text(widget.hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: face(13, color: quiet)),
                ),
              EditableText(
                controller: widget.controller,
                focusNode: _focusNode,
                style: face(13),
                cursorColor: accent,
                backgroundCursorColor: quiet,
                selectionColor: accent.withValues(alpha: .28),
                maxLines: 1,
                textInputAction: TextInputAction.search,
                onChanged: widget.onChanged,
              ),
            ]),
          ),
          if (widget.controller.text.isNotEmpty) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: widget.clearTooltip,
              child: SurfaceAction(
                bare: true,
                padding: const EdgeInsets.all(5),
                onPressed: () {
                  widget.controller.clear();
                  widget.onChanged?.call('');
                },
                child: const Icon(Icons.close_rounded, size: 15, color: quiet),
              ),
            ),
          ],
        ]),
      );
}

typedef Choice = ({String id, String label, IconData icon});

class ChoiceMenu extends StatelessWidget {
  const ChoiceMenu(
      {super.key,
      required this.entries,
      required this.onSelected,
      this.value,
      this.child,
      this.width = 274});
  final List<Choice> entries;
  final String? value;
  final ValueChanged<String>? onSelected;
  final Widget? child;
  final double width;
  Future<void> open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero);
    final edge = at.dy + box.size.height;
    final chosen = await showGeneralDialog<String>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss menu',
        barrierColor: Colors.transparent,
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 100),
        pageBuilder: (ctx, _, __) {
          final screen = MediaQuery.sizeOf(ctx);
          final w = math.min(screen.width - 24, width);
          final above =
              screen.height - edge < math.min(320, entries.length * 40 + 24) &&
                  at.dy > screen.height - edge;
          final maxH = math.max(100.0,
              math.min(360.0, (above ? at.dy : screen.height - edge) - 18));
          return Stack(children: [
            Positioned(
                left: at.dx.clamp(12.0, screen.width - w - 12),
                top: above ? null : edge + 5,
                bottom: above ? screen.height - at.dy + 5 : null,
                width: w,
                child: Container(
                    constraints: BoxConstraints(maxHeight: maxH),
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                        color: const Color(0xff232427),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xff414348)),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x65000000),
                              blurRadius: 24,
                              offset: Offset(0, 10))
                        ]),
                    child: CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.arrowDown):
                              () => FocusManager.instance.primaryFocus
                                  ?.nextFocus(),
                          const SingleActivator(LogicalKeyboardKey.arrowUp):
                              () => FocusManager.instance.primaryFocus
                                  ?.previousFocus(),
                          const SingleActivator(LogicalKeyboardKey.escape):
                              () => Navigator.pop(ctx)
                        },
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              for (final item in entries) ...[
                                if (item.id == 'manage' || item.id == 'open')
                                  const Hairline(),
                                SurfaceAction(
                                    bare: true,
                                    selected: value == item.id,
                                    autofocus: item == entries.first,
                                    onPressed: () =>
                                        Navigator.pop(ctx, item.id),
                                    child: Row(children: [
                                      Icon(item.icon, size: 16, color: quiet),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Text(item.label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis)),
                                      if (item.id == value)
                                        const Icon(Icons.check_rounded,
                                            size: 16, color: accent)
                                    ]))
                              ]
                            ])))))
          ]);
        });
    if (chosen != null && context.mounted) onSelected?.call(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final current = entries.where((e) => e.id == value).firstOrNull;
    return SurfaceAction(
        bare: child != null,
        padding: child != null ? EdgeInsets.zero : null,
        onPressed:
            onSelected == null || entries.isEmpty ? null : () => open(context),
        child: child ??
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(current?.icon ?? Icons.block_outlined, color: quiet),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(current?.label ?? value ?? 'Unavailable',
                      overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 10),
              const Icon(Icons.unfold_more_rounded, color: quiet)
            ]));
  }
}

class Hairline extends StatelessWidget {
  const Hairline({super.key, this.height = 12});
  final double height;
  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.symmetric(vertical: height / 2),
      child: Container(height: 1, color: rule));
}

class Fold extends StatefulWidget {
  const Fold(
      {super.key,
      required this.title,
      required this.children,
      this.subtitle,
      this.warning = false});
  final Widget title;
  final Widget? subtitle;
  final List<Widget> children;
  final bool warning;
  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
            expanded: expanded,
            child: SurfaceAction(
                bare: true,
                onPressed: () => setState(() => expanded = !expanded),
                child: Row(children: [
                  Icon(
                      expanded
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
                      size: 16,
                      color: widget.warning ? ember : quiet),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Detail(
                          title: widget.title,
                          subtitle: widget.subtitle,
                          color: widget.warning ? ember : ink))
                ]))),
        if (expanded)
          Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 4, 10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.children))
      ]);
}

class Detail extends StatelessWidget {
  const Detail(
      {super.key, required this.title, this.subtitle, this.color = ink});
  final Widget title;
  final Widget? subtitle;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        DefaultTextStyle(
            style: face(13, color: color, weight: FontWeight.w500),
            child: title),
        if (subtitle != null)
          DefaultTextStyle(style: face(12, color: quiet), child: subtitle!)
      ]));
}

class ToggleRow extends StatelessWidget {
  const ToggleRow(
      {super.key,
      required this.value,
      required this.onChanged,
      required this.title,
      this.subtitle,
      this.toggle = false});
  final bool value, toggle;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  @override
  Widget build(BuildContext context) => Semantics(
      checked: toggle ? null : value,
      toggled: toggle ? value : null,
      child: SurfaceAction(
          bare: true,
          onPressed: onChanged == null ? null : () => onChanged!(!value),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(children: [
            Expanded(child: Detail(title: title, subtitle: subtitle)),
            const SizedBox(width: 10),
            AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                width: toggle ? 32 : 16,
                height: toggle ? 19 : 16,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                padding: EdgeInsets.all(toggle ? 2 : 0),
                decoration: BoxDecoration(
                    color: value ? leaf : rule,
                    border: Border.all(color: value ? leaf : quiet),
                    borderRadius: BorderRadius.circular(toggle ? 12 : 4)),
                child: toggle
                    ? Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle, color: value ? panel : ink))
                    : value
                        ? const Icon(Icons.check_rounded,
                            size: 14, color: panel)
                        : null)
          ])));
}

/// Give keyboard users an immediate way out, including before the first Tab.
class DialogKeys extends StatelessWidget {
  const DialogKeys({super.key, required this.child, this.autofocus = true});
  final bool autofocus;
  final Widget child;
  @override
  Widget build(BuildContext context) => Focus(
        autofocus: autofocus,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape ||
              ModalRoute.of(context)?.isCurrent != true)
            return KeyEventResult.ignored;
          Navigator.of(context).pop();
          return KeyEventResult.handled;
        },
        child: child,
      );
}
