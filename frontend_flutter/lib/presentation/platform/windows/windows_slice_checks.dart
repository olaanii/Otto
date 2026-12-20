import 'package:flutter/material.dart';

import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/guardrail_policy.dart';
import 'desktop_controls.dart' as desk;
import 'windows_fluent_theme.dart';

enum _Filter {
  all('All'),
  running('Running'),
  failed('Failed'),
  incomplete('Incomplete'),
  passed('Passed'),
  pending('Not run'),
  rules('Rule issues');

  const _Filter(this.label);
  final String label;
}

typedef _Row = ({
  int index,
  AtomicCommitUnit commit,
  _Filter outcome,
  String label,
  bool flagged,
  String? ruleIssue,
});

bool _matches(_Row row, _Filter filter) =>
    filter == _Filter.all ||
    filter == row.outcome ||
    filter == _Filter.rules && row.flagged;

/// The inspector uses the original graph indices, even when the list is filtered.
class WindowsSliceChecks extends StatefulWidget {
  const WindowsSliceChecks({
    super.key,
    required this.commits,
    required this.selectedId,
    required this.policy,
    required this.results,
    required this.runningId,
    required this.onSelect,
    required this.onOpenStack,
  });

  final List<AtomicCommitUnit> commits;
  final String selectedId;
  final GuardrailPolicy policy;
  final Map<String, SliceCheckResult> results;
  final String? runningId;
  final ValueChanged<String> onSelect;
  final VoidCallback onOpenStack;

  @override
  State<WindowsSliceChecks> createState() => _WindowsSliceChecksState();
}

class _WindowsSliceChecksState extends State<WindowsSliceChecks> {
  _Filter _filter = _Filter.all;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  bool _reveal = true;

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  _Row _row(int index, AtomicCommitUnit commit) {
    final issues = widget.policy.validateCommit(commit);
    final (outcome, label) = widget.runningId == commit.id
        ? (_Filter.running, 'Running')
        : switch (widget.results[commit.id]?.status) {
            SliceCheckStatus.passed => (_Filter.passed, 'Passed'),
            SliceCheckStatus.failed => (_Filter.failed, 'Failed'),
            SliceCheckStatus.timedOut => (_Filter.incomplete, 'Timed out'),
            SliceCheckStatus.stopped => (_Filter.incomplete, 'Stopped'),
            SliceCheckStatus.unavailable => (_Filter.incomplete, 'Unavailable'),
            null => (_Filter.pending, 'Not run'),
          };
    return (
      index: index,
      commit: commit,
      outcome: outcome,
      label: label,
      flagged: issues.isNotEmpty,
      ruleIssue: issues.firstOrNull,
    );
  }

  String _ruleIssueLabel(String message) {
    final loc = RegExp(r'\((\d+) > (\d+) LOC\)').firstMatch(message);
    if (loc != null) return 'LOC ${loc[1]} / ${loc[2]}';
    final files = RegExp(r'\((\d+) > (\d+) files\)').firstMatch(message);
    if (files != null) return 'Files ${files[1]} / ${files[2]}';
    if (message.startsWith('Invalid conventional commit type')) {
      return 'Invalid type';
    }
    if (message == 'Commit summary must not be empty') return 'Missing message';
    if (message.startsWith('Commit summary exceeds')) return 'Message too long';
    return 'Rule issue';
  }

  @override
  void didUpdateWidget(WindowsSliceChecks oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the selected result in view as it transitions into or out of a run.
    final i = widget.commits.indexWhere((c) => c.id == widget.selectedId);
    if (i >= 0 && !_matches(_row(i, widget.commits[i]), _filter)) {
      _filter = _Filter.all;
      _reveal = true;
    }
  }

  void _apply(List<_Row> rows, _Filter filter) {
    final choices = rows.where((row) => _matches(row, filter));
    setState(() {
      _filter = filter;
      _reveal = true;
    });
    if (choices.isNotEmpty &&
        !choices.any((r) => r.commit.id == widget.selectedId)) {
      widget.onSelect(choices.first.commit.id);
    }
  }

