import 'package:flutter/material.dart';

class CheckStatusText extends StatelessWidget {
  const CheckStatusText(this.message, {super.key, required this.style});
  final String message;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = Text(message, style: style);
    return Semantics(
      liveRegion: true,
      label: message,
      excludeSemantics: true,
      child: MediaQuery.disableAnimationsOf(context)
          ? text
          : TweenAnimationBuilder<double>(
              key: ValueKey(message),
              duration: const Duration(milliseconds: 140),
              tween: Tween(begin: 0.4, end: 1.0),
              builder: (_, value, child) =>
                  Opacity(opacity: value, child: child),
              child: text,
            ),
    );
  }
}
