import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/app_preferences_provider.dart';
import 'desktop_controls.dart' as desk;

class PreferenceToggle extends ConsumerStatefulWidget {
  const PreferenceToggle(this.option, this.label, this.detail, {super.key});
  final DeviceSetting option;
  final String label, detail;
  @override
  ConsumerState<PreferenceToggle> createState() => _PreferenceToggleState();
}

class _PreferenceToggleState extends ConsumerState<PreferenceToggle> {
  String? error;
  @override
  Widget build(BuildContext context) {
    final option = widget.option;
    final pending = ref.watch(pendingPreferences).contains(option);
    return desk.ToggleRow(
        toggle: true,
        title: Text(widget.label),
        subtitle: Text(error ?? (pending ? 'Saving…' : widget.detail),
            style:
                desk.face(12, color: error == null ? desk.quiet : desk.ember)),
        value: ref.watch(flagFor(option)),
        onChanged: pending
            ? null
            : (v) async {
                setState(() => error = null);
                try {
                  await saveFlag(ref, option, v);
                } catch (_) {
                  if (mounted)
                    setState(() => error = 'Could not save. Try again.');
                }
              });
  }
}

class DeviceOptions extends StatelessWidget {
  const DeviceOptions(this.page, {super.key});
  final String page;
  @override
  Widget build(BuildContext context) {
    if (page == 'notifications')
      return const PreferenceToggle(
          DeviceSetting.planUpdates,
          'Plan check updates',
          'Show status and a link to the plan while you work in other views.');
    if (page == 'accessibility')
      return Column(children: [
        const PreferenceToggle(DeviceSetting.text, 'Larger text',
            'Use at least 115% text size across Otto.'),
        const desk.Hairline(),
        const PreferenceToggle(DeviceSetting.motion, 'Reduce motion',
            'Skip animated transitions on desktop controls.'),
        const desk.Hairline(),
        desk.Detail(
            title: const Text('Keyboard navigation'),
            subtitle: Text(
                'Tab and Shift+Tab move between controls. Escape dismisses menus and reviews.${MediaQuery.disableAnimationsOf(context) ? ' Reduced motion is on.' : ''}'))
      ]);
    return Column(children: [
      for (final item in const [
        ('Search sessions', 'Ctrl+K or F3'),
        ('New stack session', 'Ctrl+N'),
        ('Open command palette', 'Ctrl+Shift+P or F1'),
        ('Show Otto and open commands', 'Ctrl+Shift+K'),
        ('Select a command', '↑ / ↓'),
        ('Run selected command', 'Enter'),
        ('Dismiss commands', 'Esc')
      ])
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(child: Text(item.$1, style: desk.face(13))),
              Container(
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6), color: desk.rule),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  child: Text(item.$2, style: desk.face(12)))
            ]))
    ]);
  }
}
