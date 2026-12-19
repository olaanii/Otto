import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;

/// Keeps the preferred width separate from the available window space.
class WorkspaceSplit extends StatefulWidget {
  const WorkspaceSplit({
    super.key,
    required this.children,
    required this.initialWidth,
    this.leading = false,
    this.enabled = true,
    this.minimumWidth,
  });

  final List<Widget> children;
  final double initialWidth;
  final bool leading;
  final bool enabled;
  final double? minimumWidth;

  @override
  State<WorkspaceSplit> createState() => _WorkspaceSplitState();
}

class _WorkspaceSplitState extends State<WorkspaceSplit> {
  final _handleFocus = FocusNode();

  @override
  void dispose() {
    _handleFocus.dispose();
    super.dispose();
  }

  double? preferred;
  bool hovered = false;
  bool dragging = false;
  bool focused = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final reserve = widget.leading ? 620.0 : 360.0;
      final minimum = widget.minimumWidth ??
          (widget.leading ? 230.0 : widget.initialWidth - 40);
      final maximum = (constraints.maxWidth - reserve)
          .clamp(minimum, widget.leading ? 460.0 : 600.0)
          .toDouble();
      final width =
          (preferred ?? widget.initialWidth).clamp(minimum, maximum).toDouble();
      void resize(double delta) => setState(() {
            final current = (preferred ?? width).clamp(minimum, maximum);
            preferred = (current + delta).clamp(minimum, maximum).toDouble();
          });
      void reset() => setState(() => preferred = null);
      final direction = widget.leading ? 1.0 : -1.0;
      final children = [...widget.children];
      if (widget.enabled) {
        final index = widget.leading ? 0 : children.length - 1;
        children[index] = SizedBox(width: width, child: children[index]);
      }
      return Stack(fit: StackFit.expand, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        if (widget.enabled)
          Positioned(
            left: widget.leading ? width - 5 : null,
            right: widget.leading ? null : width - 5,
            top: 0,
            bottom: 0,
            width: 10,
            child: Semantics(
              label:
                  widget.leading ? 'Session sidebar width' : 'Inspector width',
              value: '${width.round()} pixels',
              increasedValue:
                  '${(width + 16).clamp(minimum, maximum).round()} pixels',
              decreasedValue:
                  '${(width - 16).clamp(minimum, maximum).round()} pixels',
              onIncrease: () => resize(16),
              onDecrease: () => resize(-16),
              child: Focus(
                focusNode: _handleFocus,
                onFocusChange: (value) => setState(() => focused = value),
                onKeyEvent: (_, event) {
                  if (event is KeyUpEvent) return KeyEventResult.ignored;
                  final key = event.logicalKey;
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    resize(-16 * direction);
                  } else if (key == LogicalKeyboardKey.arrowRight) {
                    resize(16 * direction);
                  } else if (key == LogicalKeyboardKey.home) {
                    reset();
                  } else {
                    return KeyEventResult.ignored;
                  }
                  return KeyEventResult.handled;
                },
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  onEnter: (_) => setState(() => hovered = true),
                  onExit: (_) => setState(() => hovered = false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onTapDown: (_) => _handleFocus.requestFocus(),
                    onDoubleTap: reset,
                    onHorizontalDragStart: (_) =>
                        setState(() => dragging = true),
                    onHorizontalDragUpdate: (d) =>
                        resize(direction * d.delta.dx),
                    onHorizontalDragCancel: () =>
                        setState(() => dragging = false),
                    onHorizontalDragEnd: (_) =>
                        setState(() => dragging = false),
                    child: Center(
                      child: Container(
                        width: 2,
                        color: dragging || hovered || focused
                            ? const Color(0xff62cfff)
                            : Colors.transparent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}
