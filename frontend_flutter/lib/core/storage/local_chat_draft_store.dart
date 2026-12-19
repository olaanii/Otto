import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

typedef ChatDraftDirectoryProvider = Future<Directory> Function();

/// Stores unsent composer text on this computer, scoped to a repository/session.
/// API credentials and conversation messages are not part of this file.
class LocalChatDraftStore {
  LocalChatDraftStore({ChatDraftDirectoryProvider? directoryProvider})
      : _directoryProvider = directoryProvider ?? _defaultDirectory;

  final ChatDraftDirectoryProvider _directoryProvider;
  Future<void> _pendingWrite = Future<void>.value();

  Future<void> flush() => _pendingWrite;

  Future<void> save(
      String repositoryKey, String? sessionId, String text) async {
    final repository = repositoryKey.trim();
    final value = text;
    if (repository.isEmpty) return;
    await _serialize(() async {
      final drafts = await load();
      final key = _key(repository, sessionId);
      if (value.isEmpty) {
        drafts.remove(key);
      } else {
        drafts[key] = {
          'repository': repository,
          'sessionId': sessionId,
          'text': value,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
      }
      // Bound local recovery data while keeping the most recent drafts.
      final ordered = drafts.values.toList()
        ..sort((a, b) =>
            (b['updatedAt'] as String).compareTo(a['updatedAt'] as String));
      final bounded = ordered.take(100).toList(growable: false);
      final directory = await _directoryProvider();
      await directory.create(recursive: true);
      final file = File(p.join(directory.path, 'chat_drafts.json'));
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(jsonEncode(bounded), flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    });
  }

  Future<String?> read(String repositoryKey, String? sessionId) async {
    final key = _key(repositoryKey, sessionId);
    final drafts = await load();
    return (drafts[key]?['text'] as String?)?.isEmpty == true
        ? null
        : drafts[key]?['text'] as String?;
  }

  Future<void> remove(String repositoryKey, String? sessionId) =>
      save(repositoryKey, sessionId, '');

  Future<Map<String, Map<String, Object?>>> load() async {
    final directory = await _directoryProvider();
    final file = File(p.join(directory.path, 'chat_drafts.json'));
    if (!await file.exists()) return {};
    if ((await file.length()) > 256 * 1024) {
      throw const FormatException('Saved chat drafts are too large.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      throw const FormatException('Saved chat drafts are malformed.');
    }
    final result = <String, Map<String, Object?>>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final draft = Map<String, Object?>.from(item);
      final repository = draft['repository']?.toString() ?? '';
      final text = draft['text']?.toString() ?? '';
      if (repository.isEmpty || text.isEmpty) continue;
      result[_key(repository, draft['sessionId']?.toString())] = draft;
    }
    return result;
  }

  Future<void> _serialize(Future<void> Function() action) {
    final result = _pendingWrite.then((_) => action());
    _pendingWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static String _key(String repository, String? sessionId) =>
      jsonEncode([repository, sessionId]);

  static Future<Directory> _defaultDirectory() async {
    final root = Platform.isWindows
        ? (Platform.environment['LOCALAPPDATA'] ??
            Platform.environment['APPDATA'])
        : Platform.isMacOS
            ? p.join(Platform.environment['HOME'] ?? Directory.current.path,
                'Library', 'Application Support')
            : (Platform.environment['XDG_DATA_HOME'] ??
                p.join(Platform.environment['HOME'] ?? Directory.current.path,
                    '.local', 'share'));
    if (root == null || root.trim().isEmpty) {
      throw StateError('Could not locate the current user app data directory.');
    }
    return Directory(p.join(root, 'Otto'));
  }
}
