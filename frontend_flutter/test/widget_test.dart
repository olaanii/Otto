import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/app.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';

class _InMemorySecureStorage implements SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<void> clearAll() async => _store.clear();

  @override
  Future<void> clearSession() async {
    _store.remove(SecureStorageService.keyClerkToken);
    _store.remove(SecureStorageService.keyClerkJwt);
    _store.remove(SecureStorageService.keyUserId);
  }

  @override
  Future<void> delete(String key) async => _store.remove(key);

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;
}

class _StubHttpAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    Object payload;
    if (path.contains('/api/llm/providers')) {
      payload = {'ok': true, 'providers': <dynamic>[], 'localClis': <dynamic>[]};
    } else if (path.contains('/api/github/sync-status')) {
      payload = {'connected': false, 'owner': '', 'repo': '', 'activeBranch': 'main'};
    } else if (path.contains('/api/git/analyze')) {
      payload = {'ok': true, 'diff': '', 'commits': <dynamic>[]};
    } else {
      payload = {
        'ok': true,
        'daemonActive': true,
        'stagedAtomicStack': <dynamic>[],
        'pushedStack': <dynamic>[],
        'workingTreeHunks': <dynamic>[],
        'githubConfig': {'defaultBranch': 'main', 'connected': false},
      };
    }

    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  testWidgets('OttoApp smoke test renders authenticated or login UI', (WidgetTester tester) async {
    final storage = _InMemorySecureStorage();
    final apiClient = ApiClient(secureStorage: storage, baseUrl: 'http://127.0.0.1:3000');
    apiClient.dio.httpClientAdapter = _StubHttpAdapter();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(apiClient),
        ],
        child: const OttoApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
