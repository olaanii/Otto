import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/presentation/widgets/agent/connected_happy_path.dart';
import 'package:otto_frontend/presentation/widgets/agent/editor_connection_screen.dart';

void main() {
  registerDesignFonts();
  testWidgets('connection actions are delegated and state is not assumed',
      (tester) async {
    const editor = EditorLink(id: 'cursor', name: 'Cursor');
    EditorLink? connected;
    EditorLink? opened;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (value) => connected = value,
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (value) => opened = value,
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    expect(find.text('No editors connected'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    await tester.tap(find.text('Connect'));
    expect(connected, same(editor));
    expect(find.text('Connected'), findsNothing);
    await tester.tap(find.text('View local projects'));
    await tester.pumpAndSettle();
    expect(find.text('No projects found'), findsOneWidget);
    await tester.tap(find.text('Choose folder'));
    expect(opened, same(editor));
  });

  testWidgets('connected status comes from supplied live state',
      (tester) async {
    const editor = EditorLink(
        id: 'cursor', name: 'Cursor', status: EditorLinkStatus.connected);
    EditorLink? disconnected;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      theme: ThemeData(
          brightness: captureDesigns ? Brightness.dark : Brightness.light,
          splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (value) => disconnected = value,
          onRetry: (_) {},
          onOpenLocalProjects: (_) {},
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    expect(find.text('1 editor connected'), findsOneWidget);
    await captureDesign(tester, '12');
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(find.text('Manage connection'));
    await tester.pumpAndSettle();
    expect(disconnected, isNull);
    expect(find.text('Choose a project'), findsOneWidget);
    await tester.tap(find.text('Disconnect'));
    expect(disconnected, same(editor));
  });

  testWidgets('shows the named editor choices used by Journey 12',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [
            EditorLink(id: 'antigravity', name: 'Google Antigravity'),
            EditorLink(id: 'cursor', name: 'Cursor'),
            EditorLink(id: 'vscode', name: 'VS Code'),
          ],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (_) {},
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    expect(find.text('Google Antigravity'), findsOneWidget);
    expect(find.text('Cursor'), findsOneWidget);
    expect(find.text('Visual Studio Code'), findsOneWidget);
    expect(find.text('Connect'), findsNWidgets(3));
  });

  testWidgets('discovers and opens a selected local project', (tester) async {
    const editor = EditorLink(id: 'cursor', name: 'Cursor');
    const project = EditorProject(
      name: 'Otto',
      path: r'C:\work\Otto',
      isGitRepository: true,
    );
    EditorProject? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (_) {},
          onOpenProject: (value) => opened = value,
          projectLoader: (_) async => const [project],
        ),
      ),
    ));

    await tester.tap(find.text('View local projects'));
    await tester.pumpAndSettle();
    expect(find.text('Local project discovery'), findsOneWidget);
    expect(find.text('Otto'), findsOneWidget);
    await tester.tap(find.text(r'C:\work\Otto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in Otto'));
    expect(opened, same(project));
  });

  testWidgets('empty discovery supports refresh and folder selection',
      (tester) async {
    const editor = EditorLink(id: 'cursor', name: 'Cursor');
    var loads = 0;
    EditorLink? folderChoice;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (value) => folderChoice = value,
          projectLoader: (_) async {
            loads++;
            return const [];
          },
        ),
      ),
    ));

    await tester.tap(find.text('View local projects'));
    await tester.pumpAndSettle();
    expect(find.text('No projects found'), findsOneWidget);
    expect(find.text('Open a repository in your editor.'), findsOneWidget);
    await tester.tap(find.text('Refresh projects'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    await tester.tap(find.text('Choose folder'));
    expect(folderChoice, same(editor));
  });

  testWidgets('permissions state lists all editors and delegates review',
      (tester) async {
    const editors = [
      EditorLink(id: 'antigravity', name: 'Google Antigravity'),
      EditorLink(id: 'cursor', name: 'Cursor'),
      EditorLink(id: 'vscode', name: 'Visual Studio Code'),
    ];
    EditorLink? reviewed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: editors,
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (_) {},
          onReviewPermissions: (value) => reviewed = value,
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    await tester.tap(find.text('Review permissions'));
    await tester.pumpAndSettle();
    expect(find.text('Editor permissions'), findsOneWidget);
    expect(find.text('Shares Git activity with Otto.'), findsOneWidget);
    expect(find.text('Google Antigravity'), findsOneWidget);
    expect(find.text('Cursor'), findsOneWidget);
    expect(find.text('Visual Studio Code'), findsOneWidget);
    await tester.tap(find.text('Review permissions'));
    expect(reviewed, same(editors.first));
  });

  testWidgets('unsupported editor offers the supported editor list',
      (tester) async {
    const editor = EditorLink(
      id: 'unsupported',
      name: 'Some Editor',
      status: EditorLinkStatus.unsupported,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (_) {},
          onOpenLocalProjects: (_) {},
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    await tester.tap(find.text('Retry connection'));
    await tester.pumpAndSettle();
    expect(find.text('Editor unavailable'), findsOneWidget);
    expect(find.text('Choose a supported editor.'), findsOneWidget);
    await tester.tap(find.text('View supported editors'));
    await tester.pumpAndSettle();
    expect(find.text('Some Editor'), findsOneWidget);
  });

  testWidgets('connection errors show retry and choose another editor',
      (tester) async {
    const editor = EditorLink(
      id: 'cursor',
      name: 'Cursor',
      status: EditorLinkStatus.error,
    );
    EditorLink? retried;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (value) => retried = value,
          onOpenLocalProjects: (_) {},
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    await tester.tap(find.text('Retry connection'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't connect to Cursor"), findsOneWidget);
    expect(find.text('The editor did not respond.'), findsOneWidget);
    await tester.tap(find.text('Retry connection'));
    expect(retried, same(editor));
    await tester.tap(find.text('Choose another editor'));
    await tester.pumpAndSettle();
    expect(find.text('No editors connected'), findsOneWidget);
  });

  testWidgets('approval not confirmed explains recovery and permits retry',
      (tester) async {
    const editor = EditorLink(
      id: 'cursor',
      name: 'Cursor',
      status: EditorLinkStatus.approvalNotConfirmed,
    );
    EditorLink? retried;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EditorConnectionScreen(
          editors: const [editor],
          onConnect: (_) {},
          onDisconnect: (_) {},
          onRetry: (value) => retried = value,
          onOpenLocalProjects: (_) {},
          projectLoader: (_) async => const [],
        ),
      ),
    ));

    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Approval not confirmed'), findsOneWidget);
    expect(
        find.text(
            "Otto couldn't confirm the editor yet. Check browser approval, then try again."),
        findsOneWidget);
    await tester.tap(find.text('Check again'));
    expect(retried, same(editor));
    expect(find.text('Choose another editor'), findsOneWidget);
  });

  testWidgets('connected journey shows the pinned scope and recovery paths',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ConnectedHappyPath()),
    ));

    expect(find.text('Connected journey'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == 'SLICE  #43',
      ),
      findsOneWidget,
    );
    expect(find.text('Sign in and get ready'), findsOneWidget);
    expect(find.text('Run and review checks'), findsOneWidget);
    expect(find.text('Approve the selected-hunk commit'), findsOneWidget);
    expect(find.text('Return to the updated stack'), findsOneWidget);
    expect(find.text('When a step fails, keep its context and return point'),
        findsOneWidget);
    expect(find.text('Partial or unknown publish'), findsOneWidget);
    expect(find.textContaining('Agent stop / reopen / fresh approval (10)'),
        findsOneWidget);

    final stepEight =
        tester.getTopLeft(find.text('Return to the updated stack'));
    final stepFive =
        tester.getTopLeft(find.text('Approve the selected-hunk commit'));
    expect(stepEight.dx, lessThan(stepFive.dx),
        reason: 'the lower path runs from step 05 on the right back to 08');
  });
}
