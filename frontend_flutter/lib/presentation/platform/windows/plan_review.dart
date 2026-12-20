import 'dart:async';

import 'review_question.dart';
import '../../../domain/usecases/group_local_changes.dart';
import 'desktop_controls.dart' as desk;
import 'package:flutter/material.dart';
import 'plan_checks.dart';
import '../../../core/platform/related_tests.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/models/guardrail_policy.dart';
import '../../../domain/usecases/review_changes.dart';

typedef DraftView = ({String? scope, bool markdown, bool detailed});

typedef _DraftChange = ({String title, Set<String> paths});
final _partSuffix = RegExp(r' \(part ([0-9]+) of ([0-9]+)\)$');

List<String> _manualCheckPaths(Iterable<String> paths) =>
    paths.where((path) => manualCheckLanguage(path) != null).toSet().toList()
      ..sort();

// Collapse only consecutive, equally titled parts of the same file. Preserve
// the exact order and boundaries of edits, reorders and multi-file commits.
List<_DraftChange> _compactChanges(List<_DraftChange> changes) {
  final rows = <_DraftChange>[];
  for (var i = 0; i < changes.length; i++) {
    final row = changes[i];
    final match = _partSuffix.firstMatch(row.title);
    if (match == null || row.paths.length != 1) {
      rows.add(row);
      continue;
    }
    final first = int.tryParse(match[1]!);
    final total = int.tryParse(match[2]!);
    if (first == null || total == null || first < 1 || first >= total) {
      rows.add(row);
      continue;
    }
    final title = row.title.substring(0, match.start);
    var last = first;
    while (last < total && i + 1 < changes.length) {
      final next = changes[i + 1];
      if (next.paths.length != 1 ||
          next.paths.single != row.paths.single ||
          next.title != '$title (part ${last + 1} of $total)') break;
      last++;
      i++;
    }
    rows.add(last == first
        ? row
        : (title: '$title (parts $first–$last of $total)', paths: row.paths));
  }
  return rows;
}

String _clock(Duration elapsed) =>
    '${elapsed.inMinutes}:${elapsed.inSeconds.remainder(60).toString().padLeft(2, '0')}';

class PlanReview extends StatefulWidget {
  const PlanReview({
    super.key,
    required this.commits,
    required this.membership,
    required this.repository,
    required this.verify,
    required this.checks,
    required this.retryTargets,
    required this.unfinishedTargets,
    required this.policy,
    required this.omittedFiles,
    this.canAsk = false,
    this.onReviewSlicingRules,
    this.onOpenPublishReview,
    this.refreshLive,
    this.previousView,
  });

  final List<AtomicCommitUnit> commits;
  final Map<String, List<DiffHunk>> membership;
  final String repository;
  final Future<bool> Function() verify;
  final PlanChecks checks;
  final Set<String> retryTargets;
  final Set<String> unfinishedTargets;
  final GuardrailPolicy policy;
  final List<String> omittedFiles;
  final bool canAsk;
  final Future<void> Function()? onReviewSlicingRules;
  final VoidCallback? onOpenPublishReview;
  final ValueChanged<DraftView>? refreshLive;
  final DraftView? previousView;

  @override
  State<PlanReview> createState() => _PlanReviewState();
}

class _PlanReviewState extends State<PlanReview> {
  String? selected;
  bool chooseScope = false;
  bool raw = false;
  bool detailed = false;
  late final folders = _folderDrafts();

  Map<String, List<AtomicCommitUnit>> _folderDrafts() {
    final groups = <String, List<AtomicCommitUnit>>{};
    final sources =
        matchingTestSources(changed.map((f) => f.replaceAll('\\', '/')));
    for (final commit in widget.commits) {
      final paths = {
        ...commit.changedFiles,
        ...(widget.membership[commit.id] ?? const <DiffHunk>[])
            .map((hunk) => hunk.filePath),
      }.map((value) {
        final h = value.replaceAll('\\', '/');
        final original = h;
        final path = sources[original] ?? original;
        final end = path.lastIndexOf('/');
        return end < 0 ? '.' : path.substring(0, end);
      }).toSet();
      // Never separate a commit that spans multiple folders.
      if (paths.length != 1) continue;
      (groups[paths.single] ??= []).add(commit);
    }
    groups.removeWhere((_, group) =>
        group.length < 2 || group.length == widget.commits.length);
    return groups;
  }

