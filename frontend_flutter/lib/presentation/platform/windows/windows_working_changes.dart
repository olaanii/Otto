import 'package:flutter/material.dart';
import 'workspace_split.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/models/guardrail_policy.dart';
import '../../../core/constants/guardrail_defaults.dart';
import 'windows_fluent_theme.dart';

/// Working changes & diff inspector matching Figma frame 261:193.
class OttoWorkingChangesView extends StatefulWidget {
  final List<FileDiff> diffs;
  final Set<String> selectedHunkIds;
  final Set<String> selectedLineIds;
  final VoidCallback? onClearSelection;
  final int selectedFileIndex;
  final int maxLoc;
  final GuardrailPolicy policy;
  final bool isSplitDiff;
  final ValueChanged<bool> onToggleSplitDiff;
  final ValueChanged<int> onSelectFile;
  final ValueChanged<DiffHunk> onToggleHunk;
  final VoidCallback onViewStack;
  final ValueChanged<FileDiff>? onOpenFileLocation;
  final String? diffError;
  final VoidCallback? onRetryLoadDiff;
  final VoidCallback? onBackToStack;
  final void Function(String type, String scope, String summary) onQuickCommit;
  final ValueChanged<List<FileDiff>>? onDiscardFiles;
  final Widget bottomComposer;
  final bool commitPending;

  const OttoWorkingChangesView({
    super.key,
    required this.diffs,
    required this.selectedHunkIds,
    this.selectedLineIds = const {},
    this.onClearSelection,
    required this.selectedFileIndex,
    this.maxLoc = 80,
    this.policy = const GuardrailPolicy(),
    required this.isSplitDiff,
    required this.onToggleSplitDiff,
    required this.onSelectFile,
    required this.onToggleHunk,
    required this.onViewStack,
    this.onOpenFileLocation,
    this.diffError,
    this.onRetryLoadDiff,
    this.onBackToStack,
    required this.onQuickCommit,
    this.onDiscardFiles,
    required this.bottomComposer,
    this.commitPending = false,
  });

  @override
  State<OttoWorkingChangesView> createState() => _OttoWorkingChangesViewState();
}

