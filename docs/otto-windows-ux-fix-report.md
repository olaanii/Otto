# Otto Windows UX Audit — Fix Report

**Date:** 14 December 2026  
**Audit source:** [otto-windows-ux-audit.md](otto-windows-ux-audit.md)

## Scope

The Windows runner hosts Flutter. [main.dart](../frontend_flutter/lib/main.dart#L8) initializes the desktop client and [OttoApp](../frontend_flutter/lib/app.dart#L31) handles the session gate. [WindowsShellScreen](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L204) composes the workspace. Riverpod connects [WorkspaceNotifier](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L148) to Git use cases and the local [Go daemon](../cmd/daemon/main.go#L3267) via HTTP and server events. The Windows debug bundle needs the matching daemon under its daemon directory.

Otto works with the Git repository selected by the user. Drafts, check snapshots, selected changes, and pushed-stack history are scoped to that repository; a switch does not carry those details into another project. The app’s theme preview and connected journey use the generic `Sample project / main` label. Tests exercise separate project paths such as `C:\projects\alpha` and `C:\projects\beta`.

## Sign-in redirect fix

- The ignored local `.env` did not contain `CLERK_OAUTH_CLIENT_ID`, so `/auth/login` returned an authorization URL without the client identity Clerk requires. The existing Otto OAuth application and its loopback callback entries were found, and its client ID was added to the ignored local config.
- The daemon now returns an actionable `503` when the OAuth app client ID is missing instead of sending the browser to Clerk with a broken request. The PKCE callback test asserts the client ID is present.

## Prioritized fixes

### P1 — Preserve work and make recovery accurate

| Finding | Fix and evidence |
| --- | --- |
| 1. Agent drafts disappeared when changing views | Draft text and caret are stored by repository path in [windows_shell_screen.dart:119](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L119); failed sends keep the draft and successful sends clear only that repository’s draft. Covered by [windows_shell_screen_test.dart:583](../frontend_flutter/test/presentation/windows_shell_screen_test.dart#L583) and `windows_agent_chat_workspace_test.dart`. |
| 2. Repository search moved and lost focus | The stable, keyed launcher search is in [windows_session_launcher.dart:160](../frontend_flutter/lib/presentation/platform/windows/windows_session_launcher.dart#L160). [windows_session_launcher_test.dart:159](../frontend_flutter/test/widget/windows_session_launcher_test.dart#L159) checks successive keystrokes, caret/focus, and position while results change. |
| 3. Failed-check actions made inaccurate promises | Recovery uses one `Retry checks` action in [windows_plan_journey.dart:935](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart#L935); output names test targets at [windows_plan_journey.dart:366](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart#L366). Covered by [windows_plan_journey_test.dart:286](../frontend_flutter/test/presentation/windows_plan_journey_test.dart#L286). |
| 4. Split review opened an editor without showing a split | The action is accurately named `Edit slicing instructions` in [commit_validation_state.dart:158](../frontend_flutter/lib/presentation/widgets/commit_validation_state.dart#L158); cancel restores the original validation context. Covered by [windows_plan_journey_test.dart:376](../frontend_flutter/test/presentation/windows_plan_journey_test.dart#L376). |

### P2 — Keep repository decisions explicit

| Finding | Fix and evidence |
| --- | --- |
| 5. Proposal cards hid the affected path and local-commit boundary | Slice paths and counts appear in [windows_plan_journey.dart:1278](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart#L1278); the selected-slice action says `Commit locally` at [windows_plan_journey.dart:1309](../frontend_flutter/lib/presentation/platform/windows/windows_plan_journey.dart#L1309). [windows_plan_journey_test.dart:190](../frontend_flutter/test/presentation/windows_plan_journey_test.dart#L190) asserts both. |
| 6. Working-change guardrails were hard to discover | Partial-file and partial-hunk limits explain complete selections at [windows_working_changes.dart:305](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L305) and [windows_working_changes.dart:1169](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L1169). Covered by [windows_working_changes_journey_test.dart:220](../frontend_flutter/test/widget/windows_working_changes_journey_test.dart#L220). |
| 7. Publish preview kept the primary label after previewing | The action changes to `Refresh preview` at [windows_review_publish_journey.dart:643](../frontend_flutter/lib/presentation/platform/windows/windows_review_publish_journey.dart#L643); the preview says it makes no changes. Covered by [windows_review_publish_journey_test.dart:222](../frontend_flutter/test/presentation/windows_review_publish_journey_test.dart#L222). |
| 8. Rebase instructions implied Otto had already run Git | The screen says Otto has not run Git, explains where to use the copied plan, and how to refresh at [windows_rebase_journey.dart:1041](../frontend_flutter/lib/presentation/platform/windows/windows_rebase_journey.dart#L1041). Covered by [windows_rebase_journey_test.dart:156](../frontend_flutter/test/presentation/windows_rebase_journey_test.dart#L156). |
| 13. Recovery points were separated from divergence review | Sync exposes `Recovery points` at [windows_sync_rebase_outcomes.dart:1053](../frontend_flutter/lib/presentation/platform/windows/windows_sync_rebase_outcomes.dart#L1053), with explicit empty and restore states. Covered by [windows_sync_rebase_outcomes_test.dart:271](../frontend_flutter/test/presentation/windows_sync_rebase_outcomes_test.dart#L271). |
| 14. Workspace switching could obscure the selected target | Confirmation shows caller-provided facts and changed-worktree warnings at [workspace_switch_confirmation_dialog.dart:121](../frontend_flutter/lib/presentation/widgets/dialogs/workspace_switch_confirmation_dialog.dart#L121). Covered by [workspace_switch_confirmation_dialog_test.dart:59](../frontend_flutter/test/presentation/workspace_switch_confirmation_dialog_test.dart#L59); active-work warnings are covered by `workspace_switch_task_warning_test.dart`. |
| 15. Validation remedies did not name the next step | Validation actions name the actual remedy in [commit_validation_state.dart:153](../frontend_flutter/lib/presentation/widgets/commit_validation_state.dart#L153). Covered by [commit_validation_state_test.dart:37](../frontend_flutter/test/presentation/commit_validation_state_test.dart#L37). |
| 16. Destructive dialogs needed safer keyboard and long-list behavior | Escape/back cancellation is handled in [destructive_confirmation_dialog.dart:66](../frontend_flutter/lib/presentation/widgets/dialogs/destructive_confirmation_dialog.dart#L66); focus restoration and scrolling are covered by [destructive_confirmation_dialog_test.dart:121](../frontend_flutter/test/presentation/destructive_confirmation_dialog_test.dart#L121) and [destructive_confirmation_dialog_test.dart:145](../frontend_flutter/test/presentation/destructive_confirmation_dialog_test.dart#L145). Busy dialogs reject Escape. |

### P3 — Improve account and workflow context

| Finding | Fix and evidence |
| --- | --- |
| 9. Otto sign-in and GitHub access were easy to conflate | The Windows account view separates `Signed in to Otto` from `GitHub access` at [windows_settings_workspace.dart:435](../frontend_flutter/lib/presentation/platform/windows/windows_settings_workspace.dart#L435). Covered by [windows_settings_workspace_test.dart:121](../frontend_flutter/test/presentation/windows_settings_workspace_test.dart#L121). |
| 10. Empty workspaces suggested slicing nonexistent changes | The composer offers `Explain this workspace` when there are no changed files at [windows_agent_chat_workspace.dart:219](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart#L219). Covered by [windows_agent_chat_workspace_test.dart:10](../frontend_flutter/test/presentation/windows_agent_chat_workspace_test.dart#L10). |
| 11. Sample project labels could imply Otto only works in its own repository | The connected guide and appearance preview use `Sample project / main`, while the guide explains that its details are examples at [connected_happy_path.dart:130](../frontend_flutter/lib/presentation/widgets/agent/connected_happy_path.dart#L130) and [windows_settings_workspace.dart:540](../frontend_flutter/lib/presentation/platform/windows/windows_settings_workspace.dart#L540). Covered by [connected_happy_path_test.dart:60](../frontend_flutter/test/presentation/connected_happy_path_test.dart#L60) and [windows_settings_workspace_test.dart:334](../frontend_flutter/test/presentation/windows_settings_workspace_test.dart#L334). |
| 12. Connected editor cards overemphasized reconnecting | [Editor cards](../frontend_flutter/lib/presentation/widgets/agent/editor_connection_screen.dart#L543) offer local projects and an action for that specific editor. The generic connection button was removed after a live click did nothing. |

## Project isolation and code-health findings

- Agent drafts and selected-slice checks are scoped to the normalized repository path. A workspace change does not apply the prior project’s selected hunks to the next project. See [windows_shell_screen.dart:119](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L119) and [windows_shell_screen_test.dart:583](../frontend_flutter/test/presentation/windows_shell_screen_test.dart#L583).
- The daemon stores pushed-stack history per selected repository and clears stale sync metadata on a switch in [workspace_stack_scope.go:9](../cmd/daemon/workspace_stack_scope.go#L9). Tests cover switching Alpha → Beta → Alpha in [workspace_stack_scope_test.go:8](../cmd/daemon/workspace_stack_scope_test.go#L8).
- Workspace-switch UI warns when analysis or agent work is still active; it does not treat an idle connected editor as active work.
- Product-facing examples no longer use the Otto source folder as if it were the current user project.

## Verification

- `flutter test --no-pub` — **247 passed**.
- `flutter test --no-pub test/presentation/windows_shell_screen_test.dart test/widget/windows_session_launcher_test.dart` — **25 passed**, including separate alpha/beta drafts and stable launcher search.
- `flutter test --no-pub test/presentation/connected_happy_path_test.dart test/presentation/windows_settings_workspace_test.dart` — **9 passed**, including the generic sample-project labels.
- `flutter test --no-pub test/presentation/windows_plan_journey_test.dart` — **13 passed**, including file-path and `Commit locally` assertions.
- `go test ./cmd/daemon -run 'TestWorkspaceSwitchScopesPushedStackHistory|TestWorkspaceSwitchBranch' -count=1` — passed.
- `go test ./cmd/daemon -run 'TestAntigravityConnectEndpoint|TestAuthSessionAndPKCECallbackFlow|TestSecurityClerkSecretKeyUnconfiguredAndNoGlobalUserLookup' -count=1` — passed, including missing-client-ID handling and the PKCE callback.
- `flutter test --no-pub test/presentation/clerk_sign_in_screen_test.dart test/presentation/interactive_auth_test.dart test/app_auth_gate_test.dart` — **8 passed**.
- `flutter clean` followed by `flutter build windows --debug` — succeeded. The matching Go daemon executable was built beside the fresh app output so the debug app can start its local auth service.
- Computer Use first verified onboarding and the provider sign-in redirect; the user then completed Google/Clerk sign-in. The latest rebuilt app reopened the authenticated session. A live `/auth/login` request returned `200` with the configured client ID, PKCE `S256`, state, and loopback `/auth/callback` URI.

## Fresh-build follow-up and live verification

- The daemon now resolves its default and restored workspace path to the selected Git repository root. A stale or non-repository saved path is cleared, and the process working directory is no longer treated as a repository when no workspace is selected. Coverage: `cmd/daemon/workspace_target_test.go`.
- The Flutter Git repository now analyzes the current diff before reading `/api/state`, so the commit graph and visible diff use the same snapshot. Coverage: `frontend_flutter/test/data/repositories/git_repository_impl_test.dart`.
- `go test ./cmd/daemon -run 'TestGitRepositoryRoot|TestLoadedWorkspacePathIsNormalizedToRepositoryRoot|TestResolveTargetDirDoesNotFallBackWhenNoWorkspaceIsSelected|TestWorkspaceSwitchScopesPushedStackHistory|TestWorkspaceSwitchBranch' -count=1` — passed.
- `flutter test --no-pub test/data/repositories/git_repository_impl_test.dart test/core/platform/daemon_supervisor_test.dart test/presentation/windows_review_publish_journey_test.dart` — all passed.
- After the earlier `flutter clean`, `flutter build windows --debug` completed successfully (224.5 seconds). The matching updated Go daemon was rebuilt into `frontend_flutter/build/windows/x64/runner/Debug/daemon/Otto.exe`.
- Computer Use verified the rebuilt app remained signed in, selected the repository root `C:\Users\olani\Desktop\olani\Otto` rather than the bundled `daemon` directory, displayed the 483-item Commit stack after opening the repository, and showed the same 483 staged commits in Review & publish. This confirmed the stack refresh is synchronized after repository analysis.
- No commit, push, publish, or discard action was performed during the live check.

## Final Windows live verification

### Follow-up defects

| Priority | Defect | Resolution |
| --- | --- | --- |
| Critical | Closing the browser left no way to resume the current login from the waiting screen. | [Reopen browser](../frontend_flutter/lib/presentation/screens/clerk_sign_in_screen.dart#L38) reuses the current URL and polling timer. Exceptions from opening the browser now lead to retry or cancellation. |
| Architecture | Overlapping workspace refreshes could apply old state or an old error after switching projects. | [Refresh generation and path checks](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L168) reject stale results, including after disposal. |
| UI | A single Windows project appeared twice with different slash styles. | [Recent projects](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1692) share a normalized key with draft storage and project comparisons. |
| UI | The active checkout was absent from Working changes, making historical session names easy to mistake for the current project. | [Workspace context](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1634) shows the project, branch, stack slice and check status. Focus reveals the full path and branch. |
| Accessibility | The visible focus ring could move while Windows still reported the previous button. Check result text could be clipped. | [Title bar focus](../frontend_flutter/lib/presentation/platform/windows/windows_title_bar_widgets.dart#L41) follows the control. [Check status](../frontend_flutter/lib/presentation/platform/windows/check_status_text.dart#L4) wraps text and uses a live region with a 140 ms fade when animations are enabled. |

- A follow-up `flutter build windows --debug` completed successfully after the accessibility and reduced-motion changes. It rebuilt `frontend_flutter/build/windows/x64/runner/Debug/Otto.exe` in 254.3 seconds. The earlier clean build is recorded above.
- `flutter test --no-pub test/widget/windows_desktop_ui_test.dart` — **14 passed**, including named title-bar controls, their actions, and a reduced-motion assertion for the repeating sync icon.
- Computer Use launched the rebuilt app in the authenticated session. The Windows accessibility tree exposed `Menu`, `Toggle Sidebar`, `Back`, `Forward`, `Studio Workspace`, `Session Launcher`, and `Command Palette` as named buttons.
- In the selected Otto repository used for this test, Working changes displayed its changed-file list and quick-commit panel with no files or hunks selected. The sidebar collapsed and expanded while the diff and quick-commit areas remained usable. The app stayed signed in to the local daemon.
- Display scale was checked at 125% and 150% earlier, then restored to 100% at 1920×1080. Reduced motion was enabled for the live layout check, then turned off and applied; the Windows checkbox was visibly unchecked afterward. No persistent Narrator setting was changed, so a spoken Narrator pass was not performed.
- Repository isolation for Alpha/Beta is covered by the daemon and workspace-switch tests listed above. The live Computer Use pass used the Otto folder only as a test repository, as requested.
- That earlier pass stopped before commit, push, publish or discard.

## Manual Windows verification in a separate repository

The follow-up used Computer Use on the authenticated Windows debug client and a disposable Git repository with spaces in its path. Its only remote was a second local folder. The Flutter debug assets and Go daemon were rebuilt during this pass. The clean Windows build above predates these changes.

### Critical functional defects

| Observed behavior | Fix and evidence |
| --- | --- |
| An unchanged selection failed with HTTP 409. The client had assigned new hunk identifiers. | [Diff tokenizer](../frontend_flutter/lib/core/isolates/diff_tokenizer_isolate.dart#L38) matches paths and exact patch text from the same analysis. [Commit errors](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L309) leave the diff available. |
| A new repository had no parent commit or index. | [Index preparation](../cmd/daemon/scoped_commit_prepare.go#L31) and [commit transaction](../cmd/daemon/scoped_commit_transaction.go#L80) handle the initial commit. The UI created `94383ab` on `feature/sample-workspace`. The subsequent commit `e1a8844` included only the selected edit to `example.txt`. Git showed `notes.md` still untracked. |
| The Windows command palette resized the app and exposed a second commit and direct push flow. | The [palette](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1627) now navigates to the existing workflows. F1, filtering for `pub`, then Enter opened Review & publish at the same window size. |

### Architecture and performance

- [Daemon startup](../frontend_flutter/lib/core/platform/daemon_supervisor.dart#L413) checks the service identity using the health endpoint before falling back to the editor endpoint on HTTP 404. The client connected after restart. Cold starts still produced transient localhost timeouts.
- Quick commit prevents duplicate submission and resets the form on success. [Commit metadata](../cmd/daemon/scoped_commit_api.go#L124) now separates the subject from the conventional header.
- This run included repeated view changes, a local tracking remote, restart and display resizing. It did not measure sustained memory use, high-volume repositories or network throughput.

### UI, accessibility and layout

- The [diff header](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L587) overflowed at minimum size. The same 946 × 593 client area showed the filename, status, selection, mode buttons and patch after the fix. Maximizing produced a 1920 × 1080 client area. The line budget remains in Quick commit.
- [Slice descriptions](../internal/slicer/ast_slicer.go#L346) use file actions. The live stack showed `docs: add notes.md` and a text edit was identified by filename. Stack, DAG and Inspect split diff were exercised.
- The publish preview reported no writes, listed the local remote and changed to Refresh preview. The local-only branch warning and tracked branch comparison were examined. Sync showed zero differences before the second commit and one local commit afterward.
- Rebase showed the sample repository and blocked dirty-worktree execution. The switch dialog identified the active branch. Escape canceled branch switching and discard. Discard initially focused Cancel and listed the exact file, path, branch and line counts.
- Settings exposed the Otto account and GitHub connection separately. Theme selection was dismissed without changing the theme. Accessibility, shortcuts, notifications, daemon status, slicing rules and connected editor status were inspected. F3 focused session search. The query `zz!` returned no matches.
- In [Working changes](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L180), Preview displayed both changed files. Selecting the second file left only its patch in the preview. This corrected a live failure where the first file still appeared under a one-file heading. View repository stack opened the existing proposals. AI refinement remains available through the composer.
- A third UI commit, `afd4d29`, included only `notes.md`. The success banner displayed `docs: add notes` once. The summary field cleared, selection returned to zero and the generated third line in `example.txt` remained uncommitted. Confirming discard for that single line returned Git to clean status. Switching the sample to `main` succeeded. Sync displayed Local branch only. The original Otto project was then reopened through Switch repository.
- The release scope here is Windows. The [untracked file reader](../cmd/daemon/main.go#L1799) preserves metadata for oversized files, links and binaries. The [project ignore file](../frontend_flutter/.gitignore#L34) excludes this checkout’s generated Windows review build. It does not set ignore rules for user-selected projects.

### Final working-tree check

The rebuilt launcher and `git status --short --untracked-files=all` both reported 154 changes in the Otto checkout. The large preview opened with 154 files and stayed responsive to filtering. Searching for `ttf` showed distinct filenames, directory labels, a metadata-only entry for the 876,576-byte font and a binary entry for the smaller font. Opening the binary entry showed Open file location and zero selected hunks. The filter was cleared. Otto remained on `main` at `ae7cf14`. No project commit, push or discard was performed in this checkout.

An earlier launch logged three transient localhost health timeouts. After the startup changes below, the final debug run through repository switching and Working changes showed no health timeout, Flutter overflow, unhandled exception or accessibility tree error.

### Follow-up Windows verification on December 14

#### Critical functional defects

- [Hunk parsing](../frontend_flutter/lib/domain/models/diff_hunk.dart#L189) counted file headers as changed lines. The daemon rejected a valid split with HTTP 400. Preserving the patch and counting from the first hunk header fixed the mismatch. Computer Use showed one changed line each in `first.md` and `second.md`. The empty title and `docs` disabled submission. Entering `docs: beta` moved only `second.md` to slice 2. The stack, dependency graph and publication review showed four slices.
- [Split persistence](../cmd/daemon/main.go#L2084) and [workspace state](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L279) keep the edited plan through a refresh and restart of the same checkout. The daemon checks the repository path, symbolic branch, commit, working diff, rules and saved stack. Restarting both processes kept the four slices and the assignment of `second.md`. Adding a line to that file changed the total from 12 to 13 additions and restored three generated slices. This is scoped to the active checkout. Switching projects clears the saved plan.
- [Recovery](../frontend_flutter/lib/presentation/platform/windows/windows_sync_rebase_outcomes.dart#L145) incorrectly reported a successful rebase after an abort. In a disposable repository, Git created a real conflict in `example.txt`. Otto now shows the rebasing branch `qa-conflict` and [detached HEAD](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L225) instead of the default branch. Refresh after abort showed “No rebase in progress”. A second rebase progressed from conflict to “No unmerged files reported” after staging, then back to the three-slice stack after Git completed the rebase at `c9af801`. Git operations were performed externally in the sample. Computer Use verified Otto's detection, refresh and navigation.

#### Architecture and startup

- The [daemon](../cmd/daemon/main.go#L3280) binds its socket before advertising the endpoint. The [Windows supervisor](../frontend_flutter/lib/core/platform/daemon_supervisor.dart) checks the process behind the lock and waits for the managed process. Repeated restarts retained the signed-in session.

#### UI and interaction

- [Inspect split diff](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L2559) previously opened `go.mod` for a test slice. The live split view now opens `sample_test.go` and displays all seven added lines.
- [Stack controls](../frontend_flutter/lib/presentation/platform/windows/windows_plan_stack.dart#L567) distinguish “Check both slices” from the single-slice action. The two documentation slices reported checks unavailable. Removed the hardcoded dependency example and duplicate details. Verified the generated title no longer repeats `docs(docs)`.
- Exercised the app’s Run checks, Stop and Rerun actions. The sample's intentional failure reported `TestLocalExample` at `sample_test.go:6` and exit code 1. After correcting the fixture, Rerun passed. No project test suite was run from the terminal.
- Reopened Otto on `main` through the switch dialog. The launcher showed 154 changes and Working changes opened with zero selected hunks. Commits, conflict creation, resolution and discard were confined to the temporary sample.

#### Long lines and keyboard access in Working changes

- [Unified](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L927) and [split](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L1019) diffs now wrap code and keep line numbers at the start of each row. Computer Use showed the entire function signature at line 28 of `cmd/daemon/github_test.go` in both layouts.
- The [checkbox](../frontend_flutter/lib/presentation/platform/windows/windows_working_changes.dart#L808) exposes a short label with line number and change counts. Windows previously combined the label and the full patch. Tab reached line 25, and Space selected and cleared the hunk. The counter returned to zero.
- The [workspace banner](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L139) now exposes its own focus state and keeps the tooltip for pointer hover. Automatically opening it on focus coincided with 28 accessibility tree errors and a stale Command Palette announcement. After rebuilding, Windows followed focus from the palette through the banner, sidebar, resize handles and diff controls without that error. This observation used the accessibility tree, not Narrator audio.

#### Editor management and project discovery

- Removed the sample slice walkthrough from [Connected editors](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L4790). The generic connection button did nothing for a disconnected editor. The rebuilt screen offers a Connect action on each disconnected editor and Manage connection for the connected editor.
- [Permissions](../frontend_flutter/lib/presentation/widgets/agent/editor_connection_screen.dart#L656) previously showed the same static “View local projects” text in every row. Computer Use verified one connected and two disconnected editors. Disconnect opened a named confirmation with Cancel focused. Escape left the connection intact.
- [Project discovery](../frontend_flutter/lib/presentation/widgets/agent/editor_connection_screen.dart#L110) ignores late responses from earlier requests. Panels can scroll. Refresh and Choose folder are available with populated results. In the Cursor list, selecting a project revealed Open in Otto and refreshing cleared selection. [Canceling the Windows folder picker](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L932) returned directly to the same project list. No new repository was opened.

#### Editor status and command search

- [Editor session status](../frontend_flutter/lib/presentation/platform/windows/windows_agent_session_recovery.dart#L71) displayed an internal status code and implied an active task when the connected editor was watching for changes. The Windows panel now distinguishes connection, activity, missing live prompts and unavailable recovery.
- [Status refresh](../frontend_flutter/lib/presentation/providers/workspace_provider.dart#L176) now requests editor profiles from the daemon's status endpoint. It avoids a full Git analysis and ignores late responses after a workspace refresh. The displayed stack remained on slice 1 of 225. The inline live region showed “Editor status refreshed.” and the button was usable again.
- The floating refresh notification was followed by Windows accessibility errors during command search. With inline feedback, focus moved into the command field, and the runtime logs stayed clear through entry of an 82-character query beginning with `#/`. The query produced “No matching commands”. Computer Use did not deliver the Unicode paste. A longer keyboard entry was interrupted.

#### Chat and input handling

- The first publication request disappeared when no session existed. [Local chat handling](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L323) now creates the session with the question and reply together. Computer Use sent “publish review” followed by “what changed”. Otto offered Open Publish Review and summarized the current 154 changed files, with a sample of eight paths. The review button navigated to Review & publish. No push or merge was attempted.
- [Draft storage](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L258) now uses both the normalized repository and conversation ID. The original draft appeared only after reopening that conversation. A new chat in the same project was empty. [Send](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart#L451) was disabled when blank. Sending “reset” showed a refusal and left Git history intact.
- [History writes](../frontend_flutter/lib/core/storage/local_prompt_session_history.dart#L246) serialize read, edit and save operations and enforce the existing 1 MiB read limit before replacing the previous file. Both local replies survived a restart. The history size limit and concurrent writes have not been exercised live.
- A second keyboard attempt reached 262 characters in command search. The field scrolled horizontally, the close button stayed accessible and Escape returned to chat. Unicode paste remains unverified.
- The workspace summary is generated locally from the loaded snapshot. It does not establish that a provider-backed conversation or a remote request succeeded.

#### Provider chat

- **Broken feature.** Free-form questions entered the commit planner. The generation route could also return a commit message after a provider failure. The [chat route](../cmd/daemon/integrations.go#L1984) calls only the chosen API provider, rejects command-line providers and reports failed or empty replies.
- **Conversation handling.** The [client](../frontend_flutter/lib/data/datasources/chat_data_source.dart#L8) includes up to 20 prior messages addressed to the same provider and the new question. The [shell](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1873) checks the project and session before saving a reply. Reopened conversations default to Workspace so users explicitly choose a provider before sharing messages.
- **Manual verification.** Using the debug Windows UI and a temporary loopback LM Studio simulator, I sent “what is git”, “and a branch” and “try again”. The server matched all roles and contents for requests of 1, 3, 5 and 5 messages. An intentional HTTP 503 left the third draft editable. Resending added a single question and reply. Both UI logs showed only startup information.
- **Layout and persistence.** The [provider picker](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart#L439) initially touched the Agent chat title. I separated the controls and made message text selectable. After restarting without the simulator, Computer Use showed all six messages, the separated controls and no temporary provider in the menu. The local “what is git” transcript contains simulated replies. Real model output and remote authentication remain unverified.

- **Compact view.** At 946 × 593 the session panel left only 376 pixels for chat. The [responsive layout](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart#L193) now makes the entire 659-pixel area available. Computer Use opened Session details, confirmed the repository, branch and change count, and closed the dialog. Maximizing to 1920 × 1080 restored the panel and showed the full conversation. The debug log contained no layout errors.

#### Conversation search and accessibility

- **Missing search results.** Only the first prompt and latest plan were searchable. The [search data](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L321) now includes all saved messages when the dialog opens. F3 matched “and a branch” in the middle of a conversation and “retry succeeded” in an assistant reply. Enter opened the result.
- **Different results by entry point.** Computer Use reproduced zero matches for the same reply through the sidebar. The [Search button](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1949) now calls the keyboard search function. After rebuilding, it found the same single conversation. Clearing the query showed the portfolio session. Current repository and Current branch excluded it and showed two Otto sessions. Clicking a result restored the transcript.
- **Project handling.** [Search filters](../frontend_flutter/lib/presentation/platform/windows/windows_session_search.dart#L46) compare paths using Windows rules. [Opening another project](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L543) checks directory availability asynchronously. A disconnected network drive was not exercised.
- **Accessibility.** The original selectable chat messages appeared as edit fields. A later log contained AXTree update failures around a focus and window transition. [Message selection](../frontend_flutter/lib/presentation/platform/windows/windows_agent_chat_workspace.dart#L407) now uses a selection area over ordinary text. Computer Use reported replies as text and the composer as editable. Focus, text entry, minimize, restore, maximize and search produced no new AXTree errors in the revised runs. The precise trigger for the earlier engine error remains unconfirmed.

#### Launcher drafts and quitting

- **Project isolation.** During a pending switch, Computer Use showed the Otto draft and Submit button below a different highlighted project. The [launcher](../frontend_flutter/lib/presentation/platform/windows/windows_session_launcher.dart#L317) now shows the composer only for the selected active repository. The first revision restored an empty input on Cancel. After changing [draft lookup](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L2064), selecting the sample hid both controls and Cancel restored “sample” and Submit. I cleared the draft without submitting it.
- **Saving and controls.** [Submit](../frontend_flutter/lib/presentation/platform/windows/windows_launcher_composer.dart#L75) waits for the session save and prevents repeated submission while pending. The launcher no longer presents a second Submit action under “Refine with AI”, a hardcoded “High” label, an inactive status ring or an Auto toggle with no effect on submission. Live inspection showed one Submit button with text present and none when empty. A failed disk write was not induced.
- **Quitting.** The [quit check](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L754) now includes unsent drafts across open projects and brings the window forward. The [window manager](../frontend_flutter/lib/core/platform/window_manager_service.dart#L62) prevents overlapping confirmations. The title bar announced “Hide in system tray”. F1 → Quit Otto showed two unsent drafts, the current repository and its change count. Cancel was focused. Escape returned focus to the chat with “notes” intact. Enter on Cancel preserved “draft” in the launcher. Confirming Quit with only those two test drafts closed both debug processes. The rebuilt app reopened signed in. Drafts are held in memory and deliberately discarded on confirmed quit. The tray menu itself was not exercised in this check.

#### Windows quick access and shortcuts

- **Window restoration.** Computer Use selected Hide in system tray with “resume” in the launcher. The window disappeared. Starting Otto again restored the same window, draft, repository and process IDs. The Windows notification area was unavailable through the window inventory, so direct tray menu clicks remain unverified.
- **Keyboard navigation.** Ctrl+Shift+K opened the command palette. After focusing the search field, Down highlighted Commit stack. Further Down and Up navigation kept Settings visible and Enter opened it. The [Windows tray action](../frontend_flutter/lib/core/platform/tray_service.dart#L19) now names the command palette, and [callback handling](../frontend_flutter/lib/core/platform/tray_service.dart#L157) catches asynchronous failures.
- **Settings.** The keyboard page required a second click on View shortcuts. The [shortcuts list](../frontend_flutter/lib/presentation/platform/windows/windows_settings_workspace.dart#L490) now appears directly. Removed a notification switch which only changed temporary widget state. The [command field](../frontend_flutter/lib/presentation/platform/windows/windows_shell_screen.dart#L1783) keeps focus after Enter with no matches. The latest Flutter assembly completed, but Computer Use timed out listing windows after a reset. The simplified page, selection reset after filtering and no-match behavior still need live verification.
- **Open accessibility defect.** The earlier palette build subsequently recorded eight Windows accessibility-tree update errors in `otto-ui-1214palette.err` for nodes 123, 125 and 127. The log does not identify the triggering action. An earlier clean check after chat focus changes did not establish a permanent fix.

### December 15 Windows follow-up

- Computer Use verified F1, F3, Escape, Ctrl+K, Ctrl+N and Ctrl+Shift+P in the running debug build. The automation needed right Ctrl for reliable chord input. After Down and filtering to `set`, Settings was selected and Enter opened it. Keyboard shortcuts showed the list directly. Enter with zero matches retained input focus.
- ChatGPT via Codex answered “say hi in japanese” with “こんにちは！” in Otto. Selecting the reply and using Ctrl+C and Ctrl+V reproduced the full string in the editable field and its accessibility value. Ctrl+A and Backspace cleared the draft. The automation helper's direct text injection was inconsistent.
- The Windows error log for this run contained no AXTree failures after palette navigation, filtering, Settings, session changes, reply selection and paste. The earlier failure was intermittent. The Flutter suite passed all 255 tests, including mixed scripts, emoji, combining marks, keyboard selection and preserving a failed chat draft.
- The opt-in Codex route test returned HTTP 200 and included `café42`. The Anthropic-compatible gateway also returned `café42` with a temporary model override. The configured model returned 404 and Gemini rejected the configured key.
- The editor tests cover local confirmation, cancellation, token validation and disconnect. Live editor pairing and GitHub writes remain outside the observed runs. The Git sample used a local bare remote.
- The full Go suite passed with the daemon package completing in 219 seconds. The IDE extension compiled. Running both TypeScript suites with cached Bun and a 30-second per-test timeout passed all 23 tests.
