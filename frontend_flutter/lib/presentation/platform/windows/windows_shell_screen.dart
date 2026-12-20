import '../../../domain/usecases/workspace_review_request.dart';
import '../../providers/app_preferences_provider.dart';
import 'desktop_controls.dart' as desk;
import 'local_commit_review.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as paths;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'workspace_split.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/api_endpoints.dart';
import '../../../core/errors/exceptions.dart';
import '../../../core/platform/slice_check_runner.dart';
import '../../../core/platform/url_launcher_helper.dart';
import '../../../core/platform/window_manager_service.dart';
import '../../../core/storage/local_prompt_session_history.dart';
import '../../../core/storage/local_chat_draft_store.dart';
import '../../../data/datasources/chat_data_source.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../../domain/models/diff_hunk.dart';
import '../../../domain/models/ide_agent_profile.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/diff_viewer_provider.dart';
import '../../providers/hotkey_hud_provider.dart';
import '../../providers/llm_selector_provider.dart';
import '../../providers/rebase_canvas_provider.dart';
import '../../providers/workspace_provider.dart';
import '../../widgets/agent/prompt_stream_ticker.dart';
import '../../screens/settings_dialog.dart';
import '../../screens/clerk_sign_in_screen.dart';
import 'windows_agent_connector.dart';
import 'windows_content_dialog.dart';
import 'windows_fluent_theme.dart';
import 'restart_to_update_button.dart';
import 'windows_launcher_composer.dart';
import 'windows_session_launcher.dart';
import 'windows_session_sidebar.dart';
import 'windows_plan_journey.dart';
import 'plan_checks.dart';
import 'windows_agent_chat_workspace.dart';
import 'windows_plan_stack.dart';
import 'windows_slice_checks.dart';
import 'windows_review_publish_journey.dart';
import 'windows_rebase_journey.dart';
import 'windows_sync_rebase_outcomes.dart';
import 'windows_slice_workspace.dart';
import 'windows_title_bar.dart';
import 'windows_working_changes.dart';
import '../../widgets/agent/editor_connection_screen.dart';
import 'windows_agent_session_recovery.dart';
import 'windows_settings_workspace.dart';
import 'workspace_switch_task_warning.dart';
import 'windows_branch_switch_dialog.dart';
import 'windows_branch_switch_outcome.dart';
import '../../widgets/dialogs/destructive_confirmation_dialog.dart';
import '../../widgets/dialogs/workspace_switch_confirmation_dialog.dart';

/// Validates that an external browser URL uses an HTTP or HTTPS scheme.
bool isSafeExternalHttpUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && (uri.scheme == 'https' || uri.scheme == 'http');
}

/// Resolves the destination GitHub Pull Request or repository URL.
String resolvePullRequestUrl({
  String? prUrl,
  int? prNumber,
  String? owner,
  String? repo,
}) {
  if (prUrl != null && isSafeExternalHttpUrl(prUrl)) {
    return prUrl.trim();
  }
  final cleanOwner = (owner ?? '').trim();
  final cleanRepo = (repo ?? '').trim();
  if (cleanOwner.isNotEmpty && cleanRepo.isNotEmpty) {
    final baseRepo =
        'https://github.com/${Uri.encodeComponent(cleanOwner)}/${Uri.encodeComponent(cleanRepo)}';
    if (prNumber != null && prNumber > 0) {
      return '$baseRepo/pull/$prNumber';
    }
    return baseRepo;
  }
  return 'https://github.com';
}

@visibleForTesting
({
  String? owner,
  String? repo,
  DateTime? lastSyncedAt,
}) parseGitHubSyncMetadata(Map<String, dynamic>? data) {
  final owner = (data?['owner'] as String?)?.trim();
  final repo = (data?['repo'] as String?)?.trim();
  final hasRemote = owner?.isNotEmpty == true && repo?.isNotEmpty == true;
  final rawSynced = (data?['lastSyncedAt'] as String?)?.trim();
  return (
    owner: hasRemote ? owner : null,
    repo: hasRemote ? repo : null,
    lastSyncedAt: rawSynced == null || rawSynced.isEmpty
        ? null
        : DateTime.tryParse(rawSynced),
  );
}

@visibleForTesting
String workspaceCheckSnapshot(WorkspaceState workspace) => jsonEncode([
      workspace.repositoryPath,
      workspace.currentBranch,
      workingSnapshotSignature(workspace),
      for (final commit in workspace.stackGraph.commits)
        [
          commit.id,
          commit.conventionalTitle,
          commit.changedFiles,
          commit.totalLoc
        ],
    ]);

/// Stable map key for transient composer drafts belonging to one workspace.
String agentDraftWorkspaceKey(String repositoryPath) {
  final cleanPath = repositoryPath.trim();
  if (cleanPath.isEmpty) return '';
  final absolutePath = paths.normalize(paths.absolute(cleanPath));
  return Platform.isWindows ? absolutePath.toLowerCase() : absolutePath;
}

/// Complete Windows 11 Fluent Desktop Workspace screen.
/// Implements authentic Fluent Design System 2 guidelines (Mica, Acrylic,
/// Segoe UI Variable typography, CommandBar, NavigationView, ContentDialogs),
/// integrating diff viewing, stacked PR tree, rebase playground, and agent swimlanes.
class WindowsShellScreen extends ConsumerStatefulWidget {
  final bool initialSessionLauncher;

  const WindowsShellScreen({super.key, this.initialSessionLauncher = false});

  @override
  ConsumerState<WindowsShellScreen> createState() => _WindowsShellScreenState();
}

class _WindowsShellScreenState extends ConsumerState<WindowsShellScreen> {
  int _selectedTabIndex = 0;
  bool _isAutoPilot = false;
  bool _isOpeningRepo = false;
  String _searchFilter = '';
  late bool _isSessionLauncher = widget.initialSessionLauncher;
  bool _showPlanJourney = false;
  (String, String?)? _retainedPlan;
  final _planStatus = ValueNotifier<((String, String?), String)?>(null);

  void _showCurrentPlan() {
    _showPlanJourney = true;
    _retainedPlan = (
      agentDraftWorkspaceKey(ref.read(workspaceProvider).repositoryPath),
      _selectedSessionId,
    );
  }

  String _planInstructions = '';
  int _reviewRevision = 0;
  int _watchRevision = 0;
  bool _isLauncherSidebarOpen = true;
  String? _selectedSessionId;
  String? _selectedBaseBranch;
  bool _reopenedPromptSession = false;
  bool _showRulesPanel = false;
  bool _showSyncPopover = false;
  bool _isDagMode = false;
  bool _isSplitDiff = false;
  bool _showCompactInspector = false;

  // Workspace & view states
  int _stackedPrSubView =
      0; // 0 = Stacked PRs, 1 = Working changes, 2 = Sync and recovery
  int _selectedBranchIndex = 0;
  int _selectedWorkingCommitIndex = 0;
  final _checkResults = <String, SliceCheckResult>{};
  final Map<(String, String), PlanChecks> _backgroundPlanChecks = {};
  String? _checkedSnapshot;
  String? _runningSlice;
  SliceCheckCancellation? _checkRun;

  String _checkSnapshot(WorkspaceState workspace) =>
      workspaceCheckSnapshot(workspace);
  String? _selectedAgentId;
  bool _showAgentSessionRecovery = false;
  bool _refreshingEditor = false;
  String? _editorRefreshMessage;
  String? _sessionEditorId;
  Timer? _agentStatusPollTimer;
  bool _showBranchSwitchOutcome = false;
  WindowsBranchSwitchOutcomeKind? _branchSwitchOutcomeKind;
  String _branchSwitchRepositoryName = '';
  String _branchSwitchBranchName = '';
  String? _branchSwitchError;
  bool _showSyncBanner = false;
  String? _selectedRebaseRow;
  final Map<String, String> _rebaseActions = {};
  String? _githubOwner;
  String? _githubRepo;
  DateTime? _lastSyncedAt;
  int _syncMetaGeneration = 0;
  final LocalPromptSessionHistory _promptSessionStore =
      LocalPromptSessionHistory();
  final LocalChatDraftStore _chatDraftStore = LocalChatDraftStore();
  List<LocalPromptSession> _promptSessions = const [];
  List<LocalPromptMessage> _conversationTranscript = const [];
  LocalPromptSelectedScopeSnapshot? _selectedScopeSnapshot;
  final Map<(String, String?), TextEditingValue> _chatDrafts = {};
  final Set<(String, String?)> _clearedChatDrafts = {};
  final _reviewQuestions = <(String, String?)>{};
  (String, String?) _activeChatDraftKey = ('', null);
  // A new conversation keeps its identity when its first message is saved.
  String? _promotedSession;
  int _conversationGeneration = 0;
  bool _pendingRepository = false;
  bool _inlineConversation = false;
  void _resetChat() {
    _conversationGeneration++;
    _activeChatDraftKey = ('', null);
    _pendingRepository = false;
    _promotedSession = null;
    _inlineConversation = false;
    _retainedPlan = null;
    _selectedSessionId = null;
    _conversationTranscript = const [];
    _planInstructions = '';
    _selectedScopeSnapshot = null;
    _reopenedPromptSession = false;
  }

  // Quick commit controllers
  final TextEditingController _summaryController = TextEditingController();
  final TextEditingController _scopeController = TextEditingController();
  String _selectedCommitType = 'feat';
  String? _generatedCommitDescription;
  bool _isGeneratingAiCommit = false;
  bool _isCommitting = false;
  bool _quickCommitPending = false;
  late final HotkeyHudNotifier _hud;
  int _quickCommitRevision = 0;

  @override
  void initState() {
    super.initState();
    _hud = ref.read(hotkeyHudProvider.notifier)..openPalette = _openPalette;
    FocusManager.instance.addEarlyKeyEventHandler(_shortcut);
    unawaited(_refreshDaemonSyncMeta());
    unawaited(_loadPromptSessions());
    WindowManagerService.instance
        .setQuitConfirmation(_confirmQuitWithWorkInProgress);
  }

  Future<void> _loadPromptSessions() async {
    try {
      final sessions = await _promptSessionStore.load();
      if (mounted) setState(() => _promptSessions = sessions);
    } catch (_) {
      if (mounted) setState(() => _promptSessions = const []);
    }
  }