class _OttoWorkingChangesViewState extends State<OttoWorkingChangesView> {
  String _commitType = 'refactor';
  final _scopeCtrl = TextEditingController();
  final _summaryCtrl = TextEditingController();
  final _fileFilterCtrl = TextEditingController();
  bool _previewingSlices = false;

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
    _fileFilterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.diffError != null) return _parseErrorState(widget.diffError!);
    if (widget.diffs.isEmpty) {
      return _emptyState();
    }

    final query = _fileFilterCtrl.text.trim();
    final filteredIndices = <int>[
      for (var i = 0; i < widget.diffs.length; i++)
        if (query.isEmpty ||
            widget.diffs[i].filePath
                .toLowerCase()
                .contains(query.toLowerCase()))
          i,
    ];
    final fileIdx = filteredIndices.contains(widget.selectedFileIndex)
        ? widget.selectedFileIndex
        : filteredIndices.firstOrNull ??
            widget.selectedFileIndex.clamp(0, widget.diffs.length - 1);
    final selectedFile = widget.diffs[fileIdx];
    final selectedHunkCount = selectedFile.hunks
        .where((h) => widget.selectedHunkIds.contains(h.id))
        .length;
    final totalLoc = widget.diffs
        .expand((f) => f.hunks)
        .where((h) => widget.selectedHunkIds.contains(h.id))
        .fold<int>(0, (s, h) => s + h.additionsCount + h.deletionsCount);
    final displayLoc = totalLoc;

    bool isFileFullySelected(FileDiff file) {
      if (file.hunks.isEmpty) return false;
      for (final hunk in file.hunks) {
        if (!widget.selectedHunkIds.contains(hunk.id)) return false;
        if (hunk.lines.any((line) =>
            line.id.isNotEmpty && !widget.selectedLineIds.contains(line.id))) {
          return false;
        }
      }
      return true;
    }

    final selectedFiles = widget.diffs
        .where((file) => isFileFullySelected(file))
        .toList(growable: false);
    final selectedHunks = widget.diffs
        .expand((file) => file.hunks)
        .where((hunk) => widget.selectedHunkIds.contains(hunk.id))
        .toList(growable: false);
    final previewHunks = selectedHunks.isEmpty
        ? widget.diffs.expand((file) => file.hunks).toList(growable: false)
        : selectedHunks;
    final selectedFileCount =
        selectedHunks.map((hunk) => hunk.filePath).toSet().length;
    final hasPartialSelection = widget.diffs.any((file) {
      final anySelected = file.hunks.any((hunk) =>
          widget.selectedHunkIds.contains(hunk.id) ||
          hunk.lines.any((line) => widget.selectedLineIds.contains(line.id)));
      return anySelected && !isFileFullySelected(file);
    });

    final source = selectedFile.filePath.replaceAll('\\', '/').toLowerCase();
    final sourceName = source.split('/').last;
    final coupledTestFile = widget.diffs
        .where((f) =>
            !_isTestFile(source) &&
            _isTestFile(f.filePath) &&
            f.filePath
                    .replaceAll('\\', '/')
                    .split('/')
                    .last
                    .toLowerCase()
                    .replaceFirst(RegExp(r'(_test|\.test|\.spec)(?=\.)'), '') ==
                sourceName)
        .map((f) => f.filePath)
        .firstOrNull;

    return WorkspaceSplit(
      initialWidth: 390,
      children: [
        // Center Diff Inspector + Composer
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: OttoScrollFade(
                  child: ListView(
                    key: ValueKey(
                        (_previewingSlices, selectedFile.filePath, query)),
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(18, 13, 18, 40),
                    children: [
                      if (_previewingSlices && query.isEmpty) ...[
                        _slicePreviewHeader(previewHunks),
                        const SizedBox(height: 16),
                      ] else if (filteredIndices.isNotEmpty) ...[
                        _contextualHeader(
                          filePath: selectedFile.filePath,
                          file: selectedFile,
                          selectedHunkCount: selectedHunkCount,
                          coupledTestFile: coupledTestFile,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (query.isNotEmpty && filteredIndices.isEmpty)
                        _noMatchingFiles(query)
                      else if (_previewingSlices && query.isEmpty) ...[
                        for (final file in widget.diffs)
                          if (selectedHunks.isEmpty ||
                              file.hunks.any((h) =>
                                  widget.selectedHunkIds.contains(h.id))) ...[
                            Text(file.filePath,
                                style: OttoTypography.subheading),
                            const SizedBox(height: 8),
                            if (file.isBinary)
                              _binaryFileCard(file)
                            else if (file.hunks.isEmpty)
                              _unavailableDiffCard(file)
                            else
                              for (final hunk in file.hunks)
                                if (selectedHunks.isEmpty ||
                                    widget.selectedHunkIds
                                        .contains(hunk.id)) ...[
                                  Builder(builder: (_) => _diffCard(hunk)),
                                  const SizedBox(height: 12),
                                ],
                          ],
                      ] else ...[
                        if (selectedFile.isBinary)
                          _binaryFileCard(selectedFile)
                        else if (selectedFile.hunks.isEmpty)
                          _unavailableDiffCard(selectedFile)
                        else
                          for (final hunk in selectedFile.hunks) ...[
                            Builder(builder: (_) => _diffCard(hunk)),
                            const SizedBox(height: 12),
                          ],
                        if (coupledTestFile != null) ...[
                          const SizedBox(height: 16),
                          _coupledTestBanner(coupledTestFile),
                        ],
                      ],
                      if (_previewingSlices && query.isEmpty) ...[
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(spacing: 8, children: [
                            FilledButton(
                              key: const ValueKey('review-slices'),
                              onPressed: widget.onViewStack,
                              child: const Text('View repository stack'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _previewingSlices = false),
                              child: const Text('Back to changes'),
                            ),
                          ]),
                        ),
                      ],
                    ],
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
            border:
                Border(left: BorderSide(color: OttoColors.border, width: 1)),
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
                            'Changed files',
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
                          onTap: _previewChanges,
                          borderRadius:
                              BorderRadius.circular(OttoRadii.buttonSm),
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
                              'Preview',
                              style: OttoTypography.inter(
                                size: 12,
                                weight: FontWeight.w600,
                                color: OttoColors.accentCyan,
                              ),
                            ),
                          ),
                        ),
                        if (widget.onDiscardFiles != null) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: hasPartialSelection
                                ? 'Select every hunk and line in each file to discard it.'
                                : selectedFiles.isEmpty
                                    ? 'Select complete files to discard.'
                                    : 'Discard selected files',
                            child: OutlinedButton(
                              onPressed: selectedFiles.isEmpty ||
                                      hasPartialSelection
                                  ? null
                                  : () => widget.onDiscardFiles!(selectedFiles),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: OttoColors.dangerRed,
                                minimumSize: const Size(0, 28),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                side:
                                    const BorderSide(color: OttoColors.border),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6)),
                                textStyle: OttoTypography.inter(
                                    size: 11, weight: FontWeight.w600),
                              ),
                              child: const Text('Discard'),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey('working-changes-file-filter'),
                      controller: _fileFilterCtrl,
                      onChanged: (_) => setState(() {}),
                      style: OttoTypography.inter(
                        size: 12,
                        color: OttoColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Filter files',
                        prefixIcon: const Icon(Icons.search, size: 16),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                key: const ValueKey('clear-file-search'),
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _fileFilterCtrl.clear();
                                  setState(() {});
                                },
                                icon: const Icon(Icons.close, size: 15),
                              ),
                        isDense: true,
                        filled: true,
                        fillColor: OttoColors.buttonBg,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(OttoRadii.chip),
                          borderSide:
                              const BorderSide(color: OttoColors.borderInput),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(OttoRadii.chip),
                          borderSide:
                              const BorderSide(color: OttoColors.borderInput),
                        ),
                      ),
                    ),
                    if (query.isNotEmpty && filteredIndices.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: Text(
                          '${filteredIndices.length} matching ${filteredIndices.length == 1 ? 'file' : 'files'}',
                          style: OttoTypography.caption
                              .copyWith(color: OttoColors.textSecondary),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.builder(
                        itemCount: filteredIndices.length,
                        itemBuilder: (context, idx) {
                          final originalIndex = filteredIndices[idx];
                          final fd = widget.diffs[originalIndex];
                          final isSelected = originalIndex == fileIdx;
                          final slash =
                              fd.filePath.lastIndexOf(RegExp(r'[\\/]'));
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: InkWell(
                              onTap: () {
                                setState(() => _previewingSlices = false);
                                widget.onSelectFile(originalIndex);
                              },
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
                                    Expanded(
                                      child: Tooltip(
                                          message: fd.filePath,
                                          excludeFromSemantics: true,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                fd.filePath
                                                    .substring(slash + 1),
                                                semanticsLabel: fd.filePath,
                                                style: OttoTypography.mono(
                                                  size: 11.5,
                                                  color: isSelected
                                                      ? OttoColors.textPrimary
                                                      : OttoColors
                                                          .textSecondary,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                                maxLines: 1,
                                              ),
                                              if (slash > 0)
                                                ExcludeSemantics(
                                                    child: Text(
                                                        fd.filePath.substring(
                                                            0, slash),
                                                        style: OttoTypography
                                                            .caption
                                                            .copyWith(
                                                                color: OttoColors
                                                                    .textSecondary),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis)),
                                            ],
                                          )),
                                    ),
                                    if (fd.isNew ||
                                        fd.isDeleted ||
                                        fd.isRenamed) ...[
                                      const SizedBox(width: 6),
                                      _fileKindBadge(fd),
                                    ],
                                    const SizedBox(width: 8),
                                    Text(
                                      fd.isBinary
                                          ? 'Binary'
                                          : fd.hunks.isEmpty
                                              ? '—'
                                              : '+${fd.additions} -${fd.deletions}',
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
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .46),
                child: SingleChildScrollView(
                  primary: false,
                  child: _quickCommitStrip(
                      displayLoc, selectedFileCount, selectedHunks),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _noMatchingFiles(String query) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          border: Border.all(color: OttoColors.border),
          borderRadius: BorderRadius.circular(OttoRadii.card),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('No matching files', style: OttoTypography.subheading),
          const SizedBox(height: 6),
          Text('Search: $query',
              style: OttoTypography.metadata
                  .copyWith(color: OttoColors.textSecondary)),
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('clear-file-search-empty'),
            onPressed: () {
              _fileFilterCtrl.clear();
              setState(() {});
            },
            child: const Text('Clear search'),
          ),
        ]),
      );

  void _previewChanges() {
    _fileFilterCtrl.clear();
    setState(() => _previewingSlices = true);
  }

  Widget _slicePreviewHeader(List<DiffHunk> hunks) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Change preview',
              key: const ValueKey('slice-preview-heading'),
              style: OttoTypography.heading),
          const SizedBox(height: 4),
          Text(
              widget.selectedHunkIds.isEmpty
                  ? 'All working changes · ${widget.diffs.length} ${widget.diffs.length == 1 ? 'file' : 'files'}'
                  : 'Showing ${hunks.length} selected ${hunks.length == 1 ? 'hunk' : 'hunks'} across ${hunks.map((hunk) => hunk.filePath).toSet().length} ${hunks.map((hunk) => hunk.filePath).toSet().length == 1 ? 'file' : 'files'}.',
              style: OttoTypography.metadata
                  .copyWith(color: OttoColors.textSecondary)),
        ],
      );

  Widget _parseErrorState(String message) => Container(
        color: OttoColors.mainBg,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: OttoColors.surface,
              border: Border.all(color: OttoColors.border),
              borderRadius: BorderRadius.circular(OttoRadii.card),
            ),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 18, color: OttoColors.statusYellow),
                    const SizedBox(width: 8),
                    Text('Couldn’t read the diff',
                        style: OttoTypography.subheading),
                  ]),
                  const SizedBox(height: 8),
                  Text(message,
                      style: OttoTypography.inter(
                          size: 13, color: OttoColors.statusYellow)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, children: [
                    FilledButton(
                      onPressed: widget.onRetryLoadDiff,
                      child: const Text('Retry'),
                    ),
                    OutlinedButton(
                      onPressed: widget.onBackToStack,
                      child: const Text('Back to stack'),
                    ),
                  ]),
                ]),
          ),
        ),
      );

  bool _isTestFile(String path) {
    final normalized = path.replaceAll('\\', '/').toLowerCase();
    return normalized.split('/').any((part) =>
            part == 'test' || part == 'tests' || part == '__tests__') ||
        RegExp(r'(_test|\.test|\.spec)\.[a-z0-9]+$').hasMatch(normalized);
  }

  Widget _contextualHeader({
    required String filePath,
    required FileDiff file,
    required int selectedHunkCount,
    required String? coupledTestFile,
  }) =>
      Container(
        padding: const EdgeInsets.only(top: 12, bottom: 13),
        decoration: const BoxDecoration(
          border:
              Border(bottom: BorderSide(color: OttoColors.border, width: 1)),
        ),
        child: LayoutBuilder(builder: (context, constraints) {
          final compact = constraints.maxWidth < 440;
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                    child: Tooltip(
                        excludeFromSemantics: true,
                        message: filePath,
                        child: Text(filePath,
                            style: OttoTypography.inter(
                                size: 20,
                                weight: FontWeight.w600,
                                letterSpacing: -0.2,
                                color: OttoColors.textPrimary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis))),
                if (file.isNew || file.isDeleted || file.isRenamed) ...[
                  const SizedBox(width: 8),
                  _fileKindBadge(file),
                ],
              ]),
              const SizedBox(height: 4),
              Text(
                  '$selectedHunkCount ${selectedHunkCount == 1 ? 'hunk' : 'hunks'} selected${coupledTestFile != null ? ' · test file available: $coupledTestFile' : ''}',
                  style: OttoTypography.inter(
                      size: 12, color: OttoColors.textSecondary)),
            ],
          );
          final modes = Container(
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
          );
          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [details, const SizedBox(height: 10), modes])
              : Row(children: [
                  Expanded(child: details),
                  const SizedBox(width: 12),
                  modes
                ]);
        }),
      );

  Widget _fileKindBadge(FileDiff file) {
    final label = file.isNew
        ? 'Added file'
        : file.isDeleted
            ? 'Deleted file'
            : 'Renamed';
    final color = file.isDeleted
        ? OttoColors.dangerRed
        : file.isNew
            ? OttoColors.statusGreen
            : OttoColors.accentCyan;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(OttoRadii.buttonSm),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(label,
          style: OttoTypography.inter(
              size: 11, weight: FontWeight.w600, color: color)),
    );
  }

  Widget _binaryFileCard(FileDiff file) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Binary file changed. A line-by-line diff is unavailable.',
                style: OttoTypography.inter(
                    size: 13, color: OttoColors.textSecondary)),
            if (widget.onOpenFileLocation != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => widget.onOpenFileLocation!(file),
                icon: const Icon(Icons.folder_open_outlined, size: 15),
                label: const Text('Open file location'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: OttoColors.accentCyan,
                  side: const BorderSide(color: OttoColors.border),
                ),
              ),
            ],
          ],
        ),
      );

  Widget _unavailableDiffCard(FileDiff file) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: OttoColors.surface,
          borderRadius: BorderRadius.circular(OttoRadii.card),
          border: Border.all(color: OttoColors.border),
        ),
        child: Text(
          'No line changes are available for ${file.filePath}. Empty files, links and large untracked files may require review in Git.',
          style:
              OttoTypography.inter(size: 13, color: OttoColors.textSecondary),
        ),
      );

  Widget _diffModeTab(String label, bool active, VoidCallback onTap) =>
      Semantics(
          button: true,
          selected: active,
          child: InkWell(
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
                  color: active
                      ? OttoColors.textPrimary
                      : OttoColors.textSecondary,
                ),
              ),
            ),
          ));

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
              border: Border(
                  bottom: BorderSide(color: OttoColors.border, width: 1)),
            ),
            child: Row(
              children: [
                Semantics(
                  container: true,
                  child: Checkbox(
                    key: ValueKey('diff-hunk-toggle-${hunk.id}'),
                    value: isStaged,
                    semanticLabel:
                        'Select hunk at line ${hunk.newLines == 0 ? hunk.oldStart : hunk.newStart}, ${hunk.additionsCount} additions, ${hunk.deletionsCount} deletions',
                    activeColor: OttoColors.accentCyan,
                    checkColor: OttoColors.windowBg,
                    onChanged: (_) => widget.onToggleHunk(hunk),
                    visualDensity: VisualDensity.compact,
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
                    softWrap: true,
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
                border: Border(
                    bottom: BorderSide(color: OttoColors.border, width: 1)),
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                color: line.type == DiffLineType.addition
                    ? OttoColors.diffAddedBg
                    : (line.type == DiffLineType.deletion
                        ? OttoColors.diffDeletedBg
                        : Colors.transparent),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                        softWrap: true,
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
        crossAxisAlignment: CrossAxisAlignment.start,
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
              softWrap: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _coupledTestBanner(String testFile) => Container(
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
                            text: 'Related test file: ',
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
                            text: 'Test file detected in the working changes.',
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
              onTap: () {
                final index = widget.diffs
                    .indexWhere((file) => file.filePath == testFile);
                if (index == -1) return;
                _fileFilterCtrl.clear();
                widget.onSelectFile(index);
              },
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
                  'Review test diff',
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

  Widget _quickCommitStrip(
      int displayLoc, int selectedFileCount, List<DiffHunk> hunks) {
    final types = widget.policy.enforceConventionalCommits
        ? widget.policy.allowedCommitTypes
        : _commitTypes;
    final type = types.contains(_commitType) ? _commitType : types.firstOrNull;
    final summary = _summaryCtrl.text.trim();
    final exceedsBudget = displayLoc > widget.maxLoc ||
        selectedFileCount > widget.policy.maxFilesPerCommit;
    final incomplete = hunks.length != widget.selectedHunkIds.length ||
        hunks.any((h) => h.lines.any(
            (l) => l.id.isNotEmpty && !widget.selectedLineIds.contains(l.id)));
    final issue = incomplete
        ? 'Select complete hunks before committing. Clear partial selections and select the hunks again.'
        : type == null
            ? 'No commit types are allowed by the current slicing rules.'
            : summary.length > GuardrailDefaults.maxCommitSummaryLength
                ? 'Shorten the summary to ${GuardrailDefaults.maxCommitSummaryLength} characters.'
                : null;
    final blocked = widget.commitPending ||
        hunks.isEmpty ||
        summary.isEmpty ||
        exceedsBudget ||
        issue != null;
    return Container(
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
                  color: displayLoc > widget.maxLoc
                      ? OttoColors.dangerRed
                      : OttoColors.statusGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: widget.maxLoc > 0
                ? (displayLoc / widget.maxLoc).clamp(0.0, 1.0)
                : 0,
            color: exceedsBudget
                ? OttoColors.statusYellow
                : OttoColors.statusGreen,
            backgroundColor: OttoColors.raisedRow,
            minHeight: 3,
          ),
          const SizedBox(height: 6),
          Text(
              '$selectedFileCount / ${widget.policy.maxFilesPerCommit} files · ${hunks.length} ${hunks.length == 1 ? 'hunk' : 'hunks'} selected',
              style: OttoTypography.caption),
          if (issue != null)
            Text(issue,
                style: OttoTypography.caption
                    .copyWith(color: OttoColors.statusYellow)),
          if (incomplete && widget.onClearSelection != null)
            TextButton(
                onPressed: widget.onClearSelection,
                child: const Text('Clear selection')),
          if (exceedsBudget) ...[
            const SizedBox(height: 8),
            _guardrailNotice(displayLoc, selectedFileCount),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: PopupMenuButton<String>(
                  color: OttoColors.surface,
                  onSelected: (v) => setState(() => _commitType = v),
                  itemBuilder: (_) => [
                    for (final t in types)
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
                      border:
                          Border.all(color: OttoColors.borderInput, width: 1),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          type ?? 'Type',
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
                    border: Border.all(color: OttoColors.borderInput, width: 1),
                  ),
                  child: TextField(
                    controller: _scopeCtrl,
                    readOnly: widget.commitPending,
                    style: OttoTypography.mono(
                      size: 11.5,
                      color: OttoColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      hintText: 'Optional scope',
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
              readOnly: widget.commitPending,
              style: OttoTypography.inter(
                size: 13,
                color: OttoColors.textPrimary,
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                hintText: 'Describe this change',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: blocked || type == null
                ? null
                : () => widget.onQuickCommit(
                      type,
                      _scopeCtrl.text.trim(),
                      _summaryCtrl.text.trim(),
                    ),
            borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
            child: Container(
              height: 34,
              decoration: BoxDecoration(
                color: blocked ? OttoColors.raisedRow : OttoColors.accentCyan,
                borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
              ),
              alignment: Alignment.center,
              child: Text(
                widget.commitPending ? 'Committing…' : 'Slice & commit',
                style: OttoTypography.inter(
                  size: 13,
                  weight: FontWeight.w600,
                  color: blocked ? OttoColors.textMuted : OttoColors.windowBg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState() => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            margin: const EdgeInsets.only(top: 96),
            width: 680,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: OttoColors.surface,
              borderRadius: BorderRadius.circular(OttoRadii.panel),
              border: Border.all(color: OttoColors.border),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(
                  padding: EdgeInsets.only(top: 5),
                  child: Icon(Icons.layers_outlined,
                      size: 16, color: OttoColors.textSecondary)),
              const SizedBox(width: 8),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Working tree clean', style: OttoTypography.title),
                    const SizedBox(height: 8),
                    Text('No uncommitted changes',
                        style: OttoTypography.body
                            .copyWith(color: OttoColors.textSecondary)),
                    if (widget.onRetryLoadDiff != null) ...[
                      const SizedBox(height: 22),
                      FilledButton(
                          onPressed: widget.onRetryLoadDiff,
                          child: const Text('Refresh working tree')),
                    ]
                  ]))
            ]),
          ),
        ),
      );

  Widget _guardrailNotice(int displayLoc, int selectedFileCount) {
    final overLineLimit = displayLoc > widget.maxLoc;
    final detail = overLineLimit
        ? '$displayLoc / ${widget.maxLoc} changed lines\n${displayLoc - widget.maxLoc} lines over the limit'
        : '$selectedFileCount files in this slice\nThe limit is ${widget.policy.maxFilesPerCommit} files per commit.';
    return Container(
      key: const ValueKey('slice-guardrail-notice'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF352918),
        border: Border.all(color: const Color(0xFF8C6A32)),
        borderRadius: BorderRadius.circular(OttoRadii.card),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          overLineLimit ? 'Review line limit' : 'Review file limit',
          style: OttoTypography.inter(
            size: 12,
            weight: FontWeight.w600,
            color: OttoColors.statusYellow,
          ),
        ),
        const SizedBox(height: 5),
        Text(detail,
            style: OttoTypography.inter(
                size: 11, color: OttoColors.textSecondary)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          OutlinedButton(
            onPressed: () => setState(() => _previewingSlices = false),
            style: OutlinedButton.styleFrom(
              foregroundColor: OttoColors.textPrimary,
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('Review changed files'),
          ),
          FilledButton(
            onPressed: _previewChanges,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('Preview changes'),
          ),
        ]),
      ]),
    );
  }
}
