import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/constants/api_endpoints.dart';

void main() {
  tearDown(ApiEndpoints.resetRuntimeConfig);

  group('ApiEndpoints harmonization', () {
    test('standardized endpoints match Go daemon, Express server, and IDE extension contracts', () {
      expect(ApiEndpoints.health, '/api/health');
      expect(ApiEndpoints.state, '/api/state');
      expect(ApiEndpoints.analyzeDiff, '/api/git/analyze');
      expect(ApiEndpoints.pushStack, '/api/git/push-stack');
      expect(ApiEndpoints.splitCommit, '/api/git/split');
      expect(ApiEndpoints.rebase, '/api/git/rebase');
      expect(ApiEndpoints.refineStack, '/api/ai/refine-stack');
      expect(ApiEndpoints.events, '/api/events');
      expect(ApiEndpoints.providers, '/api/llm/providers');
      expect(ApiEndpoints.syncStatus, '/api/github/sync-status');
      expect(ApiEndpoints.syncNow, '/api/github/sync-now');
    });

    test('compatibility aliases are preserved', () {
      expect(ApiEndpoints.workspaceState, ApiEndpoints.state);
      expect(ApiEndpoints.rebaseStack, ApiEndpoints.rebase);
      expect(ApiEndpoints.llmRefineStack, ApiEndpoints.refineStack);
      expect(ApiEndpoints.llmProviders, ApiEndpoints.providers);
      expect(ApiEndpoints.sseStreamUrl, 'http://localhost:3000/api/events');
    });
  });

  group('ApiEndpoints runtime lockfile resolution', () {
    test('sanitizeLoopbackUrl accepts valid loopback origins and strips path/trailing slash', () {
      expect(
        ApiEndpoints.sanitizeLoopbackUrl('http://127.0.0.1:45123/'),
        'http://127.0.0.1:45123',
      );
      expect(
        ApiEndpoints.sanitizeLoopbackUrl('http://localhost:4100/extra/path'),
        'http://localhost:4100',
      );
      expect(
        ApiEndpoints.sanitizeLoopbackUrl('https://127.0.0.1:8443'),
        'https://127.0.0.1:8443',
      );
      expect(
        ApiEndpoints.sanitizeLoopbackUrl('http://[::1]:5050/'),
        'http://[::1]:5050',
      );
    });

    test('sanitizeLoopbackUrl rejects non-loopback hosts, userinfo, and invalid schemes or ports', () {
      expect(ApiEndpoints.sanitizeLoopbackUrl('https://evil.example.com:3000'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl('http://192.168.1.50:3000'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl('http://user:pass@localhost:3000'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl('ftp://localhost:3000'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl('localhost:3000'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl('http://localhost:0'), isNull);
      expect(ApiEndpoints.sanitizeLoopbackUrl(''), isNull);
    });

    test('configureFromLockfile updates baseUrl, sseStreamUrl, and daemonNonce', () {
      final applied = ApiEndpoints.configureFromLockfile(
        url: 'http://127.0.0.1:48123/',
        port: 48123,
        nonce: '  secret-nonce-1  ',
      );

      expect(applied, isTrue);
      expect(ApiEndpoints.baseUrl, 'http://127.0.0.1:48123');
      expect(ApiEndpoints.sseStreamUrl, 'http://127.0.0.1:48123/api/events');
      expect(ApiEndpoints.daemonNonce, 'secret-nonce-1');

      ApiEndpoints.resetRuntimeConfig();
      expect(ApiEndpoints.baseUrl, 'http://localhost:3000');
      expect(ApiEndpoints.sseStreamUrl, 'http://localhost:3000/api/events');
      expect(ApiEndpoints.daemonNonce, '');
    });

    test('configureFromLockfile rejects non-loopback URL without valid port and falls back safely when port is valid', () {
      final rejected = ApiEndpoints.configureFromLockfile(
        url: 'https://evil.example.com:3000',
        nonce: 'evil-nonce',
      );
      expect(rejected, isFalse);
      expect(ApiEndpoints.baseUrl, 'http://localhost:3000');
      expect(ApiEndpoints.daemonNonce, '');

      final safeFallback = ApiEndpoints.configureFromLockfile(
        url: 'https://evil.example.com:3000',
        port: 5123,
        nonce: 'safe-nonce',
      );
      expect(safeFallback, isTrue);
      expect(ApiEndpoints.baseUrl, 'http://127.0.0.1:5123');
      expect(ApiEndpoints.sseStreamUrl, 'http://127.0.0.1:5123/api/events');
      expect(ApiEndpoints.daemonNonce, 'safe-nonce');
    });
  });
}
