import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';
import 'windows_launcher_composer.dart';

/// Repository readiness reported by the daemon. `unknown` keeps legacy and
/// recent-only records honest until Otto has inspected them.
enum LauncherRepoReadiness {
  unknown,
  checking,
  ready,
  accessDenied,
  dirty,
  missingBranch,
  empty,
  error,
}

/// Status is unknown until Otto has inspected the repository.
class LauncherRepoStatus {
  final String name;
  final String path;
  final int? changeCount;
  final int additions;
  final int deletions;
  final LauncherRepoReadiness readiness;
  final String? message;
  const LauncherRepoStatus(
      {required this.name,
      required this.path,
      this.changeCount,
      this.additions = 0,
      this.deletions = 0,
      this.readiness = LauncherRepoReadiness.unknown,
      this.message});

  LauncherRepoReadiness get effectiveReadiness {
    if (readiness != LauncherRepoReadiness.unknown) return readiness;
    if (changeCount == null) return LauncherRepoReadiness.unknown;
    return changeCount == 0
        ? LauncherRepoReadiness.ready
        : LauncherRepoReadiness.dirty;
  }
}

/// Repository and branch selection for a new stack session.
class WindowsSessionLauncher extends StatefulWidget {
  final String? selectedRepo;
  final String? selectedRepoPath;
  final String? selectedBranch;
  final List<String> recentRepos;
  final List<String> branches;
  final List<LauncherRepoStatus> readyRepos;
  final ValueChanged<String> onSelectRepo;
  final ValueChanged<String> onSelectBranch;
  final ValueChanged<LauncherRepoStatus>? onSliceRepo;
  final VoidCallback onBrowseFolder;
  final String activeModelName;
  final List<String> availableModels;
  final bool isAutoEnabled;
  final ValueChanged<String>? onSubmitPrompt;
  final Future<bool> Function(String)? onStartSession;
  final TextEditingValue? Function()? readDraft;
  final ValueChanged<TextEditingValue>? onDraftChanged;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onToggleAuto;
  final ValueChanged<LauncherRepoStatus>? onRetryRepositoryStatus;

  const WindowsSessionLauncher(
      {super.key,
      this.selectedRepo,
      this.selectedRepoPath,
      this.selectedBranch,
      this.recentRepos = const [],
      this.branches = const [],
      this.readyRepos = const [],
      required this.onSelectRepo,
      required this.onSelectBranch,
      this.onSliceRepo,
      required this.onBrowseFolder,
      this.activeModelName = 'Claude 3.5 Sonnet',
      this.availableModels = const [],
      this.isAutoEnabled = true,
      this.onSubmitPrompt,
      this.onStartSession,
      this.readDraft,
      this.onDraftChanged,
      this.onSelectModel,
      this.onToggleAuto,
      this.onRetryRepositoryStatus});

  @override
  State<WindowsSessionLauncher> createState() => _WindowsSessionLauncherState();
}

class _WindowsSessionLauncherState extends State<WindowsSessionLauncher> {
  String? _pendingPath;
  final _search = TextEditingController();
  bool _showAll = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String? get _currentPath {
    if (widget.selectedRepoPath != null && widget.selectedRepoPath!.isNotEmpty)
      return widget.selectedRepoPath;
    for (final repo in widget.readyRepos) {
      if (repo.name == widget.selectedRepo) return repo.path;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _pendingPath = _currentPath;
  }

  @override
  void didUpdateWidget(covariant WindowsSessionLauncher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedRepoPath != widget.selectedRepoPath ||
        oldWidget.selectedRepo != widget.selectedRepo) {
      _pendingPath = _currentPath;
    }
  }

  List<LauncherRepoStatus> get _repos {
    final seen = <String>{};
    return [
      for (final repo in widget.readyRepos)
        if (seen.add(repo.path)) repo,
      for (final path in widget.recentRepos)
        if (seen.add(path)) LauncherRepoStatus(name: _nameOf(path), path: path),
    ];
  }

