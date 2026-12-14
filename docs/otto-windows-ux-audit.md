# Otto Windows · UI and interaction review

13 December 2026 · 16 journeys · 18 Flutter captures · live Windows checks at 1366 × 873

Otto is clearest when it tells developers exactly what changed and what remains local. The rebase preview and discard dialog do this well. The biggest interruptions happen when developers leave one view to gather information, then try to resume their work.

## Fix first

### 1. Keep unsent agent drafts · live reproduction

In Agent sessions, type `qa` without sending. Open Checks and return to Agent sessions. The composer shows its placeholder again. Anyone looking up a failed check while writing a question loses their work.

Keep the draft and selection in session state, scoped to the repository. A suggestion should offer to insert text when a draft exists. The current [composer](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart) owns and disposes the controller at lines 47–63 and assigns a new value for suggestions at lines 179–186.

**Pass** when the text and caret survive a round trip, another repository opens with its own draft, and a successful send clears only the active draft.

### 2. Keep repository search stationary and focused · live reproduction

Start with four recent repositories and a selected empty repository. Type two successive Z keys when the first eliminates all matches. Only one character remained, focus moved to the window pane, and the search field moved down about 128 px. Clear search restored the list. Disabling Open repository on zero matches worked correctly.

Keep the search row at a fixed position above the changing results and branch details. Preserve its widget identity and focus across filtering. The [launcher](../frontend_flutter/lib/presentation/platform/windows/windows_session_launcher.dart) conditionally inserts the branch controls before the field at lines 186–223. The precise cause of the focus change still needs a regression test.

**Pass** when both characters appear, Backspace works immediately, and clearing the filter restores the list without moving the input or opening a folder.

### 3. Make failed-check actions truthful · capture 06 and source

“Fix and rerun” and “Inspect changes” both invoke `onKeepWorking`. The separate “Retry checks” action actually runs checks. Three cyan buttons compete while a failure is unresolved. See [plan journey](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart) lines 856–901.

Keep “Inspect changes” and “View test output” as secondary actions. Use “Retry checks” as the single primary action. Remove the automatic-fix promise until a repair workflow exists.

**Pass** when inspection preserves the failing slice, retry starts exactly one run, and its pending and final states appear beside the same failure.

### 4. Show a concrete split or name the editor · capture 15 and source

“Review suggested split” clears the inspection and validation state and opens instruction editing. The callback supplies no proposed groups. See [plan journey](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart) lines 930–935.

Rename it “Edit slicing instructions” for the current behavior. For a true review, show each proposed group, its files and line count, plus the applicable limit. Preserve the original selection on cancel.

**Pass** when a reviewer can predict the destination from the label and return to the same violation without losing context.

## Review by journey

The numbers correspond to the [local capture gallery](../frontend_flutter/build/design-review/index.html). The gallery is generated output and may disappear after a clean build. Each row describes a design recommendation or a check to retain. The four findings above have direct behavioral or source evidence.

| # | Journey | Observation and next design check |
|---|---|---|
| 01 | Authentication | The waiting screen names GitHub and offers Cancel. Give users who closed the browser a visible way to reopen it without restarting onboarding. |
| 02 | Repository and session | Fix search focus first. Move the disabled branch choice below repository selection. Verify the Open repository label stays legible through hover and focus transitions. |
| 03 | Commit proposal | The one-slice card shows counts and substantial unused space. Show the affected path beside the count and use “Commit locally” to clarify the boundary with publishing. |
| 04 | Working changes | The binary preview offers a file-location action. Preserve the complete-file guard for discard. Show its explanation inline when only some lines are selected so keyboard users can discover it. |
| 05 | Commit stack | The empty stack points to Review changes. Keep the count and use the same “Working changes” destination name throughout navigation. |
| 06 | Checks | The empty state explains the prerequisite clearly. Apply the same clarity to failure recovery with one retry action and the test name beside its output. |
| 07 | Review and publish | The preview shows the remote and the absence of writes. After a preview, demote “Preview publish” to “Refresh preview” and reserve emphasis for the review step. |
| 08 | Rebase and recovery | The screen repeats that Git has not run. Keep that statement once, beside Copy todo plan. Explain where to use the copied plan and how to refresh afterward. |
| 09 | Settings | A large vertical gap separates the account identity from Manage account. Group them and visually distinguish Otto sign-in from GitHub access. |
| 10 | Agent sessions | Preserve drafts. The live inspector showed zero changed files while offering “Slice selected changes.” Offer a workspace explanation until changes exist. |
| 11 | Connected journey | The narrow guide gives each example step a large card. Collapse completed steps and keep the sample designation visible where a link opens a real workspace. |
| 12 | Editor connections | A connected Cursor card still gives strongest emphasis to connecting an editor. Promote “View local projects” and label the secondary action “Connect another editor.” |
| 13 | Sync and divergence | Ahead and incoming counts support a decision. Move Recovery points beside branch history so the escape route stays visible when reviewing divergence. |
| 14 | Workspace switching | The confirmation names the repository and branch. Keep both visible after continuing and make full long names available through keyboard focus. |
| 15 | Validation | The limit and excess are visible. Keep the remedy beside them, with the next step named accurately and unrelated actions visually quieter. |
| 16 | Delete, discard and quit | Keep the target, Cancel and distinct destructive action. Check that Escape cancels, focus returns to the caller, and long file lists scroll without hiding the buttons. |

## Visual direction

**A precision Git workbench.** A developer should be able to glance up before committing and identify the repository, branch, slice and most recent check. Use one persistent line for those four facts. In Checks, the top tabs repeat five sidebar destinations in a different order. Use the sidebar for navigation and reclaim that space for context.

- **Hierarchy** — Use cyan for the next action, amber with text for constraints and coral for destructive confirmation. Pair status colors with icons and explicit labels. Keep the main action aligned with the evidence it acts on.
- **Type** — The [Windows theme](../frontend_flutter/lib/presentation/platform/windows/windows_fluent_theme.dart) uses Inter with 11–13 px supporting text. Trial Bricolage Grotesque for headings and Source Sans 3 for reading, retaining JetBrains Mono for paths, refs and diffs. Compare long branch names and multiline errors at 100%, 125% and 150% Windows scaling before adoption.
- **Motion** — Keep input positions stable. Fade a changed check result in place over 120–160 ms, announce its status and honor reduced motion. Never move the focused control to center a shorter list.
- **Keyboard access** — The Windows accessibility tree exposed several shell actions including New and Search as images while workspace shortcuts appeared as buttons. Verify button roles, accessible names, focus indicators and Enter or Space activation with Narrator. Retain the sidebar width announcement.

## Evidence boundary

Live checks covered the launcher, filtering, empty workspace navigation, agent composition and return from Checks. Flutter captures supplied representative populated, failure, validation, authentication and confirmation states. Source inspection established the callback behavior. This review does not establish pixel parity with every Figma frame. No provider login, agent submission, remote write, destructive confirmation or real rebase was performed. Scaling, Narrator and reduced-motion checks above are proposed acceptance tests.
