import 'package:flutter/material.dart';
import '../../platform/windows/windows_fluent_theme.dart';

/// Resolved color tokens for the Settings & Integrations modal.
class SettingsPalette {
  final bool isDark;

  const SettingsPalette(this.isDark);

  Color get surface => isDark
      ? FluentMicaColors.micaBaseDark
      : FluentMicaColors.layerBackgroundLight;
  Color get recessedSurface =>
      isDark ? FluentMicaColors.navBackground : FluentMicaColors.micaBaseLight;
  Color get cardBg => isDark
      ? FluentMicaColors.cardBackground
      : FluentMicaColors.layerBackgroundAltLight;
  Color get border => isDark
      ? FluentMicaColors.borderDefault
      : FluentMicaColors.borderDefault.withValues(alpha: 0.14);
  Color get inputBg => isDark
      ? FluentMicaColors.cardBackground
      : FluentMicaColors.layerBackgroundLight;
  Color get inputBorder =>
      isDark ? const Color(0xFF3D3D3D) : const Color(0xFFD0D0D0);
  Color get buttonDefaultBg =>
      isDark ? FluentMicaColors.buttonDefaultBg : const Color(0xFFEAEAEA);
  Color get buttonDefaultBorder =>
      isDark ? FluentMicaColors.borderInput : const Color(0xFFD0D0D0);
  Color get buttonPrimaryBg =>
      isDark ? FluentMicaColors.buttonPrimaryBg : FluentMicaColors.accentDark;
  Color get buttonPrimaryFg => isDark ? Colors.black : Colors.white;
  Color get accent =>
      isDark ? FluentMicaColors.accentDefault : FluentMicaColors.accentDark;
  Color get textPrimary => isDark
      ? FluentMicaColors.textPrimaryDark
      : FluentMicaColors.textPrimaryLight;
  Color get textSecondary => isDark
      ? FluentMicaColors.textSecondaryDark
      : FluentMicaColors.textSecondaryLight;
  Color get textTertiary => isDark
      ? FluentMicaColors.textTertiaryDark
      : FluentMicaColors.textTertiaryLight;
  Color get statusReady => FluentMicaColors.statusReady;
  Color get statusReadyBg =>
      isDark ? const Color(0xFF1F3A2A) : const Color(0xFFE6F4EA);
  Color get avatarBg =>
      isDark ? const Color(0xFF1F6F3A) : const Color(0xFF2E7D32);
  Color get danger =>
      isDark ? FluentMicaColors.dangerText : const Color(0xFFC5221F);
  Color get errorBg =>
      isDark ? const Color(0xFF3B2020) : const Color(0xFFFCE8E6);
  Color get errorBorder =>
      isDark ? const Color(0xFF7A3B3B) : const Color(0xFFF1B5B1);
  Color get errorText => danger;
  Color get successBg =>
      isDark ? const Color(0xFF1F3A2A) : const Color(0xFFE6F4EA);
  Color get successBorder =>
      isDark ? const Color(0xFF356B46) : const Color(0xFF9BCBA6);
  Color get successText => statusReady;
}

/// Consistent section heading + description used at the top of each settings tab.
class SettingsSectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final SettingsPalette palette;

  const SettingsSectionHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// Rounded card container matching Figma's `#2B2B2B` / `1px #3A3A3A` / `10px` radius.
class SettingsCard extends StatelessWidget {
  final Widget child;
  final SettingsPalette palette;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;

  const SettingsCard({
    super.key,
    required this.child,
    required this.palette,
    this.padding = const EdgeInsets.all(20),
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? palette.cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.border),
      ),
      child: child,
    );
  }
}

/// Primary cyan action button (`#60CDFF`, 34px height, 4px radius).
class SettingsPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final SettingsPalette palette;
  final bool isLoading;

  const SettingsPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.palette,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: FilledButton(
        onPressed: isLoading ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: palette.buttonPrimaryBg,
          foregroundColor: palette.buttonPrimaryFg,
          disabledBackgroundColor:
              palette.buttonPrimaryBg.withValues(alpha: 0.5),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: isLoading
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.buttonPrimaryFg,
                ),
              )
            : Text(label),
      ),
    );
  }
}

/// Secondary/default button (`#3A3A3A`, `1px #484848`, 34px height, 4px radius).
class SettingsDefaultButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final SettingsPalette palette;
  final Color? textColor;

  const SettingsDefaultButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.palette,
    this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    return SizedBox(
      height: 34,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor:
              palette.buttonDefaultBg.withValues(alpha: disabled ? 0.5 : 1),
          foregroundColor: textColor ?? palette.textPrimary,
          side: BorderSide(
            color: palette.buttonDefaultBorder
                .withValues(alpha: disabled ? 0.5 : 1),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
        child: Text(label),
      ),
    );
  }
}

/// Consistent single-line text input matching Figma's `#2B2B2B` / `1px #3D3D3D` / `4px` radius.
class SettingsTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final SettingsPalette palette;
  final bool obscureText;
  final double height;

  const SettingsTextField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.palette,
    this.obscureText = false,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        style: TextStyle(fontSize: 13, color: palette.textPrimary),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: TextStyle(fontSize: 13, color: palette.textTertiary),
          filled: true,
          fillColor: palette.inputBg,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: palette.inputBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: palette.accent),
          ),
        ),
      ),
    );
  }
}
