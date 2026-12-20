# Live local grouping

Choose **Start live grouping** on the repository screen or send `/watch`
to start before your first edit. Save changes from your editor or CLI.
Otto groups local changes in the current session, including on a clean
start. Send `/review` to inspect the plan and prepare drafts. Close the
review to continue watching. Turn off **Live local grouping** to stop.
The watcher uses the local working tree even with a provider selected.
It never runs tests or commits changes on its own.
When a connected IDE or CLI agent reports active work for this repository,
the live grouping panel shows the agent name and up to two reported files.
Connected agents that are idle do not add activity noise to the plan.
When you switch to another Otto workspace view, a saved edit shows a live-plan
status while Otto regroups; **View plan** returns to that session’s updated
proposal. Checks remain marked as not run until you start them.
Keep Otto open on the same repository while you work in another window.
Switching branches stops the watcher. Start it again on the new branch.
If an edit makes a proposal stale during inspection, review the change
before using **Regroup locally** to replace the proposal.

For a one-time review, choose **Organize changes and prepare draft PRs**
on the repository screen or type `/review` in the composer. With an AI
provider selected, the shortcut reads **Review locally and prepare draft PRs**.
The shortcut, its exact prompt and `/review` run locally. The next ordinary
message still goes to your selected provider. Remove any attachment before
starting a local review, which uses the whole working tree.
Otto refreshes the local diff, proposes commits, and opens the review.
You choose which checks to run. Close the review to inspect the proposals
or turn on live grouping for ongoing work.
Repeat `/review` to reopen a current plan with its order and test selection.
When edits make a selection stale, review the new changes before regrouping.

The draft menu offers the entire plan, individual commits and folders with
multiple commits. Folder drafts include whole commits and matching tests
from a parallel test tree. For example, changes to `lib/search/parser.dart`
and `test/search/parser_test.dart` stay together even when another feature
has its own parser. Otto leaves ambiguous matches separate. Commits spanning
multiple source folders remain available individually and in the full plan.
Check the full plan for files excluded from text review.

The draft groups consecutive numbered parts of the same file into one
entry. **List all** expands them and **Summarize split commits** restores
the short version. **Copy draft** uses the version on screen. Both versions
keep individual slicing warnings. The proposals themselves stay unchanged.

Use **Reorder** to drag proposals or move them with the arrow buttons.
**Apply order** updates this session's proposal and draft order and turns
off live grouping. It leaves Git history unchanged.

Open a repository, start a stack session, and turn on **Live local grouping**
in the plan. You can start with a clean working tree. Otto shows
**Watching for changes** until you save a file. Reverting all unreviewed
edits returns the plan to that waiting state.

Otto groups text changes by folder and tries to keep uniquely matched tests
with the source file. It uses the repository's file and line limits when
forming groups. Smaller changes can fill an earlier proposal in the same
folder if they fit. Matching tests that need a separate commit follow the
source. For oversized edits to existing files, Otto separates
whole diff hunks into numbered parts. It keeps hunks in order and chooses
the fewest parts allowed by the line limit. Among those splits it minimizes
the largest part, balancing each side of an oversized hunk separately.
A single oversized hunk or a file
creation, deletion or rename over the limit still needs manual review.
Binary changes and files without text hunks need separate review in Working
changes. Suggested titles are based on filenames and can be edited.

Otto checks for external edits every three seconds while this mode is active.
After a detected change settles for two seconds it rebuilds the suggestions.
Reviewing a slice pauses automatic regrouping. A changed working tree
invalidates the previous review. Choose **Regroup locally** to replace the
stale proposal. If you edited commit messages, Otto asks before replacing
them. Switching branches ends live grouping. While the same session stays
open, you can switch to another Otto view and return via **Agent sessions**.
Starting another session ends the previous session's live grouping.

Local grouping does not send diffs to a model, run checks, stage files,
create commits, or publish branches. Inspect a proposal, run its checks,
and approve the exact changes before committing. Publishing is separate.
After a successful local commit, live grouping continues watching the
repository. Otto keeps any remaining edited messages for manual review.
Every subsequent commit needs a separate approval.
Use **Previous slice** and **Next slice** to compare adjacent proposals
without selecting them. The preview lists every affected file and shows
up to three changed lines from each of the first four hunks. Selecting
a slice includes all its hunks, even those outside the preview.
Choose **View full diff** to see all lines in the proposed hunks, including
context and line numbers. Selecting a slice brings its commit action into
view. **Commit locally** opens a confirmation showing the checked-out branch,
file list and test status. Press Escape to go back without committing.