  bool get running => widget.checks.running;
  SliceCheckResult? get result => widget.checks.result;
  bool get stale => widget.checks.stale;
  bool verifying = false;
  bool expandedTargets = false;
  Future<List<String>>? preview;
  void updateSelection() {
    preview = null;
    widget.checks.select(enabled);
    notice = null;
  }

  String? notice;

  late final findings =
      reviewAdditions(widget.membership.values.expand((h) => h));
  late final blockers = <String, List<String>>{
    for (final commit in widget.commits) commit.id: validate(commit),
  }..removeWhere((_, reasons) => reasons.isEmpty);

  int get unavoidablyLargeHunks => widget.commits
      .where((commit) => blockers.containsKey(commit.id))
      .expand((commit) => widget.membership[commit.id] ?? const <DiffHunk>[])
      .where((hunk) =>
          hunk.additionsCount + hunk.deletionsCount >
          widget.policy.maxLocPerCommit)
      .length;

  int get minimumLocLimitForLineBlockers => widget.commits
      .where((commit) => (blockers[commit.id] ?? const <String>[])
          .any((reason) => reason.startsWith('Commit exceeds LOC threshold')))
      .fold<int>(widget.policy.maxLocPerCommit,
          (limit, commit) => commit.totalLoc > limit ? commit.totalLoc : limit);

  List<String> validate(AtomicCommitUnit commit) {
    final hunks = widget.membership[commit.id]!;
    return widget.policy.validateCommit(commit.copyWith(
      changedFiles: {
        ...commit.changedFiles,
        ...hunks.map((h) => h.filePath),
      }.toList(),
      additions: hunks.fold<int>(0, (n, h) => n + h.additionsCount),
      deletions: hunks.fold<int>(0, (n, h) => n + h.deletionsCount),
    ));
  }

  late final changed = {
    ...widget.membership.values.expand((h) => h).map((h) => h.filePath),
    ...widget.commits.expand((commit) => commit.changedFiles),
  };
  late final targets = changed.where(isSupportedTest).toSet().toList()..sort();
  late final Set<String> enabled;

  @override
  void initState() {
    super.initState();
    final view = widget.previousView;
    raw = view?.markdown ?? false;
    detailed = view?.detailed ?? false;
    final scope = view?.scope;
    if (scope != null) {
      if (scope.startsWith('folder:') &&
          folders.containsKey(scope.substring(7))) {
        selected = scope;
      } else {
        // A regroup can assign the same ordinal to a different commit.
        chooseScope = true;
      }
    }
    widget.checks.addListener(_update);
    final saved = widget.checks.selection;
    // A saved path is eligible only if this snapshot still offers it.
    enabled = saved?.intersection(targets.toSet()) ?? targets.toSet();
    final root = widget.repository;
    final sources = changed.difference(targets.toSet()).toList();
    if (sources.isEmpty) return;
    discoverRelatedTests(root, sources).then((matches) {
      if (!mounted || matches.isEmpty) return;
      setState(() {
        // Never expand an existing selection after the user has reviewed it.
        final firstTargets = targets.isEmpty && widget.checks.selection == null;
        targets.addAll(matches.where((path) => !targets.contains(path)));
        if (saved != null &&
            identical(saved, widget.checks.selection) &&
            !running &&
            !stale &&
            preview == null) {
          enabled.addAll(matches.where(saved.contains));
        }
        if (firstTargets) {
          enabled.addAll(targets);
          expandedTargets = true;
        }
      });
    });
  }

  @override
  void dispose() {
    widget.checks.removeListener(_update);
    super.dispose();
  }

  Future<bool> verify() async {
    var valid = false;
    try {
      valid = await widget.verify();
    } catch (_) {
      valid = false;
    }
    if (!mounted) return false;
    if (!valid) widget.checks.invalidate();
    return valid && !stale;
  }

  void _update() {
    if (mounted) setState(() {});
  }

  void run() {
    notice = null;
    widget.checks.run(enabled);
  }

  String? get draftFolder =>
      selected?.startsWith('folder:') == true ? selected!.substring(7) : null;

