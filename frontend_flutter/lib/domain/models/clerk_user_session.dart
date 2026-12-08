/// Represents a local AI agent CLI/account bound to the authenticated user's email.
class LinkedAgentAccount {
  final String agentId;
  final String name;
  final bool installed;
  final String? accountEmail;
  final bool emailMatched;
  final bool connected;
  final String? subscription;
  final String? model;

  const LinkedAgentAccount({
    required this.agentId,
    required this.name,
    this.installed = false,
    this.accountEmail,
    this.emailMatched = false,
    this.connected = false,
    this.subscription,
    this.model,
  });

  factory LinkedAgentAccount.fromJson(Map<String, dynamic> json) =>
      LinkedAgentAccount(
        agentId: json['agentId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        installed: json['installed'] as bool? ?? false,
        accountEmail: json['accountEmail'] as String?,
        emailMatched: json['emailMatched'] as bool? ?? false,
        connected: json['connected'] as bool? ?? false,
        subscription: json['subscription'] as String?,
        model: json['model'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'agentId': agentId,
        'name': name,
        'installed': installed,
        'accountEmail': accountEmail,
        'emailMatched': emailMatched,
        'connected': connected,
        'subscription': subscription,
        'model': model,
      };
}

/// Represents the active authenticated session managed by Clerk Auth.
class ClerkUserSession {
  final String userId;
  final String email;
  final String fullName;
  final String? avatarUrl;
  final String sessionToken;
  final String jwt;
  final DateTime expiresAt;
  final bool isGithubConnected;
  final String? githubUsername;
  final List<LinkedAgentAccount> linkedAgents;

  const ClerkUserSession({
    required this.userId,
    required this.email,
    required this.fullName,
    this.avatarUrl,
    required this.sessionToken,
    required this.jwt,
    required this.expiresAt,
    this.isGithubConnected = false,
    this.githubUsername,
    this.linkedAgents = const [],
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  LinkedAgentAccount? get primaryMatchedAgent {
    for (final agent in linkedAgents) {
      if (agent.emailMatched && agent.connected) return agent;
    }
    return null;
  }

  ClerkUserSession copyWith({
    String? userId,
    String? email,
    String? fullName,
    String? avatarUrl,
    String? sessionToken,
    String? jwt,
    DateTime? expiresAt,
    bool? isGithubConnected,
    String? githubUsername,
    List<LinkedAgentAccount>? linkedAgents,
  }) {
    return ClerkUserSession(
      userId: userId ?? this.userId,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      sessionToken: sessionToken ?? this.sessionToken,
      jwt: jwt ?? this.jwt,
      expiresAt: expiresAt ?? this.expiresAt,
      isGithubConnected: isGithubConnected ?? this.isGithubConnected,
      githubUsername: githubUsername ?? this.githubUsername,
      linkedAgents: linkedAgents ?? this.linkedAgents,
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'email': email,
        'fullName': fullName,
        'avatarUrl': avatarUrl,
        'sessionToken': sessionToken,
        'jwt': jwt,
        'expiresAt': expiresAt.toIso8601String(),
        'isGithubConnected': isGithubConnected,
        'githubUsername': githubUsername,
        'linkedAgents': linkedAgents.map((a) => a.toJson()).toList(),
      };

  factory ClerkUserSession.fromJson(Map<String, dynamic> json) {
    final rawAgents = json['linkedAgents'] as List<dynamic>? ?? const [];
    final agents = rawAgents
        .whereType<Map>()
        .map((e) => LinkedAgentAccount.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return ClerkUserSession(
      userId: json['userId'] as String? ?? '',
      email: json['email'] as String? ?? '',
      fullName: json['fullName'] as String? ?? 'Developer',
      avatarUrl: json['avatarUrl'] as String?,
      sessionToken: json['sessionToken'] as String? ?? '',
      jwt: json['jwt'] as String? ?? '',
      expiresAt: json['expiresAt'] != null
          ? DateTime.tryParse(json['expiresAt'] as String) ??
              DateTime.now().add(const Duration(days: 7))
          : DateTime.now().add(const Duration(days: 7)),
      isGithubConnected: json['isGithubConnected'] as bool? ?? false,
      githubUsername: json['githubUsername'] as String?,
      linkedAgents: agents,
    );
  }
}
