# Live local grouping

For a one-time review, choose **Organize changes and prepare draft PRs**
on the repository screen or type `/review` in the workspace composer.
Otto refreshes the local diff, proposes commits, and opens the review.
You choose which checks to run. Close the review to inspect the proposals
or turn on live grouping for ongoing work.

The draft menu offers the entire plan, individual commits and folders with
multiple commits. Folder drafts include only whole commits confined to that
folder. Commits spanning folders remain available individually and in the
full plan. Check the full plan for files excluded from text review.

Use **Reorder** to drag proposals or move them with the arrow buttons.
**Apply order** updates this session's proposal and draft order and turns
off live grouping. It leaves Git history unchanged.

Open a repository, start a stack session, and turn on **Live local grouping**
in the plan. Keep this view open while editing files in another app.

Otto groups text changes by folder and tries to keep uniquely matched tests
with the source file. It uses the repository's file and line limits when
forming groups. Smaller changes can fill an earlier proposal in the same
folder if they fit. Matching tests that need a separate commit follow the
source. For oversized edits to existing files, Otto separates
whole diff hunks into numbered parts. A single oversized hunk or a file
creation, deletion or rename over the limit still needs manual review.
Binary changes and files without text hunks need separate review in Working
changes. Suggested titles are based on filenames and can be edited.

Otto checks for external edits every eight seconds while this mode is active.
After a detected change settles for two seconds it rebuilds the suggestions.
Reviewing a slice pauses automatic regrouping. A changed working tree
invalidates the previous review. Choose **Regroup locally** to replace the
stale proposal. If you edited commit messages, Otto asks before replacing
them. Switching branches or leaving the plan ends live grouping.

Local grouping does not send diffs to a model, run checks, stage files,
create commits, or publish branches. Inspect a proposal, run its checks,
and approve the exact changes before committing. Publishing is separate.

## Review and draft PRs

Choose **Review and draft PRs** above the proposed commits. The review
checks added lines for conflict markers, focused tests, breakpoints, empty
catches, assignments in JavaScript and TypeScript conditions, and mutable
Python defaults. Expand a warning to inspect nearby lines and a suggested
fix. The PR draft includes the file, line number and warning only.
These pattern checks can miss bugs and flag harmless code.

Expand the test selection to choose Flutter test files or Go test packages.
Choose **Preview commands** to see each working directory and command before
running tests. Multiple selections in one Go package share a single package
run. Changing the selection closes the preview. If execution stops early,
the result lists only commands that started.
Changed tests are selected initially. Otto also suggests unchanged tests
whose names match changed source files in conventional test directories.
Only run checks in a repository you trust. Tests execute in the
current working tree and stop on the first failure. The results describe
that working tree, not an isolated commit.

Choose **Continue in background** to inspect the proposal while the tests
run. **Check details** reopens the same run and its output. Switch to Working changes,
Stack or Checks to see the current result in the **Plan checks** strip.
Choose **View plan** to return to the same session and **Check details**
to see the output. Starting
a new session or changing repositories cancels the run. Changing the working tree invalidates
the result. A passing plan run can cover a proposal only when it included
every changed Flutter or Go test file in that proposal.

Choose **Entire plan**, an available folder or one proposed commit to preview a Markdown draft.
**Copy draft** verifies that the reviewed changes are current before copying.
It does not create a remote PR. Review the filenames and commit titles before
sharing the draft. Raw test logs stay out of the draft.
