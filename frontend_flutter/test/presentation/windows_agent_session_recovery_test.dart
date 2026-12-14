import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_agent_session_recovery.dart';

Widget host(WindowsAgentSessionRecovery child) => MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets(
      'shows live agent/workspace details without inventing saved sessions',
      (tester) async {
    var stopped = 0;
    var refreshed = 0;
    await tester.pumpWidget(host(WindowsAgentSessionRecovery(
      agentName: 'Google Antigravity',
      agentIsActive: true,
      agentStatus: 'watching_realtime',
      repositoryName: 'Otto',
      repositoryPath: r'C:\work\Otto',
      branch: 'main',
      currentPrompt: 'Review the selected tokenizer changes',
      activeFiles: const ['diff/tokenizer.go', 'diff/tokenizer_test.go'],
      recoveryAvailability: AgentSessionRecoveryAvailability.unavailable,
      onStopAgent: () => stopped++,
      onRefreshStatus: () => refreshed++,
    )));

    expect(find.text('Agent session'), findsOneWidget);
    expect(find.text('Otto · main'), findsOneWidget);
    expect(find.text('Review the selected tokenizer changes'), findsOneWidget);
    expect(find.text('diff/tokenizer.go'), findsOneWidget);
    expect(find.text('Session recovery unavailable'), findsOneWidget);
    expect(
        find.textContaining(
            'does not expose saved conversations or resumable sessions'),
        findsOneWidget);
    expect(find.text('Resume session'), findsNothing);
    expect(find.text('Retry checks'), findsNothing);

    await tester.ensureVisible(find.text('Stop agent'));
    await tester.tap(find.text('Stop agent'));
    await tester.tap(find.text('Refresh status'));
    expect(stopped, 1);
    expect(refreshed, 1);
  });

  testWidgets('unknown agent and recovery states remain explicitly unknown',
      (tester) async {
    await tester.pumpWidget(host(const WindowsAgentSessionRecovery(
      agentName: 'Cursor',
      agentIsActive: false,
      recoveryAvailability: AgentSessionRecoveryAvailability.unknown,
    )));

    expect(find.text('Status unknown'), findsWidgets);
    expect(find.text('Repository unknown · Branch unknown'), findsOneWidget);
    expect(find.text('Session recovery status unknown'), findsOneWidget);
    expect(
        find.textContaining('No prior messages or check results are assumed'),
        findsOneWidget);
    expect(find.text('Resume session'), findsNothing);
  });

  testWidgets('recovery actions require available state and verified snapshot',
      (tester) async {
    var resumes = 0;
    var retries = 0;
    await tester.pumpWidget(host(WindowsAgentSessionRecovery(
      agentName: 'Google Antigravity',
      agentIsActive: false,
      agentStatus: 'idle',
      repositoryName: 'Otto',
      branch: 'main',
      recoveryAvailability: AgentSessionRecoveryAvailability.available,
      recoveryDetail: 'Agent request state available from the shell.',
      completedChecks: 2,
      totalChecks: 3,
      workingSnapshotMatches: true,
      onResumeSession: () => resumes++,
      onRetryChecks: () => retries++,
    )));

    expect(find.text('2/3 checks saved'), findsOneWidget);
    expect(find.text('Working snapshot verified'), findsOneWidget);
    await tester.ensureVisible(find.text('Resume agent conversation'));
    await tester.tap(find.text('Resume agent conversation'));
    await tester.tap(find.text('Retry checks'));
    expect(resumes, 1);
    expect(retries, 1);
  });

  testWidgets('changed snapshot leaves recovery actions disabled',
      (tester) async {
    await tester.pumpWidget(host(const WindowsAgentSessionRecovery(
      agentName: 'Google Antigravity',
      agentIsActive: false,
      recoveryAvailability: AgentSessionRecoveryAvailability.available,
      recoveryDetail: 'The shell reports one recoverable check.',
      workingSnapshotMatches: false,
      onResumeSession: _noop,
      onRetryChecks: _noop,
    )));

    expect(find.text('Working snapshot differs from saved recovery'),
        findsOneWidget);
    final resume = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Resume agent conversation'));
    final retry = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Retry checks'));
    expect(resume.onPressed, isNull);
    expect(retry.onPressed, isNull);
    expect(find.textContaining('Refresh and verify the exact snapshot'),
        findsOneWidget);
  });

  testWidgets(
      'recovery metadata alone never claims a conversation is resumable',
      (tester) async {
    await tester.pumpWidget(host(const WindowsAgentSessionRecovery(
      agentName: 'Cursor',
      agentIsActive: false,
      recoveryAvailability: AgentSessionRecoveryAvailability.available,
      workingSnapshotMatches: true,
    )));

    expect(find.text('Recovery data available'), findsOneWidget);
    expect(find.text('Resume agent conversation'), findsNothing);
    expect(find.textContaining('no agent conversation restore action'),
        findsOneWidget);
    expect(
        find.textContaining('saved prompt alone cannot restore prior messages'),
        findsOneWidget);
  });
}

void _noop() {}
