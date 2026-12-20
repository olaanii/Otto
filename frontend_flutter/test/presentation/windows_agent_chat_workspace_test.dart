import 'dart:async';
import 'package:otto_frontend/presentation/platform/windows/review_question.dart';
import 'package:flutter/services.dart';
import '../design_capture.dart';
import 'package:flutter/material.dart';
import 'package:otto_frontend/core/errors/exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otto_frontend/core/storage/local_prompt_session_history.dart';
import 'package:otto_frontend/presentation/platform/windows/windows_agent_chat_workspace.dart';

void main() {
  registerDesignFonts();

  testWidgets('keeps plan content within the composer reading width',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const proposalKey = ValueKey('proposal-content-width');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          inline: true,
          prompt: 'Prepare a plan',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 1,
          onSendPrompt: (_) => true,
          transcript: const [
            LocalPromptMessage(text: 'Organize these changes')
          ],
          conversationContent: const SizedBox(
            key: proposalKey,
            width: double.infinity,
            height: 100,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final contentWidth = tester.getSize(find.byKey(proposalKey)).width;
    final composerWidth = tester
        .getSize(find.byKey(const ValueKey('otto-chat-composer-surface')))
        .width;
    expect(contentWidth, closeTo(composerWidth, 1));
  });

  testWidgets('review drafts stay editable and protect existing messages',
      (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: WindowsAgentChatWorkspace(
      inline: true,
      repository: 'Otto',
      branch: 'main',
      changedFileCount: 2,
      prompt: '/watch',
      conversationContent: Builder(
          builder: (context) => TextButton(
              onPressed: () => ReviewComposer.of(context)!
                  .prepare('Help me diagnose a local check that failed.'),
              child: const Text('Draft question'))),
      onSendPrompt: (message) {
        sent.add(message);
        return true;
      },
    ))));
    await tester.tap(find.text('Draft question'));
    await tester.pumpAndSettle();
    expect(find.text('Help me diagnose a local check that failed.'),
        findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.enterText(find.byType(TextField), 'Preserve my notes');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.textContaining('Choose an AI connection'), findsOneWidget);
    await tester.tap(find.text('Draft question'));
    await tester.pumpAndSettle();
    expect(find.text('Preserve my notes'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.textContaining('Choose an AI connection'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Group my changes');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, ['Group my changes']);
  });

  testWidgets('agent review cannot be sent without an attached diff',
      (tester) async {
    final providerRequests = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          inline: true,
          prompt: '',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 4,
          conversationContent: const SizedBox.shrink(),
          onSendPrompt: (_) => fail('Agent review must not route locally.'),
          chatProviders: const {'gemini': 'Gemini'},
          initialDraft: const TextEditingValue(
              text: 'Review the diff for correctness issues.'),
          initialReviewQuestion: true,
          transcript: const [
            LocalPromptMessage(
              role: 'assistant',
              text: 'Prepare an agent review.',
              action: 'chat:gemini',
            ),
          ],
          onAskProvider: (prompt, provider, run) async {
            providerRequests.add('$provider/$prompt');
            return true;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
    await tester.pumpAndSettle();

    expect(providerRequests, isEmpty);
    expect(
        find.text(
            'Attach working changes before sending this review question.'),
        findsOneWidget);
    expect(
        find.text('Review the diff for correctness issues.'), findsOneWidget);
  });

  testWidgets(
      'local review works with a selected provider and preserves the next chat destination',
      (tester) async {
    final local = <String>[];
    final requests = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: WindowsAgentChatWorkspace(
      inline: true,
      landing: const Text('Start'),
      prompt: '',
      repository: 'Otto',
      branch: 'main',
      changedFileCount: 30,
      chatProviders: const {'gemini': 'Gemini'},
      readProvider: () async => 'gemini',
      onSendPrompt: (message) {
        local.add(message);
        return true;
      },
      onAskProvider: (message, provider, run) async {
        requests.add('$provider/$message');
        return true;
      },
      conversationContent: const SizedBox.shrink(),
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review locally and prepare draft PRs'));
    await tester.pumpAndSettle();
    expect(local.single, startsWith('Organize my changes'));
    await tester.tap(find.text('Start live grouping'));
    await tester.pumpAndSettle();
    expect(local.last, '/watch');
    const custom = 'Please organise my changes, find bugs and draft PRs';
    await tester.enterText(find.byType(TextField), custom);
    await tester.pumpAndSettle();
    expect(find.textContaining('Runs locally in Workspace'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(local.last, custom);
    expect(requests, isEmpty);
    expect(find.textContaining('Runs locally in Workspace'), findsNothing);
    for (final text in ['/review', 'Explain this change']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }
    expect(local.last, '/review');
    expect(requests, ['gemini/Explain this change']);
  });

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
    controller!.value =
        controller.value.copyWith(composing: const TextRange(start: 5, end: 7));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
    await tester.pump();
    expect(sends, 0);
    controller.clearComposing();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sends, 1);
    expect(find.text('Open repository'), findsNothing);
    expect(tester.widget<TextField>(input).readOnly, isTrue);
    expect(controller.text, 'Café 東京');
    pending.complete(true);
    await tester.pumpWidget(view(true));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller, same(controller));
    expect(controller.text, isEmpty);
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Café 東京'), findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    tester.testTextInput.enterText('Follow up');
    await tester.pump();
    expect(controller.text, 'Follow up');
  });
  testWidgets(
      'Windows Ctrl+A and Ctrl+V replace a Unicode draft without sending',
      (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
            body: WindowsAgentChatWorkspace(
          inline: true,
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 1,
          prompt: '/watch',
          conversationContent: const SizedBox.shrink(),
          onSendPrompt: (message) {
            sent.add(message);
            return true;
          },
        ))));
    const draft = 'Café 東京\nReview 🚀';
    final field = find.byKey(const ValueKey('otto-chat-input'));
    await tester.enterText(field, draft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final controller = tester.widget<TextField>(field).controller!;
    expect(controller.selection.textInside(controller.text), draft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selection.isCollapsed, isTrue);
    await tester.tap(find.byTooltip('Select all (Ctrl+A)'));
    await tester.pumpAndSettle();
    expect(controller.selection.textInside(controller.text), draft);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    const pasted = '東京 café.txt\nReview 🧪';
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': pasted};
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.text, pasted);
    await tester.tap(find.byTooltip('Select all (Ctrl+A)'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(sent, isEmpty);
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
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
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
    final before = tester.getTopLeft(find.text('REVIEW & APPROVAL'));
    await tester.dragFrom(tester.getCenter(divider), const Offset(-96, 0));
    await tester.pumpAndSettle();
    expect(
        tester.getTopLeft(find.text('REVIEW & APPROVAL')).dx, before.dx - 96);
    expect(find.text('Keep docs separate'), findsOneWidget);
    expect(find.text('Current proposal'), findsOneWidget);
    expect(sent, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact chat hides the inspector before canvas gets cramped',
      (tester) async {
    tester.view.physicalSize = const Size(850, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WindowsAgentChatWorkspace(
          prompt: 'Review these changes',
          repository: 'Otto',
          branch: 'main',
          changedFileCount: 2,
          onSendPrompt: (_) => true,
          conversationContent: const Center(child: Text('Current proposal')),
        ),
      ),
    ));

    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.byTooltip('Session details'), findsOneWidget);
    expect(find.text('Current proposal'), findsOneWidget);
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
    expect(find.text('WORKFLOW'), findsNothing);
    expect(find.textContaining('Otto groups live working-tree changes'),
        findsOneWidget);
    expect(
        find.text('Analysis returned one slice for review.'), findsOneWidget);
    expect(find.textContaining('Session history is saved'), findsOneWidget);
    expect(find.textContaining('publishing gets its own destination review'),
        findsOneWidget);
    expect(find.text('Repository'), findsNothing);
    expect(find.text('Branch'), findsNothing);
    expect(find.text('Changed files'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Push this branch');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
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
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
    await tester.pumpAndSettle();
    expect(submitted, 'Review the updated parser tests');
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
        isTrue);
    expect(find.text('Otto'), findsWidgets);
    expect(find.text('main'), findsNothing);
    expect(find.text('Repository'), findsNothing);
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
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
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
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
    await tester.pumpAndSettle();
    expect(controller.text, 'keep this request');
    expect(drafts['alpha']?.text, 'keep this request');
    expect(sendCount, 1);

    allowSend = true;
    await tester.tap(find.byKey(const ValueKey('otto-chat-send')));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(drafts.containsKey('alpha'), isFalse);
    expect(sendCount, 2);
  });
}
