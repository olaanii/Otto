import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('otto-session-history-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  LocalPromptSession session(String id, DateTime createdAt) =>
      LocalPromptSession(
        id: id,
        prompt: 'Add keyboard navigation\nKeep the current layout',
        repositoryPath: r'C:\work\otto',
        repositoryName: 'otto',
        branch: 'main',
        createdAt: createdAt,
      );

  test('watch titles describe the session without changing the command', () {
    final watch = LocalPromptSession(
      id: 'a',
      prompt: '/watch',
      repositoryPath: 'otto',
      repositoryName: 'otto',
      branch: 'main',
      createdAt: DateTime(2026, 12, 17, 9, 5),
    );
    expect(watch.title, 'Live grouping · 09:05');
    final continued = watch.copyWith(messages: const [
      LocalPromptMessage(text: '/watch'),
      LocalPromptMessage(role: 'assistant', text: 'Ready'),
      LocalPromptMessage(text: 'Check the parser', action: 'localQuestion'),
    ]);
    expect(continued.title, 'Check the parser');
    expect(continued.latestPrompt, '/watch');
    expect(continued.toJson()['prompt'], '/watch');
  });

  test('saves prompt sessions and loads them newest first', () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
    );
    final oldest = session('old', DateTime(2026, 1, 1));
    final newest = session('new', DateTime(2026, 1, 2));

    await history.add(oldest);
    await history.add(newest);

    final loaded = await history.load();
    expect(loaded.map((item) => item.id), ['new', 'old']);
    expect(loaded.first.prompt, contains('Keep the current layout'));
    expect(loaded.first.title, 'Add keyboard navigation');
  });

  test('bounds history and replaces an entry with the same id', () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
      maxEntries: 2,
    );

    await history.add(session('one', DateTime(2026, 1, 1)));
    await history.add(session('two', DateTime(2026, 1, 2)));
    await history.add(session('three', DateTime(2026, 1, 3)));
    await history.add(session('two', DateTime(2026, 1, 4)));

    final loaded = await history.load();
    expect(loaded.map((item) => item.id), ['two', 'three']);
    expect(loaded.first.createdAt, DateTime(2026, 1, 4));
  });

  test('appends follow-up prompts to the same saved conversation', () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
    );
    await history.add(session('current', DateTime(2026, 1, 1)).copyWith(
      selectedScopeSnapshot: const LocalPromptSelectedScopeSnapshot(
        repositoryPath: r'C:\work\otto',
        branch: 'main',
        workingSnapshotFingerprint: 'snapshot',
        sliceId: 'slice-43',
        hunkFingerprints: ['hunk-1'],
      ),
    ));

    final updated = await history.appendUserMessage(
      'current',
      'Please inspect only the parser tests',
    );

    expect(updated, hasLength(1));
    expect(updated.single.id, 'current');
    expect(updated.single.prompt,
        'Add keyboard navigation\nKeep the current layout');
    expect(updated.single.messages.map((message) => message.text), [
      'Add keyboard navigation\nKeep the current layout',
      'Please inspect only the parser tests',
    ]);
    expect(updated.single.selectedScopeSnapshot, isNull);
  });

  test('persists Otto result turns and action metadata in transcript order',
      () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
    );
    await history.add(session('chat', DateTime(2026, 1, 1)).copyWith(
      messages: const [LocalPromptMessage(text: 'Check this slice')],
      selectedScopeSnapshot: const LocalPromptSelectedScopeSnapshot(
        repositoryPath: r'C:\work\otto',
        branch: 'main',
        workingSnapshotFingerprint: 'snapshot',
        sliceId: 'slice-43',
        hunkFingerprints: ['hunk-1'],
      ),
    ));
    await history.appendMessage(
      'chat',
      const LocalPromptMessage(
        role: 'assistant',
        text: 'Checks passed: 6 of 6.',
      ),
    );
    await history.appendMessage(
      'chat',
      const LocalPromptMessage(
        role: 'user',
        text: 'Publish this stack',
        action: 'publishHandoffRequest',
      ),
    );
    await history.appendMessage(
      'chat',
      const LocalPromptMessage(
        role: 'assistant',
        text: 'Open Publish Review to review the destination.',
        action: 'openPublishReview',
      ),
    );

    final reopened = (await history.load()).single;
    expect(reopened.messages.map((message) => message.role), [
      'user',
      'assistant',
      'user',
      'assistant',
    ]);
    expect(reopened.latestPrompt, 'Check this slice');
    expect(reopened.selectedScopeSnapshot?.sliceId, 'slice-43');
    expect(reopened.messages.last.action, 'openPublishReview');
    expect(reopened.messages[1].text, 'Checks passed: 6 of 6.');
  });

  test('records lifecycle messages and scope snapshots in event order',
      () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
    );
    await history.add(session('chat', DateTime(2026, 1, 1)));
    const scope = LocalPromptSelectedScopeSnapshot(
      repositoryPath: r'C:\work\otto',
      branch: 'main',
      workingSnapshotFingerprint: 'snapshot',
      sliceId: 'slice-43',
      hunkFingerprints: ['hunk-1'],
    );

    await Future.wait([
      history.recordLifecycleEvent(
        'chat',
        const AgentChatLifecycleEvent(
          kind: AgentChatLifecycleKind.scopeSelected,
          message:
              LocalPromptMessage(role: 'assistant', text: 'Slice selected.'),
          selectedScopeSnapshot: scope,
        ),
      ),
      history.recordLifecycleEvent(
        'chat',
        const AgentChatLifecycleEvent(
          kind: AgentChatLifecycleKind.checksStarted,
          message:
              LocalPromptMessage(role: 'assistant', text: 'Checks started.'),
        ),
      ),
    ]);

    final stored = (await history.load()).single;
    expect(stored.messages.map((message) => message.text), [
      session('chat', DateTime(2026, 1, 1)).prompt,
      'Slice selected.',
      'Checks started.',
    ]);
    expect(stored.selectedScopeSnapshot?.sliceId, 'slice-43');
  });

  test('legacy diff arrays become compact, stable fingerprints', () {
    final raw = '["private source ${'a' * 1100000}"]';
    final restored = LocalPromptSelectedScopeSnapshot.fromJson({
      'workingSnapshotFingerprint': raw,
      'hunkFingerprints': [raw],
      'repositoryPath': 'repo',
      'branch': 'main',
      'sliceId': 'one',
    })!;
    expect(restored.workingSnapshotFingerprint, hasLength(71));
    expect(restored.hunkFingerprints.single, scopeFingerprint(raw));
    expect(restored.toJson().toString(), isNot(contains('private source')));
    expect(scopeFingerprint(restored.workingSnapshotFingerprint),
        scopeFingerprint(raw));
    expect(scopeFingerprint('["changed"]'), isNot(scopeFingerprint(raw)));
  });

  test('persists and clears only the selected scope snapshot', () async {
    final history = LocalPromptSessionHistory(
      directoryProvider: () async => directory,
    );
    await history.add(session('current', DateTime(2026, 1, 1)));
    const scope = LocalPromptSelectedScopeSnapshot(
      repositoryPath: r'C:\work\otto',
      branch: 'main',
      workingSnapshotFingerprint: '["repo", "snapshot"]',
      sliceId: 'slice-43',
      hunkFingerprints: ['file-a:hunk-1', 'file-b:hunk-2'],
    );

    await history.updateSelectedScopeSnapshot('current', scope);
    final loaded = (await history.load()).single;
    expect(loaded.selectedScopeSnapshot?.repositoryPath, r'C:\work\otto');
    expect(loaded.selectedScopeSnapshot?.branch, 'main');
    expect(loaded.selectedScopeSnapshot?.workingSnapshotFingerprint,
        scopeFingerprint('["repo", "snapshot"]'));
    expect(loaded.selectedScopeSnapshot?.sliceId, 'slice-43');
    expect(loaded.selectedScopeSnapshot?.hunkFingerprints,
        ['file-a:hunk-1', 'file-b:hunk-2']);
    expect(loaded.messages, isEmpty);

    await history.updateSelectedScopeSnapshot('current', null);
    expect((await history.load()).single.selectedScopeSnapshot, isNull);
  });

  test('ignores malformed or legacy selected scope metadata', () {
    final legacy = session('old', DateTime(2026, 1, 1)).toJson();
    expect(LocalPromptSession.fromJson(legacy)?.selectedScopeSnapshot, isNull);
    final malformed = session('bad', DateTime(2026, 1, 1)).toJson()
      ..['selectedScopeSnapshot'] = {'sliceId': 'incomplete'};
    expect(
        LocalPromptSession.fromJson(malformed)?.selectedScopeSnapshot, isNull);
  });
}
