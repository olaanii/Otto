import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

typedef SessionDirectoryProvider = Future<Directory> Function();

/// Legacy fingerprints were JSON arrays containing complete diff lines.
/// Compact those on read and write without hashing a saved digest twice.
String scopeFingerprint(String value) => value.startsWith('[')
    ? 'sha256:${sha256.convert(utf8.encode(value))}'
    : value;

class LocalPromptMessage {
  const LocalPromptMessage({
    required this.text,
    this.role = 'user',
    this.createdAt,
    this.action,
  });

  final String role;
  final String text;
  final DateTime? createdAt;
  final String? action;

  bool get isPlanRequest =>
      role == 'user' &&
      !(action?.startsWith('chat:') ?? false) &&
      action != 'publishHandoffRequest' &&
      action != 'localQuestion';

  static bool requestsPublication(String text) =>
      RegExp(r'^(please\s+)?(push|publish|merge|force push)\b',
              caseSensitive: false)
          .hasMatch(text.trim());

  Map<String, Object?> toJson() => {
        'role': role,
        'text': text,
        if (createdAt != null)
          'createdAt': createdAt!.toUtc().toIso8601String(),
        if (action != null) 'action': action,
      };

  static LocalPromptMessage? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final text = json['text']?.toString() ?? '';
    if (text.trim().isEmpty) return null;
    return LocalPromptMessage(
      role: switch (json['role']?.toString()) {
        'assistant' => 'assistant',
        'system' => 'system',
        _ => 'user',
      },
      text: text,
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toLocal(),
      action: json['action']?.toString(),
    );
  }
}

/// A durable description of the selected slice when a prompt session was
/// last reviewed. It contains fingerprints rather than chat content or a
/// cached proposal, so reopen can only restore the scope after re-analysis
/// confirms an exact match against the live repository.
class LocalPromptSelectedScopeSnapshot {
  const LocalPromptSelectedScopeSnapshot({
    required this.repositoryPath,
    required this.branch,
    required this.workingSnapshotFingerprint,
    required this.sliceId,
    required this.hunkFingerprints,
  });

  final String repositoryPath;
  final String branch;
  final String workingSnapshotFingerprint;
  final String sliceId;
  final List<String> hunkFingerprints;

  Map<String, Object?> toJson() => {
        'repositoryPath': repositoryPath,
        'branch': branch,
        'workingSnapshotFingerprint':
            scopeFingerprint(workingSnapshotFingerprint),
        'sliceId': sliceId,
        'hunkFingerprints': hunkFingerprints.map(scopeFingerprint).toList(),
      };

  static LocalPromptSelectedScopeSnapshot? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final repositoryPath = json['repositoryPath']?.toString().trim() ?? '';
    final branch = json['branch']?.toString().trim() ?? '';
    final snapshot =
        json['workingSnapshotFingerprint']?.toString().trim() ?? '';
    final sliceId = json['sliceId']?.toString().trim() ?? '';
    final rawFingerprints = json['hunkFingerprints'];
    if (repositoryPath.isEmpty ||
        branch.isEmpty ||
        snapshot.isEmpty ||
        sliceId.isEmpty ||
        rawFingerprints is! List ||
        rawFingerprints.isEmpty) {
      return null;
    }
    final fingerprints = rawFingerprints
        .map((fingerprint) => fingerprint?.toString() ?? '')
        .toList(growable: false);
    if (fingerprints.any((fingerprint) => fingerprint.isEmpty)) return null;
    return LocalPromptSelectedScopeSnapshot(
      repositoryPath: repositoryPath,
      branch: branch,
      workingSnapshotFingerprint: scopeFingerprint(snapshot),
      sliceId: sliceId,
      hunkFingerprints: fingerprints.map(scopeFingerprint).toList(),
    );
  }
}

/// A real planner lifecycle result that may be recorded in Otto's transcript.
/// Text is supplied by the producing operation, never inferred from prompt text.
enum AgentChatLifecycleKind {
  analysisStarted,
  analysisCompleted,
  analysisFailed,
  scopeSelected,
  checksStarted,
  checksCompleted,
  checksStopped,
  snapshotChanged,
  commitCreated,
  commitFailed,
}

class AgentChatLifecycleEvent {
  const AgentChatLifecycleEvent({
    required this.kind,
    required this.message,
    this.selectedScopeSnapshot,
  });