  String _nameOf(String path) => path
      .split(RegExp(r'[\\/]'))
      .lastWhere((part) => part.isNotEmpty, orElse: () => path);

  @override
  Widget build(BuildContext context) {
    final all = _repos;
    final query = _search.text.trim().toLowerCase();
    final repos = all
        .where((repo) =>
            repo.name.toLowerCase().contains(query) ||
            repo.path.toLowerCase().contains(query))
        .toList();
    final pendingIsCurrent =
        _pendingPath != null && _pendingPath == _currentPath;
    LauncherRepoStatus? pending;
    for (final repo in repos) {
      if (repo.path == _pendingPath) pending = repo;
    }
    final availableBranches =
        pendingIsCurrent ? widget.branches.toSet().toList() : <String>[];
    final branch = pendingIsCurrent ? widget.selectedBranch : null;
    return Container(
      color: OttoColors.mainBg,
      child: LayoutBuilder(builder: (context, constraints) {
        // Keep the launcher header and search field anchored while the
        // filtered result count changes. Centering the full result column
        // made every keystroke move the focused search field vertically.
        const referenceContentHeight = 540.0;
        final verticalOffset = constraints.hasBoundedHeight
            ? ((constraints.maxHeight - 66 - referenceContentHeight) / 2)
                .clamp(0.0, double.infinity)
                .toDouble()
            : 0.0;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 42),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: constraints.hasBoundedHeight
                    ? (constraints.maxHeight - 66).clamp(0, double.infinity)
                    : 0),
            child: Column(children: [
              SizedBox(height: verticalOffset),
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Open repository', style: OttoTypography.heading),
                      const SizedBox(height: 8),
                      Text(
                          all.isEmpty
                              ? 'Open a folder to get started'
                              : 'Choose a recent folder or browse this computer.',
                          style: OttoTypography.metadata
                              .copyWith(color: OttoColors.textSecondary)),
                      const SizedBox(height: 16),
                      if (all.isNotEmpty) ...[
                        TextField(
                          key: const ValueKey('repository-search'),
                          controller: _search,
                          onChanged: (_) => setState(() => _showAll = false),
                          style: OttoTypography.body,
                          decoration: InputDecoration(
                            hintText: 'Search repositories',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            filled: true,
                            fillColor: OttoColors.surface,
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    onPressed: () => setState(_search.clear),
                                    icon: const Icon(Icons.close, size: 16),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (repos.isEmpty)
                        Text(
                            all.isEmpty
                                ? 'No recent repositories'
                                : 'No matching repositories',
                            style: OttoTypography.caption
                                .copyWith(color: OttoColors.textSecondary))
                      else
                        for (final repo in _showAll ? repos : repos.take(4))
                          _repoRow(repo, repo.path == _pendingPath),
                      if (pending != null &&
                          pending.effectiveReadiness !=
                              LauncherRepoReadiness.ready) ...[
                        const SizedBox(height: 4),
                        _repoReadinessNotice(pending),
                      ],
                      if (pendingIsCurrent && pending != null) ...[
                        const SizedBox(height: 12),
                        PopupMenuButton<String>(
                          enabled: availableBranches.isNotEmpty,
                          tooltip: availableBranches.isEmpty
                              ? 'Open a repository to choose a branch'
                              : 'Choose base branch',
                          color: OttoColors.surface,
                          onSelected: widget.onSelectBranch,
                          itemBuilder: (_) => [
                            for (final value in availableBranches)
                              PopupMenuItem(value: value, child: Text(value))
                          ],
                          child: _field(
                              icon: 'assets/icons/launcher_branch_figma.svg',
                              label: branch ?? 'Choose base branch',
                              trailing: true),
                        ),
                        if (availableBranches.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                              'This branch guides stack planning. Your current checkout stays unchanged.',
                              style: OttoTypography.caption
                                  .copyWith(color: OttoColors.textSecondary)),
                        ],
                      ],
                      const SizedBox(height: 12),
                      Wrap(spacing: 10, runSpacing: 8, children: [
                        FilledButton(
                            onPressed: pending == null ||
                                    pending.effectiveReadiness ==
                                        LauncherRepoReadiness.accessDenied ||
                                    pending.effectiveReadiness ==
                                        LauncherRepoReadiness.checking ||
                                    pending.effectiveReadiness ==
                                        LauncherRepoReadiness.error
                                ? null
                                : () => widget.onSelectRepo(_pendingPath!),
                            style: FilledButton.styleFrom(
                                backgroundColor: OttoColors.accentCyan,
                                foregroundColor: const Color(0xFF17232A),
                                minimumSize: const Size(122, 36),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6))),
                            child: const Text('Open repository')),
                        OutlinedButton(
                          onPressed: widget.onBrowseFolder,
                          child: const Text('Choose folder'),
                        ),
                        if (repos.length > 4)
                          OutlinedButton(
                            onPressed: () =>
                                setState(() => _showAll = !_showAll),
                            child: Text(
                                _showAll ? 'Show fewer' : 'View all recent'),
                          ),
                        if (_pendingPath != _currentPath)
                          OutlinedButton(
                              onPressed: _pendingPath == _currentPath
                                  ? null
                                  : () => setState(
                                      () => _pendingPath = _currentPath),
                              style: OutlinedButton.styleFrom(
                                  foregroundColor: OttoColors.textPrimary,
                                  minimumSize: const Size(84, 36),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6))),
                              child: const Text('Cancel')),
                        if (pendingIsCurrent &&
                            (pending?.changeCount ?? 0) > 0 &&
                            widget.onSliceRepo != null)
                          OutlinedButton(
                              onPressed: () => widget.onSliceRepo!(pending!),
                              child: const Text('Review working changes')),
                      ]),
                    ],
                  )),
              if (pendingIsCurrent &&
                  pending != null &&
                  pending.effectiveReadiness !=
                      LauncherRepoReadiness.accessDenied &&
                  pending.effectiveReadiness !=
                      LauncherRepoReadiness.error) ...[
                const SizedBox(height: 36),
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: LauncherComposer(
                        key: ValueKey(widget.selectedRepoPath),
                        initialDraft: widget.readDraft?.call() ??
                            const TextEditingValue(),
                        onDraftChanged: widget.onDraftChanged,
                        onStartSession: widget.onStartSession,
                        activeModelName: widget.activeModelName,
                        availableModels: widget.availableModels,
                        isAutoEnabled: widget.isAutoEnabled,
                        showComputerAndFolder: constraints.maxWidth >= 520,
                        onSubmitPrompt: widget.onSubmitPrompt,
                        onSelectModel: widget.onSelectModel,
                        onToggleAuto: widget.onToggleAuto)),
              ],
            ]),
          ),
        );
      }),
    );
  }

  Widget _field(
      {required String icon,
      required String label,
      VoidCallback? onTap,
      bool trailing = false}) {
    final contents = Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
            color: OttoColors.raisedRow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: OttoColors.borderInput)),
        child: Row(children: [
          SvgPicture.asset(icon, width: 16, height: 16),
          const SizedBox(width: 10),
          Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OttoTypography.body)),
          if (trailing)
            SvgPicture.asset('assets/icons/launcher_chevron_figma.svg',
                width: 16, height: 16)
        ]));
    return onTap == null
        ? contents
        : InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: contents);
  }

  Widget _repoRow(LauncherRepoStatus repo, bool selected) {
    final count = repo.changeCount;
    final state = repo.effectiveReadiness;
    final description = switch (state) {
      LauncherRepoReadiness.ready => 'Ready · ${count ?? 0} changes',
      LauncherRepoReadiness.dirty =>
        '${count ?? 0} ${count == 1 ? 'change' : 'changes'} · +${repo.additions} −${repo.deletions}',
      LauncherRepoReadiness.accessDenied => 'Access denied',
      LauncherRepoReadiness.missingBranch => 'Branch unavailable',
      LauncherRepoReadiness.empty => 'Empty repository · no commits yet',
      LauncherRepoReadiness.checking => 'Checking repository…',
      LauncherRepoReadiness.error => 'Repository check failed',
      LauncherRepoReadiness.unknown => 'Recent repository · status not checked',
    };
    final statusColor = switch (state) {
      LauncherRepoReadiness.accessDenied ||
      LauncherRepoReadiness.missingBranch ||
      LauncherRepoReadiness.error =>
        const Color(0xFFF2A987),
      LauncherRepoReadiness.checking ||
      LauncherRepoReadiness.unknown =>
        OttoColors.textSecondary,
      _ => OttoColors.textSecondary,
    };
    return Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Semantics(
          button: true,
          selected: selected,
          label: repo.name,
          value: repo.path,
          hint: description,
          child: InkWell(
            onTap: () => setState(() => _pendingPath = repo.path),
            borderRadius: BorderRadius.circular(10),
            child: Container(
                height: 58,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                    color: selected ? OttoColors.raisedRow : OttoColors.surface,
                    border: Border.all(
                        color: selected
                            ? const Color(0xFF59ADCC)
                            : OttoColors.border),
                    borderRadius: BorderRadius.circular(10)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(children: [
                        Flexible(
                            child: Text(repo.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: OttoTypography.bodyStrong)),
                        const SizedBox(width: 12),
                        Expanded(
                            flex: 2,
                            child: Tooltip(
                              message: repo.path,
                              child: Text(repo.path,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: OttoTypography.caption),
                            )),
                      ]),
                      const SizedBox(height: 3),
                      Text(description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OttoTypography.caption
                              .copyWith(color: statusColor)),
                    ])),
          ),
        ));
  }

  Widget _repoReadinessNotice(LauncherRepoStatus repo) {
    final state = repo.effectiveReadiness;
    final (title, message) = switch (state) {
      LauncherRepoReadiness.unknown => (
          'Repository status not checked',
          'Otto has not inspected this recent repository yet.',
        ),
      LauncherRepoReadiness.checking => (
          'Checking repository',
          'Otto is checking repository access and branch information.',
        ),
      LauncherRepoReadiness.dirty => (
          'Working tree has changes',
          repo.changeCount == 1
              ? 'One change is ready to review.'
              : '${repo.changeCount ?? 0} changes are present. You can review them before starting a session.',
        ),
      LauncherRepoReadiness.accessDenied => (
          'Repository access denied',
          repo.message ?? 'Otto cannot read this repository folder.',
        ),
      LauncherRepoReadiness.missingBranch => (
          'Branch unavailable',
          repo.message ??
              'Choose an available branch before starting a session.',
        ),
      LauncherRepoReadiness.empty => (
          'Empty repository',
          repo.message ?? 'This repository has no commits yet.',
        ),
      LauncherRepoReadiness.error => (
          'Repository check failed',
          repo.message ?? 'Otto could not inspect this repository.',
        ),
      LauncherRepoReadiness.ready => ('Repository ready', ''),
    };
    return Container(
      key: ValueKey('repo-state-${state.name}'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF292624),
        border: Border.all(color: const Color(0xFF655044)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: OttoTypography.bodyStrong
                .copyWith(color: const Color(0xFFFFD7C2))),
        if (message.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(message,
              style: OttoTypography.caption
                  .copyWith(color: OttoColors.textSecondary)),
        ],
        if (state == LauncherRepoReadiness.error ||
            state == LauncherRepoReadiness.missingBranch ||
            state == LauncherRepoReadiness.accessDenied) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (widget.onRetryRepositoryStatus != null)
              OutlinedButton(
                onPressed: () => widget.onRetryRepositoryStatus!(repo),
                child: const Text('Retry checks'),
              ),
            if (state == LauncherRepoReadiness.accessDenied ||
                state == LauncherRepoReadiness.missingBranch)
              OutlinedButton(
                onPressed: widget.onBrowseFolder,
                child: const Text('Choose another folder'),
              ),
          ]),
        ],
      ]),
    );
  }
}
