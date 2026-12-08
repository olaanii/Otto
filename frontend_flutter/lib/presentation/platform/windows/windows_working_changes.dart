import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../domain/models/diff_hunk.dart';
import 'windows_fluent_theme.dart';

/// Working changes & diff inspector matching Figma frame 261:193.
class OttoWorkingChangesView extends StatefulWidget {
  final List<FileDiff> diffs;
  final Set<String> selectedHunkIds;
  final int selectedFileIndex;
  final int maxLoc;
  final bool isSplitDiff;
  final ValueChanged<bool> onToggleSplitDiff;
  final ValueChanged<int> onSelectFile;
  final ValueChanged<DiffHunk> onToggleHunk;
  final VoidCallback onAutoSlice;
  final VoidCallback? onViewTestDiff;
  final void Function(String type, String scope, String summary) onQuickCommit;
  final Widget bottomComposer;

  const OttoWorkingChangesView({
    super.key,
    required this.diffs,
    required this.selectedHunkIds,
    required this.selectedFileIndex,
    this.maxLoc = 80,
    required this.isSplitDiff,
    required this.onToggleSplitDiff,
    required this.onSelectFile,
    required this.onToggleHunk,
    required this.onAutoSlice,
    this.onViewTestDiff,
    required this.onQuickCommit,
    required this.bottomComposer,
  });

  @override
  State<OttoWorkingChangesView> createState() => _OttoWorkingChangesViewState();
}

class _OttoWorkingChangesViewState extends State<OttoWorkingChangesView> {
  String _commitType = 'refactor';
  final _scopeCtrl = TextEditingController(text: 'diff');
  final _summaryCtrl = TextEditingController(text: 'extract tokenizer pass');

  static const _commitTypes = [
    'feat',
    'fix',
    'refactor',
    'perf',
    'docs',
    'test',
    'chore',
  ];

  @override
  void dispose() {
    _scopeCtrl.dispose();
    _summaryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.diffs.isEmpty) {
      return _emptyState();
    }

    final fileIdx = widget.selectedFileIndex.clamp(0, widget.diffs.length - 1);
    final selectedFile = widget.diffs[fileIdx];
    final stagedCount = selectedFile.hunks
        .where((h) => widget.selectedHunkIds.contains(h.id))
        .length;
    final totalLoc = widget.diffs
        .expand((f) => f.hunks)
        .where((h) => widget.selectedHunkIds.contains(h.id))
        .fold<int>(0, (s, h) => s + h.additionsCount + h.deletionsCount);
    final displayLoc = totalLoc > 0 ? totalLoc : (selectedFile.additions + selectedFile.deletions);