  List<AtomicCommitUnit> get draftCommits {
    final folder = draftFolder;
    if (folder != null) return folders[folder]!;
    if (selected == null) return widget.commits;
    return widget.commits.where((c) => selected == 'commit:${c.id}').toList();
  }

  Set<String> get draftTargets {
    final files = draftCommits
        .expand((c) => [
              ...c.changedFiles,
              ...(widget.membership[c.id] ?? const <DiffHunk>[])
                  .map((h) => h.filePath),
            ])
        .toSet();
    return matchingTargets(files, targets);
  }

  List<_DraftChange> get changes => [
        for (final commit in draftCommits)
          (
            title: commit.conventionalTitle,
            paths: {
              ...commit.changedFiles,
              ...(widget.membership[commit.id] ?? const <DiffHunk>[])
                  .map((h) => h.filePath),
            }
          ),
      ];

  String agentReviewQuestion() {
    final commits = draftCommits;
    final files = commits
        .expand((commit) => [
              ...commit.changedFiles,
              ...(widget.membership[commit.id] ?? const <DiffHunk>[])
                  .map((hunk) => hunk.filePath),
            ])
        .toSet()
        .toList()
      ..sort();
    return [
      'Review the current working-tree diff in this Otto repository for likely correctness bugs, behavioral regressions, security issues, and missing tests.',
      'Focus on these proposed commit groups:',
      for (final commit in commits) '- ${commit.conventionalTitle}',
      if (files.isNotEmpty) 'Changed files in scope: ${files.join(', ')}.',
      'Before sending this question to an AI provider, attach a reviewed working-changes diff in Otto so the provider receives the code. Keep the attachment within the file scope above when possible.',
      'Return only actionable findings with severity, file and line, concise evidence, and a minimal fix. State assumptions and ask for missing context.',
      'Do not edit files, run commands, stage, commit, or publish. This is a review request only.',
    ].join('\n');
  }

  String draft([List<_DraftChange>? rows]) {
    final folder = draftFolder;
    final commits = draftCommits;
    final hunks =
        commits.expand((c) => widget.membership[c.id] ?? const <DiffHunk>[]);
    final Set<String> files = {
      ...hunks.map((h) => h.filePath),
      ...commits.expand((commit) => commit.changedFiles),
    };
    final manualChecks = _manualCheckPaths(files);
    final issues = selected == null ? findings : reviewAdditions(hunks);
    final checks = result;
    final outcomes = widget.checks.outcomes;
    final attempted = checks?.checkedFiles
            .map((path) => path.replaceAll('\\', '/'))
            .toSet() ??
        <String>{};
    attempted.addAll(outcomes.keys);
    final scopeTargets = matchingTargets(files,
        {...attempted, ...targets.map((path) => path.replaceAll('\\', '/'))});
    final matching = attempted.intersection(scopeTargets).toList()..sort();
    final requested = widget.checks.requested;
    final skipped = targets
        .map((path) => path.replaceAll('\\', '/'))
        .where((path) => selected == null || scopeTargets.contains(path))
        .toSet()
        .difference(attempted);
    return [
      if (folder != null)
        '# Changes in `$folder`'
      else
        '# ${commits.length == 1 ? commits.first.conventionalTitle : 'Changes across ${files.length} files'}',
      '',
      '## Proposed changes',
      for (final row
          in rows ?? (detailed ? changes : _compactChanges(changes))) ...[
        '- ${row.title}',
        for (final path in row.paths) '  - `$path`',
      ],
      '',
      '## Review notes',
      for (final c in commits)
        for (final reason in blockers[c.id] ?? const <String>[])
          '- ${c.conventionalTitle} · $reason',
      if (selected == null && widget.omittedFiles.isNotEmpty)
        '- Excluded files without text hunks · ${widget.omittedFiles.join(', ')}',
      if (manualChecks.isNotEmpty)
        '- Manual checks required; Otto has no built-in runner for ${manualChecks.map((path) => '`$path`').join(', ')}.',
      if (issues.isEmpty) 'No matching warning patterns in added lines.',
      for (final issue in issues) '- ${issue.label}',
      '',
      '## Working tree checks',
      if (running)
        'Checks in progress.'
      else if (outcomes.isNotEmpty &&
          (selected == null || matching.isNotEmpty)) ...[
        'Latest result per test file for this working tree.',
        for (final entry in outcomes.entries)
          if (selected == null || scopeTargets.contains(entry.key))
            '  - ${entry.value.name} · `${entry.key}`',
      ] else if (checks == null)
        'Not run in this review.'
      else if (selected != null && matching.isEmpty)
        'No matching test target was run for this proposal.'
      else if (checks.fileStatuses.isNotEmpty) ...[
        if (selected == null) '${checks.status.name} · ${checks.summary}',
        for (final entry in checks.fileStatuses.entries)
          if (selected == null ||
              matching.contains(entry.key.replaceAll('\\', '/')))
            '  - ${entry.value.name} · `${entry.key}`',
      ] else if (selected != null) ...[
        'Plan run ${checks.status.name} · ${matching.length} matching test ${matching.length == 1 ? "file" : "files"} started.',
        for (final path in matching) '  - `$path`',
      ] else ...[
        '${checks.status.name} · ${checks.summary}',
        if (checks.command.isNotEmpty) 'Commands started · ${checks.command}',
      ],
      if (!running &&
          (checks != null || outcomes.isNotEmpty) &&
          skipped.isNotEmpty) ...[
        'Not run · ${skipped.length} matching test ${skipped.length == 1 ? "file" : "files"}.',
        for (final path in skipped)
          '  - ${requested.contains(path) ? "Selected but not started" : "Not selected"} · `$path`',
      ],
    ].join('\n');
  }

