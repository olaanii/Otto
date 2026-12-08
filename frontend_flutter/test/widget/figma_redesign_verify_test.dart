import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/network/api_client.dart';
import 'package:otto_frontend/domain/models/atomic_commit_unit.dart';
import 'package:otto_frontend/domain/models/diff_hunk.dart';
import 'package:otto_frontend/domain/models/guardrail_policy.dart';
import 'package:otto_frontend/domain/models/stack_dependency_graph.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_shell_screen.dart';
import 'package:otto_frontend/presentation/providers/auth_state_provider.dart';
import 'package:otto_frontend/presentation/providers/hotkey_hud_provider.dart';
import 'package:otto_frontend/presentation/providers/workspace_provider.dart';
import 'windows_desktop_ui_test.dart' show createTestApp, createTestOverrides;

class _FakeHotkeyHudNotifier extends StateNotifier<HotkeyHudState>
    implements HotkeyHudNotifier {
  _FakeHotkeyHudNotifier() : super(const HotkeyHudState());

  @override
  Future<void> toggleHud() async {
    state = state.copyWith(isHudVisible: !state.isHudVisible);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeApiClient implements ApiClient {
  @override
  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      data: <String, dynamic>{'ok': false} as T,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _captureFrame(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  await tester.runAsync(() async {
    final boundary = boundaryKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(
      r'C:\Users\hp\.gemini\antigravity\brain\016360b0-344f-49fc-b10e-dfcfffd3582a\scratch\rendered_frames',
    );
    dir.createSync(recursive: true);
    File('${dir.path}\\$filename').writeAsBytesSync(
      byteData!.buffer.asUint8List(),
    );
  });
}

WorkspaceState _figmaWorkspaceState() {
  return WorkspaceState(
    repositoryPath: r'E:\repos\antigravity_backend_integration',
    repositoryName: 'antigravity_backend_integration',
    currentBranch: 'feat/dag-model',
    githubUser: 'olani',
    isGithubConnected: true,
    guardrailPolicy: const GuardrailPolicy(
      maxLocPerCommit: 80,
      maxFilesPerCommit: 3,
    ),
    recentWorkspaces: const [
      r'E:\repos\antigravity_backend_integration',
      r'E:\repos\otto_windows_desktop_ui',
      r'E:\repos\tally',
    ],
    stackGraph: StackDependencyGraph(
      commits: [
        AtomicCommitUnit(
          id: 'c44',
          type: 'feat',
          scope: 'ui',
          summary: 'Fluent commit panel',
          branchName: 'feat/ui-panel',
          prNumber: 44,
          status: CommitStatus.draft,
          additions: 24,
          deletions: 6,
          changedFiles: const ['ui/panel.go'],
        ),
        AtomicCommitUnit(
          id: 'c43',
          type: 'test',
          scope: 'stack',
          summary: 'cycle checks',
          branchName: 'test/cycle-checks',
          prNumber: 43,
          status: CommitStatus.draft,
          additions: 18,
          deletions: 2,
          changedFiles: const ['stack/cycle_test.go'],
        ),
        AtomicCommitUnit(
          id: 'c42',
          type: 'refactor',
          scope: 'diff',
          summary: 'extract tokenizer',
          branchName: 'feat/diff-parser',
          prNumber: 42,
          status: CommitStatus.inReview,
          additions: 22,
          deletions: 14,
          changedFiles: const ['diff/tokenizer.go', 'diff/tokenizer_test.go'],
        ),
        AtomicCommitUnit(
          id: 'c41',
          type: 'feat',
          scope: 'daemon',
          summary: 'add DAG model',
          branchName: 'feat/dag-model',
          prNumber: 41,
          status: CommitStatus.readyToPush,
          additions: 30,
          deletions: 4,
          changedFiles: const ['daemon/dag.go'],
        ),
      ],
    ),
    uncommittedDiffs: [
      FileDiff(
        filePath: 'diff/tokenizer.go',
        hunks: [
          DiffHunk(
            id: 'h1',
            filePath: 'diff/tokenizer.go',
            oldStart: 42,
            oldLines: 11,
            newStart: 42,
            newLines: 16,
            header:
                '@@ -42,11 +42,16 @@ func TokenizeHunk(raw string) ([]Token, error)',
            lines: [
              DiffLine(
                type: DiffLineType.context,
                content: 'func TokenizeHunk(raw string) ([]Token, error) {',
                oldLineNumber: 42,
                newLineNumber: 42,
              ),
              DiffLine(
                type: DiffLineType.deletion,
                content: 'lines := strings.Split(raw, "\\n")',
                oldLineNumber: 43,
              ),
              DiffLine(
                type: DiffLineType.addition,
                content: 'scanner := bufio.NewScanner(strings.NewReader(raw))',
                newLineNumber: 43,
              ),
            ],
          ),
        ],
      ),
      const FileDiff(
        filePath: 'diff/tokenizer_test.go',
        hunks: [],
      ),
    ],
  );
}

void main() {
  void set1440x900(WidgetTester tester) {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('Captures all 7 Figma frames at 1440x900', (tester) async {
    set1440x900(tester);
    final key = GlobalKey();
    final state = _figmaWorkspaceState();

    final overrides = [
      ...createTestOverrides(workspaceState: state),
      apiClientProvider.overrideWithValue(_FakeApiClient()),
      hotkeyHudProvider.overrideWith((_) => _FakeHotkeyHudNotifier()),
    ];

    // 1. Frame 254:181 - Session launcher empty state
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: createTestApp(
          overrides: overrides,
          child: const WindowsShellScreen(initialSessionLauncher: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_254_181.png');

    // 2. Frame 254:310 - Slice workspace
    await tester.tap(find.byTooltip('Studio Workspace'));
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_254_310.png');

    // 3. Frame 256:863 - Slice workspace with active composer text
    await tester.enterText(find.byType(TextField).last, 'OK  nice work.');
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_256_863.png');
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();

    // 4. Frame 257:1174 - Sync popover open
    await tester.tap(find.byTooltip('Sync & Guardrail Status'));
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_257_1174.png');

    // 5. Frame 259:1741 - Atomic Slicer Guardrails panel
    await tester.tap(find.text('Slicing rules'));
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_259_1741.png');

    // Close sync popover & go to Inspect split diff -> 6. Frame 261:193
    await tester.tap(find.byTooltip('Sync & Guardrail Status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect split diff'));
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_261_193.png');

    // 7. Frame 261:628 - Settings & Profile modal
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await _captureFrame(tester, key, 'render_261_628.png');
  });
}