    final coupledTestFile = widget.diffs
        .where((f) => f.filePath.contains('test'))
        .map((f) => f.filePath)
        .firstOrNull;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Center Diff Inspector + Composer
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: OttoScrollFade(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(82, 13, 82, 40),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _contextualHeader(
                          filePath: selectedFile.filePath,
                          stagedCount: stagedCount,
                          coupledTestFile: coupledTestFile,
                          displayLoc: displayLoc,
                        ),
                        const SizedBox(height: 16),
                        for (final hunk in selectedFile.hunks) ...[
                          _diffCard(hunk),
                          const SizedBox(height: 12),
                        ],
                        if (coupledTestFile != null) ...[
                          const SizedBox(height: 16),
                          _coupledTestBanner(coupledTestFile, displayLoc),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: widget.bottomComposer,
                  ),
                ),
              ),
            ],
          ),
        ),
        // Right Working Changes & Quick Commit Panel
        Container(
          width: 390,
          decoration: const BoxDecoration(
            color: OttoColors.mainBg,
            border: Border(left: BorderSide(color: OttoColors.border, width: 1)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 0, 33, 67),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Working changes (${widget.diffs.length})',
                            style: OttoTypography.inter(
                              size: 12,
                              weight: FontWeight.w600,
                              color: OttoColors.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: widget.onAutoSlice,
                          borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              color: OttoColors.raisedRow,
                              borderRadius:
                                  BorderRadius.circular(OttoRadii.buttonSm),
                              border: Border.all(
                                  color: OttoColors.border, width: 1),
                            ),
                            child: Text(
                              'Auto-slice',
                              style: OttoTypography.inter(
                                size: 12,
                                weight: FontWeight.w600,
                                color: OttoColors.accentCyan,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.builder(
                        itemCount: widget.diffs.length,
                        itemBuilder: (context, idx) {
                          final fd = widget.diffs[idx];
                          final isSelected = idx == fileIdx;
                          final statusChar = fd.isNew ? 'A' : (fd.isDeleted ? 'D' : 'M');
                          final statusColor = fd.isNew
                              ? OttoColors.statusGreen
                              : (fd.isDeleted
                                  ? OttoColors.dangerRed
                                  : OttoColors.statusYellow);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: InkWell(
                              onTap: () => widget.onSelectFile(idx),
                              borderRadius:
                                  BorderRadius.circular(OttoRadii.chip),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isSelected ? 9 : 8,
                                  vertical: isSelected ? 5 : 4,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? OttoColors.selectedSlice
                                      : Colors.transparent,
                                  borderRadius:
                                      BorderRadius.circular(OttoRadii.chip),
                                  border: isSelected
                                      ? Border.all(
                                          color: OttoColors.accentCyan,
                                          width: 1)
                                      : null,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      statusChar,
                                      style: OttoTypography.mono(
                                        size: 11.5,
                                        color: statusColor,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        fd.filePath,
                                        style: OttoTypography.mono(
                                          size: 11.5,
                                          color: isSelected
                                              ? OttoColors.textPrimary
                                              : OttoColors.textSecondary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '+${fd.additions} -${fd.deletions}',
                                      style: OttoTypography.mono(
                                        size: 11.5,
                                        color: OttoColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              _quickCommitStrip(displayLoc),
            ],
          ),
        ),
      ],
    );
  }

  Widget _contextualHeader({
    required String filePath,
    required int stagedCount,
    required String? coupledTestFile,
    required int displayLoc,
  }) =>
      Container(
        padding: const EdgeInsets.only(top: 12, bottom: 13),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: OttoColors.border, width: 1)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          filePath,
                          style: OttoTypography.inter(
                            size: 20,
                            weight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: OttoColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: OttoColors.raisedRow,
                          borderRadius:
                              BorderRadius.circular(OttoRadii.buttonSm),
                          border:
                              Border.all(color: OttoColors.border, width: 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 4,
                              height: 4,
                              decoration: const BoxDecoration(
                                color: OttoColors.statusGreen,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Slice 1 · $displayLoc/${widget.maxLoc} LOC',
                              style: OttoTypography.inter(
                                size: 12,
                                weight: FontWeight.w600,
                                color: OttoColors.statusGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$stagedCount hunks staged${coupledTestFile != null ? ' · coupled with $coupledTestFile' : ''} · \$0 token cost',
                    style: OttoTypography.inter(
                      size: 12,
                      color: OttoColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: OttoColors.windowBg,
                borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
                border: Border.all(color: OttoColors.border, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _diffModeTab('Unified', !widget.isSplitDiff,
                      () => widget.onToggleSplitDiff(false)),
                  const SizedBox(width: 4),
                  _diffModeTab('Split', widget.isSplitDiff,
                      () => widget.onToggleSplitDiff(true)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _diffModeTab(String label, bool active, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: active ? OttoColors.raisedRow : Colors.transparent,
            borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
          ),
          child: Text(
            label,
            style: OttoTypography.inter(
              size: 13,
              weight: FontWeight.w600,
              color: active ? OttoColors.textPrimary : OttoColors.textSecondary,
            ),
          ),
        ),
      );

  Widget _diffCard(DiffHunk hunk) {
    final isStaged = widget.selectedHunkIds.contains(hunk.id);
    return Container(
      decoration: BoxDecoration(
        color: OttoColors.surface,
        borderRadius: BorderRadius.circular(OttoRadii.card),
        border: Border.all(color: OttoColors.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              border:
                  Border(bottom: BorderSide(color: OttoColors.border, width: 1)),
            ),
            child: Row(
              children: [
                InkWell(
                  onTap: () => widget.onToggleHunk(hunk),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: isStaged
                          ? OttoColors.accentCyan
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isStaged
                            ? OttoColors.accentCyan
                            : OttoColors.borderInput,
                        width: 1,
                      ),
                    ),
                    child: isStaged
                        ? const Icon(Icons.check_rounded,
                            size: 12, color: OttoColors.windowBg)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hunk.header,
                    style: OttoTypography.mono(
                      size: 11.5,
                      color: OttoColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '+${hunk.additionsCount} -${hunk.deletionsCount}',
                  style: OttoTypography.mono(
                    size: 11.5,
                    color: OttoColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (widget.isSplitDiff) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: const BoxDecoration(
                color: OttoColors.windowBg,
                border: Border(bottom: BorderSide(color: OttoColors.border, width: 1)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Original (Before)',
                      style: OttoTypography.inter(
                        size: 11,
                        weight: FontWeight.w500,
                        color: OttoColors.textMuted,
                      ),
                    ),
                  ),
                  Container(width: 1, height: 12, color: OttoColors.border),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Modified (After)',
                      style: OttoTypography.inter(
                        size: 11,
                        weight: FontWeight.w500,
                        color: OttoColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final pair in _pairSplitLines(hunk.lines))
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _splitCell(pair.$1, isLeft: true)),
                    Container(width: 1, color: OttoColors.border),
                    Expanded(child: _splitCell(pair.$2, isLeft: false)),
                  ],
                ),
              ),
          ] else
            for (final line in hunk.lines)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                color: line.type == DiffLineType.addition
                    ? OttoColors.diffAddedBg
                    : (line.type == DiffLineType.deletion
                        ? OttoColors.diffDeletedBg
                        : Colors.transparent),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${line.newLineNumber ?? line.oldLineNumber ?? ''}',
                        style: OttoTypography.mono(
                          size: 12.5,
                          weight: FontWeight.w400,
                          color: line.type == DiffLineType.addition
                              ? OttoColors.statusGreen
                              : (line.type == DiffLineType.deletion
                                  ? OttoColors.dangerRed
                                  : OttoColors.textSecondary),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        line.type == DiffLineType.addition
                            ? '+ ${line.content}'
                            : (line.type == DiffLineType.deletion
                                ? '- ${line.content}'
                                : '  ${line.content}'),
                        style: OttoTypography.mono(
                          size: 12.5,
                          weight: FontWeight.w400,
                          color: line.type == DiffLineType.addition
                              ? OttoColors.statusGreen
                              : (line.type == DiffLineType.deletion
                                  ? OttoColors.dangerRed
                                  : OttoColors.textSecondary),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  List<(DiffLine?, DiffLine?)> _pairSplitLines(List<DiffLine> lines) {
    final pairs = <(DiffLine?, DiffLine?)>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      if (line.type == DiffLineType.context) {
        pairs.add((line, line));
        i++;
      } else if (line.type == DiffLineType.deletion) {
        final deletions = <DiffLine>[];
        while (i < lines.length && lines[i].type == DiffLineType.deletion) {
          deletions.add(lines[i]);
          i++;
        }
        final additions = <DiffLine>[];
        while (i < lines.length && lines[i].type == DiffLineType.addition) {
          additions.add(lines[i]);
          i++;
        }
        final count = deletions.length > additions.length
            ? deletions.length
            : additions.length;
        for (var k = 0; k < count; k++) {
          pairs.add((
            k < deletions.length ? deletions[k] : null,
            k < additions.length ? additions[k] : null,
          ));
        }
      } else if (line.type == DiffLineType.addition) {
        pairs.add((null, line));
        i++;
      } else {
        i++;
      }
    }
    return pairs;
  }

  Widget _splitCell(DiffLine? line, {required bool isLeft}) {
    if (line == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        color: OttoColors.windowBg.withValues(alpha: 0.45),
      );
    }
    final isDel = line.type == DiffLineType.deletion;
    final isAdd = line.type == DiffLineType.addition;
    final bg = isDel
        ? OttoColors.diffDeletedBg
        : (isAdd ? OttoColors.diffAddedBg : Colors.transparent);
    final fg = isDel
        ? OttoColors.dangerRed
        : (isAdd ? OttoColors.statusGreen : OttoColors.textSecondary);
    final lineNum = isLeft ? line.oldLineNumber : line.newLineNumber;
    final prefix = isDel ? '- ' : (isAdd ? '+ ' : '  ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      color: bg,
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              '${lineNum ?? ''}',
              style: OttoTypography.mono(
                size: 12,
                weight: FontWeight.w400,
                color: fg.withValues(alpha: 0.8),
              ),
            ),
          ),
          Expanded(
            child: Text(
              '$prefix${line.content}',
              style: OttoTypography.mono(
                size: 12,
                weight: FontWeight.w400,
                color: fg,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _coupledTestBanner(String testFile, int totalLoc) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.border, width: 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  SvgPicture.asset(
                    'assets/icons/icon_test_coupling.svg',
                    width: 14,
                    height: 14,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Test Coupling active: ',
                            style: OttoTypography.inter(
                              size: 13,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                          TextSpan(
                            text: '$testFile\n',
                            style: OttoTypography.mono(
                              size: 11.5,
                              color: OttoColors.accentCyan,
                            ),
                          ),
                          TextSpan(
                            text:
                                '(+8 -5) bundled into Slice 1 (total $totalLoc ≤ ${widget.maxLoc} LOC).',
                            style: OttoTypography.inter(
                              size: 13,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            InkWell(
              onTap: widget.onViewTestDiff,
              borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
                decoration: BoxDecoration(
                  color: OttoColors.buttonBg,
                  borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
                  border: Border.all(color: OttoColors.borderInput, width: 1),
                ),
                child: Text(
                  'View test diff',
                  style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w600,
                    color: OttoColors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _quickCommitStrip(int displayLoc) => Container(
        padding: const EdgeInsets.fromLTRB(12, 13, 12, 12),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.composer),
          border: const Border(
            top: BorderSide(color: OttoColors.border, width: 1),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Quick commit',
                  style: OttoTypography.inter(
                    size: 12,
                    weight: FontWeight.w600,
                    color: OttoColors.textSecondary,
                  ),
                ),
                Text(
                  '$displayLoc/${widget.maxLoc} LOC',
                  style: OttoTypography.mono(
                    size: 11.5,
                    color: OttoColors.statusGreen,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: PopupMenuButton<String>(
                    color: OttoColors.surface,
                    onSelected: (v) => setState(() => _commitType = v),
                    itemBuilder: (_) => [
                      for (final t in _commitTypes)
                        PopupMenuItem(
                          value: t,
                          child: Text(t, style: const TextStyle(fontSize: 12)),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: OttoColors.buttonBg,
                        borderRadius: BorderRadius.circular(OttoRadii.chip),
                        border: Border.all(
                            color: OttoColors.borderInput, width: 1),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _commitType,
                            style: OttoTypography.mono(
                              size: 11.5,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                          SvgPicture.asset(
                            'assets/icons/icon_chevd.svg',
                            width: 13,
                            height: 13,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: OttoColors.buttonBg,
                      borderRadius: BorderRadius.circular(OttoRadii.chip),
                      border:
                          Border.all(color: OttoColors.borderInput, width: 1),
                    ),
                    child: TextField(
                      controller: _scopeCtrl,
                      style: OttoTypography.mono(
                        size: 11.5,
                        color: OttoColors.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: OttoColors.mainBg,
                borderRadius: BorderRadius.circular(OttoRadii.chip),
                border: Border.all(color: OttoColors.borderInput, width: 1),
              ),
              child: TextField(
                controller: _summaryCtrl,
                style: OttoTypography.inter(
                  size: 13,
                  color: OttoColors.textPrimary,
                ),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: () => widget.onQuickCommit(
                _commitType,
                _scopeCtrl.text.trim(),
                _summaryCtrl.text.trim(),
              ),
              borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
              child: Container(
                height: 34,
                decoration: BoxDecoration(
                  color: OttoColors.accentCyan,
                  borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Slice & commit',
                  style: OttoTypography.inter(
                    size: 13,
                    weight: FontWeight.w600,
                    color: OttoColors.windowBg,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _emptyState() => Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: OttoColors.surface,
            borderRadius: BorderRadius.circular(OttoRadii.composer),
            border: Border.all(color: OttoColors.border, width: 1),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Working tree clean',
                style: OttoTypography.inter(
                  size: 16,
                  weight: FontWeight.w600,
                  color: OttoColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'No uncommitted file diffs detected in this repository.',
                style: OttoTypography.inter(
                  size: 12.5,
                  color: OttoColors.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
}
