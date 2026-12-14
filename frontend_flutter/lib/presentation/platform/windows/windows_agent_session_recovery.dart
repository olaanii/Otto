import 'package:flutter/material.dart';

enum AgentSessionRecoveryAvailability { available, unavailable, unknown }

/// Windows panel for current agent activity and truthful recovery controls.
/// The host owns recovery truth: it may provide [onResumeSession] only when it
/// can restore the saved agent conversation, not merely replay its prompt.
/// This widget does not create or persist session records.
class WindowsAgentSessionRecovery extends StatelessWidget {
  const WindowsAgentSessionRecovery({
    super.key,
    required this.agentName,
    required this.agentIsActive,
    required this.recoveryAvailability,
    this.agentStatus,
    this.repositoryName,
    this.repositoryPath,
    this.branch,
    this.currentPrompt,
    this.activeFiles = const [],
    this.lastActiveAt,
    this.recoveryDetail,
    this.completedChecks,
    this.totalChecks,
    this.workingSnapshotMatches,
    this.onRefreshStatus,
    this.onStopAgent,
    this.onResumeSession,
    this.onRetryChecks,
    this.isRefreshing = false,
    this.refreshMessage,
  });

  final String agentName;
  final bool agentIsActive;
  final String? agentStatus;
  final String? repositoryName;
  final String? repositoryPath;
  final String? branch;
  final String? currentPrompt;
  final List<String> activeFiles;
  final DateTime? lastActiveAt;
  final AgentSessionRecoveryAvailability recoveryAvailability;
  final String? recoveryDetail;
  final int? completedChecks;
  final int? totalChecks;
  final bool? workingSnapshotMatches;
  final VoidCallback? onRefreshStatus;
  final VoidCallback? onStopAgent;
  final VoidCallback? onResumeSession;
  final VoidCallback? onRetryChecks;
  final bool isRefreshing;
  final String? refreshMessage;

  static const _window = Color(0xFF1B1B1B);
  static const _text = Color(0xFFF2F5F7);
  static const _muted = Color(0xFFA8B0B5);
  static const _accent = Color(0xFF60CDFF);

  String get _contextLabel {
    final repo = (repositoryName?.trim().isNotEmpty ?? false)
        ? repositoryName!.trim()
        : 'Repository unknown';
    final currentBranch = (branch?.trim().isNotEmpty ?? false)
        ? branch!.trim()
        : 'Branch unknown';
    return '$repo · $currentBranch';
  }