## Review and draft PRs

Choose **Review and draft PRs** below the proposed commits. The review
checks added lines for conflict markers, focused tests, breakpoints, empty
catches, assignments in JavaScript and TypeScript conditions, and mutable
Python defaults. It also flags async callbacks in Dart collection
`forEach` calls, bare numeric Go sleep durations and Go HTTP responses
closed immediately after a request without checking the error. Expand
a warning to inspect nearby lines and a suggested
fix. The PR draft includes the file, line number and warning only.
These pattern checks can miss bugs and flag harmless code.

Expand the test selection to choose Flutter, Python, Node built-in or Jest test
files or Go test packages. JavaScript checks require an installed Node.js and
either an explicit `node:test` import or a locally installed Jest declared in
the nearest package. TypeScript Jest tests require the project's own Jest
transform configuration. Vitest is not yet supported. If both Jest and Vitest
are declared, Otto asks you to resolve the runner ambiguity. Python
checks use `python -m pytest` and require pytest in the
Python environment available to Otto. A repository's `.venv` interpreter is
used when present. Otherwise Otto uses Python from its process path.
If only source files changed, Otto looks for matching tests by filename
and preselects those it finds. Review the selection before starting a run.
For a Dart, Go, Python or JavaScript slice without tests, **Run related checks** uses the same
lookup. If a related test fails, fix it and rerun checks before committing.
Go runs the whole package. When there is no same-name Go test, Otto
looks for a test file directly in the source folder to represent that
package. A failed package check applies to all its source files in this
snapshot. An explicit test selection stays unchanged.
After a slice check, Otto refreshes the working tree and discards results
when the reviewed changes no longer match. Choose **Select only draft tests**
to narrow the next run to the selected folder or commit. **Include related
tests** adds unchanged tests from the whole plan. Neither action starts tests.
Choose **Preview commands** to see each working directory and command before
running tests. Multiple selections in one Go package share a single package
run. Changing the selection closes the preview. If execution stops early,
the result lists only commands that started. While checks run, Otto shows
the current command, elapsed time and position in the queue. After the first
successful Flutter test in each package, Otto uses `--no-pub` for the rest
of that package's tests in this run. Drafts list the result
for each matching test file and count skipped files separately. Files in the
same Go package share the package result.

After a failure, fix the code and refresh the review. **Select previously
failed tests** narrows the selection to earlier failures and timeouts.
**Select unfinished checks** includes selected tests that never started.
Choose **Run selected checks** to start the next run. The draft combines
per-file results across retries only while the reviewed working tree stays
the same. After edits, rerun the checks you want reported in the new draft.

Changed tests are selected initially. Otto also suggests unchanged tests
whose names match changed source files in conventional test directories.
For Python, nested source paths are mirrored under `tests/`; a leading
`src/` is treated as a packaging root. For example, `src/search/parser.py`
matches `tests/search/test_parser.py`, not `tests/test_parser.py`.
Only run checks in a repository you trust. Tests execute in the
current working tree and stop on the first failure. The results describe
that working tree, not an isolated commit.

Choose **Continue in background** to inspect the proposal while the tests
run. **Check details** reopens the same run and its output. Switch to Working changes,
Stack or Checks to see the current result in the **Plan checks** strip.
Choose **View plan** to return to the same session and **Check details**
to see the output. Starting
a new session or changing repositories cancels the run. Changing the working tree invalidates
the result. A proposal with changed tests requires a passing result for
each of those targets. A later failure in a different package leaves those
earlier results intact. If a related check fails, an unavailable retry
keeps that failure visible until a successful retry or a new snapshot.

Choose **Entire plan**, an available folder or one proposed commit to preview a Markdown draft.
**Copy draft** verifies that the reviewed changes are current before copying.
It does not create a remote PR. Review the filenames and commit titles before
sharing the draft. Raw test logs stay out of the draft.

Commits created locally by Otto remain listed under **Review & publish** as
the live proposal changes. **Review publish** checks the recorded commit and
shows its workspace, full commit ID, remote, destination branch and base. Otto
only offers this path when the remote base is the commit's immediate parent
(or a previously published Otto branch at that parent), so an unrelated
history is not silently included. Confirmation pushes the reviewed commit to a
new branch without switching the checkout or changing the working tree. A
matching connected GitHub repository can receive a draft PR; otherwise Otto
reports the push without claiming a PR was created. If the push succeeds but
the PR request fails, check the remote before taking further action.
