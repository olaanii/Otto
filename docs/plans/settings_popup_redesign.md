# Settings Popup Redesign Plan (Figma Nodes 242:150, 242:221, 242:316, 242:385)

## Goal
Redesign `SettingsDialog` and its tab views in `frontend_flutter` to match the Figma "Settings & Integrations" design in a clean, well-organized, consistent way while preserving all existing provider wiring and interactive functionality.

## Architecture & Organization
1. **Shared Settings Design Primitives (`frontend_flutter/lib/presentation/widgets/settings/settings_components.dart`)**:
   - `_SettingsPalette` / `SettingsPalette` resolving dark-mode Figma tokens (`#202020` surface, `#1B1B1B` recessed surface, `#2B2B2B` card, `#3A3A3A` border/default button, `#484848` input border, `#60CDFF` cyan accent, `#FFFFFF`/`#B3B3B3`/`#8A8A8A` text, `#6CCB5F` ready green) with clean light-mode fallbacks.
   - Reusable `SettingsSectionHeader`, `SettingsCard`, `SettingsPrimaryButton`, `SettingsDefaultButton`, and `SettingsTextField` so all 4 tabs share identical spacing, typography, radii, and states.
2. **Modular Tab Widgets (`frontend_flutter/lib/presentation/widgets/settings/`)**:
   - `antigravity_identity_tab.dart` (updated to Figma `242:150`)
   - `ai_models_tab.dart` (extracted from `SettingsDialog`, matching Figma `242:221` with full-width CLI cards and consistent BYOK cards)
   - `github_settings_tab.dart` (extracted from `SettingsDialog`, matching Figma `242:316` with token reveal toggle, action buttons, and scope pills)
   - `guardrails_tab.dart` (extracted from `SettingsDialog`, matching Figma `242:385` with LOC slider, file count dropdown, conventional commit switch, and primary save button)
3. **Dialog Shell (`frontend_flutter/lib/presentation/screens/settings_dialog.dart`)**:
   - Slimmed-down `SettingsDialog` shell (header with `tune` icon, `Settings & Integrations` title, `32x32` close button, 4-tab strip with `#60CDFF` underline indicator, `1px` divider, and responsive `720x620` max bounds).
4. **Verification**:
   - Widget tests in `frontend_flutter/test/widget/settings_dialog_test.dart` covering tab switching, Antigravity Identity rendering, AI Models engine switch, GitHub PAT reveal & scope pills, and Guardrails controls + save callback.
   - Run `flutter analyze` and `flutter test`.
