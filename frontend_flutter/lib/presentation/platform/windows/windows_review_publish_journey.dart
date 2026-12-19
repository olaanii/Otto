import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/api_endpoints.dart';
import '../../../core/platform/url_launcher_helper.dart';
import '../../../domain/models/atomic_commit_unit.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/workspace_provider.dart';
import '../../screens/settings_dialog.dart';

/// Reviews staged commits against the daemon's real push dry-run before
/// allowing an explicitly confirmed publish request.
class WindowsReviewPublishJourney extends ConsumerStatefulWidget {
  const WindowsReviewPublishJourney(
      {super.key, this.openExternalUrl, this.onBackToStack});
  final VoidCallback? onBackToStack;

  /// Optional launch adapter, used by widget tests without opening a browser.
  final Future<bool> Function(String url)? openExternalUrl;

  @override
  ConsumerState<WindowsReviewPublishJourney> createState() =>
      _WindowsReviewPublishJourneyState();
}

class _WindowsReviewPublishJourneyState
    extends ConsumerState<WindowsReviewPublishJourney> {
  static const _canvas = Color(0xff202020);
  static const _panel = Color(0xff282828);
  static const _raised = Color(0xff2f2f2f);
  static const _divider = Color(0xff383838);
  static const _text = Color(0xfff3f3f3);
  static const _muted = Color(0xffb3b3b3);
  static const _accent = Color(0xff60cdff);
  static const _yellow = Color(0xfffce100);

  bool _loading = true;
  bool _preflighting = false;
  bool _publishing = false;
  bool _forceLeaseArmed = false;
  Map<String, dynamic>? _daemonState;
  Map<String, dynamic>? _preview;
  List<AtomicCommitUnit> _staged = const [];
  List<AtomicCommitUnit> _pushed = const [];
  String? _error;
  String? _publishResult;
  List<AtomicCommitUnit> _publishedUnits = const [];
  Map<int, String> _pullRequestUrls = const {};
  Map<String, dynamic>? _pushProgress;
  String? _stateLoadError;
  int? _selectedPrNumber;
  bool _publishingLocal = false;

  Map<String, dynamic>? _publishedLocalRecord(String id) {
    final raw = _daemonState?['pushedStack'];
    if (raw is! List) return null;
    for (final item in raw.whereType<Map>()) {
      if (item['id'] == id) return Map<String, dynamic>.from(item);
    }
    return null;
  }

  Future<void> _reviewLocalPr(AtomicCommitUnit unit) async {
    if (_publishingLocal || _publishing || _preflighting) return;
    setState(() {
      _publishingLocal = true;
      _error = null;
      _publishResult = null;
    });
    try {
      final preview = await ref
          .read(apiClientProvider)
          .post<Map<String, dynamic>>(ApiEndpoints.reviewLocalPr,
              data: {'sha': unit.id, 'dryRun': true});
      final raw = preview.data?['plan'];
      if (raw is! Map)
        throw StateError('The daemon did not return a draft PR plan.');
      final plan = Map<String, dynamic>.from(raw);
      if (!mounted) return;
      final existing = (plan['existingNumber'] as num? ?? 0) > 0;
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => Dialog(
                backgroundColor: Colors.transparent,
                child: Container(
                  width: 520,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                      color: _panel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: _divider)),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            existing
                                ? 'Link existing draft PR?'
                                : 'Create draft pull request?',
                            style: const TextStyle(
                                color: _text,
                                fontSize: 20,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 16),
                        Flexible(
                            child: SingleChildScrollView(
                                child: SelectableText(
                                    '${unit.conventionalTitle}\n\nCommit: ${_string(plan['sha'])}\nBranch: ${_string(plan['branch'])}\nBase: ${_string(plan['base'])}\nBase commit: ${_string(plan['baseSha'])}\nRemote: ${_string(plan['remoteUrl'])}\n\n'
                                    '${existing ? 'GitHub already has draft PR #${plan['existingNumber']} for this branch. Otto will link it.' : 'Otto will create a draft pull request for the branch already pushed. No files or branches will be pushed.'}',
                                    style: const TextStyle(
                                        color: _muted, height: 1.5)))),
                        const SizedBox(height: 20),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, false),
                                  child: const Text('Cancel')),
                              FilledButton(
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, true),
                                  child: Text(existing
                                      ? 'Link draft PR'
                                      : 'Create draft PR')),
                            ]),
                      ]),
                ),
              ));
      if (confirmed != true || !mounted) return;
      await ref.read(apiClientProvider).post<Map<String, dynamic>>(
          ApiEndpoints.reviewLocalPr,
          data: {'sha': unit.id, 'expected': plan});
      await _loadState();
      if (mounted)
        setState(() {
          _publishResult = existing
              ? 'Existing draft pull request linked.'
              : 'Draft pull request created.';
        });
    } catch (error) {
      if (!mounted) return;
      await _loadState();
      if (mounted)
        setState(() {
          _error = _errorText(error);
        });
    } finally {
      if (mounted)
        setState(() {
          _publishingLocal = false;
        });
    }
  }

  Future<void> _reviewLocalCommit(AtomicCommitUnit unit) async {
    if (_publishingLocal || _publishing || _preflighting) return;
    setState(() {
      _publishingLocal = true;
      _error = null;
      _publishResult = null;
    });
    try {
      final response =
          await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.publishLocalCommit,
        data: {'sha': unit.id, 'dryRun': true},
      );
      final raw = response.data?['plan'];
      if (raw is! Map) {
        throw StateError(
            'The daemon did not return a local commit publish plan.');
      }
      final plan = Map<String, dynamic>.from(raw);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            width: 520,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _divider),
            ),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Publish this commit?',
                      style: TextStyle(
                          color: _text,
                          fontSize: 20,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 16),
                  Flexible(
                      child: SingleChildScrollView(
                          child: SelectableText(
                              '${unit.conventionalTitle}\n\n'
                              'Commit: ${_string(plan['sha'])}\n'
                              'Branch: ${_string(plan['branch'])}\n'
                              'Base: ${_string(plan['base'])}\n'
                              'Base commit: ${_string(plan['baseSha'])}\n'
                              'Workspace: ${_string(plan['workspace'])}\n'
                              'Remote: ${_string(plan['remoteUrl'])}\n\n'
                              '${plan['canCreateDraft'] == true ? 'Otto will push this commit and request a draft pull request.' : 'Otto will push this commit. Connect the matching GitHub repository to request a draft pull request.'}\n\n'
                              'Your checkout and working changes stay in place.',
                              style: const TextStyle(
                                  color: _muted, height: 1.5)))),
                  const SizedBox(height: 20),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('Publish commit')),
                  ]),
                ]),
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final result =
          await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.publishLocalCommit,
        data: {'sha': unit.id, 'expected': plan},
      );
      final warning = result.data?['warning']?.toString();
      await _loadState();
      if (!mounted) return;
      setState(() {
        _publishResult = warning ??
            (plan['canCreateDraft'] == true
                ? 'Commit pushed and draft pull request created.'
                : 'Commit pushed. No pull request was requested.');
      });
    } catch (error) {
      if (!mounted) return;
      await _loadState();
      if (mounted) {
        setState(() {
          _error = _errorText(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _publishingLocal = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_loadState);
  }

  List<AtomicCommitUnit> _parseUnits(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((item) =>
            AtomicCommitUnit.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }

  Map<int, String> _parsePullRequestUrls(Object? raw) {
    if (raw is! List) return const {};
    final urls = <int, String>{};
    for (final item in raw.whereType<Map<dynamic, dynamic>>()) {
      final number = item['prNumber'];
      final url = item['prUrl']?.toString().trim();
      if (number is num && number > 0 && url != null && url.isNotEmpty) {
        urls[number.toInt()] = url;
      }
    }
    return urls;
  }

  Map<String, dynamic> _rootState(Map<String, dynamic>? raw) {
    final nested = raw?['state'];
    return nested is Map
        ? Map<String, dynamic>.from(nested)
        : raw ?? const <String, dynamic>{};
  }

  Future<Map<String, dynamic>> _readDaemonState() async {
    final response = await ref
        .read(apiClientProvider)
        .get<Map<String, dynamic>>(ApiEndpoints.state);
    if (response.data == null) {
      throw StateError('The daemon returned no repository state.');
    }
    return _rootState(response.data);
  }

  Future<void> _loadState() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _stateLoadError = null;
      });
    }
    try {
      final data = await _readDaemonState();
      if (!mounted) return;
      final pushed = _parseUnits(data['pushedStack']);
      final pullRequestUrls = _parsePullRequestUrls(data['pushedStack']);
      final staged = _parseUnits(data['stagedAtomicStack']);
      setState(() {
        _daemonState = data;
        _staged = staged;
        _pushed = pushed;
        _pullRequestUrls = pullRequestUrls;
        _preview = null;
        _forceLeaseArmed = false;
        _selectedPrNumber = _retainedPrSelection(pushed);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(error);
        _stateLoadError = _errorText(error);
        _loading = false;
      });
    }
  }

  Future<Map<String, dynamic>> _requestPreview(List<String> ids) async {
    final response =
        await ref.read(apiClientProvider).post<Map<String, dynamic>>(
      ApiEndpoints.pushStack,
      data: {
        'commit_ids': ids,
        'open_draft_prs': true,
        'draft': true,
        'create_prs': true,
        'dry_run': true,
      },
    );
    final data = response.data;
    if (data == null || data['dryRun'] != true) {
      throw StateError('The daemon did not return a push dry-run plan.');
    }
    final remoteUrl = data['remoteUrl']?.toString().trim() ?? '';
    if (remoteUrl.isEmpty) {
      throw StateError(
        'Otto could not identify a configured Git remote. Check repository settings, then retry the preview.',
      );
    }
    return data;
  }

  String? get _errorActionLabel {
    if (_stateLoadError != null) return 'Retry loading state';
    final message = _error?.toLowerCase() ?? '';
    if (message.contains('could not reach the daemon or remote')) {
      return _preview == null ? 'Retry preview' : 'Refresh publish state';
    }
    if (message.contains('github authorization') ||
        message.contains('github is not connected')) {
      return 'Open GitHub settings';
    }
    if (message.contains('remote') ||
        message.contains('branch could not be found')) {
      return 'Check remote settings';
    }
    return _error == null ? null : 'Retry preview';
  }

  Future<void> _openGitHubSettings() => showDialog<void>(
        context: context,
        builder: (_) => const SettingsDialog(),
      );

  Future<void> _recoverPublishError() async {
    switch (_errorActionLabel) {
      case 'Open GitHub settings':
      case 'Check remote settings':
        await _openGitHubSettings();
        break;
      case 'Retry preview':
        await _preparePreview();
        break;
      case 'Retry loading state':
      case 'Refresh publish state':
        await _loadState();
        break;
    }
  }

  Future<void> _preparePreview() async {
    if (_preflighting || _publishing || _staged.isEmpty) return;
    setState(() {
      _preflighting = true;
      _error = null;
      _preview = null;
      _forceLeaseArmed = false;
      _publishResult = null;
      _publishedUnits = const [];
    });
    try {
      final plan =
          await _requestPreview(_staged.map((unit) => unit.id).toList());
      if (!mounted) return;
      setState(() {
        _preview = plan;
        _preflighting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(error);
        _preflighting = false;
      });
    }
  }

  Future<void> _confirmPublish() async {
    final preview = _preview;
    if (preview == null ||
        _publishing ||
        _staged.isEmpty ||
        _planRows(preview).any((row) => row['blockedReason'] != null)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _PublishConfirmationDialog(
        count: _staged.length,
        remoteUrl: _string(preview['remoteUrl'],
            fallback: _string(preview['remote'], fallback: 'Remote')),
        plan: _planRows(preview),
        forceWithLease: _forceLeaseArmed,
        githubConnected: _githubConnected,
        textColor: _text,
        mutedColor: _muted,
        accentColor: _accent,
      ),
    );
    if (confirmed != true || !mounted) return;
    await _publishReviewedPlan(preview, forceWithLease: _forceLeaseArmed);
  }

  Future<void> _reviewForceLease() async {
    final preview = _preview;
    if (preview == null || _publishing || _preflighting) return;
    final diverged = _planRows(preview)
        .where((row) => row['remoteStatus'] == 'remote_diverged')
        .toList();
    if (diverged.isEmpty) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _ForceLeaseReviewDialog(
        branches: diverged,
        remote: _string(preview['remote'], fallback: 'origin'),
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() {
      _forceLeaseArmed = true;
      _error = null;
    });
  }

  Future<void> _publishReviewedPlan(Map<String, dynamic> reviewed,
      {required bool forceWithLease}) async {
    final reviewedIds = _staged.map((unit) => unit.id).toList();
    setState(() {
      _publishing = true;
      _pushProgress = {
        'completed': 0,
        'total': reviewedIds.length,
        'current': 1,
        'branch': '',
        'phase': 'checking',
      };
      _error = null;
      _publishResult = null;
      _publishedUnits = const [];
    });

    try {
      // Recheck both the staged IDs and destination after the user confirms.
      // This prevents publishing against a stale plan after the review dialog.
      final latestState = await _readDaemonState();
      final currentStaged = _parseUnits(latestState['stagedAtomicStack']);
      final currentIds = currentStaged.map((unit) => unit.id).toList();
      if (!_sameIds(reviewedIds, currentIds)) {
        if (mounted) {
          setState(() {
            _daemonState = latestState;
            _staged = currentStaged;
            _pushed = _parseUnits(latestState['pushedStack']);
            _pullRequestUrls =
                _parsePullRequestUrls(latestState['pushedStack']);
            _selectedPrNumber = _retainedPrSelection(_pushed);
            _preview = null;
            _forceLeaseArmed = false;
            _error =
                'The staged stack changed after review. Review a fresh push plan before publishing.';
            _publishing = false;
            _pushProgress = null;
          });
        }
        return;
      }

      final latestPlan = await _requestPreview(reviewedIds);
      if (!_samePlan(reviewed, latestPlan)) {
        if (mounted) {
          setState(() {
            _daemonState = latestState;
            _preview = latestPlan;
            _forceLeaseArmed = false;
            _error =
                'The destination changed after review. Check the updated target before publishing.';
            _publishing = false;
            _pushProgress = null;
          });
        }
        return;
      }

      final response =
          await ref.read(apiClientProvider).post<Map<String, dynamic>>(
        ApiEndpoints.pushStack,
        data: {
          'commit_ids': reviewedIds,
          'expected_commits': {
            for (final row in _planRows(reviewed))
              _string(row['id']): {
                'branch': _string(row['branch']),
                'sha': _string(row['sha']),
              },
          },
          'open_draft_prs': true,
          'draft': true,
          'create_prs': true,
          if (forceWithLease) 'force_with_lease': true,
          if (forceWithLease)
            'expected_remote_shas': {
              for (final row in _planRows(reviewed)
                  .where((item) => item['remoteStatus'] == 'remote_diverged'))
                _string(row['branch']): _string(row['remoteSha']),
            },
        },
      );
      final data = response.data ?? const <String, dynamic>{};
      final actualUnits = _parseUnits(data['pushed']);

      // Refresh the regular workspace model after the daemon has accepted the
      // operation; the push response itself is retained for actual PR numbers.
      await ref.read(workspaceProvider.notifier).refreshWorkspace();
      final refreshedState = await _readDaemonState();
      if (!mounted) return;
      setState(() {
        _daemonState = refreshedState;
        _staged = _parseUnits(refreshedState['stagedAtomicStack']);
        _pushed = _parseUnits(refreshedState['pushedStack']);
        _pullRequestUrls = {
          ..._parsePullRequestUrls(refreshedState['pushedStack']),
          ..._parsePullRequestUrls(data['pushed']),
        };
        _selectedPrNumber = _retainedPrSelection(_pushed);
        _publishedUnits = actualUnits;
        _publishResult = actualUnits.isEmpty
            ? 'The publish request completed. The daemon returned no pushed commit details.'
            : 'Push completed for ${actualUnits.length} ${actualUnits.length == 1 ? 'commit' : 'commits'}.';
        _preview = null;
        _forceLeaseArmed = false;
        _publishing = false;
        _pushProgress = null;
      });
    } catch (error) {
      if (!mounted) return;
      // A failed response can follow a partial remote operation. Refresh state
      // so any committed local outcome is shown from the daemon, then preserve
      // the actual error without offering an automatic retry.
      Map<String, dynamic>? refreshed;
      try {
        refreshed = await _readDaemonState();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        if (refreshed != null) {
          _daemonState = refreshed;
          _staged = _parseUnits(refreshed['stagedAtomicStack']);
          _pushed = _parseUnits(refreshed['pushedStack']);
          _pullRequestUrls = _parsePullRequestUrls(refreshed['pushedStack']);
          _selectedPrNumber = _retainedPrSelection(_pushed);
        }
        _error = _errorText(error);
        _preview = null;
        _forceLeaseArmed = false;
        _publishing = false;
        _pushProgress = null;
      });
    }
  }

  bool get _githubConnected =>
      _rootState(_daemonState)['githubConfig'] is Map &&
      (_rootState(_daemonState)['githubConfig'] as Map)['connected'] == true;

  String _string(Object? value, {String fallback = 'Not reported'}) {
    final normalized = value?.toString().trim() ?? '';
    return normalized.isEmpty ? fallback : normalized;
  }

  String _errorText(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      final responseMessage = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return 'Otto could not reach the daemon or remote. Check the network, refresh the push preview, then retry only the unresolved branches.';
      }
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        return 'GitHub authorization is required for this action. Reconnect GitHub, then refresh the push preview.';
      }
      if (error.response?.statusCode == 404) {
        return 'The configured remote or branch could not be found. Check the remote and branch names, then refresh the push preview.';
      }
      if (responseMessage != null && responseMessage.isNotEmpty) {
        return responseMessage;
      }
    }
    final value = error.toString();
    if (value.startsWith('Exception: ')) return value.substring(11);
    if (value.startsWith('StateError: ')) return value.substring(12);
    return value;
  }

  List<Map<String, dynamic>> _planRows(Map<String, dynamic> preview) {
    final raw = preview['planned'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Map<int, List<AtomicCommitUnit>> _pullRequestGroups(
      List<AtomicCommitUnit> units) {
    final groups = <int, List<AtomicCommitUnit>>{};
    for (final unit in units) {
      final number = unit.prNumber;
      if (number == null || number <= 0) continue;
      groups.putIfAbsent(number, () => <AtomicCommitUnit>[]).add(unit);
    }
    return groups;
  }

  int? _retainedPrSelection(List<AtomicCommitUnit> units) {
    final groups = _pullRequestGroups(units);
    return groups.containsKey(_selectedPrNumber)
        ? _selectedPrNumber
        : groups.isEmpty
            ? null
            : groups.keys.first;
  }

  void _selectPullRequest(int number) {
    setState(() => _selectedPrNumber = number);
  }

  Future<void> _openSelectedPullRequest() async {
    final number = _selectedPrNumber;
    final url = number == null ? null : _pullRequestUrls[number];
    if (url == null || url.isEmpty) return;
    final open = widget.openExternalUrl ?? launchExternalUrl;
    final opened = await open(url);
    if (!mounted || opened) return;
    setState(() {
      _error = 'Could not open PR #$number. Check that its URL is valid.';
    });
  }

  bool _sameIds(List<String> left, List<String> right) =>
      left.length == right.length &&
      List.generate(left.length, (i) => left[i] == right[i])
          .every((same) => same);

  bool _samePlan(Map<String, dynamic> first, Map<String, dynamic> second) =>
      first['remote'] == second['remote'] &&
      first['remoteUrl'] == second['remoteUrl'] &&
      jsonEncode(first['planned']) == jsonEncode(second['planned']);

  @override
  Widget build(BuildContext context) {
    ref.listen(gitEventsStreamProvider, (previous, next) {
      next.whenData((event) {
        final root = event.parseJson();
        if (root['type'] != 'stack_push_progress' || !mounted) return;
        final payload = root['payload'];
        if (payload is! Map) return;
        setState(() => _pushProgress = Map<String, dynamic>.from(payload));
      });
    });
    final workspace = ref.watch(workspaceProvider);
    final remoteName = _preview?['remote']?.toString();
    final remoteUrl = _preview?['remoteUrl']?.toString();

    return ColoredBox(
      color: _canvas,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        const Expanded(
                          child: Text('Review and publish',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 24,
                                  fontWeight: FontWeight.w600,
                                  color: _text)),
                        ),
                        IconButton(
                          tooltip: 'Refresh publish state',
                          onPressed: _loading || _preflighting || _publishing
                              ? null
                              : _loadState,
                          icon: const Icon(Icons.refresh,
                              size: 18, color: _muted),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                        _loading
                            ? 'Loading staged and published commits from the daemon.'
                            : 'Review the proposed stack and the exact remote target before publishing.',
                        style: const TextStyle(
                            fontFamily: 'Inter', fontSize: 13, color: _muted),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        _notice(_error!, error: true),
                        if (_errorActionLabel != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _actionButton(
                              label: _errorActionLabel!,
                              enabled:
                                  !_loading && !_preflighting && !_publishing,
                              onPressed: _recoverPublishError,
                              primary: false,
                            ),
                          ),
                        ],
                      ],
                      if (_publishing) ...[
                        const SizedBox(height: 12),
                        _pushProgressCard(),
                      ],
                      if (_publishResult != null) ...[
                        const SizedBox(height: 16),
                        _notice(_publishResult!),
                      ],
                      if (_parseUnits(_daemonState?['localCommits'])
                          .isNotEmpty) ...[
                        const SizedBox(height: 16),
                        _card([
                          const Text('Created locally',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: _text)),
                          const SizedBox(height: 6),
                          const Text(
                              'Review a local commit and its exact destination before publishing.',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                          const SizedBox(height: 10),
                          for (final unit
                              in _parseUnits(_daemonState?['localCommits'])
                                  .reversed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(children: [
                                Expanded(
                                    child: Text(unit.conventionalTitle,
                                        style: const TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: 12,
                                            color: _text))),
                                Text(_reviewedSha(unit.id),
                                    style: const TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 11,
                                        color: _muted)),
                                const SizedBox(width: 12),
                                if (_pushed.any((item) => item.id == unit.id))
                                  Text(
                                      _pushed.any((item) =>
                                              item.id == unit.id &&
                                              item.pushError != null &&
                                              item.pushError!.isNotEmpty)
                                          ? 'PR needs attention'
                                          : 'Pushed',
                                      style: const TextStyle(
                                          color: _muted, fontSize: 11))
                                else
                                  _actionButton(
                                    label: _publishingLocal
                                        ? 'Checking…'
                                        : 'Review publish',
                                    enabled: !_publishingLocal &&
                                        !_publishing &&
                                        !_preflighting,
                                    onPressed: () => _reviewLocalCommit(unit),
                                    primary: false,
                                  ),
                                if ((_publishedLocalRecord(
                                                unit.id)?['publishRemoteUrl']
                                            ?.toString()
                                            .contains('github.com') ??
                                        false) &&
                                    ((_publishedLocalRecord(unit.id)?[
                                                'prNumber'] as num?) ??
                                            0) ==
                                        0) ...[
                                  const SizedBox(width: 12),
                                  _actionButton(
                                    label: _publishingLocal
                                        ? 'Checking…'
                                        : 'Review draft PR',
                                    enabled: !_publishingLocal &&
                                        !_publishing &&
                                        !_preflighting,
                                    onPressed: () => _reviewLocalPr(unit),
                                    primary: false,
                                  ),
                                ],
                              ]),
                            ),
                        ]),
                      ],
                      if (_staged.any((unit) => unit.pushError != null)) ...[
                        const SizedBox(height: 14),
                        _card([
                          const Text('Push recovery · unresolved branches',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: _text)),
                          const SizedBox(height: 6),
                          const Text(
                              'Earlier branch pushes are shown under Published commits. These entries need a remote check before retrying; successful branches are not retried automatically.',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                          const SizedBox(height: 10),
                          for (final unit in _staged
                              .where((item) => item.pushError != null))
                            _recoveryRow(unit),
                        ]),
                      ],
                      const SizedBox(height: 20),
                      _card([
                        Row(children: [
                          const Expanded(
                              child: Text('Stack proposals',
                                  style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: _text))),
                          Text('${_staged.length}',
                              style: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                        ]),
                        const SizedBox(height: 12),
                        if (_loading)
                          const LinearProgressIndicator(minHeight: 2)
                        else if (_staged.isEmpty)
                          const _EmptyPublishStack()
                        else
                          for (var i = 0; i < _staged.length; i++)
                            _stagedCommitRow(_staged[i], i),
                        if (_daemonState == null && !_loading)
                          _notice(
                              'Daemon publish state is unavailable. Refresh state before publishing.',
                              error: true),
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _staged.isEmpty &&
                                  !_loading &&
                                  widget.onBackToStack != null
                              ? _actionButton(
                                  label: 'Back to stack',
                                  enabled: !_publishing,
                                  onPressed: widget.onBackToStack!,
                                  primary: true)
                              : _actionButton(
                                  label: _preflighting
                                      ? 'Checking target…'
                                      : _preview == null
                                          ? 'Preview publish'
                                          : 'Refresh preview',
                                  primary: _preview == null,
                                  busy: _preflighting,
                                  enabled: !_loading &&
                                      !_preflighting &&
                                      !_publishing &&
                                      _staged.isNotEmpty &&
                                      _daemonState != null,
                                  onPressed: _preparePreview,
                                ),
                        ),
                      ]),
                      if (!_loading &&
                          _daemonState != null &&
                          !_githubConnected) ...[
                        const SizedBox(height: 12),
                        _card([
                          const Text('GitHub credentials unavailable',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: _text)),
                          const SizedBox(height: 6),
                          const Text(
                              'Otto can push the reviewed branches, but it cannot request pull requests until GitHub is connected.',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                          const SizedBox(height: 8),
                          _actionButton(
                            label: 'Open GitHub settings',
                            enabled: !_publishing && !_preflighting,
                            onPressed: _openGitHubSettings,
                            primary: false,
                          ),
                        ]),
                      ],
                      if (_preview != null) ...[
                        const SizedBox(height: 16),
                        _card([
                          Row(children: [
                            const Expanded(
                                child: Text('Push preview · no changes made',
                                    style: TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: _text))),
                            Text(_string(remoteName),
                                style: const TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 11,
                                    color: _muted)),
                          ]),
                          const SizedBox(height: 8),
                          SelectableText(
                              _string(remoteUrl, fallback: _string(remoteName)),
                              style: const TextStyle(
                                  fontFamily: 'JetBrains Mono',
                                  fontSize: 12,
                                  color: _muted)),
                          const SizedBox(height: 12),
                          for (final row in _planRows(_preview!)) _planRow(row),
                          if (_planRows(_preview!)
                              .any((row) => row['blockedReason'] != null)) ...[
                            const SizedBox(height: 14),
                            _notice(
                              'Some branches cannot be published. Review the reasons above and refresh the plan before publishing.',
                              error: true,
                            ),
                          ],
                          if (_planRows(_preview!).any((row) =>
                              row['remoteStatus'] == 'remote_diverged')) ...[
                            const SizedBox(height: 14),
                            _notice(
                              _forceLeaseArmed
                                  ? 'Force push with lease is armed. Each remote branch must still match the SHA shown here when you publish.'
                                  : 'One or more remote branches have changed since this stack was based. Review an explicit force-with-lease before publishing.',
                              error: !_forceLeaseArmed,
                            ),
                            const SizedBox(height: 10),
                            if (!_forceLeaseArmed)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: _actionButton(
                                  label: 'Review force push',
                                  primary: true,
                                  busy: false,
                                  enabled: !_publishing && !_preflighting,
                                  onPressed: _reviewForceLease,
                                ),
                              ),
                          ],
                          const SizedBox(height: 12),
                          const Text(
                              'The dry run checks the remote and branch plan only. Publish performs additional local safety checks and may still be rejected. Otto requests draft pull requests; actual PR numbers and statuses are reported only after publishing.',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                          const SizedBox(height: 14),
                          _actionButton(
                            label: _publishing
                                ? 'Publishing…'
                                : _forceLeaseArmed
                                    ? 'Review and publish with lease'
                                    : 'Review and publish',
                            primary: true,
                            busy: _publishing,
                            enabled: !_publishing &&
                                !_preflighting &&
                                !_planRows(_preview!).any(
                                    (row) => row['blockedReason'] != null) &&
                                (_forceLeaseArmed ||
                                    !_planRows(_preview!).any((row) =>
                                        row['remoteStatus'] ==
                                        'remote_diverged')),
                            onPressed: _confirmPublish,
                          ),
                        ]),
                      ],
                      if (_publishedUnits.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        _card([
                          const Text('Publish result',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: _text)),
                          const SizedBox(height: 10),
                          for (final unit in _publishedUnits)
                            _publishedRow(unit),
                          if (widget.onBackToStack != null)
                            TextButton.icon(
                              onPressed:
                                  _publishing ? null : widget.onBackToStack,
                              icon: const Icon(Icons.arrow_back, size: 16),
                              label: const Text('Back to stack'),
                            ),
                        ]),
                      ],
                      const SizedBox(height: 22),
                      _card([
                        Row(children: [
                          const Expanded(
                              child: Text('Published commits',
                                  style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: _text))),
                          Text('${_pushed.length}',
                              style: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 12,
                                  color: _muted)),
                        ]),
                        const SizedBox(height: 12),
                        if (_pushed.isEmpty)
                          const Text('The daemon reports no published commits.',
                              style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13,
                                  color: _muted))
                        else
                          for (final unit in _pushed) _publishedRow(unit),
                      ]),
                      const SizedBox(height: 16),
                      _pullRequestGroupsCard(),
                      if (workspace.uncommittedDiffs.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                            '${workspace.uncommittedDiffs.length} working-tree ${workspace.uncommittedDiffs.length == 1 ? 'file has' : 'files have'} uncommitted changes. Review each slice before publishing.',
                            style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 12,
                                color: _yellow)),
                      ],
                    ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _pullRequestGroupsCard() {
    final groups = _pullRequestGroups(_pushed);
    final selected =
        _selectedPrNumber == null ? null : groups[_selectedPrNumber];
    return _card([
      Row(children: [
        const Expanded(
          child: Text('Pull request groups',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: _text)),
        ),
        Text('${groups.length}',
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 12, color: _muted)),
      ]),
      const SizedBox(height: 12),
      if (_loading)
        const Row(children: [
          SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 10),
          Expanded(
              child: Text('Loading pull request groups from the daemon…',
                  style: TextStyle(
                      fontFamily: 'Inter', fontSize: 13, color: _muted))),
        ])
      else if (_stateLoadError != null)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Pull request groups are unavailable.',
              style:
                  TextStyle(fontFamily: 'Inter', fontSize: 13, color: _yellow)),
          const SizedBox(height: 6),
          Text(_stateLoadError!,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 12, color: _muted)),
          const SizedBox(height: 10),
          _actionButton(
              label: 'Retry loading groups',
              enabled: !_loading && !_publishing,
              onPressed: _loadState,
              primary: false),
        ])
      else if (groups.isEmpty)
        const Text('No pull request groups are available yet.',
            style: TextStyle(fontFamily: 'Inter', fontSize: 13, color: _muted))
      else ...[
        for (final entry in groups.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('pr-group-${entry.key}'),
                onTap: () => _selectPullRequest(entry.key),
                borderRadius: BorderRadius.circular(8),
                child: Ink(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _selectedPrNumber == entry.key
                        ? const Color(0xff303b41)
                        : _raised,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: _selectedPrNumber == entry.key
                            ? _accent
                            : _divider),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                          'PR #${entry.key} · ${entry.value.first.conventionalTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontFamily: 'Inter', fontSize: 12, color: _text)),
                    ),
                    const SizedBox(width: 10),
                    Text(
                        '${entry.value.length} ${entry.value.length == 1 ? 'commit' : 'commits'}',
                        style: const TextStyle(
                            fontFamily: 'Inter', fontSize: 11, color: _muted)),
                  ]),
                ),
              ),
            ),
          ),
        if (selected != null) ...[
          const SizedBox(height: 8),
          Container(
            key: ValueKey('pr-detail-${_selectedPrNumber!}'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: _panel,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _divider)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('PR #${_selectedPrNumber!} details',
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _text)),
              const SizedBox(height: 8),
              if (_pullRequestUrls[_selectedPrNumber] != null) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _actionButton(
                    label: 'Open selected draft PR',
                    enabled: !_publishing,
                    onPressed: _openSelectedPullRequest,
                    primary: true,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              for (final unit in selected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Expanded(
                      child: Text(unit.conventionalTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontFamily: 'Inter', fontSize: 12, color: _text)),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(unit.branchName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 10,
                              color: _muted)),
                    ),
                  ]),
                ),
            ]),
          ),
        ],
      ],
    ]);
  }

  Widget _stagedCommitRow(AtomicCommitUnit unit, int index) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: _raised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _divider),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 32,
              child: Text('${index + 1}',
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 12, color: _muted))),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(unit.conventionalTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _text)),
                const SizedBox(height: 3),
                Text(unit.branchName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        color: _muted)),
                if (unit.pushError != null) ...[
                  const SizedBox(height: 3),
                  Text(unit.pushError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: 'Inter', fontSize: 11, color: _yellow)),
                ],
              ])),
          if (unit.status == CommitStatus.pushFailed ||
              unit.status == CommitStatus.pushUnknown ||
              unit.status == CommitStatus.pushPendingPr)
            Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  switch (unit.status) {
                    CommitStatus.pushFailed => 'Failed',
                    CommitStatus.pushUnknown => 'Unknown',
                    CommitStatus.pushPendingPr => 'PR pending',
                    _ => '',
                  },
                  style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 11,
                      color: unit.status == CommitStatus.pushFailed
                          ? _yellow
                          : _accent),
                )),
          if (unit.changedFiles.isNotEmpty) ...[
            const SizedBox(width: 12),
            Text(
                '${unit.changedFiles.length} ${unit.changedFiles.length == 1 ? 'file' : 'files'}',
                style: const TextStyle(
                    fontFamily: 'Inter', fontSize: 11, color: _muted)),
          ],
        ]),
      );

  Widget _planRow(Map<String, dynamic> row) => Padding(
        padding: const EdgeInsets.only(top: 9),
        child: Row(children: [
          Expanded(
              child: Text(_string(row['branch']),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 11,
                      color: _text))),
          const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Icon(Icons.arrow_forward, size: 13, color: _muted)),
          Expanded(
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_string(row['parentBranch']),
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontFamily: 'JetBrains Mono', fontSize: 11, color: _muted)),
            if (row['remoteStatus'] != null)
              Text(
                  switch (row['remoteStatus']) {
                    'local_branch_missing' => 'Local branch not created yet',
                    'not_pushed' => 'Not pushed yet',
                    'remote_diverged' => 'Remote history differs',
                    'pushed' => 'Already pushed',
                    _ => 'Remote status unavailable',
                  },
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 10, color: _muted)),
            if (row['remoteStatus'] == 'remote_diverged')
              Text('Expected remote: ${_string(row['remoteSha'])}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 10,
                      color: _yellow)),
            if (row['blockedReason'] != null)
              Text(_string(row['blockedReason']),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontFamily: 'Inter', fontSize: 10, color: _yellow)),
          ])),
        ]),
      );

  Widget _recoveryRow(AtomicCommitUnit unit) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
              child: Text(unit.branchName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 11,
                      color: _text))),
          Text(
              unit.status == CommitStatus.pushUnknown
                  ? 'Check remote'
                  : unit.status == CommitStatus.pushPendingPr
                      ? 'Retry PR only after remote check'
                      : 'Not pushed',
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 11, color: _yellow)),
        ]),
      );

  Widget _publishedRow(AtomicCommitUnit unit) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(unit.branchName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        color: _muted)),
                Text(unit.conventionalTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'Inter', fontSize: 12, color: _text)),
              ])),
          if (unit.prNumber != null && unit.prNumber! > 0)
            Text('PR #${unit.prNumber}',
                style: const TextStyle(
                    fontFamily: 'Inter', fontSize: 11, color: _accent)),
          const SizedBox(width: 10),
          Text(unit.status.name,
              style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 11, color: _muted)),
        ]),
      );

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _divider),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _notice(String message, {bool error = false}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: error ? const Color(0xff3a3210) : const Color(0xff173520),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
              color: error ? const Color(0xff6b5a1e) : const Color(0xff2c6838)),
        ),
        child: Text(message,
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                color: error ? _yellow : _text)),
      );

  Widget _pushProgressCard() {
    final progress = _pushProgress ?? const <String, dynamic>{};
    final total = (progress['total'] as num?)?.toInt() ?? _staged.length;
    final completed = (progress['completed'] as num?)?.toInt() ?? 0;
    final current = (progress['current'] as num?)?.toInt() ?? 1;
    final branch =
        _string(progress['branch'], fallback: 'Checking reviewed plan');
    final phase = switch (progress['phase']) {
      'opening_pr' => 'Opening draft pull request',
      'complete' => 'Published',
      'pushing' => 'Pushing branch',
      _ => 'Checking reviewed plan',
    };
    final fraction =
        total <= 0 ? null : (completed / total).clamp(0.0, 1.0).toDouble();
    return _card([
      Row(children: [
        const Expanded(
          child: Text('Publishing stack',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _text)),
        ),
        Text('$current of $total',
            style: const TextStyle(
                fontFamily: 'Inter', fontSize: 11, color: _muted)),
      ]),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: fraction, minHeight: 2),
      const SizedBox(height: 8),
      Text('$phase · $branch',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontFamily: 'JetBrains Mono', fontSize: 11, color: _muted)),
    ]);
  }

  Widget _actionButton(
          {required String label,
          required bool enabled,
          required VoidCallback onPressed,
          required bool primary,
          bool busy = false}) =>
      SizedBox(
        height: 36,
        child: FilledButton(
          onPressed: enabled ? onPressed : null,
          style: FilledButton.styleFrom(
            backgroundColor: primary ? _accent : _raised,
            foregroundColor: primary ? const Color(0xff17232a) : _text,
          ),
          child: busy
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(label,
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
        ),
      );
}

