/// API and SSE endpoints connecting the Otto Flutter multiplatform client
/// to the Otto local daemon and Express server.
class ApiEndpoints {
  const ApiEndpoints._();

  static const String defaultBaseUrl = 'http://localhost:3000';
  static const String defaultSseStreamUrl = '$defaultBaseUrl$events';
  static const Set<String> _loopbackHosts = {
    'localhost',
    '127.0.0.1',
    '::1',
    '[::1]',
  };

  static String _baseUrl = defaultBaseUrl;
  static String _daemonNonce = '';

  /// Active daemon base URL (resolved from daemon lockfile when available).
  static String get baseUrl => _baseUrl;

  /// Active daemon SSE stream URL derived from [baseUrl].
  static String get sseStreamUrl => '$_baseUrl$events';

  /// Active `X-Otto-Nonce` token read from the daemon lockfile, if present.
  static String get daemonNonce => _daemonNonce;

  /// Validates that [rawUrl] is an HTTP(S) loopback URL without embedded
  /// credentials and returns its normalized origin, or `null` if rejected.
  static String? sanitizeLoopbackUrl(String? rawUrl) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty) return null;

    final host = uri.host.toLowerCase();
    if (host.isEmpty || !_loopbackHosts.contains(host)) return null;

    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return null;
    }

    return Uri(
      scheme: scheme,
      host: host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  /// Updates runtime [baseUrl], [sseStreamUrl], and [daemonNonce] from daemon
  /// lockfile fields. Non-loopback URLs are rejected; a valid loopback [port]
  /// fallback (`http://127.0.0.1:<port>`) is used when present.
  static bool configureFromLockfile({
    String? url,
    int? port,
    String? nonce,
  }) {
    final safeUrl = sanitizeLoopbackUrl(url);
    String? resolved;
    if (safeUrl != null) {
      resolved = safeUrl;
    } else if (port != null && port >= 1 && port <= 65535) {
      resolved = 'http://127.0.0.1:$port';
    }

    if (resolved == null) {
      return false;
    }

    _baseUrl = resolved;
    _daemonNonce = (nonce ?? '').trim();
    return true;
  }

  /// Resets runtime endpoint overrides back to [defaultBaseUrl].
  static void resetRuntimeConfig() {
    _baseUrl = defaultBaseUrl;
    _daemonNonce = '';
  }

  // Standardized Core Endpoints
  static const String health = '/api/health';
  static const String state = '/api/state';
  static const String analyzeDiff = '/api/git/analyze';
  static const String pushStack = '/api/git/push-stack';
  static const String publishLocalCommit = '/api/git/publish-local-commit';
  static const String reviewLocalPr = '/api/git/review-local-pr';
  static const String deleteBranch = '/api/git/delete-branch';
  static const String discardWorktree = '/api/git/discard-worktree';
  static const String workspaceSwitchBranch = '/api/workspace/switch-branch';
  static const String splitCommit = '/api/git/split';
  static const String rebase = '/api/git/rebase';
  static const String refineStack = '/api/ai/refine-stack';
  static const String events = '/api/events';
  static const String providers = '/api/llm/providers';
  static const String syncStatus = '/api/github/sync-status';
  static const String syncNow = '/api/github/sync-now';

  // Auth & Session (wired to actual backend routes)
  static const String antigravityConnect = '/api/antigravity/connect';
  static const String antigravityStatus = '/api/antigravity/status';
  static const String antigravitySignout = '/api/antigravity/signout';

  // Clerk & RFC 8252 PKCE OAuth Auth Endpoints
  static const String authLogin = '/auth/login';
  static const String clerkVerify = '/auth/clerk-verify';
  static const String clerkSession = '/auth/session';
  static const String clerkSignOut = '/auth/signout';

  // Real Integrations
  static const String githubConnect = '/api/github/connect';
  static const String githubDisconnect = '/api/github/disconnect';
  static const String githubUser = '/api/github/user';
  static const String workspaceOpen = '/api/workspace/open';
  static const String workspaceRecent = '/api/workspace/recent';
  static const String agentsConnect = '/api/agents/connect';
  static const String agentsConfirm = '/api/agents/confirm';
  static const String agentsDisconnect = '/api/agents/disconnect';
  static const String agentsDiscoveredProjects =
      '/api/agents/discovered-projects';
  static const String llmConfigure = '/api/llm/configure';
  static const String llmTestConnection = '/api/llm/test-connection';
  static const String llmCommitMessage = '/llm/commit-message';

  // Compatibility aliases
  static const String workspaceState = state;
  static const String rawDiff = analyzeDiff;
  static const String sliceDiff = analyzeDiff;
  static const String createCommit = '/api/git/commit';
  static const String rebaseStack = rebase;
  static const String llmRefineStack = refineStack;
  static const String llmProviders = providers;
  static const String llmStreamGenerate = '/api/llm/generate-stream';
  static const String llmChat = '/api/llm/chat';

  // Auto-update endpoints
  static const String updatesStatus = '/api/updates/status';
  static const String updatesCheck = '/api/updates/check';
  static const String updatesApply = '/api/updates/apply';
}
