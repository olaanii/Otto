import '../design_capture.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/constants/api_endpoints.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/core/storage/secure_storage_service.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_review_publish_journey.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';

class _Storage extends SecureStorageService {
  @override
  Future<String?> read(String key) async => null;
}

class _Workspace extends StateNotifier<WorkspaceState>
    implements WorkspaceNotifier {
  _Workspace(super.initial);
  int refreshCount = 0;
  @override
  bool applySplit(WorkspaceState before, String sourceId, List<AtomicCommitUnit> parts) => false;

  @override
  Future<bool> refreshEditorStatus() async => false;

  @override
  Future<void> refreshWorkspace() async {
    refreshCount++;
  }

  @override
  void selectCommit(String? id) => state = state.copyWith(selectedCommitId: id);
  @override
  void updateGuardrailPolicy(GuardrailPolicy policy) {}
  @override
  Future<AtomicCommitUnit?> commitSelectedHunks({
    required String summary,
    String? description,
    required String type,
    String? scope,
    required List<DiffHunk> hunks,
  }) async =>
      null;
  @override
  Future<bool> pushStack() async => true;
}

void main() {
  registerDesignFonts();
  final staged = {
    'id': 'c1',
    'summary': 'add architecture plan',
    'type': 'docs',
    'scope': 'plans',
    'branchName': 'otto/atomic-1-docs',
    'parentBranch': 'main',
    'changedFiles': ['docs/architecture.md'],
    'additions': 12,
    'deletions': 0,
    'status': 'readyToPush',
  };
  final published = {
    ...staged,
    'prNumber': 21,
    'prUrl': 'https://github.com/acme/otto/pull/21',
    'status': 'pr_open',
    'isPushed': true,
  };

  late Map<String, dynamic> daemonState;
  late List<(String, String, bool)> requests;
  late bool rejectPublish;
  late bool failStateRequest;
  late bool failPreviewRequest;
  late bool omitPreviewRemoteUrl;
  late ApiClient api;
  late _Workspace workspace;

  setUp(() {
    daemonState = {
      'stagedAtomicStack': [staged],
      'pushedStack': <Map<String, dynamic>>[],
      'githubConfig': {'connected': true, 'owner': 'acme', 'repo': 'otto'},
    };
    requests = [];
    rejectPublish = false;
    failStateRequest = false;
    failPreviewRequest = false;
    omitPreviewRemoteUrl = false;
    workspace = _Workspace(WorkspaceState(
      stackGraph: StackDependencyGraph(commits: [
        AtomicCommitUnit(
          id: 'c1',
          summary: 'add architecture plan',
          type: 'docs',
          scope: 'plans',
          branchName: 'otto/atomic-1-docs',
        ),
      ]),
      repositoryName: 'otto',
      currentBranch: 'main',
    ));
    final dio = Dio(BaseOptions(baseUrl: ApiEndpoints.baseUrl));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final isDryRun =
          options.data is Map && (options.data as Map)['dry_run'] == true;
      requests.add((options.method, options.path, isDryRun));
      if (options.method == 'GET' && options.path == ApiEndpoints.state) {
        if (failStateRequest) {
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
        }
        return handler.resolve(Response<Map<String, dynamic>>(
          requestOptions: options,
          statusCode: 200,
          data: daemonState,
        ));
      }
      if (options.method == 'POST' &&
          options.path == ApiEndpoints.pushStack &&
          isDryRun) {
        if (failPreviewRequest) {
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
        }
        return handler.resolve(Response<Map<String, dynamic>>(
          requestOptions: options,
          statusCode: 200,
          data: {
            'ok': true,
            'dryRun': true,
            'remote': 'origin',
            'remoteUrl':
                omitPreviewRemoteUrl ? '' : 'https://github.com/acme/otto.git',
            'planned': [
              {
                'id': 'c1',
                'branch': 'otto/atomic-1-docs',
                'parentBranch': 'main',
                'remote': 'origin',
                'header': 'docs(plans): add architecture plan',
              }
            ],
            'pushedCount': 0,
          },
        ));
      }
      if (options.method == 'POST' &&
          options.path == ApiEndpoints.pushStack &&
          !isDryRun) {
        if (rejectPublish) {
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response<Map<String, dynamic>>(
              requestOptions: options,
              statusCode: 409,
              data: {
                'error':
                    'Scoped commits are temporarily unavailable because existing staged changes cannot yet be isolated safely.'
              },
            ),
          ));
        }
        daemonState = {
          'stagedAtomicStack': <Map<String, dynamic>>[],
          'pushedStack': [published],
          'githubConfig': {'connected': true, 'owner': 'acme', 'repo': 'otto'},
        };
        return handler.resolve(Response<Map<String, dynamic>>(
          requestOptions: options,
          statusCode: 200,
          data: {
            'ok': true,
            'pushedCount': 1,
            'pushed': [published]
          },
        ));
      }
      return handler.resolve(Response<Map<String, dynamic>>(
        requestOptions: options,
        statusCode: 200,
        data: {'ok': true},
      ));
    }));
    api = ApiClient(secureStorage: _Storage(), customDio: dio);
  });

  Widget app() => ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          workspaceProvider.overrideWith((ref) => workspace),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: !captureDesigns,
            theme: ThemeData(
              brightness: captureDesigns ? Brightness.dark : Brightness.light,
              splashFactory: NoSplash.splashFactory),
            home: const Scaffold(body: WindowsReviewPublishJourney())),
      );

  testWidgets(
      'shows verified target and requires explicit publish confirmation',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(
        find.text('No pull request groups are available yet.'), findsOneWidget);
    expect(find.textContaining('add architecture plan'), findsOneWidget);
    expect(find.text('No commits to push'), findsNothing);
    expect(requests.where((r) => r.$1 == 'POST' && r.$3), hasLength(0));

    await tester.tap(find.text('Preview publish'));
    await tester.pumpAndSettle();
    expect(find.text('https://github.com/acme/otto.git'), findsOneWidget);
    await captureDesign(tester, '07');
    expect(find.textContaining('no changes made'), findsOneWidget);
    expect(find.text('Refresh preview'), findsOneWidget);
    expect(requests.where((r) => r.$1 == 'POST' && r.$3), hasLength(1));
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);

    final reviewButton =
        find.widgetWithText(FilledButton, 'Review and publish');
    await tester.ensureVisible(reviewButton);
    await tester.tap(reviewButton);
    await tester.pumpAndSettle();
    expect(find.text('Publish 1 commit?'), findsOneWidget);
    expect(find.textContaining('Destination: https://github.com/acme/otto.git'),
        findsOneWidget);
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);
  });

  testWidgets(
      'publishes only after exact confirmation and shows daemon PR data',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();
    final reviewButton =
        find.widgetWithText(FilledButton, 'Review and publish');
    await tester.ensureVisible(reviewButton);
    await tester.tap(reviewButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish 1 commit'));
    await tester.pumpAndSettle();

    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), hasLength(1));
    expect(workspace.refreshCount, 1);
    expect(find.text('Push completed for 1 commit.'), findsOneWidget);
    expect(find.text('PR #21'), findsWidgets);
  });

  testWidgets('surfaces the daemon safety rejection without inventing a retry',
      (tester) async {
    rejectPublish = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();
    final reviewButton =
        find.widgetWithText(FilledButton, 'Review and publish');
    await tester.ensureVisible(reviewButton);
    await tester.tap(reviewButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish 1 commit'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Scoped commits are temporarily unavailable'),
        findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), hasLength(1));
  });

  testWidgets('groups PRs and preserves the selected detail across refresh',
      (tester) async {
    final secondPr = {
      ...staged,
      'id': 'c2',
      'summary': 'fix parser edge case',
      'type': 'fix',
      'scope': 'parser',
      'prNumber': 22,
      'status': 'pr_open',
      'isPushed': true,
    };
    daemonState = {
      ...daemonState,
      'pushedStack': [published, secondPr],
    };

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Pull request groups'), findsOneWidget);
    expect(find.textContaining('PR #21'), findsWidgets);
    expect(find.textContaining('PR #22'), findsNWidgets(2));
    expect(find.text('PR #21 details'), findsOneWidget);

    final pr22Row = find.textContaining('PR #22 ·');
    await tester.ensureVisible(pr22Row);
    await tester.tap(pr22Row);
    await tester.pumpAndSettle();
    expect(find.text('PR #22 details'), findsOneWidget);
    expect(find.textContaining('fix(parser): fix parser edge case'),
        findsNWidgets(3));

    final refreshButton = find.byTooltip('Refresh publish state');
    await tester.ensureVisible(refreshButton);
    await tester.tap(refreshButton);
    await tester.pumpAndSettle();
    expect(find.text('PR #22 details'), findsOneWidget);
  });

  testWidgets('opens the selected draft PR using the daemon URL',
      (tester) async {
    daemonState = {
      ...daemonState,
      'pushedStack': [published],
    };
    final openedUrls = <String>[];

    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        workspaceProvider.overrideWith((ref) => workspace),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: Scaffold(
          body: WindowsReviewPublishJourney(
            openExternalUrl: (url) async {
              openedUrls.add(url);
              return true;
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final openButton = find.text('Open selected draft PR');
    expect(openButton, findsOneWidget);
    await tester.ensureVisible(openButton);
    await tester.tap(openButton);
    await tester.pumpAndSettle();

    expect(openedUrls, ['https://github.com/acme/otto/pull/21']);
  });

  testWidgets('shows a PR group load error with an explicit retry',
      (tester) async {
    failStateRequest = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Pull request groups are unavailable.'), findsOneWidget);
    expect(find.text('Retry loading groups'), findsOneWidget);
    expect(find.text('Retry loading state'), findsOneWidget);
    expect(
        find.text('No pull request groups are available yet.'), findsNothing);

    failStateRequest = false;
    await tester.tap(find.text('Retry loading state'));
    await tester.pumpAndSettle();
    expect(find.text('Pull request groups are unavailable.'), findsNothing);
  });

  testWidgets('zero staged commits have an explicit empty state and no preview',
      (tester) async {
    daemonState = {
      ...daemonState,
      'stagedAtomicStack': <Map<String, dynamic>>[]
    };
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('No commits to publish'), findsOneWidget);
    expect(find.text('Stage at least one commit to review a publish plan.'),
        findsOneWidget);
    final preview = find.ancestor(
      of: find.text('Preview publish'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(preview).onPressed, isNull);
  });

  testWidgets('one commit confirmation uses singular count', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();
    final review = find.widgetWithText(FilledButton, 'Review and publish');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();

    expect(find.text('Publish 1 commit?'), findsOneWidget);
    expect(find.text('Publish 1 commit'), findsOneWidget);
  });

  testWidgets('large commit confirmation shows the full count', (tester) async {
    daemonState = {
      ...daemonState,
      'stagedAtomicStack': [
        for (var i = 0; i < 32; i++)
          {...staged, 'id': 'c$i', 'branchName': 'otto/atomic-$i'}
      ],
    };
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();
    final review = find.widgetWithText(FilledButton, 'Review and publish');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();

    expect(find.text('Publish 32 commits?'), findsOneWidget);
    expect(find.text('Publish 32 commits'), findsOneWidget);
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);
  });

  testWidgets('preview network failure has an explicit retry', (tester) async {
    failPreviewRequest = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();

    expect(requests.where((r) => r.$1 == 'POST' && r.$3), hasLength(1));
    expect(find.text('Retry preview'), findsOneWidget);
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);

    failPreviewRequest = false;
    await tester.ensureVisible(find.text('Retry preview'));
    await tester.tap(find.text('Retry preview'));
    await tester.pumpAndSettle();
    expect(find.text('Push preview · no changes made'), findsOneWidget);
  });

  testWidgets('missing remote url blocks preview confirmation', (tester) async {
    omitPreviewRemoteUrl = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final previewButton = find.widgetWithText(FilledButton, 'Preview publish');
    await tester.ensureVisible(previewButton);
    await tester.tap(previewButton);
    await tester.pumpAndSettle();

    expect(find.textContaining('could not identify a configured Git remote'),
        findsOneWidget);
    expect(find.text('Check remote settings'), findsOneWidget);
    expect(
        find.widgetWithText(FilledButton, 'Review and publish'), findsNothing);
    expect(find.text('Push preview · no changes made'), findsNothing);
    expect(requests.where((r) => r.$1 == 'POST' && !r.$3), isEmpty);
  });

  testWidgets('missing GitHub credentials are visible before confirmation',
      (tester) async {
    daemonState = {
      ...daemonState,
      'githubConfig': {'connected': false},
    };
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('GitHub credentials unavailable'), findsOneWidget);
    expect(find.text('Open GitHub settings'), findsOneWidget);
    expect(
        find.textContaining(
            'cannot request pull requests until GitHub is connected'),
        findsOneWidget);
  });
}
