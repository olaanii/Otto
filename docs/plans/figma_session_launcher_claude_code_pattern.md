# Architecture Plan: Figma Session Launcher UI (Node `210:422`)

## Overview
Implements the **"3 · Session launcher — Claude Code pattern"** Figma design (Node `210:422`, File Key `hz5s1mzWih4HClYVopwd5I`) inside the Otto Windows 11 Flutter desktop client (`frontend_flutter`), paired seamlessly with the existing Studio Workspace via the title bar mode switch.

---

## 1. Visual & Layout Specification (Node `210:422`)
- **Canvas & Palette**:
  - Title bar & Session Sidebar background: `#1B1B1B`
  - Main Session Launcher canvas background: `#202020`
  - Borders & Dividers: `#3A3A3A` (`1px`)
  - Interactive cards & Composer: `#2B2B2B` (raised repo rows `#2F2F2F`)
  - Accents: `#60CDFF` (active spinner/focus), `#6CCB5F` (up-to-date checkmark), `#7C3AED` (user avatar)

- **Top Title Bar (32px)**:
  - Left: Otto logo (`assets/images/otto_logo.png`), menu icon (`Icon/menu`), sidebar toggle (`Icon/sidebar`), Back/Forward arrows, **Mode Switch** (`layers` Studio vs `term` Session Launcher, `68x22` pill `#2B2B2B`, active inner pill `#3A3A3A`), and active session label (`"New stack session"` or selected session name).
  - Right: Terminal/HUD toggle icon (`Icon/term`) and native Windows 11 caption controls (Min, Max, Close).

- **Session Sidebar (`284px`, collapsible)**:
  - Top actions: `+ New` (active `#2B2B2B` rounded `8px`), `Search` (inline session filter), `Slicing rules` (Guardrail Policy / Settings), `More` (quick workspace navigation).
  - `Sessions` list grouped by `Today` / `Yesterday`, derived dynamically from `WorkspaceState.stackGraph.commits` and active AI sessions (no static fake demo data; clean empty state when none exist).
  - Footer: User avatar circle, username, `· Local daemon` status & account flyout, and Settings gear button.

- **Session Launcher Main Canvas**:
  - Centered launcher column (`380px` cards, `600px` bottom composer) with Otto empty-state logo (`40x42`) anchored above the right edge of `Choose repository`.
  - **Choose repository** selector card (`40px` height, `10px` radius) wired to `WorkspaceState.recentWorkspaces` and native Windows folder picker.
  - **Choose base branch** selector card (`40px` height, `10px` radius, `"Needed to start"` hint when unset) wired to repository branches.
  - **Ready to slice** section (`52px` repo rows, `#2F2F2F`): displays active/recent repositories with real diff stats (`N changes · +add −del` or `Up to date`), `"Slice"` action button (`64x28`, `#3A3A3A`), or green check icon.
  - **Bottom Composer (`48px` input, `12px` radius)**: `+` attach/open button, `"Describe how to slice, rebase, or sync"` input submitting to `LlmSelectorNotifier.refineUncommittedDiffs`, and bottom metadata bar (`This computer`, `Choose folder`, clickable active LLM model, `High`, `Auto` toggle, status ring).

---

## 2. Mode Integration & Backward Compatibility
- `WindowsShellScreen` gains `initialSessionLauncher` (default `false` for existing widget tests; `OttoApp` launches with `initialSessionLauncher: true` so the desktop app opens into the Session Launcher).
- Clicking the title bar Mode Switch (`layers` / `term`), clicking `Slice`, or opening a session transitions smoothly between Session Launcher and Studio Workspace.

---

## 3. Atomic Commit Plan (`<= 80 LOC` per slice)
1. `docs(plans)`: isolate this design & implementation plan.
2. `feat(ui)`: add `TitleModeSwitch` widget and unit/widget test.
3. `feat(ui)`: extend `WindowsTitleBar` with Session Launcher chrome & mode toggle + tests.
4. `feat(ui)`: create `WindowsSessionSidebar` skeleton, nav actions, and footer + tests.
5. `feat(ui)`: add dynamic session grouping & search filtering to `WindowsSessionSidebar` + tests.
6. `feat(ui)`: create `WindowsSessionLauncher` selectors & Ready-to-slice rows + tests.
7. `feat(ui)`: add bottom composer & model/folder metadata bar to `WindowsSessionLauncher` + tests.
8. `feat(ui)`: wire `WindowsShellScreen` and `OttoApp` to Session Launcher mode + integration tests.
