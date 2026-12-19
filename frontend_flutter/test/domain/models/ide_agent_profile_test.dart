import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/domain/models/ide_agent_profile.dart';

void main() {
  test('offers Claude Code as a local CLI activity connector', () {
    final claude = IdeAgentProfile.defaults.singleWhere(
      (profile) => profile.id == 'claude_code',
    );

    expect(claude.name, 'Claude Code');
    expect(claude.iconKey, 'claude');
    expect(claude.isActive, isFalse);
  });

  test('merges live status into the full connector catalog', () {
    final antigravity = IdeAgentProfile.fromJson({
      'id': 'antigravity',
      'name': 'Google Antigravity',
      'connected': true,
      'status': 'watching_realtime',
      'pendingWorkspace': r'C:\work\otto',
    });

    final merged = mergeIdeAgentProfiles([antigravity]);
    final byId = {for (final profile in merged) profile.id: profile};

    expect(merged.map((profile) => profile.id), [
      'antigravity',
      'cursor',
      'vscode',
      'claude_code',
    ]);
    expect(byId['antigravity']!.isActive, isTrue);
    expect(byId['claude_code']!.isActive, isFalse);
    expect(byId['claude_code']!.name, 'Claude Code');
  });

  test('preserves daemon-only connectors after built-ins', () {
    const custom = IdeAgentProfile(
      id: 'custom_agent',
      name: 'Custom agent',
      description: 'Local connector',
      colorHex: '#ffffff',
      iconKey: 'terminal',
    );

    final merged = mergeIdeAgentProfiles([custom]);

    expect(merged.last.id, 'custom_agent');
    expect(merged, hasLength(IdeAgentProfile.defaults.length + 1));
  });

  test('parses live activity reported by the local daemon', () {
    final timestamp = DateTime.utc(2026, 12, 18, 8, 30);
    final profile = IdeAgentProfile.fromJson({
      'id': 'vscode',
      'name': 'VS Code',
      'connected': true,
      'status': 'working',
      'currentPrompt': 'Refactor the parser and run its focused checks',
      'activeFiles': ['lib/parser.dart', 'test/parser_test.dart'],
      'lastActiveAt': timestamp.toIso8601String(),
    });

    expect(profile.isActive, isTrue);
    expect(profile.status, 'working');
    expect(profile.currentPrompt,
        'Refactor the parser and run its focused checks');
    expect(profile.activeFiles, ['lib/parser.dart', 'test/parser_test.dart']);
    expect(profile.lastActiveAt, timestamp);
  });

  test('parses Claude Code activity without prompt text', () {
    final profile = IdeAgentProfile.fromJson({
      'id': 'claude_code',
      'name': 'Claude Code',
      'connected': true,
      'status': 'working',
      'activeFiles': ['lib/parser.dart'],
    });

    expect(profile.isActive, isTrue);
    expect(profile.activeFiles, ['lib/parser.dart']);
    expect(profile.currentPrompt, isNull);
    expect(profile.colorHex, '#D97757');
  });
}
