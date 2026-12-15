import 'dart:async';
import 'package:flutter/services.dart';
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:otto_frontend/core/errors/exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_agent_chat_workspace.dart';

void main() {
  registerDesignFonts();

  testWidgets(
      'first send keeps one composer and rejects repeat Enter until save',
      (tester) async {
    final pending = Completer<bool>();
    var sends = 0;
    Widget view(bool saved) => MaterialApp(
            home: Scaffold(
                body: WindowsAgentChatWorkspace(
          repository: 'Otto',
          branch: 'main',
          prompt: '',
          inline: true,
          changedFileCount: 3,
          landing: saved ? null : const Text('Open repository'),
          transcript: saved
              ? const [
                  LocalPromptMessage(text: 'Café 東京'),
                  LocalPromptMessage(text: 'Reply', role: 'assistant')
                ]
              : const [],
          onSendPrompt: (prompt) {
            sends++;
            return pending.future;
          },
          conversationContent: const SizedBox.shrink(),
        )));
    await tester.pumpWidget(view(false));
    final input = find.byKey(const ValueKey('otto-chat-input'));
    final controller = tester.widget<TextField>(input).controller;
    await tester.enterText(input, 'Café 東京');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sends, 1);
    expect(find.text('Open repository'), findsNothing);
    pending.complete(true);
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller, same(controller));
    expect(controller!.text, isEmpty);
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Café 東京'), findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
  });
  testWidgets('Codex failure keeps Unicode draft without API fallback',
      (tester) async {
    final calls = <String>[];
    const draft = 'Café 東京 👩🏾‍💻';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: '',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 0,
          chatProviders: const {
            'codex-chatgpt': 'ChatGPT via Codex',
            'openai': 'OpenAI · API key',
          },
          onSendPrompt: (_) => fail('Unexpected workspace request'),
          onAskProvider: (text, provider, run) async {
            calls.add('$provider/$text');
            throw const ServerException('Login required', statusCode: 424);
          },
          conversationContent: const SizedBox.shrink(),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('provider-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ChatGPT via Codex').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), draft);
    await tester.pump();
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();
    expect(calls, ['codex-chatgpt/$draft']);
    expect(find.textContaining('Check your ChatGPT sign-in'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        draft);
  });

  testWidgets('a suggested request only fills the empty agent draft',
      (tester) async {
    String? sent;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: '',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 0,
          onSendPrompt: (value) {
            sent = value;
            return true;
          },
          conversationContent: const Text('Existing plan'),
        ),
      ),
    ));
    expect(find.text('What can I help you with?'), findsOneWidget);
    expect(find.text('Existing plan'), findsNothing);
    await tester.tap(find.text('Explain this workspace'));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'Explain this workspace');
    expect(field.focusNode!.hasFocus, isTrue);
    expect(sent, isNull);
  });
  testWidgets('resizing the session inspector preserves an unsent prompt',
      (tester) async {
    tester.view.physicalSize = const Size(1040, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? sent;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: 'Review these changes',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 2,
          onSendPrompt: (value) {
            sent = value;
            return true;
          },
          conversationContent: const Center(child: Text('Current proposal')),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'Keep docs separate');
    final divider = find.byType(VerticalDivider);
    final before = tester.getTopLeft(find.text('SESSION'));
    await tester.dragFrom(tester.getCenter(divider), const Offset(-96, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('SESSION')).dx, before.dx - 96);
    expect(find.text('Keep docs separate'), findsOneWidget);
    expect(find.text('Current proposal'), findsOneWidget);
    expect(sent, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the saved user and Otto turns and keeps boundaries',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? submitted;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: !captureDesigns,
      theme: ThemeData(
          brightness: captureDesigns ? Brightness.dark : Brightness.light,
          splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: 'Group the selected parser changes',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 2,
          conversationPrompts: const [
            'Group the selected parser changes',
            'Inspect only the tokenizer tests',
          ],
          transcript: const [
            LocalPromptMessage(text: 'Group the selected parser changes'),
            LocalPromptMessage(
              role: 'assistant',
              text: 'Analysis returned one slice for review.',
            ),
            LocalPromptMessage(text: 'Inspect only the tokenizer tests'),
          ],
          onSendPrompt: (prompt) {
            submitted = prompt;
            return true;
          },
          conversationContent: const Center(child: Text('Proposal content')),
        ),
      ),
    ));

    expect(find.text('Agent chat'), findsOneWidget);
    await captureDesign(tester, '10');
    expect(find.text('Group the selected parser changes'), findsOneWidget);
    expect(find.text('Inspect only the tokenizer tests'), findsOneWidget);
    expect(find.text('Proposal content'), findsOneWidget);
    expect(find.textContaining('Review the selected hunks before approving'),
        findsOneWidget);
    expect(
        find.text('Analysis returned one slice for review.'), findsOneWidget);
    expect(find.textContaining('Session history is saved'), findsOneWidget);
    expect(find.textContaining('Publishing requires a separate review'),
        findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Push this branch');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();
    expect(submitted, isNull);
    expect(find.textContaining('will not push, publish, or merge'),
        findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss message'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('will not push, publish, or merge'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Push this branch');
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
        isTrue);

    await tester.enterText(
      find.byType(TextField),
      'Review the updated parser tests',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();
    expect(submitted, 'Review the updated parser tests');
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
        isTrue);
    expect(find.text('Otto'), findsWidgets);
    expect(find.text('main'), findsOneWidget);
  });

  testWidgets('publish handoff is explicit and does not submit as a plan',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? submitted;
    String? handoffRequest;
    var opened = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: 'Review slice 43',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 2,
          onSendPrompt: (value) {
            submitted = value;
            return true;
          },
          onUnsupportedPublishRequest: (value) async => handoffRequest = value,
          onOpenPublishReview: () => opened = true,
          transcript: const [
            LocalPromptMessage(text: 'Publish the stack'),
            LocalPromptMessage(
              role: 'assistant',
              text: 'I can show what is ready and open Publish Review.',
              action: 'openPublishReview',
            ),
          ],
          conversationContent: const Center(child: Text('Plan area')),
        ),
      ),
    ));

    await tester.enterText(find.byType(TextField), 'Publish the stack');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();

    expect(submitted, isNull);
    expect(handoffRequest, 'Publish the stack');
    await tester.tap(find.text('Open Publish Review'));
    expect(opened, isTrue);
  });

  testWidgets('keeps a draft when sending fails and clears after success',
      (tester) async {
    final drafts = <String, TextEditingValue>{};
    var allowSend = false;
    var sendCount = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: '',
          repository: 'alpha',
          branch: 'main',
          changedFileCount: 0,
          onSendPrompt: (value) async {
            sendCount++;
            return allowSend;
          },
          onDraftChanged: (value) {
            if (value.text.isEmpty) {
              drafts.remove('alpha');
            } else {
              drafts['alpha'] = value;
            }
          },
          conversationContent: const Text('Current plan'),
        ),
      ),
    ));

    final composer = find.byType(TextField);
    await tester.enterText(composer, 'keep this request');
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(composer).controller!;
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();
    expect(controller.text, 'keep this request');
    expect(drafts['alpha']?.text, 'keep this request');
    expect(sendCount, 1);

    allowSend = true;
    await tester.tap(find.byTooltip('Send prompt'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(drafts.containsKey('alpha'), isFalse);
    expect(sendCount, 2);
  });
}