  Future<void> _restoreChatDraft(
      (String, String?) key, String repositoryPath) async {
    final generation = _conversationGeneration;
    try {
      final text = await _chatDraftStore.read(key.$1, key.$2);
      if (!mounted ||
          generation != _conversationGeneration ||
          _selectedSessionId != key.$2 ||
          !_sameRepositoryPath(
              ref.read(workspaceProvider).repositoryPath, repositoryPath) ||
          _chatDrafts.containsKey(key) ||
          _clearedChatDrafts.contains(key) ||
          text == null) return;
      setState(() => _chatDrafts[key] = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ));
    } catch (_) {
      // A malformed local draft must not prevent opening the workspace.
    }
  }

  String _sessionGroup(DateTime createdAt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(createdAt.year, createdAt.month, createdAt.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return 'Earlier';
  }

  LauncherSessionItem _toSidebarSession(LocalPromptSession session,
      {bool includeTranscript = false}) {
    return LauncherSessionItem(
      id: session.id,
      title: session.title,
      subtitle: [session.repositoryName, session.branch]
          .where((value) => value.isNotEmpty)
          .join(' · '),
      group: _sessionGroup(session.createdAt),
      timeLabel: _formatRelativeTime(session.createdAt),
      repositoryPath: session.repositoryPath,
      branch: session.branch,
      prompt: session.latestPrompt,
      promptHistory: session.messages.isEmpty
          ? [session.prompt]
          : session.messages
              .where((message) => message.role == 'user')
              .map((message) => message.text)
              .toList(growable: false),
      selectedScopeSnapshot: session.selectedScopeSnapshot,
      searchText: includeTranscript
          ? [
              session.prompt,
              for (final message in session.messages) message.text
            ].join('\n')
          : '',
    );
  }

  LocalPromptMessage? _localChatReply(String prompt, WorkspaceState workspace) {
    final question = prompt
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'[?!.]+$'), '');
    if (LocalPromptMessage.requestsPublication(prompt)) {
      return const LocalPromptMessage(
        role: 'assistant',
        text:
            'Open Publish Review to check the destination and commits. Nothing has been pushed or merged.',
        action: 'openPublishReview',
      );
    }
    if (const {'hi', 'hello', 'hey', 'help', 'what can you do'}
        .contains(question)) {
      return const LocalPromptMessage(
          role: 'assistant',
          text:
              'I can summarize the current changes, list changed files, or help plan commits. Ask “What changed?” or describe how you want to group your changes.');
    }
    if (!const {
      'explain this workspace',
      'what changed',
      'show changes',
      'summarize changes',
      'summarize my changes',
      'status',
      'git status',
      'list changed files',
      'which files changed',
      'what files changed'
    }.contains(question)) {
      if (WorkspaceReviewRequest.isPlanningInstruction(prompt)) return null;
      return const LocalPromptMessage(
        role: 'assistant',
        text:
            'Workspace can list changes or plan commits. Try “What changed?” or “Group by feature”. For other questions, choose an AI connection in the composer.',
      );
    }
    if (workspace.isLoading || workspace.errorMessage != null) {
      return const LocalPromptMessage(
          role: 'assistant',
          text:
              'The working tree is unavailable. Check Working changes and try again.');
    }
    final files = workspace.uncommittedDiffs;
    final branch = workspace.verifiedBranch.isEmpty
        ? workspace.currentBranch
        : workspace.verifiedBranch;
    final summary = StringBuffer('${workspace.repositoryName} · $branch\n');
    if (files.isEmpty) {
      summary.write('There are no pending changes.');
    } else {
      final added = files.fold<int>(0, (sum, file) => sum + file.additions);
      final deleted = files.fold<int>(0, (sum, file) => sum + file.deletions);
      summary.write(
          '${files.length} changed ${files.length == 1 ? "file" : "files"} · +$added −$deleted');
      for (final file in files.take(8)) {
        summary
            .write('\n${file.filePath}  +${file.additions} −${file.deletions}');
      }
      if (files.length > 8)
        summary.write(
            '\n…and ${files.length - 8} more. See Working changes for the full list.');
    }
    return LocalPromptMessage(role: 'assistant', text: summary.toString());
  }

  LocalPromptMessage _chatRequest(String text, LocalPromptMessage? reply) =>
      LocalPromptMessage(
          text: text,
          action: (reply?.action?.startsWith('chat:') ?? false)
              ? reply!.action
              : reply == null
                  ? null
                  : (reply.action == 'openPublishReview'
                      ? 'publishHandoffRequest'
                      : 'localQuestion'));

  Future<bool> _startPromptSession(
    String prompt, {
    String? expectedRepositoryPath,
    LocalPromptMessage? providerReply,
  }) async {
    final generation = _conversationGeneration;
    final normalizedPrompt = prompt.trim();
    if (normalizedPrompt.isEmpty) return false;
    final workspace = ref.read(workspaceProvider);
    final repositoryPath =
        (expectedRepositoryPath ?? workspace.repositoryPath).trim();
    if (expectedRepositoryPath != null &&
        !_sameRepositoryPath(workspace.repositoryPath, repositoryPath)) {
      return false;
    }
    final available =
        repositoryPath.isNotEmpty && await Directory(repositoryPath).exists();
    if (!mounted || generation != _conversationGeneration) return false;
    if (!available) {
      _showFluentInfoBar(
        message: 'Choose an available repository before starting a session.',
        isError: true,
      );
      return false;
    }

    if (!_sameRepositoryPath(
        ref.read(workspaceProvider).repositoryPath, repositoryPath))
      return false;
    final reply = providerReply ?? _localChatReply(normalizedPrompt, workspace);
    final session = LocalPromptSession(
      id: const Uuid().v4(),
      prompt: normalizedPrompt,
      repositoryPath: repositoryPath,
      repositoryName: workspace.repositoryName,
      branch: workspace.localBranches.contains(_selectedBaseBranch)
          ? _selectedBaseBranch!
          : (workspace.verifiedBranch.isNotEmpty
              ? workspace.verifiedBranch
              : workspace.currentBranch),
      createdAt: DateTime.now(),
      messages: [
        _chatRequest(normalizedPrompt, reply),
        if (reply != null) reply
      ],
    );
    try {
      final sessions = await _promptSessionStore.add(session);
      if (!mounted) return false;
      setState(() => _promptSessions = sessions);
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message: 'Session history could not be saved: $error',
          isError: true,
        );
      }
      return false;
    }
    if (!mounted) return false;
    if (!_sameRepositoryPath(
        ref.read(workspaceProvider).repositoryPath, repositoryPath)) {
      return true;
    }
    if (generation != _conversationGeneration) return true;
    setState(() {
      final visible = _isSessionLauncher || _showPlanJourney;
      _promotedSession = session.id;
      _selectedSessionId = session.id;
      _reopenedPromptSession = false;
      _planInstructions = session.latestPlan;
      _conversationTranscript = session.messages;
      _selectedScopeSnapshot = null;
      _showCurrentPlan();
      _showPlanJourney = visible;
      _isSessionLauncher = false;
    });
    return true;
  }

  Future<bool> _appendPromptToSession(
    String prompt, {
    required String repositoryPath,
    required String? sessionId,
    LocalPromptMessage? providerReply,
  }) async {
    final normalizedPrompt = prompt.trim();
    if (normalizedPrompt.isEmpty) return false;
    if (!_sameRepositoryPath(
        ref.read(workspaceProvider).repositoryPath, repositoryPath)) {
      return false;
    }
    if (sessionId == null) {
      return _startPromptSession(
        normalizedPrompt,
        expectedRepositoryPath: repositoryPath,
        providerReply: providerReply,
      );
    }
    final session =
        _promptSessions.where((entry) => entry.id == sessionId).firstOrNull;
    if (session == null ||
        !_sameRepositoryPath(session.repositoryPath, repositoryPath)) {
      return false;
    }
    try {
      final reply = providerReply ??
          _localChatReply(normalizedPrompt, ref.read(workspaceProvider));
      final sessions = await _promptSessionStore.appendMessage(
        sessionId,
        _chatRequest(normalizedPrompt, reply),
        reply: reply,
      );
      if (!mounted) return false;
      final selected = sessions.where((session) => session.id == sessionId);
      if (selected.isEmpty) return false;
      if (!_sameRepositoryPath(
              ref.read(workspaceProvider).repositoryPath, repositoryPath) ||
          _selectedSessionId != sessionId) {
        return true;
      }
      setState(() {
        _promptSessions = sessions;
        _conversationTranscript = selected.first.messages;
        if (reply == null) {
          final hasPlan = _planInstructions.trim().isNotEmpty;
          if (hasPlan && WorkspaceReviewRequest.watch(normalizedPrompt)) {
            _watchRevision++;
          } else if (WorkspaceReviewRequest.matches(normalizedPrompt) &&
              (WorkspaceReviewRequest.matches(_planInstructions) ||
                  WorkspaceReviewRequest.watch(_planInstructions))) {
            _reviewRevision++;
          } else {
            _planInstructions = normalizedPrompt;
            _selectedScopeSnapshot = null;
          }
          _reopenedPromptSession = false;
        }
      });
      return true;
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message: 'This conversation could not be updated: $error',
          isError: true,
        );
      }
      return false;
    }
  }

  bool _sameRepositoryPath(String first, String second) {
    if (first.trim().isEmpty || second.trim().isEmpty) return false;
    return agentDraftWorkspaceKey(first) == agentDraftWorkspaceKey(second);
  }

  (String, String) _backgroundPlanCheckKey(
          String repository, String snapshot) =>
      (agentDraftWorkspaceKey(repository), snapshot);

  PlanChecks? _restoreBackgroundPlanChecks(String repository, String snapshot) {
    final key = _backgroundPlanCheckKey(repository, snapshot);
    final checks = _backgroundPlanChecks[key];
    if (checks?.stale == true && checks?.running != true) {
      _backgroundPlanChecks.remove(key)?.dispose();
      return null;
    }
    return checks;
  }

  void _retainBackgroundPlanChecks(
      String repository, String snapshot, PlanChecks checks) {
    final key = _backgroundPlanCheckKey(repository, snapshot);
    final previous = _backgroundPlanChecks[key];
    if (previous != null && !identical(previous, checks)) {
      if (previous.running) return;
      previous.dispose();
    }
    _backgroundPlanChecks[key] = checks;
  }

  void _discardBackgroundPlanChecks(
      String repository, String snapshot, PlanChecks checks) {
    final key = _backgroundPlanCheckKey(repository, snapshot);
    if (identical(_backgroundPlanChecks[key], checks)) {
      _backgroundPlanChecks.remove(key);
    }
  }

  Future<void> _openPromptSession(LauncherSessionItem item) async {
    if (item.id == _selectedSessionId &&
        !_isSessionLauncher &&
        (item.repositoryPath == null ||
            _sameRepositoryPath(ref.read(workspaceProvider).repositoryPath,
                item.repositoryPath!))) {
      _handleNavigationAction('sessions');
      return;
    }
    final prompt = item.prompt;
    if (prompt == null || prompt.trim().isEmpty) return;
    final target = item.repositoryPath?.trim() ?? '';
    if (target.isNotEmpty &&
        !_sameRepositoryPath(
            ref.read(workspaceProvider).repositoryPath, target)) {
      final available = await Directory(target).exists();
      if (!mounted) return;
      if (!available) {
        _showFluentInfoBar(
          message: 'The repository saved with this session is unavailable.',
          isError: true,
        );
        return;
      }
      await _openRepositoryPath(target);
      if (!mounted ||
          !_sameRepositoryPath(
              ref.read(workspaceProvider).repositoryPath, target)) {
        return;
      }
    }
    final workspace = ref.read(workspaceProvider);
    setState(() {
      _resetChat();
      _selectedSessionId = item.id;
      _reopenedPromptSession = true;
      _selectedBaseBranch =
          workspace.localBranches.contains(item.branch) ? item.branch : null;
      final saved =
          _promptSessions.where((session) => session.id == item.id).firstOrNull;
      _planInstructions = saved?.latestPlan ?? prompt;
      _conversationTranscript = saved?.messages.isNotEmpty == true
          ? saved!.messages
          : (item.promptHistory.isEmpty ? [prompt] : item.promptHistory)
              .map((text) => LocalPromptMessage(text: text))
              .toList(growable: false);
      _selectedScopeSnapshot = item.selectedScopeSnapshot;
      _showCurrentPlan();
      _isSessionLauncher = false;
      _showRulesPanel = false;
      _showBranchSwitchOutcome = false;
      _selectedTabIndex = 0;
      _stackedPrSubView = 0;
    });
  }

  Future<void> _persistSelectedScopeSnapshot(
    LocalPromptSelectedScopeSnapshot? snapshot, {
    required String? sessionId,
  }) async {
    if (sessionId == null) return;
    if (mounted && _selectedSessionId == sessionId) {
      setState(() => _selectedScopeSnapshot = snapshot);
    }
    try {
      final sessions = await _promptSessionStore.updateSelectedScopeSnapshot(
        sessionId,
        snapshot,
      );
      if (mounted) {
        setState(() {
          _promptSessions = sessions;
          if (_selectedSessionId == sessionId) {
            _selectedScopeSnapshot = snapshot;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message:
              'The selected slice could not be saved with this session: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _recordAgentLifecycleEvent(
    AgentChatLifecycleEvent event, {
    required String? sessionId,
  }) async {
    if (sessionId == null) return;
    try {
      final sessions = await _promptSessionStore.recordLifecycleEvent(
        sessionId,
        event,
      );
      if (!mounted || _selectedSessionId != sessionId) return;
      final selected = sessions.where((session) => session.id == sessionId);
      if (selected.isEmpty) return;
      setState(() {
        _promptSessions = sessions;
        _conversationTranscript = selected.first.messages;
        _selectedScopeSnapshot = selected.first.selectedScopeSnapshot;
      });
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message: 'Conversation result could not be saved: $error',
          isError: true,
        );
      }
    }
  }

  void _openPublishReviewFromChat() {
    setState(() {
      _showPlanJourney = false;
      _selectedTabIndex = 0;
      _stackedPrSubView = 3;
    });
  }

  Future<void> _refreshDaemonSyncMeta() async {
    final generation = ++_syncMetaGeneration;
    try {
      final client = ref.read(apiClientProvider);
      final resp =
          await client.get<Map<String, dynamic>>(ApiEndpoints.syncStatus);
      final data = resp.data;
      if (mounted && generation == _syncMetaGeneration) {
        final metadata = parseGitHubSyncMetadata(data);
        setState(() {
          _githubOwner = metadata.owner;
          _githubRepo = metadata.repo;
          _lastSyncedAt = metadata.lastSyncedAt;
        });
      }
    } catch (_) {}
  }

  String _formatRelativeTime(DateTime timestamp) {
    final diff = DateTime.now().difference(timestamp);
    if (diff.inSeconds < 45) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  String _deriveUserInitials({String? githubUser, String? fullName}) {
    final gh = (githubUser ?? '').trim();
    if (gh.isNotEmpty) {
      return gh.substring(0, gh.length >= 2 ? 2 : 1).toUpperCase();
    }
    final name = (fullName ?? '').trim();
    if (name.isNotEmpty) {
      final parts =
          name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 2) {
        return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
      }
      return name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase();
    }
    return 'OT';
  }

  @override
  void dispose() {
    _stopAgentStatusPolling();
    FocusManager.instance.removeEarlyKeyEventHandler(_shortcut);
    if (_hud.openPalette == _openPalette) _hud.openPalette = null;
    _checkRun?.cancel();
    WindowManagerService.instance.setQuitConfirmation(null);
    _planStatus.dispose();
    for (final checks in _backgroundPlanChecks.values) {
      checks.dispose();
    }
    _backgroundPlanChecks.clear();
    _summaryController.dispose();
    _scopeController.dispose();
    super.dispose();
  }

  void _showFluentInfoBar({required String message, bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(bottom: 24, right: 24, left: 24),
        backgroundColor: Colors.transparent,
        elevation: 0,
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isError
                ? FluentMicaColors.closeButtonPressed
                : const Color(0xFF1B5E20),
            borderRadius: BorderRadius.circular(8),
            boxShadow: FluentElevation.flyout(true),
            border: Border.all(
              color: isError
                  ? FluentMicaColors.closeButtonHover
                  : FluentMicaColors.gitAdded,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_outline_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: FluentTypography.bodyStrong
                      .copyWith(color: Colors.white, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmQuitWithWorkInProgress() async {
    if (!mounted) return true;
    await _chatDraftStore.flush();
    if (!mounted) return true;
    final workspace = ref.read(workspaceProvider);
    final llm = ref.read(llmSelectorProvider);
    final hasVerifiedChanges = workspace.uncommittedDiffs.isNotEmpty;
    final statusUnknown =
        workspace.isLoading || workspace.errorMessage?.isNotEmpty == true;
    final agentWorking = llm.isRefining || llm.activeStreamingText != null;
    final drafts = _chatDrafts.values
        .where((value) => value.text.trim().isNotEmpty)
        .length;
    if (!hasVerifiedChanges && !statusUnknown && !agentWorking && drafts == 0)
      return true;

    final additions = workspace.uncommittedDiffs
        .fold<int>(0, (sum, file) => sum + file.additions);
    final deletions = workspace.uncommittedDiffs
        .fold<int>(0, (sum, file) => sum + file.deletions);
    final detail = [
      if (drafts > 0)
        '$drafts unsent ${drafts == 1 ? 'draft is' : 'drafts are'} saved on this computer and will be restored when you reopen Otto.',
      if (agentWorking) 'An agent task is still running.',
      if (statusUnknown)
        'Otto cannot verify the current working tree.'
      else if (hasVerifiedChanges)
        '${workspace.repositoryName} · ${workspace.uncommittedDiffs.length} changed files · +$additions −$deletions lines',
    ].join('\n');
    await WindowManagerService.instance.showAndFocus();
    if (!mounted) return false;
    var confirmed = false;
    await DestructiveConfirmationDialog.show(
      context,
      title: 'Quit Otto?',
      description:
          'Local files will stay on disk. Cancel to keep working in Otto.',
      targetDetails: detail,
      actionLabel: 'Quit Otto',
      onCancel: () {},
      onConfirm: () => confirmed = true,
    );
    return confirmed;
  }

  Future<void> _handleSyncNow() async {
    final workspace = ref.read(workspaceProvider);
    final workspaceNotifier = ref.read(workspaceProvider.notifier);

    final shouldPush = await FluentContentDialog.show<bool>(
      context: context,
      builder: (_) => GitConfirmationDialog(
        commits: workspace.stackGraph.commits,
        branch: workspace.currentBranch,
        onConfirmPush: ({required bool forceWithLease}) async {
          return await workspaceNotifier.pushStack();
        },
      ),
    );

    if (shouldPush == true) {
      final refreshed = ref.read(workspaceProvider);
      final latestCommit = refreshed.stackGraph.commits.isNotEmpty
          ? refreshed.stackGraph.commits.first
          : (workspace.stackGraph.commits.isNotEmpty
              ? workspace.stackGraph.commits.first
              : null);
      if (mounted) {
        setState(() => _lastSyncedAt = DateTime.now());
      }
      await _refreshDaemonSyncMeta();
      _showFluentInfoBar(
        message:
            'Successfully pushed ${workspace.stackGraph.commits.length} atomic commits to GitHub!',
      );
      await _openPullRequest({'commit': latestCommit});
    }
  }

  Future<void> _openPullRequest(Map<String, dynamic> branch) async {
    final commit = branch['commit'] as AtomicCommitUnit?;
    if (_githubOwner == null || _githubRepo == null) {
      await _refreshDaemonSyncMeta();
    }
    final owner = _githubOwner;
    final repo = _githubRepo;

    final url = resolvePullRequestUrl(
      prUrl: branch['prUrl'] as String?,
      prNumber: commit?.prNumber,
      owner: owner,
      repo: repo,
    );
    await _openExternalBrowser(url);
  }

  Future<void> _openExternalBrowser(String url) async {
    await launchExternalUrl(url);
  }

  Future<void> _handleRefineWithAi({String? instructions}) async {
    final notifier = ref.read(llmSelectorProvider.notifier);
    final suggestions =
        await notifier.refineUncommittedDiffs(instructions: instructions);
    if (!mounted) return;
    final err = ref.read(llmSelectorProvider).errorMessage;
    if (err != null) {
      _showFluentInfoBar(message: 'AI refinement failed: $err', isError: true);
      return;
    }
    _showFluentInfoBar(
      message: suggestions.isEmpty
          ? 'No uncommitted diffs to refine'
          : 'AI refined ${suggestions.length} atomic commit(s)',
    );
  }

  Future<void> _openRepositoryPath(String path,
      {bool autoInit = false, bool switchConfirmed = false}) async {
    var cleanPath = path.trim();
    if ((cleanPath.startsWith('"') && cleanPath.endsWith('"')) ||
        (cleanPath.startsWith("'") && cleanPath.endsWith("'"))) {
      cleanPath = cleanPath.substring(1, cleanPath.length - 1).trim();
    }
    if (cleanPath.isEmpty) return;

    final currentWorkspace = ref.read(workspaceProvider);
    final currentPath = currentWorkspace.repositoryPath.trim();
    final sameWorkspace = _sameRepositoryPath(currentPath, cleanPath);
    if (!switchConfirmed && currentPath.isNotEmpty && !sameWorkspace) {
      final targetExists = Directory(cleanPath).existsSync();
      final hasGitMetadata = targetExists &&
          (Directory('$cleanPath${Platform.pathSeparator}.git').existsSync() ||
              File('$cleanPath${Platform.pathSeparator}.git').existsSync());
      final warnings = <String>[];
      if (currentWorkspace.isLoading || currentWorkspace.errorMessage != null) {
        warnings.add(
            'Current worktree status is not fully verified. Refresh it before switching if you need a precise change list.');
      } else if (currentWorkspace.uncommittedDiffs.isNotEmpty) {
        final additions = currentWorkspace.uncommittedDiffs
            .fold<int>(0, (sum, diff) => sum + diff.additions);
        final deletions = currentWorkspace.uncommittedDiffs
            .fold<int>(0, (sum, diff) => sum + diff.deletions);
        warnings.add(
            '${currentWorkspace.uncommittedDiffs.length} changed files remain in ${currentWorkspace.repositoryName} (+$additions / −$deletions). Switching repositories leaves those files on disk.');
      }
      final taskWarning = workspaceSwitchTaskWarning(
        currentWorkspace,
        ref.read(llmSelectorProvider),
      );
      if (taskWarning != null) warnings.add(taskWarning);
      var confirmed = false;
      await WorkspaceSwitchConfirmationDialog.show(
        context,
        currentWorkspace: WorkspaceSwitchDetails(
          title: currentWorkspace.repositoryName,
          details: [
            currentPath,
            'Branch: ${currentWorkspace.verifiedBranch.isEmpty ? 'not verified' : currentWorkspace.verifiedBranch}',
          ],
        ),
        targetWorkspace: WorkspaceSwitchDetails(
          title: cleanPath
                  .split(RegExp(r'[\\/]'))
                  .where((part) => part.isNotEmpty)
                  .lastOrNull ??
              cleanPath,
          details: [
            cleanPath,
            hasGitMetadata
                ? 'Git repository detected'
                : 'Git repository not detected',
          ],
        ),
        switchImpactSummary:
            'Otto will open the target repository. The current repository and its files stay on disk.',
        changedWorktreeWarnings: warnings,
        targetValidationMessage: !targetExists
            ? 'This folder is no longer available.'
            : (!hasGitMetadata && !autoInit
                ? 'This folder does not appear to be a Git repository.'
                : null),
        onStay: () {},
        onSwitch: () => confirmed = true,
        onChooseRepository: () =>
            unawaited(Future<void>.microtask(() => _handleOpenRepository())),
      );
      if (confirmed && mounted) {
        await _openRepositoryPath(cleanPath,
            autoInit: autoInit, switchConfirmed: true);
      }
      return;
    }

    try {
      final client = ref.read(apiClientProvider);
      final res = await client.post<Map<String, dynamic>>(
        ApiEndpoints.workspaceOpen,
        data: {'path': cleanPath, 'autoInit': autoInit},
      );
      final ok = res.data?['ok'] == true;
      if (ok) {
        if (!mounted) return;
        final oldPath = ref.read(workspaceProvider).repositoryPath;
        final openedPath = res.data?['path'] as String? ?? cleanPath;
        final workspaceChanged = !_sameRepositoryPath(oldPath, openedPath);
        if (workspaceChanged) {
          ref
              .read(workspaceProvider.notifier)
              .prepareForWorkspaceSwitch(openedPath);
          _checkRun?.cancel();
          _syncMetaGeneration++;
          setState(() {
            _checkRun = null;
            _runningSlice = null;
            _checkedSnapshot = null;
            _checkResults.clear();
            _githubOwner = null;
            _githubRepo = null;
            _lastSyncedAt = null;
            _resetChat();
            _planInstructions = '';
            _conversationTranscript = const [];
            _selectedScopeSnapshot = null;
            _reopenedPromptSession = false;
          });
        }
        ref.read(diffViewerProvider.notifier).reset();
        setState(() {
          _selectedBranchIndex = 0;
          _selectedWorkingCommitIndex = 0;
          if (workspaceChanged) _selectedBaseBranch = null;
        });
        await ref.read(workspaceProvider.notifier).refreshWorkspace();
        await _refreshDaemonSyncMeta();
        final isNew = res.data?['isNewRepo'] == true;
        _showFluentInfoBar(
          message: isNew
              ? 'Initialized new Git repository: $cleanPath'
              : 'Opened repository: $cleanPath',
        );
      } else {
        final err = res.data?['error'] ?? 'Could not open repository';
        _showFluentInfoBar(message: '$err', isError: true);
      }
    } catch (e) {
      if (!autoInit &&
          e is ServerException &&
          e.message.startsWith('Directory is not a git repository:') &&
          mounted) {
        final initialize = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Initialize Git repository?'),
            content: Text(
                'This folder is not a Git repository:\n$cleanPath\n\nInitialize Git in this folder?'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Initialize Git')),
            ],
          ),
        );
        if (initialize == true && mounted) {
          await _openRepositoryPath(cleanPath, autoInit: true);
        }
        return;
      }
      final msg = e is ServerException ? e.message : '$e';
      _showFluentInfoBar(
          message: 'Failed to open repository: $msg', isError: true);
    }
  }

  Future<void> _handleOpenRepository({bool directPicker = true}) async {
    if (_isOpeningRepo) return;
    _isOpeningRepo = true;
    try {
      if (directPicker) {
        try {
          final selectedDirectory = await getDirectoryPath(
            confirmButtonText: 'Open Repository',
          );
          if (selectedDirectory != null && selectedDirectory.isNotEmpty) {
            await _openRepositoryPath(selectedDirectory);
          }
          return;
        } catch (e) {
          debugPrint('Native folder picker failed: $e');
        }
      }

      await _showWorkspaceDirectoryModal();
    } finally {
      _isOpeningRepo = false;
    }
  }

  Future<void> _showWorkspaceDirectoryModal() async {
    final controller = TextEditingController();
    try {
      final client = ref.read(apiClientProvider);
      String currentPath = '';
      List<String> recents = [];
      List<Map<String, dynamic>> discovered = [];

      try {
        final res = await client
            .get<Map<String, dynamic>>(ApiEndpoints.workspaceRecent);
        currentPath = res.data?['current'] as String? ?? '';
        final rawRecents = res.data?['recent'] as List<dynamic>? ?? [];
        recents = rawRecents.map((e) => e.toString()).toList();
        final rawDiscovered =
            res.data?['discoveredProjects'] as List<dynamic>? ?? [];
        discovered = rawDiscovered
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}
      controller.text = currentPath;

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF242424),
          title: const Text('Select or Open Repository',
              style: TextStyle(color: Colors.white, fontSize: 16)),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0078D4),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        try {
                          final picked = await getDirectoryPath(
                              confirmButtonText: 'Open Repository');
                          if (picked != null && picked.isNotEmpty) {
                            await _openRepositoryPath(picked);
                          }
                        } catch (e) {
                          debugPrint('File picker error: $e');
                        }
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: const Text('Browse in Windows Explorer...'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (discovered.isNotEmpty) ...[
                    const Text('Discovered from Connected Agents:',
                        style: TextStyle(
                            color: Color(0xFF60CDFF),
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    for (final d in discovered.take(6))
                      InkWell(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _openRepositoryPath(d['path'] as String? ?? '');
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d['name'] as String? ?? '',
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500),
                                    ),
                                    Text(
                                      '${d['path']} • ${d['sourceAgent']}',
                                      style: const TextStyle(
                                          color: Color(0xFF8A8A8A),
                                          fontSize: 11),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF333333),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text('Open',
                                    style: TextStyle(
                                        color: Color(0xFF60CDFF),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                  ],
                  if (recents.isNotEmpty) ...[
                    const Text('Recent Repositories:',
                        style: TextStyle(
                            color: Color(0xFF8A8A8A), fontSize: 11.5)),
                    const SizedBox(height: 6),
                    for (final r in recents.take(4))
                      InkWell(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _openRepositoryPath(r);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              const Icon(Icons.history_rounded,
                                  size: 12, color: Color(0xFF60CDFF)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  r,
                                  style: const TextStyle(
                                      color: Color(0xFFCCCCCC), fontSize: 12),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                  ],
                  const Text('Or enter path manually:',
                      style: TextStyle(color: Color(0xFFB3B3B3), fontSize: 12)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6)),
                      hintText: r'C:\Users\...\my-project',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openRepositoryPath(controller.text);
              },
              child: const Text('Open'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _handleSplitCommit(List<DiffHunk> stagedHunks) async {
    final workspaceNotifier = ref.read(workspaceProvider.notifier);

    await FluentContentDialog.show<void>(
      context: context,
      builder: (_) => SplitCommitDialog(
        hunks: stagedHunks,
        onCommit: ({
          required String summary,
          String? description,
          required String type,
          String? scope,
        }) async {
          await workspaceNotifier.commitSelectedHunks(
            summary: summary,
            description: description,
            type: type,
            scope: scope,
            hunks: stagedHunks,
          );
          _showFluentInfoBar(
              message: 'Atomic PR commit "$type($scope): $summary" created.');
        },
      ),
    );
  }

  Future<void> _generateAiCommit(List<DiffHunk> stagedHunks) async {
    if (stagedHunks.isEmpty) return;
    setState(() => _isGeneratingAiCommit = true);
    try {
      final res = await ref
          .read(llmSelectorProvider.notifier)
          .generateConventionalCommit(stagedHunks);

      setState(() {
        _selectedCommitType = res.type;
        _summaryController.text = res.summary;
        _generatedCommitDescription =
            res.description.trim().isEmpty ? null : res.description.trim();
        if (res.scope != null && res.scope!.trim().isNotEmpty) {
          _scopeController.text = res.scope!.trim();
        }
      });
      _showFluentInfoBar(
        message:
            'Generated ${res.type}${res.scope != null && res.scope!.isNotEmpty ? "(${res.scope})" : ""}: ${res.summary}',
      );
    } catch (e) {
      _showFluentInfoBar(
          message: 'Failed to generate commit: $e', isError: true);
    } finally {
      setState(() => _isGeneratingAiCommit = false);
    }
  }

  Future<void> _submitQuickCommit(List<DiffHunk> stagedHunks) async {
    final summary = _summaryController.text.trim();
    if (summary.isEmpty || stagedHunks.isEmpty) return;

    setState(() => _isCommitting = true);
    try {
      final commit =
          await ref.read(workspaceProvider.notifier).commitSelectedHunks(
                summary: summary,
                description: _generatedCommitDescription,
                type: _selectedCommitType,
                scope: _scopeController.text.trim().isEmpty
                    ? null
                    : _scopeController.text.trim(),
                hunks: stagedHunks,
              );
      _generatedCommitDescription = null;

      if (commit != null) {
        _summaryController.clear();
        _scopeController.clear();
        final hashStr =
            commit.id.length >= 7 ? commit.id.substring(0, 7) : commit.id;
        _showFluentInfoBar(
            message: 'Committed $hashStr: ${commit.conventionalTitle}');
      }
    } catch (e) {
      _showFluentInfoBar(message: 'Commit failed: $e', isError: true);
    } finally {
      setState(() => _isCommitting = false);
    }
  }

  void _navigateToWorkspaceView(int tabIndex, {int subView = 0}) {
    setState(() {
      _showRulesPanel = false;
      _isSessionLauncher = false;
      _showPlanJourney = false;
      _selectedTabIndex = tabIndex;
      if (tabIndex == 0) {
        _stackedPrSubView = subView;
      }
      _showBranchSwitchOutcome = false;
    });
  }

  Future<void> _showSidebarCustomization() async {
    const shortcuts = <(String, String, String)>[
      ('diffs', 'Working changes', 'Browse and stage local file edits.'),
      ('stacks', 'Commit stack', 'Review logical commit groups.'),
      ('checks', 'Checks', 'Run and inspect local checks.'),
      ('publish', 'Review & publish', 'Prepare draft pull requests.'),
      ('sync', 'Sync & recovery', 'Review sync and recovery actions.'),
      ('agents', 'Connected editors', 'See local IDE and CLI connections.'),
    ];
    final initial = ref.read(sidebarShortcutsProvider);
    final selected = Set<String>.of(initial);
    final result = await showDialog<Set<String>>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .58),
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          backgroundColor: const Color(0xff202124),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xff3a3a3a)),
          ),
          child: SizedBox(
            width: 430,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Customize sidebar',
                            style: OttoTypography.inter(
                                size: 17,
                                weight: FontWeight.w600,
                                color: OttoColors.textPrimary)),
                        const SizedBox(height: 4),
                        Text('Choose the shortcuts shown under Search.',
                            style: OttoTypography.inter(
                                size: 12, color: OttoColors.textMuted)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(dialogContext),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ]),
                const SizedBox(height: 10),
                for (final item in shortcuts)
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setDialogState(() {
                      if (!selected.remove(item.$1)) selected.add(item.$1);
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                      child: Row(children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Checkbox(
                            value: selected.contains(item.$1),
                            onChanged: (value) => setDialogState(() {
                              if (value == true) {
                                selected.add(item.$1);
                              } else {
                                selected.remove(item.$1);
                              }
                            }),
                            activeColor: OttoColors.accentCyan,
                            checkColor: OttoColors.windowBg,
                            side: const BorderSide(color: OttoColors.textMuted),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.$2,
                                  style: OttoTypography.inter(
                                      size: 13, color: OttoColors.textPrimary)),
                              Text(item.$3,
                                  style: OttoTypography.inter(
                                      size: 11, color: OttoColors.textMuted)),
                            ],
                          ),
                        ),
                      ]),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, selected),
                    child: const Text('Save'),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    try {
      await saveSidebarShortcuts(ref, result);
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
            message: 'Could not save sidebar shortcuts: $error', isError: true);
      }
    }
  }

  void _handleNavigationAction(String action) {
    switch (action) {
      case 'launcher':
        setState(() {
          _resetChat();
          _isSessionLauncher = true;
          _showPlanJourney = false;
          _selectedSessionId = null;
          _showBranchSwitchOutcome = false;
        });
      case 'sessions':
        setState(() {
          _selectedTabIndex = 0;
          _showBranchSwitchOutcome = false;
          _isSessionLauncher = false;
          _showRulesPanel = false;
          _showCurrentPlan();
          if (_selectedSessionId == null) {
            _planInstructions = '';
            _conversationTranscript = const [];
            _selectedScopeSnapshot = null;
            _reopenedPromptSession = false;
          }
        });
      case 'stacks':
        _navigateToWorkspaceView(0, subView: 0);
      case 'diffs':
        _navigateToWorkspaceView(0, subView: 1);
      case 'publish':
        _navigateToWorkspaceView(0, subView: 3);
      case 'checks':
        _navigateToWorkspaceView(0, subView: 4);
      case 'sync':
        _navigateToWorkspaceView(0, subView: 2);
      case 'rebase':
        _navigateToWorkspaceView(2);
      case 'agents':
        _showAgentSessionRecovery = false;
        _stopAgentStatusPolling();
        _navigateToWorkspaceView(3);
      case 'switch-branch':
        unawaited(_openBranchSwitch());
      case 'open':
        if (_showBranchSwitchOutcome) {
          setState(() => _showBranchSwitchOutcome = false);
        }
        _handleOpenRepository();
      case 'settings':
        setState(() {
          _isSessionLauncher = false;
          _showPlanJourney = false;
          _showRulesPanel = false;
          _selectedTabIndex = 4;
          _showBranchSwitchOutcome = false;
        });
      case 'customize-sidebar':
        unawaited(_showSidebarCustomization());
    }
  }

  Future<void> _openBranchSwitch() async {
    await ref.read(workspaceProvider.notifier).refreshWorkspace();
    if (!mounted) return;
    final workspace = ref.read(workspaceProvider);
    if (workspace.repositoryPath.trim().isEmpty) {
      _showBranchSwitchResult(
        kind: WindowsBranchSwitchOutcomeKind.invalidRepository,
        repositoryName: 'Invalid folder',
        branchName: 'Choose a repository first',
      );
      return;
    }

    final statusVerified = !workspace.isLoading &&
        workspace.errorMessage == null &&
        workspace.verifiedBranch.isNotEmpty;
    final taskWarning =
        workspaceSwitchTaskWarning(workspace, ref.read(llmSelectorProvider));
    final branch = await WindowsBranchSwitchDialog.show(
      context,
      repositoryName: workspace.repositoryName,
      repositoryPath: workspace.repositoryPath,
      currentBranch: workspace.verifiedBranch.isEmpty
          ? workspace.currentBranch
          : workspace.verifiedBranch,
      localBranches: workspace.localBranches,
      isWorktreeStatusVerified: statusVerified,
      hasUncommittedChanges: workspace.uncommittedDiffs.isNotEmpty,
      taskWarning: taskWarning,
    );
    if (branch == null || !mounted) return;

    try {
      await ref.read(gitRepositoryProvider).switchWorkspaceBranch(branch);
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (!mounted) return;
      final updated = ref.read(workspaceProvider);
      _showBranchSwitchResult(
        kind: WindowsBranchSwitchOutcomeKind.switched,
        repositoryName: updated.repositoryName,
        branchName:
            updated.verifiedBranch == branch ? updated.verifiedBranch : branch,
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is ServerException ? error.message : '$error';
      final isInvalidRepository = message.toLowerCase().contains('not a git') ||
          message.toLowerCase().contains('not a git working tree');
      _showBranchSwitchResult(
        kind: isInvalidRepository
            ? WindowsBranchSwitchOutcomeKind.invalidRepository
            : WindowsBranchSwitchOutcomeKind.error,
        repositoryName:
            isInvalidRepository ? 'Invalid folder' : workspace.repositoryName,
        branchName: isInvalidRepository ? 'Choose a repository first' : branch,
        errorMessage: message,
      );
    }
  }

  void _showBranchSwitchResult({
    required WindowsBranchSwitchOutcomeKind kind,
    required String repositoryName,
    required String branchName,
    String? errorMessage,
  }) {
    setState(() {
      _branchSwitchOutcomeKind = kind;
      _branchSwitchRepositoryName = repositoryName;
      _branchSwitchBranchName = branchName;
      _branchSwitchError = errorMessage;
      _showBranchSwitchOutcome = true;
      _isSessionLauncher = false;
      _showPlanJourney = false;
      _showRulesPanel = false;
      _selectedTabIndex = 0;
    });
  }

  String get _activeNavigation {
    if (_showBranchSwitchOutcome) return 'none';
    if (_isSessionLauncher) return 'new';
    if (_showPlanJourney) return 'sessions';
    if (_showRulesPanel) return 'rules';
    return switch (_selectedTabIndex) {
      1 => 'diffs',
      2 => 'sync',
      3 => 'agents',
      4 => 'settings',
      _ => switch (_stackedPrSubView) {
          1 => 'diffs',
          2 => 'sync',
          3 => 'publish',
          4 => 'checks',
          _ => 'stacks',
        },
    };
  }

  String _activeTitleLabel(WorkspaceState workspace) {
    if (_showBranchSwitchOutcome) return 'Workspace switch';
    if (_isSessionLauncher) {
      return 'New stack session';
    }
    if (_showPlanJourney) return 'Agent chat';
    if (_showRulesPanel) return 'Slicing rules';
    if (_selectedTabIndex == 4) return 'Settings';
    return switch (_selectedTabIndex) {
      0 => switch (_stackedPrSubView) {
          1 => 'Working changes',
          2 => 'Sync & recovery',
          3 => 'Review & publish',
          4 => 'Checks',
          _ => 'Commit stack',
        },
      1 => 'Diff Viewer',
      2 => 'Rebase Playground',
      3 => 'Connected editors',
      _ => 'Otto',
    };
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<WorkspaceState>(workspaceProvider, (prev, next) {
      final prevIds = prev?.stackGraph.commits.map((c) => c.id).join(',');
      final nextIds = next.stackGraph.commits.map((c) => c.id).join(',');
      final workspaceChanged = prev != null &&
          (prev.repositoryPath != next.repositoryPath ||
              prev.verifiedBranch != next.verifiedBranch ||
              prev.currentBranch != next.currentBranch);
      if (workspaceChanged ||
          (prevIds != nextIds && !ref.read(rebaseCanvasProvider).isDirty)) {
        ref.read(rebaseCanvasProvider.notifier).reset();
      }
    });

    final workspace = ref.watch(workspaceProvider);
    final diffState = ref.watch(diffViewerProvider);
    final llmState = ref.watch(llmSelectorProvider);
    final rebaseState = ref.watch(rebaseCanvasProvider);
    final authState = ref.watch(authStateProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Current staged hunks across all files
    final stagedHunks = workspace.uncommittedDiffs
        .expand((f) => f.hunks)
        .where((h) => diffState.selectedHunkIds.contains(h.id))
        .toList();

    // Filter uncommitted diffs based on search input
    final filteredDiffs = _searchFilter.isEmpty
        ? workspace.uncommittedDiffs
        : workspace.uncommittedDiffs
            .where((f) =>
                f.filePath
                    .toLowerCase()
                    .contains(_searchFilter.toLowerCase()) ||
                f.hunks.any((h) => h.lines.any((l) => l.content
                    .toLowerCase()
                    .contains(_searchFilter.toLowerCase()))))
            .toList();

    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OttoRadii.button));
    return Theme(
      data: Theme.of(context).copyWith(
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                backgroundColor: OttoColors.accentCyan,
                foregroundColor: OttoColors.textOnAccent,
                visualDensity: VisualDensity.standard,
                minimumSize: const Size(0, 36),
                shape: shape,
                textStyle: OttoTypography.control)),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                foregroundColor: OttoColors.textPrimary,
                side: const BorderSide(color: OttoColors.borderInput),
                visualDensity: VisualDensity.standard,
                minimumSize: const Size(0, 36),
                shape: shape,
                textStyle: OttoTypography.control)),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
                foregroundColor: OttoColors.accentCyan,
                shape: shape,
                textStyle: OttoTypography.control)),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Container(
          decoration: BoxDecoration(
            color: OttoColors.windowBg,
            borderRadius: BorderRadius.circular(OttoRadii.window),
            border: Border.all(color: OttoColors.windowBorder, width: 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(OttoRadii.window - 1),
            child: Stack(
              children: [
                Column(
                  children: [
                    // 1. Unified Titlebar (Figma 254:181 / 254:310)
                    WindowsTitleBar(
                      title: 'Otto',
                      customActions: const [RestartToUpdateButton()],
                      isSessionLauncher: _isSessionLauncher,
                      onModeChanged: (v) => setState(() {
                        _isSessionLauncher = v;
                        _showPlanJourney = false;
                        _showRulesPanel = false;
                      }),
                      onToggleSidebar: () => setState(() =>
                          _isLauncherSidebarOpen = !_isLauncherSidebarOpen),
                      sessionTitle: _activeTitleLabel(workspace),
                      // The selected destination is already clear in the
                      // open sidebar. Keep the title bar focused on window
                      // controls; restore the page title when collapsed.
                      showSessionTitle: !_isLauncherSidebarOpen,
                      onOpenRepository: _handleOpenRepository,
                      onCommandSearch: _openPalette,
                      onMenuAction: _handleNavigationAction,
                      onBack: () {
                        if (_showRulesPanel) {
                          setState(() => _showRulesPanel = false);
                        } else if (_selectedTabIndex == 4) {
                          _navigateToWorkspaceView(0);
                        } else if (!_isSessionLauncher &&
                            _selectedTabIndex > 0) {
                          setState(() {
                            _selectedTabIndex--;
                            _showPlanJourney = false;
                          });
                        } else if (!_isSessionLauncher) {
                          setState(() {
                            _resetChat();
                            _isSessionLauncher = true;
                            _showPlanJourney = false;
                            _selectedSessionId = null;
                          });
                        }
                      },
                      onForward: () {
                        if (_isSessionLauncher) {
                          setState(() {
                            _isSessionLauncher = false;
                            _showPlanJourney = false;
                          });
                        } else if (_selectedTabIndex < 3) {
                          setState(() {
                            _selectedTabIndex++;
                            _showPlanJourney = false;
                          });
                        }
                      },
                      userInitials: _deriveUserInitials(
                        githubUser: workspace.githubUser,
                        fullName: authState.session?.fullName,
                      ),
                    ),

                    // 2. Unified Layout: Persistent Sidebar + Main Canvas
                    Expanded(
                      child: _buildUnifiedClaudeDesktopBody(
                        context: context,
                        workspace: workspace,
                        llmState: llmState,
                        authState: authState,
                        rebaseState: rebaseState,
                        filteredDiffs: filteredDiffs,
                        stagedHunks: stagedHunks,
                        isDark: isDark,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  KeyEventResult _shortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true)
      return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || keyboard.isMetaPressed)
      return KeyEventResult.ignored;
    final key = event.logicalKey;
    final unmodified = !keyboard.isShiftPressed && !keyboard.isControlPressed;
    if (!keyboard.isShiftPressed &&
        ((unmodified && key == LogicalKeyboardKey.f3) ||
            (keyboard.isControlPressed && key == LogicalKeyboardKey.keyK))) {
      unawaited(_searchSessions());
    } else if (keyboard.isControlPressed &&
        !keyboard.isShiftPressed &&
        key == LogicalKeyboardKey.keyN) {
      _newSession();
    } else if ((key == LogicalKeyboardKey.f1 && unmodified) ||
        (keyboard.isControlPressed &&
            keyboard.isShiftPressed &&
            key == LogicalKeyboardKey.keyP)) {
      unawaited(_openPalette());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _searchSessions() async {
    final workspace = ref.read(workspaceProvider);
    final selected = await showSessionSearch(
        context,
        _promptSessions
            .map((session) =>
                _toSidebarSession(session, includeTranscript: true))
            .toList(),
        workspace.repositoryPath,
        workspace.currentBranch);
    if (mounted && selected != null) await _openPromptSession(selected);
  }

  Future<void> _openPalette() async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    const commands = {
      'diffs': 'Working changes',
      'stacks': 'Commit stack',
      'checks': 'Checks',
      'publish': 'Review & publish',
      'sync': 'Sync & recovery',
      'sessions': 'Agent sessions',
      'agents': 'Connected editors',
      'search': 'Search sessions',
      'launcher': 'New stack session',
      'open': 'Open repository',
      'switch-branch': 'Switch branch',
      'rebase': 'Rebase Playground',
      'settings': 'Settings',
      'quit': 'Quit Otto',
    };
    var query = '';
    var selected = 0;
    const rowHeight = 40.0;
    final scroll = ScrollController();
    final route = DialogRoute<String>(
      context: context,
      builder: (dialog) => Dialog(
        backgroundColor: OttoColors.surface,
        child: SizedBox(
            width: 480,
            height: 396,
            child: StatefulBuilder(builder: (context, update) {
              final results = commands.entries
                  .where((entry) => entry.value.toLowerCase().contains(query))
                  .toList();
              void move(int delta) {
                if (results.isEmpty) return;
                update(() =>
                    selected = (selected + delta).clamp(0, results.length - 1));
                if (!scroll.hasClients) return;
                final position = scroll.position;
                final top = selected * rowHeight;
                final bottom = top + rowHeight;
                if (top < position.pixels) {
                  scroll.jumpTo(top);
                } else if (bottom >
                    position.pixels + position.viewportDimension) {
                  scroll.jumpTo(bottom - position.viewportDimension);
                }
              }

              return Column(children: [
                Padding(
                    padding: const EdgeInsets.all(12),
                    child: CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.arrowDown):
                              () => move(1),
                          const SingleActivator(LogicalKeyboardKey.arrowUp):
                              () => move(-1),
                        },
                        child: TextField(
                          autofocus: true,
                          style: TextStyle(color: OttoColors.textPrimary),
                          // A search with no results must keep accepting input.
                          onEditingComplete: () {},
                          decoration: InputDecoration(
                              hintText: 'Search commands',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: IconButton(
                                  tooltip: 'Close command palette',
                                  icon: const Icon(Icons.close),
                                  onPressed: () => Navigator.pop(dialog))),
                          onChanged: (value) {
                            update(() {
                              query = value.trim().toLowerCase();
                              selected = 0;
                            });
                            if (scroll.hasClients) scroll.jumpTo(0);
                          },
                          onSubmitted: (_) {
                            if (results.isNotEmpty)
                              Navigator.pop(dialog, results[selected].key);
                          },
                        ))),
                // Keep the scrollable mounted and preserve each command's
                // semantics identity across filtering and keyboard scrolling.
                Expanded(
                  child: SingleChildScrollView(
                    controller: scroll,
                    child: Column(children: [
                      if (results.isEmpty)
                        Semantics(
                          liveRegion: true,
                          child: Text('No matching commands',
                              style:
                                  TextStyle(color: OttoColors.textSecondary)),
                        ),
                      for (final (index, entry) in results.indexed)
                        SizedBox(
                          key: ValueKey(entry.key),
                          height: rowHeight,
                          child: ListTile(
                              selected: index == selected,
                              selectedTileColor: OttoColors.raisedRow,
                              selectedColor: OttoColors.accentCyan,
                              dense: true,
                              textColor: OttoColors.textPrimary,
                              title: Text(entry.value),
                              trailing: index == selected
                                  ? Icon(Icons.keyboard_return,
                                      color: OttoColors.accentCyan)
                                  : null,
                              onTap: () => Navigator.pop(dialog, entry.key)),
                        ),
                    ]),
                  ),
                ),
              ]);
            })),
      ),
    );
    final choice = await Navigator.of(context, rootNavigator: true).push(route);
    await route.completed;
    scroll.dispose();
    if (!mounted || choice == null) return;
    if (choice == 'search') return _searchSessions();
    if (choice == 'quit') return WindowManagerService.instance.requestQuit();
    if (choice == 'launcher') {
      _newSession();
    } else {
      _handleNavigationAction(choice);
    }
  }

  void _newSession() {
    final workspaceKey =
        agentDraftWorkspaceKey(ref.read(workspaceProvider).repositoryPath);
    final selectedKey = _selectedSessionId == null
        ? null
        : _promptSessions
            .where((session) => session.id == _selectedSessionId)
            .firstOrNull;
    final draftKeys = <(String, String?)>{
      if (workspaceKey.isNotEmpty) (workspaceKey, _selectedSessionId),
      if (_activeChatDraftKey.$1.isNotEmpty) _activeChatDraftKey,
      if (selectedKey?.repositoryPath.isNotEmpty == true)
        (agentDraftWorkspaceKey(selectedKey!.repositoryPath), selectedKey.id),
    };
    for (final draftKey in draftKeys) {
      _clearedChatDrafts.add(draftKey);
      _chatDrafts.remove(draftKey);
      _reviewQuestions.remove(draftKey);
      unawaited(_chatDraftStore.remove(draftKey.$1, draftKey.$2));
    }
    setState(() {
      _resetChat();
      _isSessionLauncher = true;
      _showPlanJourney = false;
      _showRulesPanel = false;
      _selectedSessionId = null;
      _selectedBaseBranch = null;
      _showBranchSwitchOutcome = false;
    });
  }

  LauncherRepoReadiness _launcherReadiness(WorkspaceState workspace) {
    if (workspace.isLoading) return LauncherRepoReadiness.checking;
    final error = workspace.errorMessage?.trim();
    if (error != null && error.isNotEmpty) {
      final lowered = error.toLowerCase();
      return RegExp(r'access denied|permission denied|not authorized')
              .hasMatch(lowered)
          ? LauncherRepoReadiness.accessDenied
          : LauncherRepoReadiness.error;
    }
    final selectedBranch = _selectedBaseBranch;
    if (selectedBranch != null &&
        workspace.localBranches.isNotEmpty &&
        !workspace.localBranches.contains(selectedBranch)) {
      return LauncherRepoReadiness.missingBranch;
    }
    if (workspace.repositoryPath.isNotEmpty &&
        workspace.verifiedBranch.isEmpty &&
        workspace.localBranches.isEmpty) {
      return LauncherRepoReadiness.empty;
    }
    if (workspace.uncommittedDiffs.isNotEmpty) {
      return LauncherRepoReadiness.dirty;
    }
    return workspace.repositoryPath.isEmpty
        ? LauncherRepoReadiness.unknown
        : LauncherRepoReadiness.ready;
  }

  int _activeSliceIndex(WorkspaceState workspace) {
    final commits = workspace.stackGraph.commits;
    if (commits.isEmpty) return -1;
    final selected =
        commits.indexWhere((c) => c.id == workspace.selectedCommitId);
    return selected >= 0
        ? selected
        : _selectedBranchIndex.clamp(0, commits.length - 1);
  }

  Widget _buildUnifiedClaudeDesktopBody({
    required BuildContext context,
    required WorkspaceState workspace,
    required LlmSelectorState llmState,
    required AuthState authState,
    required RebaseCanvasState rebaseState,
    required List<FileDiff> filteredDiffs,
    required List<DiffHunk> stagedHunks,
    required bool isDark,
  }) {
    final user = (authState.session?.fullName.isNotEmpty ?? false)
        ? authState.session!.fullName
        : (workspace.githubUser ?? 'Local user');
    final sessions = _promptSessions.map(_toSidebarSession).toList();
    final chatKey =
        (agentDraftWorkspaceKey(workspace.repositoryPath), _selectedSessionId);
    _activeChatDraftKey = chatKey;
    if (!_chatDrafts.containsKey(chatKey) && chatKey.$1.isNotEmpty) {
      unawaited(_restoreChatDraft(chatKey, workspace.repositoryPath));
    }
    final providerKey =
        'chat-provider-${base64Url.encode(utf8.encode(chatKey.$1))}';
    final generation = _conversationGeneration;
    Future<bool> sendChat(String prompt,
        [String? provider, ChatRun? run]) async {
      if (generation != _conversationGeneration ||
          _selectedSessionId != chatKey.$2) return false;
      if (chatKey.$2 == null) {
        _inlineConversation = _isSessionLauncher;
        _retainedPlan = chatKey;
      }
      LocalPromptMessage? reply;
      if (provider != null) {
        reply = await ChatDataSource(ref.read(apiClientProvider))
            .reply(provider, prompt, _conversationTranscript, run: run);
        if (run?.cancel.isCancelled == true ||
            !mounted ||
            generation != _conversationGeneration ||
            _selectedSessionId != chatKey.$2 ||
            !_sameRepositoryPath(ref.read(workspaceProvider).repositoryPath,
                workspace.repositoryPath)) return false;
      }
      run?.saving = true;
      final saved = await _appendPromptToSession(prompt,
          providerReply: reply,
          repositoryPath: workspace.repositoryPath,
          sessionId: chatKey.$2);
      if (saved && _chatDrafts[chatKey]?.text.trim() == prompt.trim()) {
        _clearedChatDrafts.add(chatKey);
        _chatDrafts.remove(chatKey);
        _reviewQuestions.remove(chatKey);
        unawaited(_chatDraftStore.remove(chatKey.$1, chatKey.$2));
      }
      return saved;
    }

    final adds =
        workspace.uncommittedDiffs.fold<int>(0, (s, f) => s + f.additions);
    final dels =
        workspace.uncommittedDiffs.fold<int>(0, (s, f) => s + f.deletions);
    final seen = <String>{};
    final repositoryReadiness = _launcherReadiness(workspace);
    final readyRepos = <LauncherRepoStatus>[
      if (workspace.repositoryPath.isNotEmpty &&
          seen.add(agentDraftWorkspaceKey(workspace.repositoryPath)))
        LauncherRepoStatus(
          name: workspace.repositoryName,
          path: workspace.repositoryPath,
          changeCount: workspace.isLoading || workspace.errorMessage != null
              ? null
              : workspace.uncommittedDiffs.length,
          additions: adds,
          deletions: dels,
          readiness: repositoryReadiness,
          message: workspace.errorMessage,
        ),
      for (final p in workspace.recentWorkspaces)
        if (p.trim().isNotEmpty && seen.add(agentDraftWorkspaceKey(p)))
          LauncherRepoStatus(
            name: p
                .split(RegExp(r'[\\/]'))
                .lastWhere((s) => s.isNotEmpty, orElse: () => p),
            path: p,
            readiness: LauncherRepoReadiness.unknown,
          ),
    ];

    final showingChat = _showPlanJourney || _isSessionLauncher;
    Widget launcher() => WindowsSessionLauncher(
        selectedRepo: workspace.repositoryPath.isNotEmpty
            ? workspace.repositoryName
            : null,
        selectedRepoPath: workspace.repositoryPath,
        selectedBranch: workspace.localBranches.contains(_selectedBaseBranch)
            ? _selectedBaseBranch
            : (workspace.verifiedBranch.isNotEmpty
                ? workspace.verifiedBranch
                : null),
        recentRepos: readyRepos.map((repo) => repo.path).toList(),
        branches: workspace.localBranches,
        readyRepos: readyRepos,
        activeModelName: llmState.selectedProvider.name,
        availableModels: llmState.providers.map((p) => p.name).toList(),
        isAutoEnabled: _isAutoPilot,
        onSelectRepo: _openRepositoryPath,
        onSelectBranch: (b) => setState(() => _selectedBaseBranch = b),
        onSliceRepo: (r) async {
          if (r.path != workspace.repositoryPath) {
            await _openRepositoryPath(r.path);
          }
          _navigateToWorkspaceView(0, subView: 1);
        },
        onBrowseFolder: _handleOpenRepository,
        onRetryRepositoryStatus: (repo) {
          if (repo.path == workspace.repositoryPath) {
            unawaited(ref.read(workspaceProvider.notifier).refreshWorkspace());
          } else {
            unawaited(_openRepositoryPath(repo.path));
          }
        },
        onSelectModel: (n) {
          final m = llmState.providers.where((p) => p.name == n).firstOrNull;
          if (m != null) {
            ref.read(llmSelectorProvider.notifier).selectProvider(m);
          }
        },
        onPendingChange: (value) => setState(() => _pendingRepository = value));
    Widget sessionView() => WindowsAgentChatWorkspace(
          landing: _isSessionLauncher ? launcher() : null,
          inline: _isSessionLauncher || _inlineConversation,
          canCompose: !_isSessionLauncher ||
              (!_pendingRepository &&
                  workspace.repositoryPath.isNotEmpty &&
                  repositoryReadiness != LauncherRepoReadiness.accessDenied &&
                  repositoryReadiness != LauncherRepoReadiness.error),
          key: ValueKey((
            chatKey.$1,
            _conversationGeneration,
            _promotedSession == chatKey.$2 ? null : chatKey.$2
          )),
          prompt: _planInstructions,
          repository: workspace.repositoryName,
          branch: workspace.verifiedBranch.isEmpty
              ? workspace.currentBranch
              : workspace.verifiedBranch,
          changedFileCount: workspace.uncommittedDiffs.length,
          scope: _selectedScopeSnapshot,
          scopeMatches: _selectedScopeSnapshot != null &&
              _selectedScopeSnapshot!.repositoryPath ==
                  workspace.repositoryPath &&
              _selectedScopeSnapshot!.branch ==
                  (_selectedBaseBranch ??
                      (workspace.verifiedBranch.isNotEmpty
                          ? workspace.verifiedBranch
                          : workspace.currentBranch)) &&
              _selectedScopeSnapshot!.workingSnapshotFingerprint ==
                  scopeFingerprint(workingSnapshotSignature(workspace)),
          transcript: _conversationTranscript,
          initialDraft: _chatDrafts[chatKey] ?? const TextEditingValue(),
          initialReviewQuestion: _reviewQuestions.contains(chatKey),
          onReviewQuestionChanged: (active) {
            if (active) {
              _reviewQuestions.add(chatKey);
            } else {
              _reviewQuestions.remove(chatKey);
            }
          },
          onDraftChanged: (draft) {
            if (draft.text.isEmpty) {
              _clearedChatDrafts.add(chatKey);
              _chatDrafts.remove(chatKey);
              unawaited(_chatDraftStore.remove(chatKey.$1, chatKey.$2));
            } else {
              _clearedChatDrafts.remove(chatKey);
              _chatDrafts[chatKey] = draft;
              unawaited(
                  _chatDraftStore.save(chatKey.$1, chatKey.$2, draft.text));
            }
          },
          transcriptReopened: _reopenedPromptSession,
          onUnsupportedPublishRequest: (prompt) async {
            if (!await sendChat(prompt)) {
              throw StateError('Could not save publish review request.');
            }
          },
          onOpenPublishReview: _openPublishReviewFromChat,
          onSendPrompt: sendChat,
          onAskProvider: sendChat,
          readProvider: () => ref.read(secureStorageProvider).read(providerKey),
          saveProvider: (value) =>
              ref.read(secureStorageProvider).write(providerKey, value),
          changes: workspace.uncommittedDiffs,
          onManageProviders: () => showDialog<void>(
            context: context,
            builder: (_) => const SettingsDialog(initialTab: 3),
          ),
          chatProviders: {
            if (llmState.codexChatInstalled)
              'codex-chatgpt': 'ChatGPT via Codex',
            for (final provider in llmState.providers)
              if (provider.isConfigured &&
                  const {
                    'openai',
                    'anthropic',
                    'gemini',
                    'openrouter',
                    'ollama',
                    'lmstudio',
                    'claude',
                    'antigravity',
                  }.contains(provider.id))
                provider.id: switch (provider.id) {
                  'openai' => 'OpenAI · API key',
                  'anthropic' => 'Claude · API key',
                  'gemini' => 'Gemini · API key',
                  'openrouter' => 'OpenRouter · API key',
                  'claude' => 'Claude Code · local CLI',
                  'antigravity' => 'Google Antigravity · local CLI',
                  _ => provider.name,
                },
          },
          conversationContent: WindowsPlanJourney(
            onPlanStatus: (message) {
              if (!mounted) return;
              if (message == null) {
                if (_planStatus.value?.$1 == chatKey) _planStatus.value = null;
              } else if (_retainedPlan == chatKey) {
                _planStatus.value = (chatKey, message);
              }
            },
            repositoryPath: workspace.repositoryPath,
            initialInstructions: _planInstructions,
            restoreBackgroundChecks: _restoreBackgroundPlanChecks,
            retainBackgroundChecks: _retainBackgroundPlanChecks,
            discardBackgroundChecks: _discardBackgroundPlanChecks,
            reviewRevision: _reviewRevision,
            watchRevision: _watchRevision,
            baseBranch: _selectedBaseBranch ??
                (workspace.verifiedBranch.isEmpty
                    ? null
                    : workspace.verifiedBranch),
            currentBranch: workspace.verifiedBranch.isEmpty
                ? (workspace.currentBranch.isEmpty
                    ? 'not verified'
                    : workspace.currentBranch)
                : workspace.verifiedBranch,
            reopenedPrompt: _reopenedPromptSession,
            promptSessionId: _selectedSessionId,
            selectedScopeSnapshot: _selectedScopeSnapshot,
            onSelectedScopeChanged: (snapshot) => unawaited(
              _persistSelectedScopeSnapshot(snapshot, sessionId: chatKey.$2),
            ),
            onLifecycleEvent: (event) => unawaited(
              _recordAgentLifecycleEvent(event, sessionId: chatKey.$2),
            ),
            onBackToStack: () => _navigateToWorkspaceView(0, subView: 0),
            onKeepWorking: () => _navigateToWorkspaceView(0, subView: 1),
            onReviewSlicingRules: () async {
              await showDialog<void>(
                context: context,
                builder: (_) => const SettingsDialog(initialTab: 1),
              );
            },
            onOpenPublishReview: () => _handleNavigationAction('publish'),
            onApproveCommit: ({required commit, required hunks}) async {
              final metadataFiles = commit.changedFiles
                  .where((path) => hunks.every((h) => h.filePath != path))
                  .toSet();
              final metadataFileHashes = {
                for (final file in workspace.uncommittedDiffs)
                  if (metadataFiles.contains(file.filePath))
                    file.filePath:
                        file.isDeleted ? '' : file.gitObjectHash ?? '',
              };
              final created = await ref
                  .read(workspaceProvider.notifier)
                  .commitSelectedHunks(
                    summary: commit.summary,
                    type: commit.type,
                    scope: commit.scope,
                    hunks: hunks,
                    metadataFiles: metadataFiles.toList(),
                    metadataFileHashes: metadataFileHashes,
                  );
              if (created == null) {
                final error = ref.read(workspaceProvider).commitError;
                _showFluentInfoBar(
                  message: error == null || error.isEmpty
                      ? 'The local commit could not be created.'
                      : 'The local commit could not be created: $error',
                  isError: true,
                );
                return null;
              }
              _showFluentInfoBar(
                  message:
                      'Created local commit ${created.conventionalTitle}.');
              return created;
            },
          ),
        );

    return WorkspaceSplit(
      initialWidth: 285,
      leading: true,
      enabled: _isLauncherSidebarOpen,
      children: [
        if (_isLauncherSidebarOpen)
          WindowsSessionSidebar(
            userName: user,
            activeNav: _activeNavigation,
            selectedSessionId: _isSessionLauncher ? null : _selectedSessionId,
            currentRepositoryPath: workspace.repositoryPath,
            currentBranch: workspace.currentBranch,
            sessions: sessions,
            onSearch: _searchSessions,
            onNewSession: _newSession,
            onSelectSession: (s) => unawaited(_openPromptSession(s)),
            onOpenSettings: () => _handleNavigationAction('settings'),
            onAccountTap: () => _handleNavigationAction('settings'),
            visibleShortcuts: ref.watch(sidebarShortcutsProvider),
            onMoreAction: _handleNavigationAction,
          ),
        Expanded(
          child: _showBranchSwitchOutcome
              ? ColoredBox(
                  color: OttoColors.mainBg,
                  child: Center(
                    child: WindowsBranchSwitchOutcome(
                      kind: _branchSwitchOutcomeKind ??
                          WindowsBranchSwitchOutcomeKind.error,
                      repositoryName: _branchSwitchRepositoryName,
                      branchName: _branchSwitchBranchName,
                      errorMessage: _branchSwitchError,
                      onViewWorkingChanges: () => setState(() {
                        _showBranchSwitchOutcome = false;
                        _isSessionLauncher = false;
                        _showPlanJourney = false;
                        _showRulesPanel = false;
                        _selectedTabIndex = 0;
                        _stackedPrSubView = 1;
                      }),
                      onChooseFolder: () {
                        setState(() {
                          _showBranchSwitchOutcome = false;
                          _resetChat();
                          _isSessionLauncher = true;
                          _showPlanJourney = false;
                          _showRulesPanel = false;
                          _selectedTabIndex = 0;
                        });
                        unawaited(_handleOpenRepository());
                      },
                    ),
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    // Keep the selected session mounted while another Otto
                    // workspace view is visible. Its plan owns local live
                    // grouping, which must continue observing IDE/CLI saves
                    // until the user starts or opens a different session.
                    if (showingChat ||
                        _retainedPlan == chatKey ||
                        _selectedSessionId != null)
                      Visibility(
                        visible: showingChat,
                        maintainState: true,
                        child: ExcludeFocus(
                          excluding: !showingChat,
                          child: sessionView(),
                        ),
                      ),
                    if (!showingChat)
                      Container(
                        color: OttoColors.mainBg,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (ref.watch(planUpdatesProvider))
                              ValueListenableBuilder(
                                valueListenable: _planStatus,
                                builder: (context, status, _) {
                                  if (status == null || status.$1 != chatKey) {
                                    return const SizedBox.shrink();
                                  }
                                  final title = status.$2
                                              .startsWith('Grouping') ||
                                          status.$2.startsWith('Saved edits')
                                      ? 'Live plan'
                                      : 'Plan checks';
                                  return Material(
                                    color: OttoColors.windowBg,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14),
                                      child: Row(children: [
                                        Expanded(
                                          child: Semantics(
                                            liveRegion: true,
                                            child: Text('$title · ${status.$2}',
                                                maxLines: 2,
                                                overflow:
                                                    TextOverflow.ellipsis),
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              _handleNavigationAction(
                                                  'sessions'),
                                          child: const Text('View plan'),
                                        ),
                                      ]),
                                    ),
                                  );
                                },
                              ),
                            if (llmState.activeStreamingText != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 8),
                                decoration: const BoxDecoration(
                                  color: OttoColors.windowBg,
                                  border: Border(
                                      bottom:
                                          BorderSide(color: OttoColors.border)),
                                ),
                                child: PromptStreamTicker(
                                  text: llmState.activeStreamingText!,
                                  isStreaming: llmState.isRefining,
                                ),
                              ),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: KeyedSubtree(
                                  key: ValueKey(
                                      '$_selectedTabIndex-$_stackedPrSubView-$_showRulesPanel'),
                                  child: switch (_selectedTabIndex) {
                                    0 => _buildFigmaMainWorkspace(
                                        context: context,
                                        workspace: workspace,
                                        llmState: llmState,
                                        diffs: filteredDiffs,
                                        stagedHunks: stagedHunks,
                                      ),
                                    1 => _buildDiffViewerOnlyView(
                                        context: context,
                                        diffs: filteredDiffs,
                                        stagedHunks: stagedHunks,
                                        isDark: isDark,
                                      ),
                                    2 => WindowsRebaseJourney(
                                        onReviewStatus: () =>
                                            _navigateToWorkspaceView(0,
                                                subView: 2),
                                        onViewWorkingChanges: () =>
                                            setState(() {
                                          _selectedTabIndex = 0;
                                          _stackedPrSubView = 1;
                                        }),
                                        onViewDependencies: () => setState(() {
                                          _selectedTabIndex = 0;
                                          _stackedPrSubView = 0;
                                          _isDagMode = true;
                                        }),
                                        onChooseBranch: () => setState(() {
                                          _resetChat();
                                          _isSessionLauncher = true;
                                          _selectedTabIndex = 0;
                                          _selectedBaseBranch = workspace
                                                  .verifiedBranch.isNotEmpty
                                              ? workspace.verifiedBranch
                                              : workspace.currentBranch;
                                        }),
                                      ),
                                    3 => _buildAgentSwimlanesView(
                                        context: context,
                                        workspace: workspace,
                                        isDark: isDark,
                                      ),
                                    4 => WindowsSettingsWorkspace(
                                        onOpenRules: () {
                                          showDialog<void>(
                                            context: context,
                                            builder: (_) =>
                                                const SettingsDialog(
                                                    initialTab: 1),
                                          );
                                        },
                                        onOpenEditors: () =>
                                            _handleNavigationAction('agents'),
                                        onManageAccount: () => showDialog<void>(
                                          context: context,
                                          builder: (_) => const SettingsDialog(
                                              initialSection: 1),
                                        ),
                                        onSignIn: () =>
                                            Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const ClerkSignInScreen(),
                                          ),
                                        ),
                                      ),
                                    _ => const SizedBox.shrink(),
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _approveQuickCommit({
    required WorkspaceState workspace,
    required List<DiffHunk> hunks,
    required String type,
    required String scope,
    required String summary,
  }) async {
    final normalizedSummary = summary.trim();
    if (hunks.isEmpty || normalizedSummary.isEmpty) return;
    final reviewed = jsonEncode(hunks);
    final lines = hunks.fold<int>(
      0,
      (total, hunk) => total + hunk.additionsCount + hunk.deletionsCount,
    );
    final maximum = workspace.guardrailPolicy.maxLocPerCommit;
    if (lines > maximum) {
      _showFluentInfoBar(
        message: 'This selection is $lines LOC; the limit is $maximum LOC.',
        isError: true,
      );
      return;
    }
    final branch = workspace.verifiedBranch.isEmpty
        ? 'not verified'
        : workspace.verifiedBranch;
    final commitTitle = [
      '$type${scope.trim().isEmpty ? '' : '(${scope.trim()})'}:',
      normalizedSummary,
    ].join(' ');
    final invalidated = ValueNotifier<bool>(false);
    final confirmed = await reviewLocalCommit(
      context,
      title: commitTitle,
      branch: branch,
      repository: workspace.repositoryName,
      base: null,
      hunks: hunks,
      check: null,
      live: false,
      invalidated: invalidated,
    );
    invalidated.dispose();
    if (confirmed != true || !mounted) return;
    final current = ref.read(workspaceProvider);
    final selection = ref.read(diffViewerProvider);
    final selected = current.uncommittedDiffs
        .expand((file) => file.hunks)
        .where((h) => selection.selectedHunkIds.contains(h.id))
        .toList();
    if (workspace.repositoryPath != current.repositoryPath ||
        workspace.currentBranch != current.currentBranch ||
        workspace.verifiedBranch != current.verifiedBranch ||
        selected.length != selection.selectedHunkIds.length ||
        selected.any((h) => h.lines.any((line) =>
            line.id.isNotEmpty &&
            !selection.selectedLineIds.contains(line.id))) ||
        jsonEncode(selected) != reviewed) {
      _showFluentInfoBar(
        message:
            'The workspace or selection changed. Review the selected hunks again.',
        isError: true,
      );
      return;
    }
    final created =
        await ref.read(workspaceProvider.notifier).commitSelectedHunks(
              summary: normalizedSummary,
              type: type,
              scope: scope.trim().isEmpty ? null : scope.trim(),
              hunks: hunks,
            );
    if (!mounted) return;
    if (created == null) {
      final error = ref.read(workspaceProvider).commitError;
      _showFluentInfoBar(
        message: error == null || error.isEmpty
            ? 'The local commit could not be created.'
            : 'The local commit could not be created: $error',
        isError: true,
      );
      return;
    }
    if (identical(selection, ref.read(diffViewerProvider))) {
      ref.read(diffViewerProvider.notifier).clearSelection();
    }
    setState(() => _quickCommitRevision++);
    _showFluentInfoBar(
        message: 'Created local commit ${created.conventionalTitle}.');
  }

  Future<void> _discardWorkingFiles(List<FileDiff> files) async {
    if (files.isEmpty || !mounted) return;
    final workspace = ref.read(workspaceProvider);
    final fileNames = files.map((file) => file.filePath).toSet().toList()
      ..sort();
    final additions = files.fold<int>(0, (sum, file) => sum + file.additions);
    final deletions = files.fold<int>(0, (sum, file) => sum + file.deletions);
    var confirmed = false;
    await DestructiveConfirmationDialog.show(
      context,
      title: 'Discard working changes?',
      reviewLabel: 'Review diff',
      description:
          'Otto cannot recover discarded edits. Review the selected files before continuing.',
      targetDetails: [
        workspace.repositoryPath,
        'Branch: ${workspace.verifiedBranch.isEmpty ? 'not verified' : workspace.verifiedBranch}',
        '${fileNames.length} ${fileNames.length == 1 ? 'file' : 'files'} · +$additions −$deletions lines',
        ...fileNames,
      ].join('\n'),
      actionLabel: 'Discard changes',
      onCancel: () {},
      onConfirm: () => confirmed = true,
    );
    if (!confirmed || !mounted) return;
    try {
      final response =
          await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.discardWorktree,
        data: {'paths': fileNames},
      );
      if (response.data?['ok'] != true) {
        throw StateError(response.data?['error']?.toString() ??
            'The daemon did not confirm the discard operation.');
      }
      ref.read(diffViewerProvider.notifier).clearSelection();
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (mounted) {
        _showFluentInfoBar(
          message:
              'Discarded working changes in ${fileNames.length} ${fileNames.length == 1 ? 'file' : 'files'}.',
        );
      }
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message: 'Could not discard the selected changes: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _confirmDeleteLocalBranch(String branch) async {
    final workspace = ref.read(workspaceProvider);
    if (!workspace.localBranches.contains(branch) ||
        branch == workspace.verifiedBranch ||
        branch == workspace.currentBranch) {
      _showFluentInfoBar(
        message: 'This branch is current or no longer exists locally.',
        isError: true,
      );
      return;
    }
    var confirmed = false;
    await DestructiveConfirmationDialog.show(
      context,
      title: 'Delete local branch?',
      description: 'Check that its commits are available elsewhere.',
      targetDetails: [workspace.repositoryPath, branch].join('\n'),
      actionLabel: 'Delete branch',
      onCancel: () {},
      onConfirm: () => confirmed = true,
    );
    if (!confirmed || !mounted) return;
    try {
      final response =
          await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.deleteBranch,
        data: {'branch': branch},
      );
      if (response.data?['ok'] != true) {
        throw StateError(response.data?['error']?.toString() ??
            'The daemon did not confirm branch deletion.');
      }
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      if (mounted) _showFluentInfoBar(message: 'Deleted local branch $branch.');
    } catch (error) {
      if (mounted) {
        _showFluentInfoBar(
          message: 'Could not delete local branch $branch: $error',
          isError: true,
        );
      }
    }
  }

  Widget _buildFigmaMainWorkspace({
    required BuildContext context,
    required WorkspaceState workspace,
    required LlmSelectorState llmState,
    required List<FileDiff> diffs,
    required List<DiffHunk> stagedHunks,
  }) {
    final diffState = ref.watch(diffViewerProvider);
    final composer = LauncherComposer(
      activeModelName: llmState.selectedProvider.name,
      availableModels: llmState.providers.map((p) => p.name).toList(),
      isAutoEnabled: _isAutoPilot,
      showComputerAndFolder: false,
      maxLocPerCommit: workspace.guardrailPolicy.maxLocPerCommit,
      showSyncPopover: _showSyncPopover,
      onBrowseFolder: _handleOpenRepository,
      onSelectModel: (n) {
        final m = llmState.providers.where((p) => p.name == n).firstOrNull;
        if (m != null) ref.read(llmSelectorProvider.notifier).selectProvider(m);
      },
      onToggleAuto: () => setState(() => _isAutoPilot = !_isAutoPilot),
      onStatusRingTap: () =>
          setState(() => _showSyncPopover = !_showSyncPopover),
      onSyncNow: () {
        setState(() => _showSyncPopover = false);
        _handleSyncNow();
      },
      onRefineWithAi: (p) => ref
          .read(llmSelectorProvider.notifier)
          .refineUncommittedDiffs(instructions: p),
      onSubmitPrompt: (p) => ref
          .read(llmSelectorProvider.notifier)
          .refineUncommittedDiffs(instructions: p),
    );

    if (_stackedPrSubView == 1) {
      return Column(
        children: [
          Expanded(
            child: OttoWorkingChangesView(
              key: ValueKey((
                workspace.repositoryPath,
                workspace.currentBranch,
                _quickCommitRevision
              )),
              commitPending: _quickCommitPending,
              diffs: diffs,
              selectedHunkIds: diffState.selectedHunkIds,
              selectedLineIds: diffState.selectedLineIds,
              onClearSelection: () =>
                  ref.read(diffViewerProvider.notifier).clearSelection(),
              policy: workspace.guardrailPolicy,
              selectedFileIndex: _selectedWorkingCommitIndex,
              maxLoc: workspace.guardrailPolicy.maxLocPerCommit,
              isSplitDiff: _isSplitDiff,
              onToggleSplitDiff: (v) => setState(() => _isSplitDiff = v),
              onSelectFile: (i) =>
                  setState(() => _selectedWorkingCommitIndex = i),
              diffError: workspace.errorMessage?.isNotEmpty == true
                  ? workspace.errorMessage
                  : null,
              onRetryLoadDiff: () => unawaited(
                  ref.read(workspaceProvider.notifier).refreshWorkspace()),
              onBackToStack: () => setState(() => _stackedPrSubView = 0),
              onToggleHunk: (h) =>
                  ref.read(diffViewerProvider.notifier).toggleHunkSelection(h),
              onViewStack: () => _navigateToWorkspaceView(0, subView: 0),
              onOpenFileLocation: (file) =>
                  _openDiffFileLocation(workspace.repositoryPath, file),
              onQuickCommit: (type, scope, summary) async {
                if (_quickCommitPending) return;
                setState(() => _quickCommitPending = true);
                try {
                  await _approveQuickCommit(
                    workspace: workspace,
                    hunks: stagedHunks,
                    type: type,
                    scope: scope,
                    summary: summary,
                  );
                } finally {
                  if (mounted) setState(() => _quickCommitPending = false);
                }
              },
              onDiscardFiles: (files) => unawaited(_discardWorkingFiles(files)),
              bottomComposer: composer,
            ),
          ),
        ],
      );
    }

    if (_stackedPrSubView == 2 || _stackedPrSubView == 3) {
      return Column(
        children: [
          Expanded(
            child: _stackedPrSubView == 2
                ? WindowsSyncRebaseOutcomes(
                    onOpenRebase: () => _navigateToWorkspaceView(2),
                    onOpenWorkingChanges: () =>
                        _navigateToWorkspaceView(0, subView: 1),
                    onReviewUpdatedStack: () => _navigateToWorkspaceView(0),
                  )
                : WindowsReviewPublishJourney(
                    onBackToStack: () => _navigateToWorkspaceView(0),
                  ),
          ),
        ],
      );
    }

    final commits = workspace.stackGraph.commits;
    final effectiveCommitIndex = _activeSliceIndex(workspace);
    final selectedCommit =
        effectiveCommitIndex < 0 ? null : commits[effectiveCommitIndex];
    final matches = _checkedSnapshot != null &&
        _checkedSnapshot == _checkSnapshot(workspace);
    final checking =
        matches && _runningSlice == selectedCommit?.id && _checkRun != null;

    final inspector = commits.isEmpty
        ? null
        : OttoCommitInspector(
            checksFirst: _stackedPrSubView == 4,
            policy: workspace.guardrailPolicy,
            commit: selectedCommit,
            sliceIndex: effectiveCommitIndex + 1,
            totalSlices: commits.length,
            maxLoc: workspace.guardrailPolicy.maxLocPerCommit,
            onViewSliceDiff: () {
              final hunks = selectedCommit?.includedHunks;
              if (hunks == null || hunks.isEmpty) {
                _showFluentInfoBar(
                  message:
                      'This slice has no stored diff details. Refresh the stack and try again.',
                  isError: true,
                );
                return;
              }
              unawaited(showSliceDiff(
                context,
                hunks,
                title: 'Slice diff · ${selectedCommit!.summary}',
                changedFiles: selectedCommit.changedFiles,
              ));
            },
            checkResult: matches ? _checkResults[selectedCommit?.id] : null,
            currentDiffs: workspace.uncommittedDiffs,
            isRunningChecks: checking,
            onStopChecks: checking ? _checkRun?.cancel : null,
            onRunChecks: selectedCommit == null
                ? () {}
                : () => _runSelectedSliceChecks(selectedCommit),
            canRunChecks: selectedCommit != null && _checkRun == null,
          );

    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(builder: (context, constraints) {
            final compact = constraints.maxWidth < 1120;
            if (compact && _showCompactInspector && inspector != null) {
              return Column(children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () =>
                        setState(() => _showCompactInspector = false),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to commit stack'),
                  ),
                ),
                Expanded(child: inspector),
              ]);
            }
            return WorkspaceSplit(
              initialWidth: 390,
              minimumWidth: 280,
              enabled: commits.isNotEmpty && !compact,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: Column(children: [
                          if (compact && inspector != null)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => setState(
                                    () => _showCompactInspector = true),
                                icon: const Icon(Icons.tune, size: 16),
                                label: const Text('Commit details'),
                              ),
                            ),
                          Expanded(
                            child: _showRulesPanel
                                ? OttoGuardrailsPanel(
                                    policy: workspace.guardrailPolicy)
                                : _stackedPrSubView == 4 &&
                                        selectedCommit != null
                                    ? WindowsSliceChecks(
                                        key: ValueKey((
                                          workspace.repositoryPath,
                                          workspace.currentBranch
                                        )),
                                        commits: commits,
                                        selectedId: selectedCommit.id,
                                        policy: workspace.guardrailPolicy,
                                        results:
                                            matches ? _checkResults : const {},
                                        runningId: matches && _checkRun != null
                                            ? _runningSlice
                                            : null,
                                        onSelect: (id) => ref
                                            .read(workspaceProvider.notifier)
                                            .selectCommit(id),
                                        onOpenStack: () =>
                                            _navigateToWorkspaceView(0),
                                      )
                                    : WindowsPlanStack(
                                        checksFirst: _stackedPrSubView == 4,
                                        onSuggestSplit: () =>
                                            unawaited(_startPromptSession(
                                          'Suggest a commit split for my working changes. Show me the plan for review.',
                                        ).then<void>((_) {})),
                                        onViewWorkingChanges: () => setState(
                                            () => _stackedPrSubView = 1),
                                        onDeleteBranch:
                                            _confirmDeleteLocalBranch,
                                        isDagMode: _isDagMode,
                                        onToggleDagMode: (value) =>
                                            setState(() => _isDagMode = value),
                                        onCreateNewSlice: _splitSelectedSlice,
                                        onRunSplitChecks: _runSplitSliceChecks,
                                      ),
                          ),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 600),
                            child: composer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!compact && inspector != null) inspector,
              ],
            );
          }),
        ),
      ],
    );
  }

  Future<void> _openDiffFileLocation(
      String repositoryPath, FileDiff file) async {
    if (!Platform.isWindows || repositoryPath.trim().isEmpty) return;
    final normalizedPath =
        file.filePath.replaceAll(RegExp(r'[\\/]'), Platform.pathSeparator);
    final absolutePath =
        File('$repositoryPath${Platform.pathSeparator}$normalizedPath')
            .absolute
            .path;
    try {
      await Process.start('explorer.exe', ['/select,$absolutePath'],
          mode: ProcessStartMode.detached);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this file in Explorer.')),
      );
    }
  }

  Future<void> _runSelectedSliceChecks(AtomicCommitUnit selected) =>
      _runSplitSliceChecks([selected]);

  Future<void> _runSplitSliceChecks(
      List<AtomicCommitUnit> affectedSlices) async {
    if (_checkRun != null || affectedSlices.isEmpty) return;
    final workspace = ref.read(workspaceProvider);
    final snapshot = _checkSnapshot(workspace);
    final run = SliceCheckCancellation();
    final results = <(AtomicCommitUnit, SliceCheckResult)>[];
    setState(() {
      if (_checkedSnapshot != snapshot) _checkResults.clear();
      _checkedSnapshot = snapshot;
      _checkRun = run;
    });
    try {
      for (final slice in affectedSlices) {
        if (run.isCancelled) break;
        setState(() {
          _runningSlice = slice.id;
          _checkResults.remove(slice.id);
        });
        final result = await const SliceCheckRunner().run(
          repositoryPath: workspace.repositoryPath,
          changedFiles: slice.changedFiles,
          cancellation: run,
        );
        if (!mounted ||
            _checkRun != run ||
            snapshot != _checkSnapshot(ref.read(workspaceProvider))) return;
        results.add((slice, result));
        setState(() => _checkResults[slice.id] = result);
      }
    } catch (error) {
      if (mounted && _checkRun == run) {
        _showFluentInfoBar(
            message: 'Checks unavailable: $error', isError: true);
      }
      return;
    } finally {
      if (mounted && _checkRun == run) {
        setState(() {
          _runningSlice = null;
          _checkRun = null;
        });
      }
    }
    if (!mounted || results.length < 2) return;
    final summary = results
        .map((entry) => '${entry.$1.conventionalTitle}: ${entry.$2.summary}')
        .join('\n');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(summary),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Future<AtomicCommitUnit?> _splitSelectedSlice({
    required AtomicCommitUnit currentSlice,
    required String newSliceTitle,
    required List<DiffHunk> selectedHunks,
  }) async {
    final allHunks = currentSlice.includedHunks;
    if (allHunks == null || allHunks.length < 2) {
      throw StateError(
        'This selected slice does not have enough stored hunk detail to split safely. Refresh the stack and try again.',
      );
    }
    if (allHunks.any((hunk) => hunk.id.trim().isEmpty) ||
        allHunks.map((hunk) => hunk.id).toSet().length != allHunks.length) {
      throw StateError(
        'The selected slice has missing or duplicate hunk identities. No split was applied.',
      );
    }

    final selectedById = <String, DiffHunk>{};
    for (final hunk in selectedHunks) {
      if (selectedById.containsKey(hunk.id)) {
        throw StateError('A hunk was selected more than once.');
      }
      selectedById[hunk.id] = hunk;
    }
    if (selectedById.isEmpty || selectedById.length >= allHunks.length) {
      throw StateError(
        'Select at least one hunk and leave at least one hunk in the current slice.',
      );
    }
    final byId = {for (final hunk in allHunks) hunk.id: hunk};
    for (final selected in selectedById.values) {
      final stored = byId[selected.id];
      if (stored == null || stored.filePath != selected.filePath) {
        throw StateError(
          'The selected changes no longer match this slice. Refresh the stack before splitting.',
        );
      }
    }
    final remaining = allHunks
        .where((hunk) => !selectedById.containsKey(hunk.id))
        .toList(growable: false);
    final before = ref.read(workspaceProvider);
    final response = await ref.read(gitRepositoryProvider).splitCommit(
          commitId: currentSlice.id,
          partitionedHunks: [remaining, selectedById.values.toList()],
          newSliceTitle: newSliceTitle,
        );
    if (response.length != 2) {
      throw StateError(
        'The daemon did not return both split slices. Refresh the stack before continuing.',
      );
    }
    final createdSlice = response.last;
    if (!mounted ||
        !ref
            .read(workspaceProvider.notifier)
            .applySplit(before, currentSlice.id, response)) {
      throw StateError(
          'The workspace changed while the split was being saved. Reopen the stack to review it.');
    }
    if (mounted) {
      setState(() {
        _checkRun?.cancel();
        _checkRun = null;
        _runningSlice = null;
        _checkedSnapshot = null;
        _checkResults.clear();
      });
    }
    return createdSlice;
  }

  /// Primary workspace view for Tab 0 (Figma 90:633, 90:707 & 90:969).
  Widget _buildStackedPrAndDiffView({
    required BuildContext context,
    required WorkspaceState workspace,
    required List<FileDiff> diffs,
    required List<DiffHunk> stagedHunks,
    required bool isDark,
  }) {
    final title = switch (_stackedPrSubView) {
      0 => 'Stacked PRs',
      1 => 'Atomic commits',
      2 => 'Sync',
      _ => 'Stacked PRs',
    };
    final pendingSyncCount = workspace.stackGraph.commits
        .where((c) =>
            c.status != CommitStatus.merged && c.status != CommitStatus.pushed)
        .length;
    final syncSubtitle = workspace.isLoading
        ? 'Syncing workspace...'
        : (workspace.errorMessage != null && workspace.errorMessage!.isNotEmpty
            ? 'Sync error: ${workspace.errorMessage}'
            : (_lastSyncedAt != null
                ? 'Last synced ${_formatRelativeTime(_lastSyncedAt!)} · $pendingSyncCount pending'
                : '${workspace.isGithubConnected ? 'GitHub connected' : 'Local workspace'} · $pendingSyncCount pending'));

    final subtitle = switch (_stackedPrSubView) {
      0 =>
        '${workspace.currentBranch} · ${workspace.stackGraph.commits.length} branches · graph valid',
      1 =>
        '${diffs.length} files (${stagedHunks.length} hunks) · review before committing',
      2 => syncSubtitle,
      _ => '',
    };

    return Container(
      color: const Color(0xFF202020),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Optional Figma Sync and Recovery Error Banner (Figma 90:969)
          if (_showSyncBanner && _stackedPrSubView != 2) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF3A3210),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFF6B5A1E)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Sync failed: remote rejected push (non fast-forward)',
                      style: TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFFCE100),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  FluentButton(
                    onPressed: () {
                      setState(() => _stackedPrSubView = 2);
                    },
                    style: FluentButtonStyle.standard,
                    height: 32,
                    child: const Text('View log'),
                  ),
                  const SizedBox(width: 8),
                  FluentButton(
                    onPressed: () async {
                      setState(() => _showSyncBanner = false);
                      await _handleSyncNow();
                    },
                    style: FluentButtonStyle.accent,
                    height: 32,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ],

          // Header with Title, Subtitle and Subview Switcher
          LayoutBuilder(
            builder: (context, headerConstraints) {
              final switcher = SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2B2B2B),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF3A3A3A)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _subViewButton(
                        label: 'Stacked PRs',
                        isSelected: _stackedPrSubView == 0,
                        onTap: () => setState(() => _stackedPrSubView = 0),
                      ),
                      _subViewButton(
                        label: 'Working changes',
                        isSelected: _stackedPrSubView == 1,
                        onTap: () => setState(() => _stackedPrSubView = 1),
                      ),
                      _subViewButton(
                        label: 'Sync & recovery',
                        isSelected: _stackedPrSubView == 2,
                        onTap: () => setState(() => _stackedPrSubView = 2),
                      ),
                    ],
                  ),
                ),
              );

              final headingColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: FluentTypography.fontFamily,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontFamily: FluentTypography.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: Color(0xFFB3B3B3),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              );

              if (headerConstraints.maxWidth < 680) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    headingColumn,
                    const SizedBox(height: 10),
                    switcher,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: headingColumn),
                  const SizedBox(width: 12),
                  switcher,
                ],
              );
            },
          ),

          const SizedBox(height: 16),

          // Main View Content
          Expanded(
            child: switch (_stackedPrSubView) {
              0 => WindowsPlanStack(
                  onViewWorkingChanges: () =>
                      setState(() => _stackedPrSubView = 1),
                  isDagMode: _isDagMode,
                  onToggleDagMode: (value) =>
                      setState(() => _isDagMode = value),
                  onCreateNewSlice: _splitSelectedSlice,
                  onRunSplitChecks: _runSplitSliceChecks,
                ),
              1 => _buildFigmaWorkingChangesView(
                  context, workspace, diffs, stagedHunks),
              2 => WindowsSyncRebaseOutcomes(
                  onReviewUpdatedStack: () => _navigateToWorkspaceView(0),
                  onOpenRebase: () => _navigateToWorkspaceView(2),
                  onOpenWorkingChanges: () =>
                      _navigateToWorkspaceView(0, subView: 1),
                ),
              _ => _buildFigmaStackedPrView(context, workspace),
            },
          ),
        ],
      ),
    );
  }

  Widget _subViewButton({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF3A3A3A) : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontFamily: FluentTypography.fontFamily,
            fontSize: 12.5,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            color: isSelected ? Colors.white : const Color(0xFFB3B3B3),
          ),
        ),
      ),
    );
  }

  /// Helper to convert CommitStatus to label and color
  String _getCommitStatusLabel(CommitStatus status) {
    return switch (status) {
      CommitStatus.draft => 'Draft',
      CommitStatus.inReview => 'In review',
      CommitStatus.readyToPush => 'Ready',
      CommitStatus.pushed => 'Pushed',
      CommitStatus.pushFailed => 'Push failed',
      CommitStatus.pushUnknown => 'Push unknown',
      CommitStatus.pushPendingPr => 'PR pending',
      CommitStatus.merged => 'Merged',
      CommitStatus.conflicted => 'Conflict',
    };
  }

  Color _getCommitStatusColor(CommitStatus status) {
    return switch (status) {
      CommitStatus.draft => const Color(0xFFB3B3B3),
      CommitStatus.inReview => const Color(0xFFFCE100),
      CommitStatus.readyToPush => const Color(0xFF6CCB5F),
      CommitStatus.pushed => const Color(0xFF60CDFF),
      CommitStatus.pushFailed => const Color(0xFFFCE100),
      CommitStatus.pushUnknown => const Color(0xFFFCE100),
      CommitStatus.pushPendingPr => const Color(0xFF60CDFF),
      CommitStatus.merged => const Color(0xFFA855F7),
      CommitStatus.conflicted => const Color(0xFFFF5252),
    };
  }

  /// Exact Windows 11 Stacked PRs View (Figma 90:633).
  Widget _buildFigmaStackedPrView(
      BuildContext context, WorkspaceState workspace) {
    final commits = workspace.stackGraph.commits;

    if (commits.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 32),
            decoration: BoxDecoration(
              color: const Color(0xFF2B2B2B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF3A3A3A)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF353538),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: const Color(0xFF4A4A4A)),
                  ),
                  child: const Icon(
                    Icons.account_tree_outlined,
                    size: 28,
                    color: Color(0xFF60CDFF),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'No stacked commits yet. Changes will appear here as you work.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Make code edits or let your active IDE agent generate changes. Otto will automatically slice diffs into atomic commits (≤80 LOC) and build your stack.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFFB3B3B3),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                FluentButton(
                  onPressed: () =>
                      ref.read(workspaceProvider.notifier).refreshWorkspace(),
                  style: FluentButtonStyle.accent,
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded,
                          size: 14, color: Colors.white),
                      SizedBox(width: 6),
                      Text('Check Workspace Changes'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final branches = commits.asMap().entries.map((entry) {
      final i = entry.key;
      final c = entry.value;
      final prLabel = c.prNumber != null
          ? 'PR #${c.prNumber}'
          : (c.isPushed ? 'Pushed · PR not linked' : 'Local commit');
      final parent = commits.where((p) => p.id == c.parentCommitId).firstOrNull;
      return {
        'name': c.branchName.isNotEmpty ? c.branchName : c.conventionalTitle,
        'pr': prLabel,
        'status': _getCommitStatusLabel(c.status),
        'indent': c.parentCommitId != null ? 24.0 : 0.0,
        'color': _getCommitStatusColor(c.status),
        'base': parent?.branchName ??
            (c.parentCommitId == null
                ? (workspace.verifiedBranch.isEmpty
                    ? workspace.currentBranch
                    : workspace.verifiedBranch)
                : c.parentCommitId!),
        'reviewers': 'Not assigned',
        'checks': c.exceedsLocThreshold ? 'LOC limit exceeded' : 'Not run',
        'pos': '${i + 1} of ${commits.length}',
        'commit': c,
      };
    }).toList();

    final activeBranch =
        branches[_selectedBranchIndex.clamp(0, branches.length - 1)];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 750;

        final branchListWidget = ListView.builder(
          shrinkWrap: isNarrow,
          physics: isNarrow ? const NeverScrollableScrollPhysics() : null,
          itemCount: branches.length,
          itemBuilder: (context, i) {
            final b = branches[i];
            final isSelected = _selectedBranchIndex == i;
            return GestureDetector(
              onTap: () => setState(() => _selectedBranchIndex = i),
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF353538)
                      : const Color(0xFF2F2F2F),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF60CDFF)
                        : Colors.transparent,
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    if ((b['indent'] as double) > 0)
                      SizedBox(width: b['indent'] as double),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            b['name'] as String,
                            style: const TextStyle(
                              fontFamily: FluentTypography.fontFamily,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Colors.white,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${b['pr']} · ${b['status']}',
                            style: const TextStyle(
                              fontFamily: FluentTypography.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                              color: Color(0xFFB3B3B3),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      b['status'] as String,
                      style: TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: b['color'] as Color,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );

        final prDetailsWidget = Container(
          width: isNarrow ? double.infinity : 320,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3A3A3A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Pull request details',
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              _buildPrDetailRow('Base', activeBranch['base'] as String),
              const SizedBox(height: 10),
              _buildPrDetailRow(
                  'Reviewers', activeBranch['reviewers'] as String),
              const SizedBox(height: 10),
              _buildPrDetailRow('Checks', activeBranch['checks'] as String),
              const SizedBox(height: 10),
              _buildPrDetailRow(
                  'Stack position', activeBranch['pos'] as String),
              const SizedBox(height: 18),
              FluentButton(
                onPressed:
                    (activeBranch['commit'] as AtomicCommitUnit?)?.prNumber ==
                            null
                        ? null
                        : () => _openPullRequest(activeBranch),
                style: FluentButtonStyle.accent,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                    (activeBranch['commit'] as AtomicCommitUnit?)?.prNumber ==
                            null
                        ? 'No pull request yet'
                        : 'Open PR'),
              ),
            ],
          ),
        );

        if (isNarrow) {
          return ListView(
            children: [
              branchListWidget,
              const SizedBox(height: 8),
              prDetailsWidget,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: branchListWidget,
            ),
            const SizedBox(width: 16),
            prDetailsWidget,
          ],
        );
      },
    );
  }

  Widget _buildPrDetailRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: FluentTypography.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: Color(0xFFB3B3B3),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: const TextStyle(
              fontFamily: FluentTypography.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// Exact Windows 11 Sync and Recovery View (Figma 90:969).
  Widget _buildFigmaSyncRecoveryView(
      BuildContext context, WorkspaceState workspace) {
    final pendingCommits = workspace.stackGraph.commits
        .where((c) =>
            c.status != CommitStatus.merged && c.status != CommitStatus.pushed)
        .toList();

    if (pendingCommits.isEmpty) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: const Color(0xFF282828),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF383838)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFF6CCB5F).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(
                  Icons.cloud_done_outlined,
                  color: Color(0xFF6CCB5F),
                  size: 24,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Everything in sync',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'All commits in your stack are synchronized with remote origin. No sync conflicts or recovery actions needed.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFB3B3B3),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              FluentButton(
                onPressed: () =>
                    ref.read(workspaceProvider.notifier).refreshWorkspace(),
                style: FluentButtonStyle.standard,
                height: 32,
                child: const Text('Check Remote Origin'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 750;

              final commitsListWidget = ListView(
                shrinkWrap: isNarrow,
                physics: isNarrow ? const NeverScrollableScrollPhysics() : null,
                children: [
                  for (final c in pendingCommits)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2F2F2F),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.id.length > 7 ? c.id.substring(0, 7) : c.id,
                                  style: const TextStyle(
                                    fontFamily: FluentTypography.monoFamily,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF60CDFF),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  c.summary,
                                  style: const TextStyle(
                                    fontFamily: FluentTypography.fontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _getCommitStatusLabel(c.status),
                            style: const TextStyle(
                              fontFamily: FluentTypography.fontFamily,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFFFCE100),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );

              final syncLogWidget = Container(
                width: isNarrow ? double.infinity : 340,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF2B2B2B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF3A3A3A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Sync status',
                      style: TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Active branch: ${workspace.currentBranch}',
                      style: const TextStyle(
                        fontFamily: FluentTypography.monoFamily,
                        fontSize: 11,
                        color: Color(0xFFB3B3B3),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Pending commits: ${pendingCommits.length}',
                      style: const TextStyle(
                        fontFamily: FluentTypography.monoFamily,
                        fontSize: 11,
                        color: Color(0xFF60CDFF),
                      ),
                    ),
                  ],
                ),
              );

              if (isNarrow) {
                return ListView(
                  children: [
                    commitsListWidget,
                    const SizedBox(height: 8),
                    syncLogWidget,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: commitsListWidget),
                  const SizedBox(width: 12),
                  syncLogWidget,
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// Exact Windows 11 Working Changes View (Figma 90:707).
  Widget _buildFigmaWorkingChangesView(
    BuildContext context,
    WorkspaceState workspace,
    List<FileDiff> diffs,
    List<DiffHunk> stagedHunks,
  ) {
    if (diffs.isEmpty) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: const Color(0xFF282828),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF383838)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFF60CDFF).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(
                  Icons.check_circle_outline,
                  color: Color(0xFF60CDFF),
                  size: 24,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Working tree clean',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'No uncommitted file diffs or working changes detected in this repository. Edit files in your IDE or worktree to trigger real-time AST commit slicing.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFB3B3B3),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              FluentButton(
                onPressed: () =>
                    ref.read(workspaceProvider.notifier).refreshWorkspace(),
                style: FluentButtonStyle.standard,
                height: 32,
                child: const Text('Refresh Working Tree'),
              ),
            ],
          ),
        ),
      );
    }

    final selectedFile =
        diffs[_selectedWorkingCommitIndex.clamp(0, diffs.length - 1)];
    final diffState = ref.watch(diffViewerProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 800;
        final filesWidth = isNarrow ? 200.0 : 280.0;

        return Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Changed Files List
                  Container(
                    width: filesWidth,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B2B2B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF3A3A3A)),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Changed Files (${diffs.length})',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                  color: Color(0xFFB3B3B3)),
                            ),
                            TextButton(
                              onPressed: () {
                                final allHunks =
                                    diffs.expand((f) => f.hunks).toList();
                                final isAllStaged =
                                    diffState.selectedHunkIds.length >=
                                        allHunks.length;
                                if (isAllStaged) {
                                  ref
                                      .read(diffViewerProvider.notifier)
                                      .clearSelection();
                                } else {
                                  ref
                                      .read(diffViewerProvider.notifier)
                                      .selectAllHunks(allHunks);
                                }
                              },
                              child: Text(
                                diffState.selectedHunkIds.isNotEmpty
                                    ? 'Unstage All'
                                    : 'Stage All',
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFF60CDFF)),
                              ),
                            ),
                          ],
                        ),
                        const Divider(color: Color(0xFF3A3A3A), height: 8),
                        Expanded(
                          child: ListView.builder(
                            itemCount: diffs.length,
                            itemBuilder: (context, idx) {
                              final fd = diffs[idx];
                              final isFileStaged = fd.hunks.isNotEmpty &&
                                  fd.hunks.every((h) =>
                                      diffState.selectedHunkIds.contains(h.id));
                              return _buildWorkingFileItem(
                                fd.filePath,
                                '${fd.hunks.length} hunks · +${fd.additions} -${fd.deletions}',
                                isChecked: isFileStaged,
                                isSelected: _selectedWorkingCommitIndex == idx,
                                onSelect: () => setState(
                                    () => _selectedWorkingCommitIndex = idx),
                                onToggle: () {
                                  if (isFileStaged) {
                                    for (final h in fd.hunks) {
                                      if (diffState.selectedHunkIds
                                          .contains(h.id)) {
                                        ref
                                            .read(diffViewerProvider.notifier)
                                            .toggleHunkSelection(h);
                                      }
                                    }
                                  } else {
                                    for (final h in fd.hunks) {
                                      if (!diffState.selectedHunkIds
                                          .contains(h.id)) {
                                        ref
                                            .read(diffViewerProvider.notifier)
                                            .toggleHunkSelection(h);
                                      }
                                    }
                                  }
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 12),

                  // Diff Hunks Inspector
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2B2B2B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF3A3A3A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  selectedFile.filePath,
                                  style: const TextStyle(
                                    fontFamily: FluentTypography.fontFamily,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${selectedFile.hunks.where((h) => diffState.selectedHunkIds.contains(h.id)).length} of ${selectedFile.hunks.length} hunks staged',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF60CDFF),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Expanded(
                            child: ListView.builder(
                              itemCount: selectedFile.hunks.length,
                              itemBuilder: (context, hIdx) {
                                final h = selectedFile.hunks[hIdx];
                                final isHunkStaged =
                                    diffState.selectedHunkIds.contains(h.id);
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF242424),
                                    borderRadius: BorderRadius.circular(6),
                                    border: isHunkStaged
                                        ? Border.all(
                                            color: const Color(0xFF60CDFF)
                                                .withOpacity(0.5))
                                        : null,
                                  ),
                                  padding: const EdgeInsets.all(8),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Checkbox(
                                            value: isHunkStaged,
                                            activeColor:
                                                const Color(0xFF60CDFF),
                                            onChanged: (_) => ref
                                                .read(
                                                    diffViewerProvider.notifier)
                                                .toggleHunkSelection(h),
                                          ),
                                          Expanded(
                                            child: Text(
                                              '@@ Hunk #${hIdx + 1} (${h.header.isNotEmpty ? h.header : h.filePath})',
                                              style: const TextStyle(
                                                fontFamily:
                                                    FluentTypography.monoFamily,
                                                fontSize: 11,
                                                color: Color(0xFF60CDFF),
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          TextButton(
                                            onPressed: () => ref
                                                .read(
                                                    diffViewerProvider.notifier)
                                                .toggleHunkSelection(h),
                                            child: Text(
                                              isHunkStaged
                                                  ? 'Unstage'
                                                  : 'Stage Hunk',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: isHunkStaged
                                                    ? const Color(0xFF6CCB5F)
                                                    : const Color(0xFF60CDFF),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      for (final line in h.lines)
                                        _buildDiffLineText(
                                          line.content,
                                          isAddition: line.type ==
                                              DiffLineType.addition,
                                          isDeletion: line.type ==
                                              DiffLineType.deletion,
                                          isNormal:
                                              line.type == DiffLineType.context,
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _buildFluentQuickCommitStrip(
                stagedHunks: stagedHunks, isDark: isDark),
          ],
        );
      },
    );
  }

  Widget _buildWorkingFileItem(
    String filename,
    String hunks, {
    required bool isChecked,
    bool isSelected = false,
    VoidCallback? onSelect,
    VoidCallback? onToggle,
  }) {
    return Container(
      color: isSelected ? const Color(0xFF383838) : Colors.transparent,
      child: InkWell(
        onTap: onSelect ?? onToggle,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              GestureDetector(
                onTap: onToggle,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: isChecked
                        ? const Color(0xFF60CDFF)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: isChecked
                          ? const Color(0xFF60CDFF)
                          : const Color(0xFF9A9A9A),
                    ),
                  ),
                  child: isChecked
                      ? const Icon(Icons.check, size: 12, color: Colors.black)
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      filename,
                      style: TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w400,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      hunks,
                      style: const TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                        color: Color(0xFFB3B3B3),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiffLineText(
    String text, {
    bool isAddition = false,
    bool isDeletion = false,
    bool isNormal = false,
  }) {
    Color bg = Colors.transparent;
    if (isAddition) bg = const Color(0xFF1E3A29);
    if (isDeletion) bg = const Color(0xFF3D2226);

    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: FluentTypography.monoFamily,
          fontSize: 11.5,
          color: Colors.white,
        ),
      ),
    );
  }

  /// Exact Windows 11 Diff Viewer View (Figma 90:896).
  Widget _buildDiffViewerOnlyView({
    required BuildContext context,
    required List<FileDiff> diffs,
    required List<DiffHunk> stagedHunks,
    required bool isDark,
  }) {
    if (diffs.isEmpty) {
      return Container(
        color: const Color(0xFF202020),
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF282828),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF383838)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0xFF60CDFF).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.difference_outlined,
                    color: Color(0xFF60CDFF),
                    size: 24,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'No file diffs',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'No uncommitted changes available to display. Edit files in your active workspace to inspect side-by-side AST hunks here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFFB3B3B3),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FluentButton(
                      onPressed: () => ref
                          .read(workspaceProvider.notifier)
                          .refreshWorkspace(),
                      style: FluentButtonStyle.standard,
                      height: 32,
                      child: const Text('Check for Changes'),
                    ),
                    FluentButton(
                      onPressed: _handleOpenRepository,
                      style: FluentButtonStyle.accent,
                      height: 32,
                      child: const Text('Open Project Folder...'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final activeFile =
        diffs[_selectedWorkingCommitIndex.clamp(0, diffs.length - 1)];
    final diffState = ref.watch(diffViewerProvider);

    return Container(
      color: const Color(0xFF202020),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Diff Viewer',
                    style: TextStyle(
                      fontFamily: FluentTypography.fontFamily,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${activeFile.filePath} · +${activeFile.additions} -${activeFile.deletions} (${diffs.length} changed files)',
                    style: const TextStyle(
                      fontFamily: FluentTypography.fontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      color: Color(0xFFB3B3B3),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      final allHunks = diffs.expand((f) => f.hunks).toList();
                      final isAllStaged =
                          diffState.selectedHunkIds.length >= allHunks.length;
                      if (isAllStaged) {
                        ref.read(diffViewerProvider.notifier).clearSelection();
                      } else {
                        ref
                            .read(diffViewerProvider.notifier)
                            .selectAllHunks(allHunks);
                      }
                    },
                    icon: Icon(
                      diffState.selectedHunkIds.isNotEmpty
                          ? Icons.clear_all_rounded
                          : Icons.select_all_rounded,
                      size: 14,
                      color: const Color(0xFF60CDFF),
                    ),
                    label: Text(
                      diffState.selectedHunkIds.isNotEmpty
                          ? 'Unstage All'
                          : 'Stage All Hunks',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF60CDFF)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // File Selector Tabs
          if (diffs.length > 1) ...[
            SizedBox(
              height: 32,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: diffs.length,
                itemBuilder: (context, fIdx) {
                  final isSelected = _selectedWorkingCommitIndex == fIdx;
                  final f = diffs[fIdx];
                  final parts = f.filePath.replaceAll(r'\', '/').split('/');
                  final shortName = parts.isNotEmpty ? parts.last : f.filePath;
                  final stagedCount = f.hunks
                      .where((h) => diffState.selectedHunkIds.contains(h.id))
                      .length;
                  return GestureDetector(
                    onTap: () =>
                        setState(() => _selectedWorkingCommitIndex = fIdx),
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFF383838)
                            : const Color(0xFF262626),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF60CDFF)
                              : const Color(0xFF3A3A3A),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            shortName,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: Colors.white,
                            ),
                          ),
                          if (stagedCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF60CDFF).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$stagedCount',
                                style: const TextStyle(
                                    fontSize: 10, color: Color(0xFF60CDFF)),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
          ],

          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF2B2B2B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF3A3A3A)),
              ),
              child: ListView.builder(
                itemCount: activeFile.hunks.length,
                itemBuilder: (context, hIdx) {
                  final hunk = activeFile.hunks[hIdx];
                  final isHunkStaged =
                      diffState.selectedHunkIds.contains(hunk.id);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF242424),
                      borderRadius: BorderRadius.circular(6),
                      border: isHunkStaged
                          ? Border.all(
                              color: const Color(0xFF60CDFF).withOpacity(0.5))
                          : null,
                    ),
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Checkbox(
                              value: isHunkStaged,
                              activeColor: const Color(0xFF60CDFF),
                              onChanged: (_) => ref
                                  .read(diffViewerProvider.notifier)
                                  .toggleHunkSelection(hunk),
                            ),
                            Expanded(
                              child: Text(
                                '@@ Hunk #${hIdx + 1} (${hunk.header.isNotEmpty ? hunk.header : hunk.filePath})',
                                style: const TextStyle(
                                  fontFamily: FluentTypography.monoFamily,
                                  fontSize: 11,
                                  color: Color(0xFF60CDFF),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            TextButton(
                              onPressed: () => ref
                                  .read(diffViewerProvider.notifier)
                                  .toggleHunkSelection(hunk),
                              child: Text(
                                isHunkStaged ? 'Unstage' : 'Stage Hunk',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isHunkStaged
                                      ? const Color(0xFF6CCB5F)
                                      : const Color(0xFF60CDFF),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        for (final line in hunk.lines)
                          _buildDiffLineText(
                            line.content,
                            isAddition: line.type == DiffLineType.addition,
                            isDeletion: line.type == DiffLineType.deletion,
                            isNormal: line.type == DiffLineType.context,
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),

          const SizedBox(height: 12),
          _buildFluentQuickCommitStrip(
              stagedHunks: stagedHunks, isDark: isDark),
        ],
      ),
    );
  }

  /// Windows 11 Rebase Playground View wired to rebaseCanvasProvider.
  Widget _buildRebasePlaygroundView({
    required BuildContext context,
    required WorkspaceState workspace,
    required RebaseCanvasState rebaseState,
    required bool isDark,
  }) {
    final stackCommits = workspace.stackGraph.commits;

    if (stackCommits.isEmpty) {
      return Container(
        color: const Color(0xFF202020),
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF282828),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF383838)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0xFF60CDFF).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.tune,
                    color: Color(0xFF60CDFF),
                    size: 24,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'No commits in stack',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Stage and commit changes to reorder, squash, or linearize your stacked Pull Requests on this canvas.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFFB3B3B3),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final commitMap = {for (final c in stackCommits) c.id: c};
    final orderedCommits = rebaseState.orderedCommitIds.isNotEmpty
        ? [
            for (final id in rebaseState.orderedCommitIds)
              if (commitMap.containsKey(id)) commitMap[id]!,
            for (final c in stackCommits)
              if (!rebaseState.orderedCommitIds.contains(c.id)) c,
          ]
        : stackCommits;

    return Container(
      color: const Color(0xFF202020),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Rebase canvas',
            style: TextStyle(
              fontFamily: FluentTypography.fontFamily,
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${orderedCommits.length} commits in stack · Drag to reorder · choose an action per commit',
            style: const TextStyle(
              fontFamily: FluentTypography.fontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: Color(0xFFB3B3B3),
            ),
          ),
          if (!rebaseState.isValid && rebaseState.errorMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF442726),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFFF8A80)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFFF8A80), size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      rebaseState.errorMessage!,
                      style: const TextStyle(
                        fontFamily: FluentTypography.fontFamily,
                        fontSize: 12,
                        color: Color(0xFFFFB4AB),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF2B2B2B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF3A3A3A)),
              ),
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: orderedCommits.length,
                proxyDecorator: (child, index, animation) {
                  return Material(
                    color: Colors.transparent,
                    elevation: 6,
                    borderRadius: BorderRadius.circular(8),
                    child: child,
                  );
                },
                onReorder: (oldIndex, newIndex) {
                  final notifier = ref.read(rebaseCanvasProvider.notifier);
                  if (ref.read(rebaseCanvasProvider).orderedCommitIds.length !=
                      orderedCommits.length) {
                    notifier.reset();
                  }
                  notifier.reorderCommit(oldIndex, newIndex);
                },
                itemBuilder: (context, index) {
                  final c = orderedCommits[index];
                  return Padding(
                    key: ValueKey<String>(c.id),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildRebaseRow(
                      commitId: c.id,
                      index: index,
                      sha: c.id.length > 7 ? c.id.substring(0, 7) : c.id,
                      title: c.summary,
                      dep: c.branchName.isNotEmpty
                          ? 'Branch: ${c.branchName}'
                          : null,
                      isSelected: _selectedRebaseRow == c.id,
                      onTap: () => setState(() => _selectedRebaseRow = c.id),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (rebaseState.isDirty) ...[
                FluentButton(
                  onPressed: rebaseState.isRebasing
                      ? null
                      : () => ref.read(rebaseCanvasProvider.notifier).reset(),
                  style: FluentButtonStyle.standard,
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: const Text('Reset order'),
                ),
                const SizedBox(width: 10),
              ],
              FluentButton(
                onPressed: (!rebaseState.isValid || rebaseState.isRebasing)
                    ? null
                    : () async {
                        final todo = [
                          for (final commit in orderedCommits)
                            '${(_rebaseActions[commit.id] ?? 'pick').padRight(7)} ${commit.id} ${commit.conventionalTitle}',
                        ].join('\n');
                        await Clipboard.setData(ClipboardData(text: todo));
                        _showFluentInfoBar(
                          message:
                              'Todo plan copied. Run Git outside Otto, then refresh Git status.',
                        );
                      },
                style: FluentButtonStyle.accent,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: const Text('Copy todo plan'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRebaseRow({
    required String commitId,
    required int index,
    required String sha,
    required String title,
    String? dep,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final action = _rebaseActions[commitId] ?? 'pick';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFF2A2A2E) : const Color(0xFF242424),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSelected ? const Color(0xFF60CDFF) : const Color(0xFF333333),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Row(
                    children: [
                      // Custom Grip Handle
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int i = 0; i < 4; i++) ...[
                            Container(
                              width: 3,
                              height: 2,
                              margin: const EdgeInsets.symmetric(vertical: 1),
                              color: const Color(0xFF8A8A8A),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(width: 12),

                      // Commit SHA & Title
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$sha  $title',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: FluentTypography.monoFamily,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Colors.white,
                              ),
                            ),
                            if (dep != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                dep,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: FluentTypography.fontFamily,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w400,
                                  color: Color(0xFFFCE100),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),

          // ComboBox action
          Container(
            height: 32,
            width: 160,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF3A3A3A),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFF484848)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: action,
                dropdownColor: const Color(0xFF2B2B2B),
                style: const TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: Colors.white,
                ),
                items: ['pick', 'squash', 'reword', 'drop']
                    .map(
                        (act) => DropdownMenuItem(value: act, child: Text(act)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _rebaseActions[commitId] = val);
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Exact Windows 11 AI Agents View (Figma 90:1036 and 90:1141).
  Widget _buildAgentSwimlanesView({
    required BuildContext context,
    required WorkspaceState workspace,
    required bool isDark,
  }) {
    return Container(
      color: const Color(0xFF202020),
      padding: const EdgeInsets.all(24),
      child: _selectedAgentId == null
          ? _buildFigmaAgentPicker(context, workspace)
          : _buildFigmaConnectedAgentDetail(context, _selectedAgentId!),
    );
  }

  Future<void> _refreshEditorStatus() async {
    if (_refreshingEditor) return;
    final path = ref.read(workspaceProvider).repositoryPath;
    final editor = _sessionEditorId;
    setState(() {
      _refreshingEditor = true;
      _editorRefreshMessage = null;
    });
    var updated = false;
    try {
      updated =
          await ref.read(workspaceProvider.notifier).refreshEditorStatus();
    } catch (_) {
      updated = false;
    } finally {
      if (mounted) setState(() => _refreshingEditor = false);
    }
    if (!mounted ||
        !_showAgentSessionRecovery ||
        editor != _sessionEditorId ||
        ref.read(workspaceProvider).repositoryPath != path) return;
    setState(() => _editorRefreshMessage = updated
        ? 'Editor status refreshed.'
        : 'Could not refresh status. Check the local daemon and try again.');
  }

  void _startAgentStatusPolling() {
    _agentStatusPollTimer?.cancel();
    unawaited(_refreshEditorStatus());
    _agentStatusPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_showAgentSessionRecovery) {
        _stopAgentStatusPolling();
        return;
      }
      unawaited(_refreshEditorStatus());
    });
  }

  void _stopAgentStatusPolling() {
    _agentStatusPollTimer?.cancel();
    _agentStatusPollTimer = null;
  }

  Widget _buildFigmaAgentPicker(
      BuildContext context, WorkspaceState workspace) {
    final agents = mergeIdeAgentProfiles(workspace.activeAgents);
    final editors = agents
        .map((profile) =>
            _editorLinkFromProfile(profile, workspace.repositoryPath))
        .toList(growable: false);
    final connected =
        editors.where((e) => e.status == EditorLinkStatus.connected);

    Future<void> connect(EditorLink editor) async {
      final profile =
          agents.where((agent) => agent.id == editor.id).firstOrNull;
      if (profile == null) return;
      if (workspace.repositoryPath.trim().isEmpty) {
        _showFluentInfoBar(
            message: 'Open a repository before connecting an editor.',
            isError: true);
        setState(() {
          _resetChat();
          _isSessionLauncher = true;
          _selectedTabIndex = 0;
        });
        return;
      }
      await WindowsAgentConnector.connect(
        ref: ref,
        context: context,
        agent: profile,
        repoPath: workspace.repositoryPath,
        showInfoBar: _showFluentInfoBar,
      );
    }

    if (_showAgentSessionRecovery) {
      final profile = agents
          .where((agent) =>
              agent.isActive &&
              (_sessionEditorId == null || agent.id == _sessionEditorId))
          .firstOrNull;
      if (profile != null) {
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _showAgentSessionRecovery = false;
                    _stopAgentStatusPolling();
                  }),
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('Editors'),
                ),
              ),
              Expanded(
                child: WindowsAgentSessionRecovery(
                  agentName: profile.name,
                  agentIsActive: profile.isActive,
                  agentStatus: profile.status,
                  repositoryName: workspace.repositoryName,
                  repositoryPath: workspace.repositoryPath.isEmpty
                      ? null
                      : workspace.repositoryPath,
                  branch: workspace.verifiedBranch.isEmpty
                      ? workspace.currentBranch
                      : workspace.verifiedBranch,
                  currentPrompt: profile.currentPrompt,
                  activeFiles: profile.activeFiles,
                  lastActiveAt: profile.lastActiveAt,
                  recoveryAvailability:
                      AgentSessionRecoveryAvailability.unavailable,
                  recoveryDetail:
                      'The connected daemon reports live agent status, but saved conversations and resumable checkpoints are not available.',
                  onRefreshStatus: _refreshEditorStatus,
                  refreshMessage: _editorRefreshMessage,
                  isRefreshing: _refreshingEditor || workspace.isLoading,
                ),
              ),
            ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() {
              _showAgentSessionRecovery = false;
              _stopAgentStatusPolling();
            }),
            icon: const Icon(Icons.arrow_back, size: 16),
            label: const Text('Editors'),
          ),
        ),
        const Expanded(
          child: Center(child: Text('No live agent session is available.')),
        ),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        if (connected.isNotEmpty)
          TextButton.icon(
            onPressed: () {
              setState(() {
                _sessionEditorId = null;
                _editorRefreshMessage = null;
                _showAgentSessionRecovery = true;
              });
              _startAgentStatusPolling();
            },
            icon: const Icon(Icons.history_toggle_off, size: 16),
            label: const Text('Agent session'),
          ),
      ]),
      Expanded(
        child: EditorConnectionScreen(
          editors: editors,
          onOpenSession: (editor) {
            setState(() {
              _sessionEditorId = editor.id;
              _editorRefreshMessage = null;
              _showAgentSessionRecovery = true;
            });
            _startAgentStatusPolling();
          },
          isLoading: workspace.isLoading,
          onConnect: connect,
          onDisconnect: (editor) async {
            final profile = agents.where((a) => a.id == editor.id).firstOrNull;
            if (profile == null || !profile.isActive) return;
            await DestructiveConfirmationDialog.show(
              context,
              title: 'Disconnect ${profile.name}?',
              description:
                  'Otto will remove this editor connection from the current workspace. You can connect it again later.',
              targetDetails:
                  '${profile.name}\n${workspace.repositoryPath.isEmpty ? 'No repository selected' : workspace.repositoryPath}',
              actionLabel: 'Disconnect',
              onCancel: () {},
              onConfirm: () {
                unawaited(WindowsAgentConnector.disconnect(
                  ref: ref,
                  agent: profile,
                  showInfoBar: _showFluentInfoBar,
                ));
              },
            );
          },
          onRetry: connect,
          onOpenProject: (project) =>
              unawaited(_openRepositoryPath(project.path)),
          onOpenLocalProjects: (_) => unawaited(_handleOpenRepository()),
        ),
      ),
    ]);
  }

  EditorLink _editorLinkFromProfile(
      IdeAgentProfile profile, String currentWorkspacePath) {
    final boundWorkspace = profile.pendingWorkspace?.trim() ?? '';
    final activityBelongsToWorkspace = boundWorkspace.isEmpty ||
        _sameRepositoryPath(boundWorkspace, currentWorkspacePath);
    final status = profile.isActive
        ? EditorLinkStatus.connected
        : profile.isAwaitingConfirmation
            ? EditorLinkStatus.awaitingApproval
            : switch (profile.status.toLowerCase()) {
                'connecting' => EditorLinkStatus.connecting,
                'error' || 'failed' => EditorLinkStatus.error,
                'unsupported' => EditorLinkStatus.unsupported,
                'idle' || 'disconnected' || '' => EditorLinkStatus.disconnected,
                _ => EditorLinkStatus.unknown,
              };
    final detail = switch (status) {
      EditorLinkStatus.connected => activityBelongsToWorkspace
          ? 'Connected to this workspace'
          : 'Connected to ${boundWorkspace.split(RegExp(r'[\\/]')).last}',
      EditorLinkStatus.awaitingApproval => 'Confirm connection in the browser',
      EditorLinkStatus.approvalNotConfirmed =>
        'Editor permission was not confirmed',
      EditorLinkStatus.connecting => 'Otto is connecting to this editor',
      EditorLinkStatus.error => profile.status,
      EditorLinkStatus.unsupported => 'This editor is not supported',
      EditorLinkStatus.unknown => 'Connection status is not available',
      EditorLinkStatus.disconnected => null,
    };
    return EditorLink(
      id: profile.id,
      name: profile.name,
      status: status,
      detail: detail,
      activeFile:
          activityBelongsToWorkspace ? profile.activeFiles.firstOrNull : null,
    );
  }

  Widget _buildAgentCard({
    required String name,
    required String desc,
    required String badgeText,
    required Color badgeColor,
    required String letter,
    required Color logoBg,
  }) {
    return GestureDetector(
      onTap: () {
        setState(() => _selectedAgentId = name);
        showDialog<void>(
          context: context,
          builder: (_) => const SettingsDialog(),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF3A3A3A)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: logoBg,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        letter,
                        style: const TextStyle(
                          fontFamily: FluentTypography.fontFamily,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontFamily: FluentTypography.fontFamily,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  desc,
                  style: const TextStyle(
                    fontFamily: FluentTypography.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFFB3B3B3),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF3A3A3A),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: badgeColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Connected Agent Detail View.
  Widget _buildFigmaConnectedAgentDetail(
      BuildContext context, String agentName) {
    final policy = ref.watch(workspaceProvider).guardrailPolicy;
    final authSession = ref.watch(authStateProvider).session;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 720;

        final accountCard = Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3A3A3A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Account',
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              _buildDetailRow(
                  'Account', authSession?.email ?? 'Local Workspace'),
              const SizedBox(height: 8),
              _buildDetailRow(
                  'Plan', authSession != null ? 'Pro' : 'Community'),
              const SizedBox(height: 8),
              _buildDetailRow(
                'Last synced',
                _lastSyncedAt != null
                    ? _formatRelativeTime(_lastSyncedAt!)
                    : 'Not synced yet',
              ),
              const SizedBox(height: 8),
              _buildDetailRow(
                  'Credentials',
                  authSession != null
                      ? 'Authenticated (Google)'
                      : 'Disconnected'),
            ],
          ),
        );

        final policyCard = Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3A3A3A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Guardrails',
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              _buildDetailRow(
                  'Max LOC / commit', '${policy.maxLocPerCommit} LOC'),
              const SizedBox(height: 8),
              _buildDetailRow(
                  'Max files / commit', '${policy.maxFilesPerCommit} files'),
              const SizedBox(height: 8),
              _buildDetailRow(
                'Conventional commits',
                policy.enforceConventionalCommits ? 'Enforced' : 'Optional',
              ),
            ],
          ),
        );

        final autopilotCard = Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF3A3A3A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Auto-Pilot',
                    style: TextStyle(
                      fontFamily: FluentTypography.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  FluentToggleSwitch(
                    value: _isAutoPilot,
                    onChanged: (val) => setState(() => _isAutoPilot = val),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Let Otto run $agentName tasks without asking each time.',
                style: const TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFB3B3B3),
                ),
              ),
            ],
          ),
        );

        final dangerCard = Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF2B2B2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF5A2A2E)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Disconnect $agentName',
                style: const TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFFF8A80),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                "Removes Otto's access and deletes stored credentials.",
                style: TextStyle(
                  fontFamily: FluentTypography.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFB3B3B3),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FluentButton(
                  onPressed: () {
                    setState(() => _selectedAgentId = null);
                    _showFluentInfoBar(message: '$agentName disconnected.');
                  },
                  style: FluentButtonStyle.standard,
                  child: const Text('Disconnect'),
                ),
              ),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        agentName,
                        style: const TextStyle(
                          fontFamily: FluentTypography.fontFamily,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Connected · Detected on this computer',
                        style: TextStyle(
                          fontFamily: FluentTypography.fontFamily,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                          color: Color(0xFFB3B3B3),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FluentButton(
                      onPressed: () => setState(() => _selectedAgentId = null),
                      style: FluentButtonStyle.subtle,
                      child: const Text('Back to Agents'),
                    ),
                    const SizedBox(width: 8),
                    FluentButton(
                      onPressed: () {
                        _showFluentInfoBar(
                            message:
                                'Reauthorization initiated for $agentName');
                      },
                      style: FluentButtonStyle.standard,
                      child: const Text('Reauthorize'),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 16),

            Expanded(
              child: ListView(
                children: isCompact
                    ? [
                        accountCard,
                        const SizedBox(height: 12),
                        policyCard,
                        const SizedBox(height: 12),
                        autopilotCard,
                        const SizedBox(height: 12),
                        dangerCard,
                      ]
                    : [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: accountCard),
                            const SizedBox(width: 12),
                            Expanded(child: policyCard),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: autopilotCard),
                            const SizedBox(width: 12),
                            Expanded(child: dangerCard),
                          ],
                        ),
                      ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: FluentTypography.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: Color(0xFFB3B3B3),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: FluentTypography.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }

  /// Windows 11 Fluent Quick Commit Strip at the bottom of the Diff Viewer.
  Widget _buildFluentQuickCommitStrip({
    required List<DiffHunk> stagedHunks,
    required bool isDark,
  }) {
    final hasStaged = stagedHunks.isNotEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark
            ? FluentMicaColors.layerBackgroundDark
            : FluentMicaColors.layerBackgroundLight,
        border: Border(
          top: BorderSide(
            color: isDark
                ? FluentMicaColors.dividerStrokeDark
                : FluentMicaColors.dividerStrokeLight,
            width: 1,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 750;

          return Row(
            children: [
              // Staged Hunks Counter Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: hasStaged
                      ? (isDark
                          ? FluentMicaColors.accentLight.withOpacity(0.18)
                          : FluentMicaColors.accentDefault.withOpacity(0.12))
                      : (isDark
                          ? const Color(0xFF2C2C2C)
                          : const Color(0xFFEFEFEF)),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: hasStaged
                        ? (isDark
                            ? FluentMicaColors.accentLight
                            : FluentMicaColors.accentDefault)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_box_outlined,
                      size: 13,
                      color: hasStaged
                          ? (isDark
                              ? FluentMicaColors.accentLight
                              : FluentMicaColors.accentDefault)
                          : (isDark
                              ? FluentMicaColors.textTertiaryDark
                              : FluentMicaColors.textTertiaryLight),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isNarrow
                          ? '${stagedHunks.length}'
                          : '${stagedHunks.length} hunks staged',
                      style: FluentTypography.captionStrong.copyWith(
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: hasStaged
                            ? (isDark
                                ? FluentMicaColors.accentLight
                                : FluentMicaColors.accentDefault)
                            : (isDark
                                ? FluentMicaColors.textTertiaryDark
                                : FluentMicaColors.textTertiaryLight),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // Conventional Commit Type Dropdown
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF262626)
                      : const Color(0xFFF9F9F9),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: isDark
                        ? FluentMicaColors.cardStrokeDark
                        : FluentMicaColors.cardStrokeLight,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedCommitType,
                    style: FluentTypography.bodyStrong.copyWith(
                      fontSize: 12,
                      color: isDark
                          ? FluentMicaColors.textPrimaryDark
                          : FluentMicaColors.textPrimaryLight,
                    ),
                    dropdownColor: isDark
                        ? FluentMicaColors.layerBackgroundDark
                        : FluentMicaColors.layerBackgroundLight,
                    items: [
                      'feat',
                      'fix',
                      'refactor',
                      'perf',
                      'docs',
                      'test',
                      'chore'
                    ]
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null)
                        setState(() => _selectedCommitType = val);
                    },
                  ),
                ),
              ),

              const SizedBox(width: 6),

              if (!isNarrow) ...[
                // Scope Input
                Container(
                  width: 90,
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF262626)
                        : const Color(0xFFF9F9F9),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: isDark
                          ? FluentMicaColors.cardStrokeDark
                          : FluentMicaColors.cardStrokeLight,
                    ),
                  ),
                  child: TextField(
                    controller: _scopeController,
                    style: FluentTypography.body.copyWith(fontSize: 12),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      border: InputBorder.none,
                      hintText: '(scope)',
                      hintStyle: FluentTypography.caption.copyWith(
                        color: isDark
                            ? FluentMicaColors.textTertiaryDark
                            : FluentMicaColors.textTertiaryLight,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],

              // Summary Input
              Expanded(
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF262626)
                        : const Color(0xFFF9F9F9),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: isDark
                          ? FluentMicaColors.cardStrokeDark
                          : FluentMicaColors.cardStrokeLight,
                    ),
                  ),
                  child: TextField(
                    controller: _summaryController,
                    onSubmitted: (_) => _submitQuickCommit(stagedHunks),
                    style: FluentTypography.body.copyWith(fontSize: 12.5),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      border: InputBorder.none,
                      hintText: isNarrow
                          ? 'Summary...'
                          : 'Commit summary (Ctrl+Enter to commit)',
                      hintStyle: FluentTypography.caption.copyWith(
                        color: isDark
                            ? FluentMicaColors.textTertiaryDark
                            : FluentMicaColors.textTertiaryLight,
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // AI Generate Message Button
              FluentButton(
                onPressed: (hasStaged && !_isGeneratingAiCommit)
                    ? () => _generateAiCommit(stagedHunks)
                    : null,
                style: FluentButtonStyle.subtle,
                tooltip: 'Generate Conventional Commit with AI',
                child: _isGeneratingAiCommit
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.edit_outlined, size: 14),
              ),

              const SizedBox(width: 6),

              if (!isNarrow) ...[
                // Split Commit Dialog Launcher
                FluentButton(
                  onPressed:
                      hasStaged ? () => _handleSplitCommit(stagedHunks) : null,
                  style: FluentButtonStyle.standard,
                  tooltip: 'Slice staged diffs into dedicated atomic PR commit',
                  child: const Text('Split Commit...'),
                ),
                const SizedBox(width: 6),
              ],

              // Commit Staged Button (Accent Style)
              FluentButton(
                onPressed: (hasStaged &&
                        !_isCommitting &&
                        _summaryController.text.trim().isNotEmpty)
                    ? () => _submitQuickCommit(stagedHunks)
                    : null,
                style: FluentButtonStyle.accent,
                tooltip: 'Commit staged hunks to stack',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isCommitting) ...[
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(isNarrow ? 'Commit' : 'Commit Staged'),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
