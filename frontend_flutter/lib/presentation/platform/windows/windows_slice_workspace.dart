import 'package:flutter/material.dart';
import 'check_status_text.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/models/guardrail_policy.dart';
import 'windows_fluent_theme.dart';

/// Right-hand "Commit" inspector panel matching Figma frames 254:310 & 259:1741.
class OttoCommitInspector extends StatefulWidget {
  final AtomicCommitUnit? commit;
  final int sliceIndex;
  final int totalSlices;
  final int maxLoc;
  final GuardrailPolicy policy;
  final VoidCallback onInspectSplitDiff;
  final SliceCheckResult? checkResult;
  final List<FileDiff> currentDiffs;
  final bool isRunningChecks;
  final bool checksFirst;
  final VoidCallback? onStopChecks;
  final bool canRunChecks;
  final VoidCallback onRunChecks;

  const OttoCommitInspector({
    super.key,
    required this.commit,
    required this.sliceIndex,
    required this.totalSlices,
    this.maxLoc = 80,
    this.policy = const GuardrailPolicy(),
    required this.onInspectSplitDiff,
    required this.onRunChecks,
    this.checkResult,
    this.currentDiffs = const [],
    this.isRunningChecks = false,
    this.checksFirst = false,
    this.onStopChecks,
    this.canRunChecks = true,
  });

  @override
  State<OttoCommitInspector> createState() => _OttoCommitInspectorState();
}

class _OttoCommitInspectorState extends State<OttoCommitInspector> {
  bool _inspectHovered = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.commit;
    final locUsed = c?.totalLoc ?? 0;
    final locLeft = (widget.maxLoc - locUsed).clamp(0, widget.maxLoc);
    final progress = widget.maxLoc > 0
        ? (locUsed / widget.maxLoc).clamp(0.0, 1.0)
        : (locUsed > 0 ? 1.0 : 0.0);
    final violations = c == null
        ? <String>[]
        : widget.policy
            .copyWith(maxLocPerCommit: widget.maxLoc)
            .validateCommit(c);
    final title = c?.conventionalTitle ?? 'No slice selected';
    final files = c?.changedFiles ?? const <String>[];