  final AgentChatLifecycleKind kind;
  final LocalPromptMessage message;
  final LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot;
}

/// A locally saved Otto conversation that can be reopened against its repository.
class LocalPromptSession {
  const LocalPromptSession({
    required this.id,
    required this.prompt,
    required this.repositoryPath,
    required this.repositoryName,
    required this.branch,
    required this.createdAt,
    this.messages = const [],
    this.selectedScopeSnapshot,
  });

  final String id;
  final String prompt;
  final String repositoryPath;
  final String repositoryName;
  final String branch;
  final DateTime createdAt;
  final List<LocalPromptMessage> messages;
  final LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot;

  String get latestPlan => messages.isEmpty
      ? prompt
      : messages.where((message) => message.isPlanRequest).lastOrNull?.text ??
          '';

  String get latestPrompt => latestPlan.isEmpty ? prompt : latestPlan;

  LocalPromptSession copyWith({
    List<LocalPromptMessage>? messages,
    LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot,
    bool clearSelectedScopeSnapshot = false,
  }) =>
      LocalPromptSession(
        id: id,
        prompt: prompt,
        repositoryPath: repositoryPath,
        repositoryName: repositoryName,
        branch: branch,
        createdAt: createdAt,
        messages: messages ?? this.messages,
        selectedScopeSnapshot: clearSelectedScopeSnapshot
            ? null
            : selectedScopeSnapshot ?? this.selectedScopeSnapshot,
      );

  String get title {
    var source = prompt;
    if (prompt.trim().toLowerCase() == '/watch') {
      final followUp = messages
          .where((message) =>
              message.role == 'user' &&
              message.text.trim().isNotEmpty &&
              !message.text.trimLeft().startsWith('/'))
          .firstOrNull;
      if (followUp == null) {
        final time = createdAt.toLocal();
        String two(int value) => value.toString().padLeft(2, '0');
        return 'Live grouping · ${two(time.hour)}:${two(time.minute)}';
      }
      source = followUp.text;
    }
    final firstLine = source
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => 'New session');
    return firstLine.length <= 52
        ? firstLine
        : '${firstLine.substring(0, 49)}…';
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'prompt': prompt,
        'repositoryPath': repositoryPath,
        'repositoryName': repositoryName,
        'branch': branch,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'messages': messages.map((message) => message.toJson()).toList(),
        if (selectedScopeSnapshot != null)
          'selectedScopeSnapshot': selectedScopeSnapshot!.toJson(),
      };

  static LocalPromptSession? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final id = json['id']?.toString().trim() ?? '';
    final prompt = json['prompt']?.toString() ?? '';
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    if (id.isEmpty || prompt.trim().isEmpty || createdAt == null) return null;
    return LocalPromptSession(
      id: id,
      prompt: prompt,
      repositoryPath: json['repositoryPath']?.toString() ?? '',
      repositoryName: json['repositoryName']?.toString() ?? '',
      branch: json['branch']?.toString() ?? '',
      createdAt: createdAt.toLocal(),
      messages: (json['messages'] as List<dynamic>? ?? const [])
          .map(LocalPromptMessage.fromJson)
          .whereType<LocalPromptMessage>()
          .toList(growable: false),
      selectedScopeSnapshot: LocalPromptSelectedScopeSnapshot.fromJson(
          json['selectedScopeSnapshot']),
    );
  }
}