class _EmptyPublishStack extends StatelessWidget {
  const _EmptyPublishStack();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('No commits to publish',
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xfff3f3f3))),
            SizedBox(height: 4),
            Text('Create and review a commit plan to see a publish preview.',
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12,
                    color: Color(0xffb3b3b3))),
          ],
        ),
      );
}

class _PublishConfirmationDialog extends StatelessWidget {
  const _PublishConfirmationDialog({
    required this.count,
    required this.remoteUrl,
    required this.plan,
    required this.forceWithLease,
    required this.githubConnected,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
  });

  final int count;
  final String remoteUrl;
  final List<Map<String, dynamic>> plan;
  final bool forceWithLease;
  final bool githubConnected;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xff282828),
        title: Text(
            forceWithLease
                ? 'Force push with lease?'
                : 'Publish $count ${count == 1 ? 'commit' : 'commits'}?',
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: textColor)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Destination: $remoteUrl',
                      style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 13,
                          color: mutedColor)),
                  const SizedBox(height: 12),
                  if (forceWithLease) ...[
                    Text(
                      'Each remote branch must still match its reviewed SHA. If a branch changed, Otto will stop before changing the local repository.',
                      style: TextStyle(
                          fontFamily: 'Inter', fontSize: 12, color: mutedColor),
                    ),
                    const SizedBox(height: 12),
                  ],
                  for (final row in plan)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${row['branch']} → ${row['parentBranch']}  ·  ${_reviewedSha(row['sha'])}',
                          style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 11,
                              color: mutedColor),
                        )),
                  if (forceWithLease)
                    for (final row in plan.where(
                        (item) => item['remoteStatus'] == 'remote_diverged'))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${row['branch']} lease: ${row['remoteSha']}',
                          style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 10,
                              color: mutedColor),
                        ),
                      ),
                  const SizedBox(height: 8),
                  Text(
                    githubConnected
                        ? 'Otto will request draft pull requests where the connected GitHub account and repository settings permit. The daemon response will provide actual PR results.'
                        : 'GitHub is not connected in the daemon state. Otto can push branches, but this response may not include pull requests.',
                    style: TextStyle(
                        fontFamily: 'Inter', fontSize: 12, color: mutedColor),
                  ),
                ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: const Color(0xff17232a)),
            child: Text(forceWithLease
                ? 'Push with lease'
                : 'Publish $count ${count == 1 ? 'commit' : 'commits'}'),
          ),
        ],
      );
}

String _reviewedSha(Object? value) {
  final sha = value?.toString().trim() ?? '';
  return sha.length > 12 ? sha.substring(0, 12) : sha;
}

class _ForceLeaseReviewDialog extends StatelessWidget {
  const _ForceLeaseReviewDialog({
    required this.branches,
    required this.remote,
  });

  final List<Map<String, dynamic>> branches;
  final String remote;

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xff2b2b2b),
        title: const Text(
          'Force push with lease?',
          style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: Color(0xfff3f3f3)),
        ),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Review the stack branches on $remote. The lease checks that each remote branch has not changed.',
                  style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      color: Color(0xffb8b8b8)),
                ),
                const SizedBox(height: 14),
                for (final row in branches)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${row['branch']}  ·  ${row['remoteSha']}',
                      style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 11,
                          color: Color(0xfff3f3f3)),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xff60cdff),
                foregroundColor: const Color(0xff17232a)),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Review force push'),
          ),
        ],
      );
}
