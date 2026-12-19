import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/constants/api_endpoints.dart';
import 'package:otto_frontend/core/errors/failure.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/network/sse_client.dart';
import 'package:otto_frontend/core/platform/daemon_supervisor.dart';
import 'package:otto_frontend/core/platform/tray_service.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/data/datasources/daemon_rest_datasource.dart';
import 'package:otto_frontend/data/datasources/daemon_sse_datasource.dart';
import 'package:otto_frontend/data/repositories/git_repository_impl.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/llm_provider_config.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _values = <String, String>{};

  _InMemorySecureStorage() : super(storage: const FlutterSecureStorage());

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> clearSession() async {
    _values.clear();
  }
}

void main() {
  tearDown(ApiEndpoints.resetRuntimeConfig);

  group('DaemonSupervisor lockfile & path discovery', () {
    test(
        'candidateExecutablePaths discovers bundled and dev paths without personal paths',
        () {
      final packaged = DaemonSupervisor.candidateExecutablePaths(
        executablePath: r'C:\Program Files\Otto\otto_frontend.exe',
        workingDirectory: r'C:\Program Files\Otto',
        operatingSystem: 'windows',
        environment: const <String, String>{},
      );

      expect(packaged.first, r'C:\Program Files\Otto\Otto.exe');
      expect(packaged, contains(r'C:\Program Files\Otto\daemon\Otto.exe'));
      expect(packaged,
          isNot(contains(r'C:\Program Files\Otto\otto_frontend.exe')));
      for (final path in packaged) {
        expect(path.toLowerCase(), isNot(contains('olani')));
        expect(path.toLowerCase(), isNot(contains(r'\users\')));
      }

      final devBuild = DaemonSupervisor.candidateExecutablePaths(
        executablePath:
            r'D:\workspace\Otto\frontend_flutter\build\windows\x64\runner\Release\otto_frontend.exe',
        workingDirectory: r'D:\workspace\Otto\frontend_flutter',
        operatingSystem: 'windows',
        environment: const <String, String>{},
      );
      expect(devBuild, contains(r'D:\workspace\Otto\Otto.exe'));
      expect(devBuild, contains(r'D:\workspace\Otto\dist\Otto.exe'));
    });

    test(
        'resolveLockfilePath and resolveLogFilePath match Windows LOCALAPPDATA layout',
        () {
      final lockPath = DaemonSupervisor.resolveLockfilePath(
        environment: const {'LOCALAPPDATA': r'D:\Users\dev\AppData\Local'},
        operatingSystem: 'windows',
      );
      expect(lockPath, r'D:\Users\dev\AppData\Local\Otto\daemon.json');

      final fallbackLockPath = DaemonSupervisor.resolveLockfilePath(
        environment: const {'USERPROFILE': r'D:\Users\alice'},
        operatingSystem: 'windows',
      );
      expect(
          fallbackLockPath, r'D:\Users\alice\AppData\Local\Otto\daemon.json');

      final logPath = DaemonSupervisor.resolveLogFilePath(
        environment: const {'LOCALAPPDATA': r'D:\Users\dev\AppData\Local'},
        operatingSystem: 'windows',
      );
      expect(logPath, r'D:\Users\dev\AppData\Local\Otto\logs\daemon.log');
    });

    test('parses valid lockfile URL, port, nonce, and pid into ApiEndpoints',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('otto-lockfile-');
      addTearDown(() => tmpDir.delete(recursive: true));
      final lockFile =
          File('${tmpDir.path}${Platform.pathSeparator}daemon.json');
      await lockFile.writeAsString(jsonEncode({
        'url': 'http://127.0.0.1:49201/',
        'port': 49201,
        'nonce': 'nonce-xyz-123',
        'pid': 8844,
      }));

      final supervisor =
          DaemonSupervisor.forTesting(lockfilePath: lockFile.path);
      final parsed = await supervisor.refreshEndpointsFromLockfile();

      expect(parsed, isNotNull);
      expect(parsed!.port, 49201);
      expect(parsed.pid, 8844);
      expect(parsed.nonce, 'nonce-xyz-123');
      expect(ApiEndpoints.baseUrl, 'http://127.0.0.1:49201');
      expect(ApiEndpoints.sseStreamUrl, 'http://127.0.0.1:49201/api/events');
      expect(ApiEndpoints.daemonNonce, 'nonce-xyz-123');
    });

    test('rejects non-loopback lockfile URLs without valid loopback port',
        () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('otto-bad-lockfile-');
      addTearDown(() => tmpDir.delete(recursive: true));
      final lockFile =
          File('${tmpDir.path}${Platform.pathSeparator}daemon.json');
      await lockFile.writeAsString(jsonEncode({
        'url': 'https://evil.example.com:8443',
        'nonce': 'stolen-nonce',
        'pid': 111,
      }));

      final supervisor =
          DaemonSupervisor.forTesting(lockfilePath: lockFile.path);
      final parsed = await supervisor.refreshEndpointsFromLockfile();

      expect(parsed, isNull);
      expect(ApiEndpoints.baseUrl, 'http://localhost:3000');
      expect(ApiEndpoints.daemonNonce, '');
    });

    test('handles malformed or missing lockfile gracefully', () async {
      final tmpDir =
          await Directory.systemTemp.createTemp('otto-missing-lockfile-');
      addTearDown(() => tmpDir.delete(recursive: true));
      final missingPath = '${tmpDir.path}${Platform.pathSeparator}missing.json';

      final supervisor = DaemonSupervisor.forTesting(lockfilePath: missingPath);
      expect(await supervisor.refreshEndpointsFromLockfile(), isNull);

      final malformedFile = File(missingPath);
      await malformedFile.writeAsString('{not valid json');
      expect(await supervisor.refreshEndpointsFromLockfile(), isNull);
    });

    test(
        'health probe and ApiClient/SseClient send X-Otto-Nonce and refresh on connection failure',
        () async {
      final capturedNonces = <String?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        capturedNonces.add(req.headers.value('X-Otto-Nonce'));
        if (req.uri.path == '/api/antigravity/status') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': true, 'connected': false}));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/state') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(
                {'current_branch': 'feat/test', 'active_stack': <dynamic>[]}));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/events') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.set('Content-Type', 'text/event-stream');
          req.response.write(
              'event: workspace_changed\ndata: {"type":"state_updated"}\n\n');
          await req.response.flush();
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final tmpDir =
          await Directory.systemTemp.createTemp('otto-live-lockfile-');
      addTearDown(() => tmpDir.delete(recursive: true));
      final lockFile =
          File('${tmpDir.path}${Platform.pathSeparator}daemon.json');
      await lockFile.writeAsString(jsonEncode({
        'url': 'http://127.0.0.1:${server.port}',
        'port': server.port,
        'nonce': 'live-nonce-77',
      }));

      final supervisor =
          DaemonSupervisor.forTesting(lockfilePath: lockFile.path);
      expect(await supervisor.refreshEndpointsFromLockfile(), isNotNull);
      expect(await supervisor.isHealthy(), isTrue);

      // Start with stale baseUrl; ApiClient should fail to connect on unused port,
      // refresh from lockfile, and succeed on retry with X-Otto-Nonce.
      ApiEndpoints.configureFromLockfile(port: 1, nonce: 'stale-nonce');
      final apiClient = ApiClient(
        secureStorage: _InMemorySecureStorage(),
        lockfileRefresher: () async =>
            (await supervisor.refreshEndpointsFromLockfile()) != null,
      );
      final stateResp =
          await apiClient.get<Map<String, dynamic>>(ApiEndpoints.state);
      expect(stateResp.data?['current_branch'], 'feat/test');

      final sseClient = SseClient(
        url: ApiEndpoints.sseStreamUrl,
        secureStorage: _InMemorySecureStorage(),
        lockfileRefresher: () async {
          await supervisor.refreshEndpointsFromLockfile();
        },
      );
      final eventFuture = sseClient.onWorkspaceChanged.first;
      final sseEvent = await eventFuture.timeout(const Duration(seconds: 3));
      expect(sseEvent.event, 'workspace_changed');
      sseClient.dispose();

      expect(capturedNonces, contains('live-nonce-77'));
    });

    test(
        'TrayService safely no-ops in headless tests and exposes expected menu items',
        () async {
      expect(
        TrayService.menuItemLabels,
        [
          'Open Otto',
          Platform.isWindows ? 'Open command palette' : 'Toggle HUD',
          'Restart Daemon',
          'Quit',
        ],
      );
      await TrayService.instance.initialize();
      expect(TrayService.instance.isInitialized, isFalse);
    });
  });

  group('DaemonRestDataSource & GitRepositoryImpl contracts', () {
    test(
        'getRawDiff falls back to GET on 405 and reconstructs unified diff from DiffReport',
        () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:3000'));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' && options.path == '/api/git/analyze') {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: 405,
                  data: {'error': 'Method not allowed'},
                ),
              ),
            );
            return;
          }
          if (options.method == 'GET' && options.path == '/api/git/analyze') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'report': {
                    'files': [
                      {
                        'old_path': 'lib/sample.dart',
                        'new_path': 'lib/sample.dart',
                        'status': 'modified',
                        'hunks': [
                          {
                            'header': '@@ -1,1 +1,2 @@',
                            'lines': [
                              {'type': ' ', 'content': 'void main() {'},
                              {'type': '+', 'content': "  print('ok');"},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                },
              ),
            );
            return;
          }
          handler.next(options);
        },
      ));

      final apiClient = ApiClient(
        secureStorage: _InMemorySecureStorage(),
        customDio: dio,
      );
      final ds = DaemonRestDataSource(apiClient);
      final rawDiff = await ds.getRawDiff();

      expect(
          rawDiff, contains('diff --git a/lib/sample.dart b/lib/sample.dart'));
      expect(rawDiff, contains('@@ -1,1 +1,2 @@'));
      expect(rawDiff, contains("+  print('ok');"));
    });

    test(
        'parses active_stack, stagedSlices, stack, and refined_commits across endpoints',
        () async {
      dynamic capturedRefineBody;
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:3000'));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/state') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'current_branch': 'feat/unified',
                  'active_stack': [
                    {
                      'index': 1,
                      'branch_name': 'otto/1-feat-core',
                      'base_branch': 'main',
                      'header': 'feat(core): align contracts',
                      'type': 'feat',
                      'scope': 'core',
                      'summary': 'align contracts',
                      'files': ['lib/core.dart'],
                      'loc': 18,
                      'rationale': ['Align Go and Flutter schemas'],
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.path == '/api/git/analyze') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {'diff': ''},
              ),
            );
            return;
          }
          if (options.path == '/api/ai/refine-stack') {
            capturedRefineBody = options.data;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'stack': [
                    {
                      'id': 'ref-1',
                      'summary': 'refined slice',
                      'branchName': 'otto/1-refined',
                    },
                  ],
                },
              ),
            );
            return;
          }
          handler.next(options);
        },
      ));

      final apiClient = ApiClient(
        secureStorage: _InMemorySecureStorage(),
        customDio: dio,
      );
      final ds = DaemonRestDataSource(apiClient);
      final repo = GitRepositoryImpl(
        restDataSource: ds,
        sseDataSource: DaemonSseDataSource(
          SseClient(
            url: ApiEndpoints.sseStreamUrl,
            secureStorage: _InMemorySecureStorage(),
          ),
        ),
      );

      final workspace = await repo.fetchWorkspaceState();
      expect(workspace.currentBranch, 'feat/unified');
      expect(workspace.stackGraph.commits.length, 1);
      expect(workspace.stackGraph.commits.first.branchName, 'otto/1-feat-core');
      expect(
          workspace.stackGraph.commits.first.changedFiles, ['lib/core.dart']);
      expect(workspace.stackGraph.commits.first.totalLoc, 18);

      final refined = await ds.refineStackWithAi(
        diffs: const <FileDiff>[],
        provider: LlmProviderConfig.standardProviders.first,
        baseBranch: 'main',
      );
      expect(refined.length, 1);
      expect(refined.first['id'], 'ref-1');
      expect(capturedRefineBody['base_ref'], 'main');
    });

    test(
        'rebaseStack forwards ordered_commit_ids and surfaces GitConflictFailure on HTTP 409',
        () async {
      dynamic capturedBody;
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:3000'));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/git/rebase') {
            capturedBody = options.data;
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: 409,
                  data: {
                    'error': 'Rebase conflict on lib/main.dart',
                    'conflicting_files': ['lib/main.dart'],
                  },
                ),
              ),
            );
            return;
          }
          handler.next(options);
        },
      ));

      final apiClient = ApiClient(
        secureStorage: _InMemorySecureStorage(),
        customDio: dio,
      );
      final repo = GitRepositoryImpl(
        restDataSource: DaemonRestDataSource(apiClient),
        sseDataSource: DaemonSseDataSource(
          SseClient(
            url: ApiEndpoints.sseStreamUrl,
            secureStorage: _InMemorySecureStorage(),
          ),
        ),
      );

      await expectLater(
        () => repo.rebaseAndReorderStack(const ['c2', 'c1'],
            confirmationToken: 'reviewed-token'),
        throwsA(
          isA<GitConflictFailure>()
              .having((f) => f.statusCode, 'statusCode', 409)
              .having((f) => f.conflictingFiles, 'conflictingFiles',
                  ['lib/main.dart']),
        ),
      );

      expect(capturedBody, {
        'ordered_commit_ids': ['c2', 'c1'],
        'dry_run': false,
        'confirmation_token': 'reviewed-token',
      });
    });
  });
}