/// Stores Otto-owned conversation transcripts in the current user's app data folder.
class LocalPromptSessionHistory {
  LocalPromptSessionHistory({
    SessionDirectoryProvider? directoryProvider,
    this.maxEntries = 100,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory;

  final SessionDirectoryProvider _directoryProvider;
  final int maxEntries;
  static const _maxBytes = 1024 * 1024;
  Future<void> _pendingWrite = Future<void>.value();

  // A chat turn and a check result can arrive together. Serialize the entire
  // read-modify-write operation so neither overwrites the other.
  Future<List<LocalPromptSession>> _update(
      Future<List<LocalPromptSession>> Function() change) {
    final result = _pendingWrite.then((_) => change());
    _pendingWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _save(List<LocalPromptSession> sessions) async {
    final bytes =
        utf8.encode(jsonEncode(sessions.map((s) => s.toJson()).toList()));
    if (bytes.length > _maxBytes) {
      throw const FormatException(
          'Session history is full. No messages were overwritten.');
    }
    final file = await _historyFile();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
  }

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

  Future<File> _historyFile() async {
    final directory = await _directoryProvider();
    await directory.create(recursive: true);
    return File(p.join(directory.path, 'prompt_sessions.json'));
  }

  Future<List<LocalPromptSession>> load() async {
    final file = await _historyFile();
    if (!await file.exists()) return const [];
    final stat = await file.stat();
    if (stat.size > _maxBytes) {
      throw const FormatException('Saved session history is too large.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      throw const FormatException('Saved session history is malformed.');
    }
    return decoded
        .map(LocalPromptSession.fromJson)
        .whereType<LocalPromptSession>()
        .toList(growable: false)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<List<LocalPromptSession>> add(LocalPromptSession session) =>
      _update(() async {
        final current = await load();
        final updated = [
          session,
          for (final entry in current)
            if (entry.id != session.id) entry,
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final bounded = updated.take(maxEntries.clamp(1, 500).toInt()).toList();
        await _save(bounded);
        return bounded;
      });

  Future<List<LocalPromptSession>> appendUserMessage(
    String sessionId,
    String prompt,
  ) =>
      appendMessage(sessionId, LocalPromptMessage(text: prompt));

  Future<List<LocalPromptSession>> appendMessage(
    String sessionId,
    LocalPromptMessage message, {
    LocalPromptMessage? reply,
  }) =>
      _update(() async {
        final normalized = message.text.trim();
        if (normalized.isEmpty) return load();
        final current = await load();
        var found = false;
        final updated = <LocalPromptSession>[];
        for (final session in current) {
          if (session.id == sessionId) {
            found = true;
            updated.add(session.copyWith(
              messages: [
                if (session.messages.isEmpty)
                  LocalPromptMessage(text: session.prompt, role: 'user'),
                ...session.messages,
                LocalPromptMessage(
                  text: normalized,
                  role: message.role,
                  createdAt: message.createdAt ?? DateTime.now(),
                  action: message.action,
                ),
                if (reply != null) reply,
              ],
              clearSelectedScopeSnapshot: message.isPlanRequest,
            ));
          } else {
            updated.add(session);
          }
        }
        if (!found) {
          throw StateError(
              'The selected prompt session is no longer available.');
        }
        await _save(updated);
        return updated;
      });

  /// Appends one planner event and its optional selected scope atomically.
  /// Concurrent lifecycle events therefore keep their transcript order even
  /// when one event also persists scope metadata.
  Future<List<LocalPromptSession>> recordLifecycleEvent(
    String sessionId,
    AgentChatLifecycleEvent event,
  ) =>
      _update(() async {
        final text = event.message.text.trim();
        final current = await load();
        var found = false;
        final updated = <LocalPromptSession>[];
        for (final session in current) {
          if (session.id != sessionId) {
            updated.add(session);
            continue;
          }
          found = true;
          updated.add(session.copyWith(
            messages: text.isEmpty
                ? session.messages
                : [
                    if (session.messages.isEmpty)
                      LocalPromptMessage(text: session.prompt, role: 'user'),
                    ...session.messages,
                    LocalPromptMessage(
                      text: text,
                      role: event.message.role,
                      createdAt: event.message.createdAt ?? DateTime.now(),
                      action: event.message.action,
                    ),
                  ],
            selectedScopeSnapshot: event.selectedScopeSnapshot,
            clearSelectedScopeSnapshot: event.selectedScopeSnapshot == null &&
                event.message.isPlanRequest,
          ));
        }
        if (!found) {
          throw StateError(
              'The selected prompt session is no longer available.');
        }
        await _save(updated);
        return updated;
      });

  Future<List<LocalPromptSession>> updateSelectedScopeSnapshot(
    String sessionId,
    LocalPromptSelectedScopeSnapshot? selectedScopeSnapshot,
  ) =>
      _update(() async {
        final current = await load();
        var found = false;
        final updated = <LocalPromptSession>[];
        for (final session in current) {
          if (session.id == sessionId) {
            found = true;
            updated.add(session.copyWith(
              selectedScopeSnapshot: selectedScopeSnapshot,
              clearSelectedScopeSnapshot: selectedScopeSnapshot == null,
            ));
          } else {
            updated.add(session);
          }
        }
        if (!found) {
          throw StateError(
              'The selected prompt session is no longer available.');
        }
        await _save(updated);
        return updated;
      });
}
