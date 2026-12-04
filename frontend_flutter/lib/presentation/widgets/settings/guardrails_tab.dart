import 'package:flutter/material.dart';
import 'settings_components.dart';

/// Renders the Atomic commit guardrails tab (Figma node 242:385).
class GuardrailsTab extends StatelessWidget {
  final double maxLoc;
  final int maxFiles;
  final bool enforceConventional;
  final bool isDark;
  final ValueChanged<double> onMaxLocChanged;
  final ValueChanged<int> onMaxFilesChanged;
  final ValueChanged<bool> onEnforceConventionalChanged;
  final VoidCallback onSave;

  const GuardrailsTab({
    super.key,
    required this.maxLoc,
    required this.maxFiles,
    required this.enforceConventional,
    required this.isDark,
    required this.onMaxLocChanged,
    required this.onMaxFilesChanged,
    required this.onEnforceConventionalChanged,
    required this.onSave,
  });

  static const List<int> _fileOptions = [1, 2, 3, 5, 8];

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette(isDark);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSectionHeader(
            title: 'Atomic commit guardrails (Otto protocol)',
            subtitle:
                'Otto enforces strict micro-commit guardrails so every diff stays reviewable and stackable.',
            palette: palette,
          ),
          const SizedBox(height: 16),
          SettingsCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Max LOC per commit',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      '${maxLoc.toInt()} LOC (default 80)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: palette.accent,
                    inactiveTrackColor: palette.buttonDefaultBorder,
                    thumbColor: palette.accent,
                    overlayColor: palette.accent.withValues(alpha: 0.16),
                    activeTickMarkColor: palette.accent,
                    inactiveTickMarkColor: palette.textTertiary,
                    trackHeight: 4,
                  ),
                  child: Slider(
                    value: maxLoc,
                    min: 30,
                    max: 200,
                    divisions: 17,
                    onChanged: onMaxLocChanged,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Max files per commit',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                    ),
                    Container(
                      width: 120,
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: palette.inputBorder),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          value: maxFiles,
                          isExpanded: true,
                          dropdownColor: palette.cardBg,
                          iconEnabledColor: palette.textSecondary,
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.textPrimary,
                          ),
                          items: _fileOptions
                              .map(
                                (n) => DropdownMenuItem<int>(
                                  value: n,
                                  child: Text('$n files'),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) onMaxFilesChanged(val);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Enforce conventional commits',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'feat, fix, docs, refactor',
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: enforceConventional,
                      activeThumbColor: palette.buttonPrimaryFg,
                      activeTrackColor: palette.accent,
                      inactiveThumbColor: palette.textSecondary,
                      inactiveTrackColor: palette.buttonDefaultBg,
                      onChanged: onEnforceConventionalChanged,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: SettingsPrimaryButton(
              label: 'Save guardrail settings',
              onPressed: onSave,
              palette: palette,
            ),
          ),
        ],
      ),
    );
  }
}