  Widget questionButton(String question, {String label = 'Draft question'}) =>
      Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
              message:
                  'Prepare an editable chat draft. Nothing is sent until you choose a provider and send it.',
              child: desk.SurfaceAction(
                  bare: true,
                  icon: const Icon(Icons.chat_bubble_outline, size: 15),
                  onPressed: running || verifying || stale
                      ? null
                      : () async {
                          setState(() => verifying = true);
                          try {
                            if (await verify() && mounted && !stale)
                              Navigator.pop(context, question);
                          } finally {
                            if (mounted) setState(() => verifying = false);
                          }
                        },
                  child: Text(label))));

  Future<void> copy() async {
    setState(() {
      verifying = true;
      notice = null;
    });
    try {
      if (!await verify()) return;
      await Clipboard.setData(ClipboardData(text: draft()));
      if (mounted) setState(() => notice = 'Draft copied as Markdown.');
    } catch (_) {
      if (mounted) {
        setState(() => notice =
            'Clipboard unavailable. Select the draft text to copy it.');
      }
    } finally {
      if (mounted) setState(() => verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = running || verifying;
    final scoped = selected == null ? null : draftTargets;
    final unfinished = targets
        .where((path) =>
            widget.unfinishedTargets.contains(path.replaceAll('\\', '/')))
        .toSet();
    final retry = targets
        .where(
            (path) => widget.retryTargets.contains(path.replaceAll('\\', '/')))
        .toSet();
    final related = targets
        .where((file) => !changed.contains(file) && !enabled.contains(file))
        .toList();
    final manualChecks = _manualCheckPaths(changed);

    final checks = result;
    final left =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _Heading(Icons.account_tree_outlined, 'Commit plan'),
      Text(
          '${widget.commits.length} proposed ${widget.commits.length == 1 ? 'commit' : 'commits'} · ${changed.length} ${changed.length == 1 ? 'file' : 'files'}',
          style: desk.face(13, weight: FontWeight.w500)),
      if (blockers.isNotEmpty || widget.omittedFiles.isNotEmpty)
        desk.Fold(
          warning: true,
          title: Text([
            if (blockers.isNotEmpty)
              '${blockers.length} blocked by slicing rules',
            if (widget.omittedFiles.isNotEmpty)
              '${widget.omittedFiles.length} ${widget.omittedFiles.length == 1 ? 'file' : 'files'} excluded',
          ].join(' · ')),
          children: [
            if (blockers.isNotEmpty)
              desk.Detail(
                title: const Text('Why these groups are blocked'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(unavoidablyLargeHunks > 0
                        ? '$unavoidablyLargeHunks individual diff ${unavoidablyLargeHunks == 1 ? 'hunk exceeds' : 'hunks exceed'} the ${widget.policy.maxLocPerCommit}-line limit. Otto keeps each hunk intact.'
                        : 'These groups exceed the current commit guardrails.'),
                    if (minimumLocLimitForLineBlockers >
                        widget.policy.maxLocPerCommit)
                      Text(
                          'The smallest limit that clears the line-count blockers in this plan is $minimumLocLimitForLineBlockers LOC. Change it only if your team permits larger commits; file-count blockers may remain.'),
                    if (widget.onReviewSlicingRules != null)
                      desk.SurfaceAction(
                        bare: true,
                        icon: const Icon(Icons.tune_rounded, size: 15),
                        onPressed: widget.onReviewSlicingRules == null
                            ? null
                            : () =>
                                unawaited(widget.onReviewSlicingRules!.call()),
                        child: const Text('Open slicing rules'),
                      ),
                  ],
                ),
              ),
            for (final c in widget.commits)
              if (blockers.containsKey(c.id))
                desk.Detail(
                  title: Text(c.conventionalTitle),
                  subtitle: Text(blockers[c.id]!.join('\n')),
                ),
            for (final path in widget.omittedFiles)
              desk.Detail(
                  title: Text(path),
                  subtitle: const Text('No text hunks to review')),
          ],
        ),
      const desk.Hairline(height: 26),
      const _Heading(Icons.manage_search_rounded, 'Code review'),
      Text(
          'Pattern scan · ${findings.length} ${findings.length == 1 ? 'warning' : 'warnings'} in added lines',
          style: desk.face(13, weight: FontWeight.w500)),
      const SizedBox(height: 4),
      const Text(
          'Fast local checks can miss semantic bugs and flag harmless patterns. Review the diff and run relevant tests. Scans include merge markers, breakpoints, empty catches and common Dart, Go, JS/TS and Python mistakes.'),
      if (widget.canAsk)
        questionButton(
          agentReviewQuestion(),
          label: 'Prepare agent review',
        ),
      for (final issue in findings)
        desk.Fold(
          warning: true,
          title: Text(issue.reason),
          subtitle: Text('${issue.path}:${issue.line}'),
          children: [
            SelectableText(issue.context,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
            const SizedBox(height: 8),
            Text(issue.suggestion),
            if (widget.canAsk) questionButton(findingQuestion(issue)),
          ],
        ),
      const desk.Hairline(height: 26),
      const _Heading(Icons.terminal_rounded, 'Working tree checks'),
      if (manualChecks.isNotEmpty)
        desk.Fold(
          warning: true,
          title: Text(
              'Manual checks needed · ${manualChecks.length} source ${manualChecks.length == 1 ? 'file' : 'files'}'),
          subtitle: const Text(
              'Otto has no built-in test runner for these languages. Automated results do not cover them.'),
          children: [
            for (final path in manualChecks)
              desk.Detail(
                title: Text(path),
                subtitle: Text(
                    '${manualCheckLanguage(path)} changes need manual verification.'),
              ),
          ],
        ),
      if (targets.isEmpty)
        Text(manualChecks.isNotEmpty
            ? 'No supported test targets were found for these changes. No automated checks are selected.'
            : 'No matching supported test targets were found. No automated checks are selected.')
      else ...[
        const Text(
            'Runs selected Flutter, Python, Node and Jest tests, and selected tests from Go packages on this computer. Python checks use pytest. Stops at the first failure.'),
        if (targets.length > 4)
          Align(
            alignment: Alignment.centerLeft,
            child: desk.SurfaceAction(
              bare: true,
              onPressed: () =>
                  setState(() => expandedTargets = !expandedTargets),
              icon:
                  Icon(expandedTargets ? Icons.expand_less : Icons.expand_more),
              child: Text(
                  '${enabled.length} of ${targets.length} test files selected'),
            ),
          ),
        if (unfinished.isNotEmpty && !retry.containsAll(unfinished))
          Align(
              alignment: Alignment.centerLeft,
              child: desk.SurfaceAction(
                bare: true,
                icon: const Icon(Icons.playlist_add_check),
                onPressed: busy || stale
                    ? null
                    : () => setState(() {
                          enabled
                            ..clear()
                            ..addAll(unfinished);
                          updateSelection();
                        }),
                child: Text('Select unfinished checks (${unfinished.length})'),
              )),
        if (retry.isNotEmpty)
          Align(
              alignment: Alignment.centerLeft,
              child: desk.SurfaceAction(
                bare: true,
                icon: const Icon(Icons.replay),
                onPressed: busy || stale
                    ? null
                    : () => setState(() {
                          enabled
                            ..clear()
                            ..addAll(retry);
                          updateSelection();
                        }),
                child: Text('Select previously failed tests (${retry.length})'),
              )),
        if (scoped != null)
          if (scoped.isEmpty)
            const Text(
                'No matching tests found for this draft. The plan selection is unchanged.')
          else if (scoped.length == enabled.length &&
              enabled.containsAll(scoped))
            const Text('Only matching tests for this draft are selected.')
          else
            Align(
                alignment: Alignment.centerLeft,
                child: desk.SurfaceAction(
                  bare: true,
                  icon: const Icon(Icons.filter_alt_outlined),
                  onPressed: busy || stale
                      ? null
                      : () => setState(() {
                            enabled
                              ..clear()
                              ..addAll(scoped);
                            updateSelection();
                          }),
                  child: Text('Select only draft tests (${scoped.length})'),
                )),
        if (related.isNotEmpty)
          Align(
              alignment: Alignment.centerLeft,
              child: desk.SurfaceAction(
                bare: true,
                icon: const Icon(Icons.add),
                onPressed: busy || stale
                    ? null
                    : () => setState(() {
                          enabled.addAll(related);
                          updateSelection();
                        }),
                child: Text('Include related tests (${related.length})'),
              )),
        if (targets.length <= 4 || expandedTargets) ...[
          if (targets.length > 1)
            Align(
              alignment: Alignment.centerLeft,
              child: desk.SurfaceAction(
                bare: true,
                onPressed: busy || stale
                    ? null
                    : () => setState(() {
                          if (enabled.length == targets.length) {
                            enabled.clear();
                          } else {
                            enabled.addAll(targets);
                          }
                          updateSelection();
                        }),
                child: Text(enabled.length == targets.length
                    ? 'Clear selection'
                    : 'Select all tests'),
              ),
            ),
          for (final file in targets)
            desk.ToggleRow(
                title: Text(file),
                subtitle: file.endsWith('_test.go')
                    ? Text(changed.contains(file)
                        ? 'Runs named tests from this file'
                        : 'Related test · runs named tests from this file')
                    : changed.contains(file)
                        ? null
                        : const Text('Related test · unchanged'),
                value: enabled.contains(file),
                onChanged: busy || stale
                    ? null
                    : (value) => setState(() {
                          if (value == true) {
                            enabled.add(file);
                          } else {
                            enabled.remove(file);
                          }
                          updateSelection();
                        })),
        ],
        if (enabled.isNotEmpty && !running)
          Align(
            alignment: Alignment.centerLeft,
            child: desk.SurfaceAction(
              bare: true,
              icon: const Icon(Icons.terminal, size: 16),
              child:
                  Text(preview == null ? 'Preview commands' : 'Hide commands'),
              onPressed: stale || busy
                  ? null
                  : () => setState(() {
                        preview = preview == null
                            ? widget.checks.runner
                                .preview(widget.repository, enabled.toList())
                            : null;
                      }),
            ),
          ),
        if (preview != null && !running)
          FutureBuilder<List<String>>(
            future: preview,
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Could not resolve the selected targets.');
              if (!snapshot.hasData)
                return const Text('Resolving test targets…');
              return SelectableText(snapshot.data!.join('\n'),
                  style:
                      const TextStyle(fontFamily: 'monospace', fontSize: 13));
            },
          ),
        if (running) ...[
          Text(widget.checks.progress ?? 'Running checks…'),
          StreamBuilder<int>(
            stream: Stream.periodic(const Duration(seconds: 1), (i) => i + 1),
            builder: (_, tick) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Elapsed ${_clock(widget.checks.elapsed)}',
                    style: desk.face(12, color: desk.quiet)),
                if ((tick.data ?? 0) >= 20 &&
                    !widget.checks.receivedOutput) ...[
                  const SizedBox(height: 4),
                  Text(
                    'No test output yet. The command may be resolving dependencies or compiling before tests start.',
                    style: desk.face(12, color: desk.quiet),
                  ),
                ],
              ],
            ),
          ),
          desk.SurfaceAction(
              bare: true,
              onPressed: widget.checks.stop,
              child: const Text('Stop checks')),
        ] else
          Align(
              alignment: Alignment.centerLeft,
              child: desk.SurfaceAction(
                  onPressed: stale || busy || enabled.isEmpty ? null : run,
                  child: Text('Run selected checks (${enabled.length})'))),
        if (checks != null) ...[
          Text(checks.summary),
          if (checks.duration > Duration.zero)
            Text('Check time ${_clock(checks.duration)}',
                style: desk.face(12, color: desk.quiet)),
          if (checks.failureExcerpt case final excerpt?)
            SelectableText(excerpt,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (widget.canAsk &&
              (checks.status == SliceCheckStatus.failed ||
                  checks.status == SliceCheckStatus.timedOut))
            questionButton(checkQuestion(checks)),
          if (checks.output.isNotEmpty)
            desk.Fold(
                title: const Text('Check output'),
                children: [SelectableText(checks.output)]),
        ],
      ],
    ]);
    final allChanges = changes;
    final compact = _compactChanges(allChanges);
    final markdown = draft(detailed ? allChanges : compact);
    final right =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(
            child: _Heading(Icons.description_outlined, 'Draft pull request')),
        desk.SurfaceAction(
            bare: true,
            icon: const Icon(Icons.code_rounded),
            onPressed: () => setState(() => raw = !raw),
            child: Text(raw ? 'Preview' : 'Markdown'))
      ]),
      const Text('Preview only. Nothing is published.'),
      const SizedBox(height: 12),
      desk.ChoiceMenu(
        width: 394,
        value: selected ?? '',
        entries: [
          (id: '', label: 'Entire plan', icon: Icons.layers_outlined),
          for (final entry in folders.entries)
            (
              id: 'folder:${entry.key}',
              label: '${entry.key} · ${entry.value.length} commits',
              icon: Icons.folder_outlined
            ),
          for (final commit in widget.commits)
            (
              id: 'commit:${commit.id}',
              label: commit.conventionalTitle,
              icon: Icons.commit_rounded
            )
        ],
        onSelected: busy || stale
            ? null
            : (value) => setState(() {
                  selected = value == '' ? null : value;
                  chooseScope = false;
                  notice = null;
                }),
      ),
      if (folders.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                'Folder drafts include matching tests. Commits spanning multiple source folders stay separate.',
                style: desk.face(11, color: desk.quiet))),
      const SizedBox(height: 16),
      if (compact.length < allChanges.length)
        Align(
            alignment: Alignment.centerLeft,
            child: desk.SurfaceAction(
              bare: true,
              icon: Icon(detailed ? Icons.unfold_less : Icons.unfold_more),
              onPressed: verifying
                  ? null
                  : () => setState(() {
                        detailed = !detailed;
                        notice = null;
                      }),
              child: Text(detailed
                  ? 'Summarize split commits'
                  : 'List all ${allChanges.length} commits'),
            )),
      if (raw)
        SelectableText(markdown,
            style: desk.face(12).copyWith(fontFamily: 'Consolas'))
      else
        _DraftBody(markdown),
    ]);
    Widget pane(Widget child) => SingleChildScrollView(
        primary: false, padding: const EdgeInsets.all(22), child: child);
    return desk.DialogKeys(
        child: Center(
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(maxWidth: 1040, maxHeight: 734),
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: desk.panel,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xff404246)),
                            boxShadow: const [
                              BoxShadow(
                                  blurRadius: 42,
                                  color: Color(0x66000000),
                                  offset: Offset(0, 16))
                            ]),
                        child: DefaultTextStyle(
                            style: desk.face(12, color: desk.quiet),
                            child: Column(children: [
                              Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(22, 18, 22, 16),
                                  child: Row(children: [
                                    const Icon(Icons.rate_review_outlined,
                                        size: 19, color: desk.quiet),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(
                                            'Review changes and prepare PRs',
                                            style: desk.face(17,
                                                weight: FontWeight.w600))),
                                    Text('LOCAL REVIEW',
                                        style: desk.face(10,
                                            color: desk.leaf,
                                            weight: FontWeight.w600)),
                                  ])),
                              const desk.Hairline(height: 0),
                              Expanded(
                                  child: LayoutBuilder(
                                      builder: (context, size) => size
                                                  .maxWidth <
                                              780
                                          ? pane(Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                  left,
                                                  const desk.Hairline(
                                                      height: 30),
                                                  right
                                                ]))
                                          : Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                  Expanded(
                                                      flex: 10,
                                                      child: pane(left)),
                                                  Container(
                                                      width: 1,
                                                      color: desk.rule),
                                                  Expanded(
                                                      flex: 11,
                                                      child: ColoredBox(
                                                          color: const Color(
                                                              0xff191a1c),
                                                          child: pane(right)))
                                                ]))),
                              const desk.Hairline(height: 0),
                              Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 18, vertical: 12),
                                  child: Row(children: [
                                    if (stale || chooseScope || notice != null)
                                      Expanded(
                                          child: Semantics(
                                              liveRegion: true,
                                              child: Text(stale
                                                  ? widget.refreshLive == null
                                                      ? 'Could not verify this plan. Close and regroup before continuing.'
                                                      : 'This preview is out of date. Refresh to review the latest changes.'
                                                  : chooseScope
                                                      ? 'The previous scope changed. Choose a draft before copying.'
                                                      : notice!)))
                                    else
                                      const Spacer(),
                                    desk.SurfaceAction(
                                        bare: true,
                                        onPressed: () => Navigator.pop(context),
                                        child: Text(running
                                            ? 'Continue in background'
                                            : 'Close')),
                                    if (widget.onOpenPublishReview != null) ...[
                                      const SizedBox(width: 8),
                                      desk.SurfaceAction(
                                        bare: true,
                                        onPressed: stale || busy
                                            ? null
                                            : () {
                                                Navigator.pop(context);
                                                widget.onOpenPublishReview!();
                                              },
                                        child:
                                            const Text('Open Review & publish'),
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    if (stale && widget.refreshLive != null)
                                      desk.SurfaceAction(
                                        primary: true,
                                        icon: const Icon(Icons.refresh_rounded),
                                        onPressed: busy
                                            ? null
                                            : () => widget.refreshLive!((
                                                  scope: chooseScope
                                                      ? widget
                                                          .previousView?.scope
                                                      : selected,
                                                  markdown: raw,
                                                  detailed: detailed
                                                )),
                                        child: const Text('Refresh review'),
                                      )
                                    else
                                      desk.SurfaceAction(
                                          primary: true,
                                          icon: const Icon(Icons.copy_rounded),
                                          onPressed:
                                              stale || busy || chooseScope
                                                  ? null
                                                  : copy,
                                          child: const Text('Copy draft')),
                                  ])),
                            ])))))));
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(children: [
        Icon(icon, size: 16, color: desk.quiet),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text, style: desk.face(14, weight: FontWeight.w600)))
      ]));
}

class _DraftBody extends StatelessWidget {
  const _DraftBody(this.markdown);
  final String markdown;
  @override
  Widget build(BuildContext context) => SelectionArea(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final line in markdown.split('\n'))
          if (line.isEmpty)
            const SizedBox(height: 10)
          else if (line.startsWith('#'))
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    line.replaceFirst(RegExp(r'^#+ '), '').replaceAll('`', ''),
                    style: desk.face(line.startsWith('# ') ? 17 : 13,
                        weight: FontWeight.w600)))
          else if (line.startsWith('  - '))
            Padding(
                padding: const EdgeInsets.only(left: 22, bottom: 10),
                child: Text(line.substring(4).replaceAll('`', ''),
                    style: desk.face(11.5, color: desk.quiet)))
          else
            Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (line.startsWith('- '))
                        const Padding(
                            padding: EdgeInsets.only(top: 2, right: 8),
                            child: Icon(Icons.commit_rounded,
                                color: desk.quiet, size: 14)),
                      Expanded(
                          child: Text(line.replaceFirst(RegExp(r'^- '), ''),
                              style: desk.face(12.5,
                                  color: line.contains('exceeds')
                                      ? desk.ember
                                      : desk.ink)))
                    ]))
      ]));
}
