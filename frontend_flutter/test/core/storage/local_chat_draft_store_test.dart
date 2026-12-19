import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_chat_draft_store.dart';

void main() {
  late Directory directory;
  late LocalChatDraftStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('otto-chat-drafts-');
    store = LocalChatDraftStore(directoryProvider: () async => directory);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('persists Unicode drafts by repository and conversation', () async {
    await store.save(r'C:\repo', 'session-a', 'Café 東京 ✓');
    await store.save(r'C:\repo', 'session-b', 'separate draft');

    final reopened =
        LocalChatDraftStore(directoryProvider: () async => directory);
    expect(await reopened.read(r'C:\repo', 'session-a'), 'Café 東京 ✓');
    expect(await reopened.read(r'C:\repo', 'session-b'), 'separate draft');
    expect(await reopened.read(r'C:\other', 'session-a'), isNull);
  });

  test('removes sent or cleared drafts', () async {
    await store.save('/repo', null, 'draft');
    await store.remove('/repo', null);

    expect(await store.read('/repo', null), isNull);
  });
}
