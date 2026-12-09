# Architecture Plan: Unified Claude Desktop Layout

## Overview
Unifies the Otto Windows desktop client (`frontend_flutter`) into a single **Claude Desktop / Claude Code** layout matching the Session Launcher design (Figma Node `210:422`), removing the dual-mode switcher and the legacy Windows 11 Fluent Studio chrome (`WindowsNavigationView`, `WindowsCommandBar`, `TitleModeSwitch`, and `File/Edit/View/Help` menus).

## 1. Title Bar (`WindowsTitleBar`)
- Remove `TitleModeSwitch` (`layers` / `term` mode toggle) and the `Windows 11 Fluent Workspace` subtitle.
- Retain the clean `#1B1B1B` title bar: Otto logo, menu button, sidebar toggle, Back/Forward navigation, active session/workspace title, right-side HUD toggle, and Windows 11 caption controls.

## 2. Persistent Sidebar (`WindowsSessionSidebar`)
- Keep `WindowsSessionSidebar` (`284px`, `#1B1B1B`) persistent and collapsible across all views.
- `+ New` returns to the Session Launcher canvas.
- `Slicing rules` opens `SettingsDialog`.
- `More` provides a workspace menu for **Stacked PRs**, **Diffs**, **Rebase Playground**, **AI Agents**, and **Open Repository...**.
- Clicking a session, clicking `Slice`, or submitting a composer prompt opens the workspace/session view inside the main `#202020` canvas without leaving the unified layout.

## 3. Unified Main Canvas (`WindowsShellScreen`)
- Remove `WindowsNavigationView` and `WindowsCommandBar` from `WindowsShellScreen`.
- Render either `WindowsSessionLauncher` (when in launcher mode) or a `#202020` workspace view with a compact Claude-style sub-navigation bar (`Stacked PRs`, `Diffs`, `Rebase`, `Agents`, `Sync`, `Refine with AI`) and the existing stack, diff, rebase, and agent views.

## 4. Verification & Build
- Update widget tests in `test/widget/windows_desktop_ui_test.dart` and `test/widget/windows_session_launcher_test.dart`.
- Run `flutter analyze` and `flutter test`.
- Rebuild `otto_frontend.exe` via `scripts/build-windows.ps1 -SkipTests` and verify window launch.
