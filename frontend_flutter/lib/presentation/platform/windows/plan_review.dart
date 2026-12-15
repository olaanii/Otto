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

class PlanReview extends StatefulWidget {
  const PlanReview({
    super.key,
    required this.commits,
    required this.membership,
    required this.repository,
    required this.verify,
    required this.checks,
    required this.policy,
    required this.omittedFiles,
  });

  final List<AtomicCommitUnit> commits;
  final Map<String, List<DiffHunk>> membership;
  final String repository;
  final Future<bool> Function() verify;
  final PlanChecks checks;
  final GuardrailPolicy policy;
  final List<String> omittedFiles;

  @override
  State<PlanReview> createState() => _PlanReviewState();
}

class _PlanReviewState extends State<PlanReview> {
  String? selected;
  bool raw = false;
  late final folders = _folderDrafts();

  Map<String, List<AtomicCommitUnit>> _folderDrafts() {
    final groups = <String, List<AtomicCommitUnit>>{};
    for (final commit in widget.commits) {
      final paths = widget.membership[commit.id]!.map((h) {
        final path = h.filePath.replaceAll('\\', '/');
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

  List<String> validate(AtomicCommitUnit commit) {
    final hunks = widget.membership[commit.id]!;
    return widget.policy.validateCommit(commit.copyWith(
      changedFiles: hunks.map((h) => h.filePath).toSet().toList(),
      additions: hunks.fold<int>(0, (n, h) => n + h.additionsCount),
      deletions: hunks.fold<int>(0, (n, h) => n + h.deletionsCount),
    ));
  }

  late final changed =
      widget.membership.values.expand((h) => h).map((h) => h.filePath).toSet();
  late final targets = changed
      .where((f) => f.endsWith('_test.dart') || f.endsWith('_test.go'))
      .toSet()
      .toList()
    ..sort();
  late final enabled = widget.checks.selection?.toSet() ?? targets.toSet();

  @override
  void initState() {
    super.initState();
    widget.checks.addListener(_update);
    targets.addAll(enabled.difference(targets.toSet()));
    final root = widget.repository;
    final sources = changed.difference(targets.toSet()).toList();
    if (sources.isEmpty) return;
    discoverRelatedTests(root, sources).then((matches) {
      if (!mounted || matches.isEmpty) return;
      setState(() {
        // Never expand an existing selection after the user has reviewed it.
        final selected = enabled;
        targets.addAll(matches.where((path) => !targets.contains(path)));
        if (selected.isEmpty && targets.isNotEmpty) expandedTargets = true;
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
    return valid;
  }

  void _update() {
    if (mounted) setState(() {});
  }

  void run() {
    notice = null;
    widget.checks.run(enabled);
  }

  String draft() {
    final folder =
        selected?.startsWith('folder:') == true ? selected!.substring(7) : null;
    final commits = folder != null
        ? folders[folder]!
        : widget.commits
            .where((c) => selected == null || selected == 'commit:${c.id}')
            .toList();
    final hunks = commits.expand((c) => widget.membership[c.id]!);
    final files = hunks.map((h) => h.filePath).toSet();
    final issues = selected == null ? findings : reviewAdditions(hunks);
    final checks = result;
    final relevant = selected == null ||
        checks == null ||
        checks.checkedFiles
            .map((path) => path.replaceAll('\\', '/'))
            .any(files.expand(testCandidates).toSet().contains);
    return [
      if (folder != null)
        '# Changes in `$folder`'
      else
        '# ${commits.length == 1 ? commits.first.conventionalTitle : 'Changes across ${files.length} files'}',
      '',
      '## Proposed changes',
      for (final commit in commits) ...[
        '- ${commit.conventionalTitle}',
        for (final path
            in widget.membership[commit.id]!.map((h) => h.filePath).toSet())
          '  - `$path`',
      ],
      '',
      '## Review notes',
      for (final c in commits)
        for (final reason in blockers[c.id] ?? const <String>[])
          '- ${c.conventionalTitle} · $reason',
      if (selected == null && widget.omittedFiles.isNotEmpty)
        '- Excluded files without text hunks · ${widget.omittedFiles.join(', ')}',
      if (issues.isEmpty) 'No matching warning patterns in added lines.',
      for (final issue in issues) '- ${issue.label}',
      '',
      '## Working tree checks',
      if (!relevant)
        'No matching test target was run for this proposal.'
      else if (checks == null)
        'Not run in this review.'
      else ...[
        '${checks.status.name} · ${checks.summary}',
        if (checks.command.isNotEmpty) 'Commands started · ${checks.command}',
      ],
    ].join('\n');
  }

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
          'Added lines · ${findings.length} potential ${findings.length == 1 ? 'issue' : 'issues'}',
          style: desk.face(13, weight: FontWeight.w500)),
      const SizedBox(height: 4),
      const Text(
          'Scans for merge markers, focused tests, breakpoints, empty catches, JS/TS assignments and mutable Python defaults.'),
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
          ],
        ),
      const desk.Hairline(height: 26),
      const _Heading(Icons.terminal_rounded, 'Working tree checks'),
      if (targets.isEmpty)
        const Text('No matching Flutter or Go test files found.')
      else ...[
        const Text(
            'Runs selected Flutter tests and Go packages on this computer. Stops at the first failure.'),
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
                subtitle: changed.contains(file)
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
          const Text('Running checks…'),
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
          if (checks.failureExcerpt case final excerpt?)
            SelectableText(excerpt,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (checks.output.isNotEmpty)
            desk.Fold(
                title: const Text('Check output'),
                children: [SelectableText(checks.output)]),
        ],
      ],
    ]);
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
                  notice = null;
                }),
      ),
      if (folders.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                'Folder drafts include only commits entirely within that folder.',
                style: desk.face(11, color: desk.quiet))),
      const SizedBox(height: 16),
      if (raw)
        SelectableText(draft(),
            style: desk.face(12).copyWith(fontFamily: 'Consolas'))
      else
        _DraftBody(draft()),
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
                                    if (stale || notice != null)
                                      Expanded(
                                          child: Semantics(
                                              liveRegion: true,
                                              child: Text(stale
                                                  ? 'Could not verify this plan. Close and regroup before continuing.'
                                                  : notice!)))
                                    else
                                      const Spacer(),
                                    desk.SurfaceAction(
                                        bare: true,
                                        onPressed: () => Navigator.pop(context),
                                        child: Text(running
                                            ? 'Continue in background'
                                            : 'Close')),
                                    const SizedBox(width: 8),
                                    desk.SurfaceAction(
                                        primary: true,
                                        icon: const Icon(Icons.copy_rounded),
                                        onPressed: stale || busy ? null : copy,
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