  List<_Row> _searchResults() {
    final query = _search.text.trim().toLowerCase();
    return [
      for (final (i, c) in widget.commits.indexed)
        if (query.isEmpty ||
            c.conventionalTitle.toLowerCase().contains(query) ||
            c.branchName.toLowerCase().contains(query) ||
            c.changedFiles.any((path) => path.toLowerCase().contains(query)))
          _row(i, c),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final rows = _searchResults();
    final visible = rows.where((r) => _matches(r, _filter)).toList();
    final extent = 24 + MediaQuery.textScalerOf(context).scale(14) * 3;
    if (_reveal) {
      _reveal = false;
      final index =
          visible.indexWhere((row) => row.commit.id == widget.selectedId);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.jumpTo(
            (index * extent).clamp(0.0, _scroll.position.maxScrollExtent));
      });
    }
    return ColoredBox(
      color: OttoColors.mainBg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text('Slice checks',
                    style: desk.face(18, weight: FontWeight.w600))),
            desk.SurfaceAction(
                bare: true,
                onPressed: widget.onOpenStack,
                child: const Text('View stack')),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            style: desk.face(13),
            cursorColor: desk.accent,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: desk.panel,
              hintText: 'Find a slice, file or branch',
              hintStyle: desk.face(13, color: desk.quiet),
              prefixIcon: const Icon(Icons.search, color: desk.quiet, size: 17),
              prefixIconConstraints: const BoxConstraints(minWidth: 36),
              suffixIconConstraints: const BoxConstraints(minWidth: 36),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : desk.SurfaceAction(
                      bare: true,
                      onPressed: () {
                        _search.clear();
                        setState(() => _reveal = true);
                      },
                      child: const Icon(Icons.close,
                          semanticLabel: 'Clear search')),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: const BorderSide(color: desk.rule)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: const BorderSide(color: desk.accent)),
            ),
            onChanged: (_) => _apply(_searchResults(), _filter),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 3, runSpacing: 3, children: [
            for (final filter in _Filter.values)
              if (filter == _filter ||
                  filter == _Filter.all ||
                  rows.any((row) => _matches(row, filter)))
                Semantics(
                    selected: _filter == filter,
                    child: desk.SurfaceAction(
                      selected: _filter == filter,
                      bare: true,
                      onPressed: () => _apply(rows, filter),
                      child: Text(
                          '${filter.label}  ${rows.where((r) => _matches(r, filter)).length}'),
                    )),
          ]),
          const SizedBox(height: 8),
          Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: desk.SurfaceAction(
                          onPressed: () {
                            _search.clear();
                            _apply(const [], _Filter.all);
                          },
                          child: const Text('No matches · Clear filters')))
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: visible.length,
                      itemExtent: extent,
                      itemBuilder: (context, index) {
                        final row = visible[index];
                        final c = row.commit;
                        final selected = c.id == widget.selectedId;
                        final color = switch (row.outcome) {
                          _Filter.passed => desk.leaf,
                          _Filter.failed => const Color(0xffff998f),
                          _Filter.incomplete => desk.ember,
                          _Filter.running => desk.accent,
                          _ => desk.quiet,
                        };
                        final path = c.changedFiles
                                .where((p) => p.toLowerCase().contains(query))
                                .firstOrNull ??
                            c.changedFiles.firstOrNull ??
                            c.branchName;
                        return Semantics(
                          key: ValueKey(c.id),
                          selected: selected,
                          child: Container(
                            decoration: const BoxDecoration(
                                border:
                                    Border(top: BorderSide(color: desk.rule))),
                            child: desk.SurfaceAction(
                              bare: true,
                              selected: selected,
                              radius: 6,
                              onPressed: () => widget.onSelect(c.id),
                              child: Row(children: [
                                Text((row.index + 1).toString().padLeft(2, '0'),
                                    style: desk.face(12, color: desk.quiet)),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(c.conventionalTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: desk.face(13,
                                              weight: FontWeight.w600)),
                                      Text(path,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              desk.face(12, color: desk.quiet)),
                                    ])),
                                const SizedBox(width: 8),
                                Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(row.label,
                                          style: desk.face(12, color: color)),
                                      if (row.ruleIssue case final issue?)
                                        Tooltip(
                                          message: issue,
                                          child: Text(
                                            _ruleIssueLabel(issue),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: desk.face(11,
                                                color: desk.ember),
                                          ),
                                        ),
                                    ]),
                              ]),
                            ),
                          ),
                        );
                      },
                    )),
        ]),
      ),
    );
  }
}
