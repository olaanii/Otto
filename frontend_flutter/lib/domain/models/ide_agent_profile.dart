/// Information about an AI agent active in the developer's workspace
/// (e.g., Claude Code, Cursor Composer, Cline, Roo Code, Copilot).
class IdeAgentProfile {
  final String id;
  final String name;
  final String description;
  final String colorHex;
  final String iconKey;
  final String? pendingWorkspace;
  final List<String> activeFiles;
  final String? currentPrompt;
  final bool isActive;
  final String status;
  final DateTime? lastActiveAt;

  bool get isAwaitingConfirmation => status == 'awaiting_confirmation';

  const IdeAgentProfile({
    required this.id,
    required this.name,
    required this.description,
    required this.colorHex,
    required this.iconKey,
    this.pendingWorkspace,
    this.activeFiles = const [],
    this.currentPrompt,
    this.isActive = false,
    this.status = 'idle',
    this.lastActiveAt,
  });

  IdeAgentProfile copyWith({
    String? id,
    String? name,
    String? description,
    String? colorHex,
    String? iconKey,
    String? pendingWorkspace,
    List<String>? activeFiles,
    String? currentPrompt,
    bool? isActive,
    String? status,
    DateTime? lastActiveAt,
  }) {
    return IdeAgentProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      colorHex: colorHex ?? this.colorHex,
      iconKey: iconKey ?? this.iconKey,
      pendingWorkspace: pendingWorkspace ?? this.pendingWorkspace,
      activeFiles: activeFiles ?? this.activeFiles,
      currentPrompt: currentPrompt ?? this.currentPrompt,
      isActive: isActive ?? this.isActive,
      status: status ?? this.status,
      lastActiveAt: lastActiveAt ?? this.lastActiveAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'colorHex': colorHex,
        'iconKey': iconKey,
        'pendingWorkspace': pendingWorkspace,
        'activeFiles': activeFiles,
        'currentPrompt': currentPrompt,
        'isActive': isActive,
        'status': status,
        'lastActiveAt': lastActiveAt?.toIso8601String(),
      };

  factory IdeAgentProfile.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? 'agent').toLowerCase();
    final name = json['name'] as String? ?? id;
    final rawStatus = json['status'] as String? ?? '';
    final isConn = json['connected'] == true || json['isActive'] == true || rawStatus == 'watching_realtime';
    final resolvedStatus = rawStatus.isNotEmpty ? rawStatus : (isConn ? 'watching_realtime' : 'idle');
    String desc = json['description'] as String? ?? '';
    String color = json['colorHex'] as String? ?? '#4285F4';
    if (id.contains('antigravity')) {
      desc = desc.isNotEmpty ? desc : 'Agent-first IDE & autonomous commit daemon';
      color = '#4285F4';
    } else if (id.contains('cursor')) {
      desc = desc.isNotEmpty ? desc : 'AI-first code editor & Composer';
      color = '#00D8A5';
    } else if (id.contains('claude')) {
      desc = desc.isNotEmpty ? desc : 'Anthropic Claude Code CLI';
      color = '#D97757';
    } else if (id.contains('vscode') || id.contains('code')) {
      desc = desc.isNotEmpty ? desc : 'Visual Studio Code & Copilot';
      color = '#007ACC';
    }
    return IdeAgentProfile(
      id: id,
      name: name,
      description: desc,
      colorHex: color,
      iconKey: json['iconKey'] as String? ?? id,
      pendingWorkspace: json['pendingWorkspace'] as String?,
      activeFiles: (json['activeFiles'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      currentPrompt: json['currentPrompt'] as String?,
      isActive: isConn,
      status: resolvedStatus,
      lastActiveAt: json['lastActiveAt'] != null ? DateTime.tryParse(json['lastActiveAt'] as String) : null,
    );
  }

  static List<IdeAgentProfile> get defaults => const [
        IdeAgentProfile(
          id: 'antigravity',
          name: 'Google Antigravity',
          description: 'Agent-first IDE & autonomous commit daemon',
          colorHex: '#4285F4',
          iconKey: 'antigravity',
        ),
        IdeAgentProfile(
          id: 'cursor',
          name: 'Cursor',
          description: 'AI code editor & Composer',
          colorHex: '#00D8A5',
          iconKey: 'cursor',
        ),
        IdeAgentProfile(
          id: 'vscode',
          name: 'VS Code',
          description: 'Visual Studio Code & Copilot',
          colorHex: '#007ACC',
          iconKey: 'vscode',
        ),
        IdeAgentProfile(
          id: 'claude_code',
          name: 'Claude Code',
          description: 'Anthropic coding agent in your terminal',
          colorHex: '#D97757',
          iconKey: 'claude',
        ),
      ];
}

/// Returns the supported connector catalog with live daemon state overlaid.
/// Disconnected connectors remain available when another editor is active.
List<IdeAgentProfile> mergeIdeAgentProfiles(
  Iterable<IdeAgentProfile> reported, {
  List<IdeAgentProfile>? catalog,
}) {
  final profilesById = <String, IdeAgentProfile>{};
  for (final profile in catalog ?? IdeAgentProfile.defaults) {
    profilesById[profile.id] = profile;
  }
  for (final profile in reported) {
    profilesById[profile.id] = profile;
  }
  return profilesById.values.toList(growable: false);
}