  @override
  Widget build(BuildContext context) {
    final status = switch (agentStatus?.trim()) {
      'watching_realtime' => 'Watching for changes',
      'awaiting_confirmation' => 'Waiting for approval',
      'idle' => 'Idle',
      null || '' => agentIsActive ? 'Connected' : 'Status unknown',
      final value => value.replaceAll('_', ' '),
    };
    final recoveryStatus = switch (recoveryAvailability) {
      AgentSessionRecoveryAvailability.available => 'Recovery data available',
      AgentSessionRecoveryAvailability.unavailable =>
        'Session recovery unavailable',
      AgentSessionRecoveryAvailability.unknown =>
        'Session recovery status unknown',
    };
    final snapshotConfirmed = workingSnapshotMatches == true;
    final canResume =
        recoveryAvailability == AgentSessionRecoveryAvailability.available &&
            snapshotConfirmed &&
            onResumeSession != null;
    final canRetry =
        recoveryAvailability == AgentSessionRecoveryAvailability.available &&
            snapshotConfirmed &&
            onRetryChecks != null;

    return ColoredBox(
      color: _window,
      child: LayoutBuilder(builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth < 520 ? 16.0 : 28.0;
        return SingleChildScrollView(
          padding: EdgeInsets.all(horizontalPadding),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                const Text('Agent session',
                                    style: TextStyle(
                                        color: _text,
                                        fontSize: 24,
                                        height: 1.2,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 6),
                                Text(_contextLabel,
                                    style: const TextStyle(
                                        color: _muted, fontSize: 13)),
                              ])),
                          const SizedBox(width: 10),
                          _StatusPill(
                            label: agentIsActive ? 'Editor connected' : status,
                            color: agentIsActive
                                ? const Color(0xFF75D39A)
                                : (agentStatus == null
                                    ? const Color(0xFFE0B35C)
                                    : _muted),
                          ),
                        ]),
                    const SizedBox(height: 18),
                    _SurfaceCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Current activity',
                                style: TextStyle(
                                    color: _text,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600)),
                            const SizedBox(height: 14),
                            _InfoRow(label: 'Agent', value: agentName),
                            _InfoRow(
                                label: 'Workspace',
                                value: repositoryPath ??
                                    repositoryName ??
                                    'Unavailable'),
                            _InfoRow(
                                label: 'Branch', value: branch ?? 'Unknown'),
                            if (agentIsActive)
                              _InfoRow(label: 'Status', value: status),
                            if (lastActiveAt != null)
                              _InfoRow(
                                  label: 'Last activity reported',
                                  value: MaterialLocalizations.of(context)
                                      .formatMediumDate(lastActiveAt!)),
                            const SizedBox(height: 12),
                            const Text('Current prompt',
                                style: TextStyle(
                                    color: _muted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600)),
                            const SizedBox(height: 5),
                            SelectableText(
                              (currentPrompt?.trim().isNotEmpty ?? false)
                                  ? currentPrompt!.trim()
                                  : 'No live prompt available.',
                              style: const TextStyle(
                                  color: _text, fontSize: 13, height: 1.45),
                            ),
                            if (activeFiles.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              const Text('Files reported active',
                                  style: TextStyle(
                                      color: _muted,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 5),
                              ...activeFiles.map((file) => Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: SelectableText(file,
                                        style: const TextStyle(
                                            color: _text, fontSize: 12)),
                                  )),
                            ],
                            const SizedBox(height: 14),
                            Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (onRefreshStatus != null)
                                    OutlinedButton.icon(
                                      onPressed:
                                          isRefreshing ? null : onRefreshStatus,
                                      icon: isRefreshing
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2))
                                          : const Icon(Icons.refresh, size: 16),
                                      label: const Text('Refresh status'),
                                    ),
                                  if (refreshMessage != null)
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(refreshMessage!,
                                          style: const TextStyle(
                                              color: _muted, fontSize: 13)),
                                    ),
                                  if (agentIsActive && onStopAgent != null)
                                    OutlinedButton.icon(
                                      onPressed: onStopAgent,
                                      icon: const Icon(
                                          Icons.stop_circle_outlined,
                                          size: 16),
                                      label: const Text('Stop agent'),
                                    ),
                                ]),
                          ]),
                    ),
                    const SizedBox(height: 14),
                    _SurfaceCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text(recoveryStatus,
                                      style: const TextStyle(
                                          color: _text,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600))),
                              if (completedChecks != null &&
                                  totalChecks != null)
                                _StatusPill(
                                    label:
                                        '$completedChecks/$totalChecks checks saved',
                                    color: _accent),
                            ]),
                            const SizedBox(height: 10),
                            Text(_recoveryMessage,
                                style: const TextStyle(
                                    color: _muted, fontSize: 12, height: 1.5)),
                            if (recoveryAvailability ==
                                AgentSessionRecoveryAvailability.available) ...[
                              if (recoveryDetail?.trim().isNotEmpty ??
                                  false) ...[
                                const SizedBox(height: 10),
                                Text(recoveryDetail!.trim(),
                                    style: const TextStyle(
                                        color: _text,
                                        fontSize: 12,
                                        height: 1.45)),
                              ],
                              const SizedBox(height: 10),
                              _SnapshotNotice(matches: workingSnapshotMatches),
                              const SizedBox(height: 12),
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                if (onResumeSession != null)
                                  FilledButton(
                                      onPressed:
                                          canResume ? onResumeSession : null,
                                      child: const Text(
                                          'Resume agent conversation')),
                                if (onRetryChecks != null)
                                  OutlinedButton(
                                      onPressed:
                                          canRetry ? onRetryChecks : null,
                                      child: const Text('Retry checks')),
                              ]),
                            ],
                          ]),
                    ),
                  ]),
            ),
          ),
        );
      }),
    );
  }

  String get _recoveryMessage => switch (recoveryAvailability) {
        AgentSessionRecoveryAvailability.available => onResumeSession != null
            ? workingSnapshotMatches == true
                ? 'The host can restore this saved agent conversation. The current working snapshot is confirmed.'
                : workingSnapshotMatches == false
                    ? 'The working snapshot changed. Refresh and verify the exact snapshot before restoring the conversation or retrying checks.'
                    : 'The current working snapshot is unknown. Verify it before restoring the conversation or retrying checks.'
            : 'Recovery metadata is available, but no agent conversation restore action is available. A saved prompt alone cannot restore prior messages.',
        AgentSessionRecoveryAvailability.unavailable => recoveryDetail ??
            'The connected daemon reports live agent status, but does not expose saved conversations or resumable sessions.',
        AgentSessionRecoveryAvailability.unknown => recoveryDetail ??
            'The shell has not confirmed whether saved recovery data exists. No prior messages or check results are assumed.',
      };
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF222527),
          border: Border.all(color: const Color(0xFF3B4045)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: child,
      );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 150,
              child: Text(label,
                  style:
                      const TextStyle(color: Color(0xFFA8B0B5), fontSize: 12))),
          Expanded(
              child: SelectableText(value,
                  style:
                      const TextStyle(color: Color(0xFFF2F5F7), fontSize: 12))),
        ]),
      );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(16)),
        child: Text(label,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w600)),
      );
}

class _SnapshotNotice extends StatelessWidget {
  const _SnapshotNotice({required this.matches});
  final bool? matches;

  @override
  Widget build(BuildContext context) {
    final isCurrent = matches == true;
    final message = isCurrent
        ? 'Working snapshot verified'
        : (matches == false
            ? 'Working snapshot differs from saved recovery'
            : 'Working snapshot not verified');
    final color = isCurrent ? const Color(0xFF75D39A) : const Color(0xFFE0B35C);
    return Row(children: [
      Icon(isCurrent ? Icons.verified_outlined : Icons.help_outline,
          color: color, size: 16),
      const SizedBox(width: 7),
      Expanded(
          child: Text(message, style: TextStyle(color: color, fontSize: 12)))
    ]);
  }
}