    return Container(
      width: 390,
      decoration: const BoxDecoration(
        color: OttoColors.mainBg,
        border: Border(left: BorderSide(color: OttoColors.border, width: 1)),
      ),
      padding: const EdgeInsets.fromLTRB(36, 19, 61, 83),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.checksFirst) ...[
                    Text('Checks',
                        style: OttoTypography.inter(
                          size: 16,
                          weight: FontWeight.w600,
                          color: OttoColors.accentCyan,
                        )),
                    const SizedBox(height: 8),
                    _checksCard(),
                    const SizedBox(height: 20),
                  ],
                  Container(
                    padding: const EdgeInsets.only(bottom: 13),
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: OttoColors.border, width: 1),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Commit',
                          style: OttoTypography.inter(
                            size: 16,
                            weight: FontWeight.w600,
                            letterSpacing: -0.1,
                            color: OttoColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Slice ${widget.sliceIndex} of ${widget.totalSlices}',
                          style: OttoTypography.mono(
                            size: 11.5,
                            weight: FontWeight.w500,
                            color: OttoColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Message',
                    style: OttoTypography.inter(
                      size: 12,
                      weight: FontWeight.w600,
                      color: OttoColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    title,
                    style: OttoTypography.inter(
                      size: 13,
                      weight: FontWeight.w600,
                      color: OttoColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (c != null)
                    Text(
                        violations.isEmpty
                            ? 'Slicing rules passed'
                            : violations.join('\n'),
                        style: OttoTypography.inter(
                            size: 12,
                            color: violations.isEmpty
                                ? OttoColors.statusGreen
                                : OttoColors.statusYellow)),
                  const SizedBox(height: 20),
                  Text(
                    'LOC budget',
                    style: OttoTypography.inter(
                      size: 12,
                      weight: FontWeight.w600,
                      color: OttoColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '$locUsed / ${widget.maxLoc}',
                        style: OttoTypography.inter(
                          size: 20,
                          weight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: OttoColors.textPrimary,
                        ),
                      ),
                      Flexible(
                        child: Text(
                          locUsed > widget.maxLoc
                              ? '${locUsed - widget.maxLoc} lines over the limit'
                              : '$locLeft LOC left in this slice',
                          style: OttoTypography.inter(
                            size: 12,
                            color: OttoColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 4,
                      child: LinearProgressIndicator(
                        value: progress,
                        backgroundColor: OttoColors.surface,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          locUsed > widget.maxLoc * 0.85
                              ? OttoColors.statusYellow
                              : OttoColors.accentCyan,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Files (${files.length} / ${widget.policy.maxFilesPerCommit})',
                    style: OttoTypography.inter(
                      size: 12,
                      weight: FontWeight.w600,
                      color: OttoColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < files.length; i++)
                    Builder(builder: (context) {
                      final selectedRefs = c?.proposedHunks
                          ?.where((ref) => ref.filePath == files[i])
                          .toList();
                      final selectedIds =
                          selectedRefs?.map((ref) => ref.id).toSet() ??
                              const <String>{};
                      final scopedHunks = selectedIds.isEmpty
                          ? const <DiffHunk>[]
                          : widget.currentDiffs
                              .where((diff) => diff.filePath == files[i])
                              .expand((diff) => diff.hunks)
                              .where((hunk) => selectedIds.contains(hunk.id))
                              .toList();
                      final hasExactStats = selectedRefs != null &&
                          selectedRefs.isNotEmpty &&
                          scopedHunks.length == selectedIds.length;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: OttoColors.surface,
                          borderRadius: BorderRadius.circular(OttoRadii.chip),
                          border:
                              Border.all(color: OttoColors.border, width: 1),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file_outlined,
                                size: 14, color: OttoColors.textMuted),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                files[i],
                                style: OttoTypography.mono(
                                  size: 11.5,
                                  color: OttoColors.textPrimary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (hasExactStats) ...[
                              const SizedBox(width: 8),
                              Text.rich(
                                TextSpan(children: [
                                  TextSpan(
                                    text:
                                        '+${scopedHunks.fold<int>(0, (n, h) => n + h.additionsCount)}',
                                    style: OttoTypography.mono(
                                        size: 11.5,
                                        color: OttoColors.statusGreen),
                                  ),
                                  const TextSpan(text: ' '),
                                  TextSpan(
                                    text:
                                        '-${scopedHunks.fold<int>(0, (n, h) => n + h.deletionsCount)}',
                                    style: OttoTypography.mono(
                                        size: 11.5,
                                        color: OttoColors.dangerRed),
                                  ),
                                ]),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  if (!widget.checksFirst) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Checks',
                      style: OttoTypography.inter(
                        size: 12,
                        weight: FontWeight.w600,
                        color: OttoColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    _checksCard(),
                  ],
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.only(top: 13),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: OttoColors.border, width: 1),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 36,
                  child: OutlinedButton.icon(
                    onPressed: widget.isRunningChecks
                        ? widget.onStopChecks
                        : widget.canRunChecks
                            ? widget.onRunChecks
                            : null,
                    icon: widget.isRunningChecks
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text(widget.isRunningChecks
                        ? (widget.onStopChecks == null
                            ? 'Running checks…'
                            : 'Stop checks')
                        : widget.checkResult == null
                            ? 'Run checks'
                            : 'Rerun checks'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OttoColors.textPrimary,
                      side: const BorderSide(color: OttoColors.borderInput),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                MouseRegion(
                  onEnter: (_) => setState(() => _inspectHovered = true),
                  onExit: (_) => setState(() => _inspectHovered = false),
                  child: InkWell(
                    onTap: widget.onInspectSplitDiff,
                    borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                    child: Container(
                      height: 38,
                      decoration: BoxDecoration(
                        color: _inspectHovered
                            ? OttoColors.hoverSurface
                            : OttoColors.buttonBg,
                        borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                        border:
                            Border.all(color: OttoColors.borderInput, width: 1),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SvgPicture.asset(
                            'assets/icons/icon_inspect_diff.svg',
                            width: 14,
                            height: 14,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Inspect split diff',
                            style: OttoTypography.inter(
                              size: 13,
                              weight: FontWeight.w600,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _checksCard() {
    final result = widget.checkResult;
    final color = switch (result?.status) {
      SliceCheckStatus.passed => OttoColors.statusGreen,
      SliceCheckStatus.failed ||
      SliceCheckStatus.timedOut =>
        OttoColors.dangerRed,
      SliceCheckStatus.unavailable ||
      SliceCheckStatus.stopped =>
        OttoColors.statusYellow,
      null => OttoColors.textMuted,
    };
    final title = widget.isRunningChecks
        ? 'Checks are running for this slice…'
        : result?.summary ?? 'Not yet run for this slice.';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: OttoColors.surface,
        borderRadius: BorderRadius.circular(OttoRadii.chip),
        border: Border.all(color: OttoColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(
              result?.passed == true
                  ? Icons.check_circle_outline
                  : Icons.info_outline,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: CheckStatusText(
                title,
                style: OttoTypography.inter(size: 11.5, color: color),
              ),
            ),
          ]),
          if (widget.isRunningChecks) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(minHeight: 3),
          ],
          if (result != null && result.command.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
                [
                  '${result.duration.inMilliseconds} ms',
                  if (result.exitCode != null) 'Exit code ${result.exitCode}',
                ].join(' · '),
                style: OttoTypography.caption),
            const SizedBox(height: 6),
            Text(
              result.command,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  OttoTypography.mono(size: 10.5, color: OttoColors.textMuted),
            ),
            SelectableText(
              'Scope: ${result.checkedFiles.join(', ')}',
              style:
                  OttoTypography.mono(size: 10.5, color: OttoColors.textMuted),
            ),
          ],
          if (result != null && result.output.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 110),
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: OttoColors.windowBg,
                borderRadius: BorderRadius.circular(4),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  result.output,
                  style: OttoTypography.mono(
                      size: 10, color: OttoColors.textSecondary),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Center "Atomic Slicer Guardrails" panel matching Figma frame 259:1741.
class OttoGuardrailsPanel extends StatelessWidget {
  final GuardrailPolicy policy;

  const OttoGuardrailsPanel({
    super.key,
    required this.policy,
  });

  static const _prefixes = [
    'feat',
    'fix',
    'refactor',
    'perf',
    'docs',
    'test',
    'chore',
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(82, 71, 82, 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 768),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Slicing rules',
              style: OttoTypography.inter(
                size: 20,
                weight: FontWeight.w600,
                letterSpacing: -0.2,
                color: OttoColors.textPrimary,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: OttoColors.surface,
                borderRadius: BorderRadius.circular(OttoRadii.card),
                border: Border.all(color: OttoColors.border, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Line limit',
                              style: OttoTypography.inter(
                                size: 13,
                                weight: FontWeight.w600,
                                color: OttoColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Maximum additions + deletions per atomic commit',
                              style: OttoTypography.inter(
                                size: 12,
                                color: OttoColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 5),
                        decoration: BoxDecoration(
                          color: OttoColors.mainBg,
                          borderRadius: BorderRadius.circular(OttoRadii.chip),
                          border: Border.all(
                              color: OttoColors.borderInput, width: 1),
                        ),
                        child: Text(
                          '${policy.maxLocPerCommit} LOC',
                          style: OttoTypography.mono(
                            size: 12.5,
                            weight: FontWeight.w400,
                            color: OttoColors.accentCyan,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.only(top: 13),
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: OttoColors.border, width: 1),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'File limit',
                                style: OttoTypography.inter(
                                  size: 13,
                                  weight: FontWeight.w600,
                                  color: OttoColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Maximum files modified per atomic commit',
                                style: OttoTypography.inter(
                                  size: 12,
                                  color: OttoColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 5),
                          decoration: BoxDecoration(
                            color: OttoColors.mainBg,
                            borderRadius: BorderRadius.circular(OttoRadii.chip),
                            border: Border.all(
                                color: OttoColors.borderInput, width: 1),
                          ),
                          child: Text(
                            '${policy.maxFilesPerCommit} files',
                            style: OttoTypography.mono(
                              size: 12.5,
                              weight: FontWeight.w400,
                              color: OttoColors.accentCyan,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.only(top: 13),
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: OttoColors.border, width: 1),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Conventional Commit Prefixes',
                          style: OttoTypography.inter(
                            size: 13,
                            weight: FontWeight.w600,
                            color: OttoColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final prefix in _prefixes)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 5),
                                decoration: BoxDecoration(
                                  color: OttoColors.mainBg,
                                  borderRadius:
                                      BorderRadius.circular(OttoRadii.chip),
                                  border: Border.all(
                                      color: OttoColors.border, width: 1),
                                ),
                                child: Text(
                                  prefix,
                                  style: OttoTypography.mono(
                                    size: 11.5,
                                    color: OttoColors.textPrimary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Center Stack / DAG timeline view matching Figma frames 254:310, 256:863, 257:1174.
class OttoStackTimelinePane extends StatelessWidget {
  final List<AtomicCommitUnit> commits;
  final int selectedBranchIndex;
  final int selectedSliceIndex;
  final bool isDagMode;
  final String baseBranch;
  final int maxLoc;
  final ValueChanged<bool> onModeSwitch;
  final ValueChanged<int> onSelectBranch;
  final ValueChanged<int> onSelectSlice;
  final VoidCallback onCancelRebase;

  const OttoStackTimelinePane({
    super.key,
    required this.commits,
    required this.selectedBranchIndex,
    required this.selectedSliceIndex,
    required this.isDagMode,
    this.baseBranch = 'main',
    this.maxLoc = 80,
    required this.onModeSwitch,
    required this.onSelectBranch,
    required this.onSelectSlice,
    required this.onCancelRebase,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 8),
        // Segmented Stack | DAG switcher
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
              _segTab('Stack', !isDagMode, () => onModeSwitch(false)),
              const SizedBox(width: 4),
              _segTab('DAG', isDagMode, () => onModeSwitch(true)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: isDagMode
              ? _buildDagGraphView()
              : OttoScrollFade(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(82, 12, 82, 40),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (commits.isEmpty)
                          _emptyStackCard()
                        else
                          Stack(
                            children: [
                              Positioned(
                                left: 8,
                                top: 16,
                                bottom: 16,
                                child: Container(
                                    width: 1, color: OttoColors.border),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(left: 20),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (var i = 0;
                                        i < commits.length;
                                        i++) ...[
                                      _prArticleCard(commits[i], i),
                                      const SizedBox(height: 12),
                                    ],
                                    _baseBranchRow(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 24),
                        _rebasePreviewBar(),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildDagGraphView() {
    if (commits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(82, 12, 82, 40),
        child: _emptyStackCard(),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 8, 48, 24),
      child: Container(
        decoration: BoxDecoration(
          color: OttoColors.windowBg,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.border, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: const BoxDecoration(
                color: OttoColors.surface,
                border: Border(
                    bottom: BorderSide(color: OttoColors.border, width: 1)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: OttoColors.accentCyan,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Topological Dependency DAG',
                        style: OttoTypography.inter(
                          size: 12.5,
                          weight: FontWeight.w600,
                          color: OttoColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${commits.length} nodes · base: ${baseBranch.isEmpty ? 'unavailable' : baseBranch}',
                    style: OttoTypography.mono(
                      size: 11.5,
                      color: OttoColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: OttoScrollFade(
                child: _DagCanvas(
                  commits: commits,
                  selectedBranchIndex: selectedBranchIndex,
                  baseBranch: baseBranch,
                  maxLoc: maxLoc,
                  statusInfoOf: _statusInfo,
                  onSelectNode: onSelectBranch,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _segTab(String label, bool active, VoidCallback onTap) => InkWell(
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

  Widget _prArticleCard(AtomicCommitUnit c, int index) {
    final isExpanded = index == selectedBranchIndex;
    final prNum = c.prNumber ?? (44 - index);
    final statusInfo = _statusInfo(c.status);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        InkWell(
          onTap: () => onSelectBranch(index),
          borderRadius: BorderRadius.circular(OttoRadii.card),
          child: Container(
            padding: const EdgeInsets.all(17),
            decoration: BoxDecoration(
              color: OttoColors.surface,
              borderRadius: BorderRadius.circular(OttoRadii.card),
              border: Border.all(
                color: isExpanded ? OttoColors.accentCyan : OttoColors.border,
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '#$prNum ${c.conventionalTitle}',
                            style: OttoTypography.inter(
                              size: 13,
                              weight: FontWeight.w600,
                              color: OttoColors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${c.branchName} · ${c.changedFiles.length.clamp(1, 9)} commits',
                            style: OttoTypography.mono(
                              size: 11.5,
                              color: OttoColors.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: OttoColors.raisedRow,
                        borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
                        border: Border.all(color: OttoColors.border, width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              color: statusInfo.$2,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            statusInfo.$1,
                            style: OttoTypography.inter(
                              size: 12,
                              weight: FontWeight.w600,
                              color: statusInfo.$3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (isExpanded) ...[
                  const SizedBox(height: 12),
                  _sliceCard(
                    index: 0,
                    title: c.conventionalTitle,
                    meta:
                        '${c.changedFiles.length.clamp(1, 9)} files · +${c.additions} -${c.deletions}',
                    loc: c.totalLoc,
                    dotColor: OttoColors.accentCyan,
                  ),
                ],
              ],
            ),
          ),
        ),
        Positioned(
          left: -18,
          top: isExpanded ? 24 : null,
          bottom: isExpanded ? null : 0,
          child: isExpanded
              ? _spineDot(statusInfo.$2)
              : SizedBox(
                  height: 68,
                  child: Center(child: _spineDot(statusInfo.$2)),
                ),
        ),
      ],
    );
  }

  Widget _sliceCard({
    required int index,
    required String title,
    required String meta,
    required int loc,
    required Color dotColor,
  }) {
    final selected = index == selectedSliceIndex;
    final ratio = (loc / maxLoc).clamp(0.0, 1.0);
    return InkWell(
      onTap: () => onSelectSlice(index),
      borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: selected ? OttoColors.selectedSlice : OttoColors.mainBg,
          borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
          border: Border.all(
            color: selected ? OttoColors.accentCyan : OttoColors.border,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  SvgPicture.asset(
                    'assets/icons/icon_drag_handle.svg',
                    width: 14,
                    height: 14,
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: OttoTypography.inter(
                            size: 13,
                            weight: FontWeight.w600,
                            color: OttoColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          meta,
                          style: OttoTypography.mono(
                            size: 11.5,
                            color: OttoColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 96,
                  height: 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ratio,
                      backgroundColor: OttoColors.windowBg,
                      valueColor: AlwaysStoppedAnimation<Color>(dotColor),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '$loc/$maxLoc',
                  style: OttoTypography.mono(
                    size: 11.5,
                    color: OttoColors.textPrimary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _baseBranchRow() => Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Text(
                  baseBranch.isEmpty ? 'Branch unavailable' : baseBranch,
                  style: OttoTypography.mono(
                    size: 11.5,
                    color: OttoColors.textPrimary,
                  ),
                ),
                if (baseBranch.isNotEmpty) const SizedBox(width: 8),
                if (baseBranch.isNotEmpty)
                  Text(
                    '· local branch',
                    style: OttoTypography.inter(
                      size: 12,
                      color: OttoColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: -18,
            top: 6,
            child: _spineDot(OttoColors.textSecondary),
          ),
        ],
      );

  Widget _spineDot(Color color) => Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: OttoColors.mainBg, width: 2),
        ),
      );

  Widget _rebasePreviewBar() => Container(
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
                    'assets/icons/icon_info.svg',
                    width: 14,
                    height: 14,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Rebase preview — moving 1 commit, no conflicts',
                      style: OttoTypography.inter(
                        size: 13,
                        color: OttoColors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: onCancelRebase,
                  borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
                    decoration: BoxDecoration(
                      color: OttoColors.buttonBg,
                      borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                      border:
                          Border.all(color: OttoColors.borderInput, width: 1),
                    ),
                    child: Text(
                      'Cancel',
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
          ],
        ),
      );

  Widget _emptyStackCard() => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.border, width: 1),
        ),
        child: Text(
          'No stacked commits yet. Describe how to slice or select a repository.',
          style: OttoTypography.inter(
            size: 13,
            color: OttoColors.textSecondary,
          ),
          textAlign: TextAlign.center,
        ),
      );

  (String, Color, Color) _statusInfo(CommitStatus status) {
    switch (status) {
      case CommitStatus.readyToPush:
      case CommitStatus.pushed:
      case CommitStatus.merged:
        return ('Approved', OttoColors.statusGreen, OttoColors.statusGreen);
      case CommitStatus.inReview:
        return ('In review', OttoColors.statusYellow, OttoColors.statusYellow);
      case CommitStatus.draft:
        return ('Draft', OttoColors.textMuted, OttoColors.textSecondary);
      default:
        return ('Open', OttoColors.accentCyan, OttoColors.textPrimary);
    }
  }
}

class _DagCanvas extends StatelessWidget {
  final List<AtomicCommitUnit> commits;
  final int selectedBranchIndex;
  final String baseBranch;
  final int maxLoc;
  final (String, Color, Color) Function(CommitStatus) statusInfoOf;
  final ValueChanged<int> onSelectNode;

  const _DagCanvas({
    required this.commits,
    required this.selectedBranchIndex,
    required this.baseBranch,
    required this.maxLoc,
    required this.statusInfoOf,
    required this.onSelectNode,
  });

  @override
  Widget build(BuildContext context) {
    final indexById = <String, int>{
      for (var i = 0; i < commits.length; i++) commits[i].id: i,
    };
    final branchByName = <String, int>{
      for (var i = 0; i < commits.length; i++) commits[i].branchName: i,
    };

    // Resolve parent index for each commit (explicit parentCommitId or sequential stack order)
    final parentOf = <int, int?>{};
    for (var i = 0; i < commits.length; i++) {
      final pid = commits[i].parentCommitId;
      if (pid != null &&
          (indexById.containsKey(pid) || branchByName.containsKey(pid))) {
        parentOf[i] = indexById[pid] ?? branchByName[pid];
      } else if (i + 1 < commits.length) {
        parentOf[i] = i + 1;
      } else {
        parentOf[i] = null;
      }
    }

    // Compute depth from base (base = -1, root commits = 0, children = parentDepth + 1)
    final depthOf = <int, int>{};
    int computeDepth(int idx, Set<int> visiting) {
      if (depthOf.containsKey(idx)) return depthOf[idx]!;
      if (!visiting.add(idx)) return 0;
      final p = parentOf[idx];
      final d = p == null ? 0 : computeDepth(p, visiting) + 1;
      depthOf[idx] = d;
      return d;
    }

    for (var i = 0; i < commits.length; i++) {
      computeDepth(i, <int>{});
    }

    final maxDepth = depthOf.values.fold<int>(0, (a, b) => a > b ? a : b);
    final layers = <int, List<int>>{};
    for (var i = 0; i < commits.length; i++) {
      layers.putIfAbsent(depthOf[i]!, () => []).add(i);
    }

    const nodeW = 244.0;
    const nodeH = 74.0;
    const hGap = 28.0;
    const vGap = 42.0;
    const padX = 36.0;
    const padY = 28.0;
    const baseNodeW = 190.0;
    const baseNodeH = 34.0;

    final maxCols =
        layers.values.fold<int>(1, (m, l) => l.length > m ? l.length : m);
    final canvasW = (maxCols * nodeW + (maxCols - 1) * hGap + padX * 2)
        .clamp(620.0, 2400.0);
    final totalRows = maxDepth + 1;
    final canvasH = padY * 2 + totalRows * nodeH + totalRows * vGap + baseNodeH;

    // Position nodes top-to-bottom (highest depth at top, base branch at bottom)
    final nodeRects = <int, Rect>{};
    for (var d = 0; d <= maxDepth; d++) {
      final rowIndices = layers[d] ?? const [];
      final row = maxDepth - d;
      final rowWidth = rowIndices.length * nodeW +
          (rowIndices.length - 1).clamp(0, 99) * hGap;
      final startX = (canvasW - rowWidth) / 2;
      final y = padY + row * (nodeH + vGap);
      for (var c = 0; c < rowIndices.length; c++) {
        final x = startX + c * (nodeW + hGap);
        nodeRects[rowIndices[c]] = Rect.fromLTWH(x, y, nodeW, nodeH);
      }
    }

    final baseRect = Rect.fromLTWH(
      (canvasW - baseNodeW) / 2,
      padY + totalRows * (nodeH + vGap),
      baseNodeW,
      baseNodeH,
    );

    return InteractiveViewer(
      constrained: false,
      boundaryMargin: const EdgeInsets.all(40),
      minScale: 0.65,
      maxScale: 1.6,
      child: SizedBox(
        width: canvasW,
        height: canvasH,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _DagEdgePainter(
                  nodeRects: nodeRects,
                  parentOf: parentOf,
                  baseRect: baseRect,
                  selectedIndex: selectedBranchIndex,
                ),
              ),
            ),
            for (var i = 0; i < commits.length; i++)
              if (nodeRects[i] != null)
                Positioned.fromRect(
                  rect: nodeRects[i]!,
                  child: _dagNodeCard(commits[i], i, i == selectedBranchIndex),
                ),
            Positioned.fromRect(
              rect: baseRect,
              child: Container(
                decoration: BoxDecoration(
                  color: OttoColors.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: OttoColors.border, width: 1),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: OttoColors.textSecondary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      baseBranch.isEmpty
                          ? 'Branch unavailable'
                          : '$baseBranch · local branch',
                      style: OttoTypography.mono(
                        size: 11.5,
                        color: OttoColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dagNodeCard(AtomicCommitUnit c, int index, bool selected) {
    final prNum = c.prNumber ?? (44 - index);
    final status = statusInfoOf(c.status);
    return InkWell(
      onTap: () => onSelectNode(index),
      borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? OttoColors.selectedSlice : OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.sliceCard),
          border: Border.all(
            color: selected ? OttoColors.accentCyan : OttoColors.border,
            width: selected ? 1.5 : 1,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: status.$2,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '#$prNum',
                      style: OttoTypography.mono(
                        size: 11,
                        color: OttoColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${c.totalLoc}/$maxLoc LOC',
                  style: OttoTypography.mono(
                    size: 11,
                    color:
                        selected ? OttoColors.accentCyan : OttoColors.textMuted,
                  ),
                ),
              ],
            ),
            Text(
              c.conventionalTitle,
              style: OttoTypography.inter(
                size: 12.5,
                weight: FontWeight.w600,
                color: OttoColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    c.branchName,
                    style: OttoTypography.mono(
                      size: 10.5,
                      color: OttoColors.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  status.$1,
                  style: OttoTypography.inter(
                    size: 10.5,
                    weight: FontWeight.w600,
                    color: status.$3,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DagEdgePainter extends CustomPainter {
  final Map<int, Rect> nodeRects;
  final Map<int, int?> parentOf;
  final Rect baseRect;
  final int selectedIndex;

  _DagEdgePainter({
    required this.nodeRects,
    required this.parentOf,
    required this.baseRect,
    required this.selectedIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle dot grid
    final dotPaint = Paint()..color = const Color(0xFF2B2B2B);
    for (double x = 16; x < size.width; x += 24) {
      for (double y = 16; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1, dotPaint);
      }
    }

    for (final entry in nodeRects.entries) {
      final childIdx = entry.key;
      final childRect = entry.value;
      final parentIdx = parentOf[childIdx];
      final targetRect =
          parentIdx != null ? (nodeRects[parentIdx] ?? baseRect) : baseRect;
      final isHighlighted =
          childIdx == selectedIndex || parentIdx == selectedIndex;

      final start = Offset(childRect.center.dx, childRect.bottom);
      final end = Offset(targetRect.center.dx, targetRect.top);
      final midY = (start.dy + end.dy) / 2;

      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(start.dx, midY, end.dx, midY, end.dx, end.dy);

      final paint = Paint()
        ..color = isHighlighted ? OttoColors.accentCyan : OttoColors.borderInput
        ..strokeWidth = isHighlighted ? 1.8 : 1.2
        ..style = PaintingStyle.stroke;

      canvas.drawPath(path, paint);

      // Arrowhead pointing to parent
      final arrowPaint = Paint()
        ..color = isHighlighted ? OttoColors.accentCyan : OttoColors.borderInput
        ..style = PaintingStyle.fill;
      final arrow = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(end.dx - 4.5, end.dy - 7)
        ..lineTo(end.dx + 4.5, end.dy - 7)
        ..close();
      canvas.drawPath(arrow, arrowPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DagEdgePainter oldDelegate) =>
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.nodeRects.length != nodeRects.length;
}
