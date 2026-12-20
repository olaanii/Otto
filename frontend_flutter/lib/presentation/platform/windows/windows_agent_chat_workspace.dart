import 'review_question.dart';
import '../../../domain/usecases/workspace_review_request.dart';
import 'desktop_controls.dart' as desk;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/errors/exceptions.dart';
import '../../../data/datasources/chat_data_source.dart';
import '../../../domain/models/diff_hunk.dart';
import 'chat_attachment.dart';
import 'workspace_split.dart';
import '../../../core/storage/local_prompt_session_history.dart';

/// Figma-aligned agent conversation frame around the real planning workflow.
/// Conversation copy is limited to the user's saved prompt; proposal and
/// commit state remain owned by [conversationContent].
class WindowsAgentChatWorkspace extends StatefulWidget {
  const WindowsAgentChatWorkspace({
    super.key,
    this.landing,
    this.inline = false,
    this.canCompose = true,
    required this.prompt,
    required this.repository,
    required this.branch,
    required this.changedFileCount,
    this.scope,
    this.scopeMatches = false,
    required this.conversationContent,
    required this.onSendPrompt,
    this.chatProviders = const {},
    this.onManageProviders,
    this.onAskProvider,
    this.readProvider,
    this.saveProvider,
    this.changes = const [],
    this.initialDraft = const TextEditingValue(),
    this.initialReviewQuestion = false,
    this.onReviewQuestionChanged,
    this.onDraftChanged,
    this.transcript = const [],
    this.conversationPrompts = const [],
    this.transcriptReopened = false,
    this.onUnsupportedPublishRequest,
    this.onOpenPublishReview,
  });

  final Widget? landing;
  final bool inline, canCompose;
  final String prompt;
  final String repository;
  final String branch;
  final int changedFileCount;
  final LocalPromptSelectedScopeSnapshot? scope;
  final bool scopeMatches;
  final Widget conversationContent;
  final FutureOr<bool> Function(String prompt) onSendPrompt;
  final Map<String, String> chatProviders;
  final VoidCallback? onManageProviders;
  final Future<bool> Function(String prompt, String provider, ChatRun run)?
      onAskProvider;
  final Future<String?> Function()? readProvider;
  final Future<void> Function(String)? saveProvider;
  final List<FileDiff> changes;
  final TextEditingValue initialDraft;
  final bool initialReviewQuestion;
  final ValueChanged<bool>? onReviewQuestionChanged;
  final ValueChanged<TextEditingValue>? onDraftChanged;
  final List<LocalPromptMessage> transcript;
  final bool transcriptReopened;
  @Deprecated('Use transcript to preserve user and Otto messages.')
  final List<String> conversationPrompts;
  final Future<void> Function(String prompt)? onUnsupportedPublishRequest;
  final VoidCallback? onOpenPublishReview;

  @override
  State<WindowsAgentChatWorkspace> createState() =>
      _WindowsAgentChatWorkspaceState();
}

class _WindowsAgentChatWorkspaceState extends State<WindowsAgentChatWorkspace> {
  final TextEditingController _composer = TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final ScrollController _transcriptScrollController = ScrollController();
  String? _unsupportedRequest;
  bool _didInitialTranscriptScroll = false;
  bool _isSendingPrompt = false;
  String _provider = '';
  bool _providerChosen = false;
  ChatRun? _run;
  String _partial = '';
  String? _pendingMessage;
  bool _focused = false;
  void _focusChanged() {
    if (mounted) setState(() => _focused = _composerFocus.hasFocus);
  }

  ChatAttachment? _attachment;
  Timer? _timer;
  final _elapsed = Stopwatch();

  Future<void> _restoreProvider() async {
    try {
      final saved = await widget.readProvider?.call();
      if (mounted &&
          !_providerChosen &&
          !_isSendingPrompt &&
          saved != null &&
          _composer.text.isEmpty) {
        setState(() => _provider = saved);
      }
    } catch (_) {
      // Keep the session selection if Windows storage is unavailable.
    }
  }

  Future<void> _attach() async {
    final provider = _provider;
    final attachment = await reviewChatDiff(
        context, widget.changes, widget.chatProviders[provider]!, _attachment);
    if (mounted && provider == _provider && attachment != null) {
      setState(() => _attachment = attachment);
      _composerFocus.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    final action = widget.transcript.lastOrNull?.action;
    if (!widget.transcriptReopened &&
        action != null &&
        action.startsWith('chat:') &&
        widget.chatProviders.containsKey(action.substring(5))) {
      _provider = action.substring(5);
    }
    _composerFocus.addListener(_focusChanged);
    _composerFocus.onKeyEvent = (_, event) {
      if (FocusManager.instance.primaryFocus != _composerFocus) {
        return KeyEventResult.ignored;
      }
      final keyboard = HardwareKeyboard.instance;
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyA &&
          keyboard.isControlPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed &&
          !keyboard.isShiftPressed &&
          _composer.value.composing.isCollapsed) {
        _selectDraft();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _reviewQuestion =
        widget.initialReviewQuestion && widget.initialDraft.text.isNotEmpty;
    _composer.value = widget.initialDraft;
    _composer.addListener(_notifyDraftChanged);
    unawaited(_restoreProvider());
  }

  bool _reviewQuestion = false;

  void _notifyDraftChanged() {
    if (_reviewQuestion && _composer.text.isEmpty) {
      _reviewQuestion = false;
      widget.onReviewQuestionChanged?.call(false);
    }
    widget.onDraftChanged?.call(_composer.value);
  }

  void _selectDraft() {
    if (!_composer.value.composing.isCollapsed) return;
    _composerFocus.requestFocus();
    _composer.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _composer.text.length,
    );
  }

  List<LocalPromptMessage> get _visibleTranscript =>
      widget.transcript.isNotEmpty
          ? widget.transcript
          : widget.conversationPrompts
              .map((prompt) => LocalPromptMessage(text: prompt))
              .toList(growable: false);

  @override
  void dispose() {
    _timer?.cancel();
    _run?.cancel.cancel();
    _composer.removeListener(_notifyDraftChanged);
    _composer.dispose();
    _composerFocus.removeListener(_focusChanged);
    _composerFocus.dispose();
    _transcriptScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitialTranscriptScroll) {
      _didInitialTranscriptScroll = true;
      _scrollTranscriptToLatest(force: true);
    }
  }

  @override
  void didUpdateWidget(covariant WindowsAgentChatWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Parent restoration can finish after this composer was first built. Adopt
    // that saved value only while the user has not started editing the field.
    if (oldWidget.initialDraft != widget.initialDraft &&
        _composer.value == oldWidget.initialDraft) {
      _composer.value = widget.initialDraft;
      _reviewQuestion =
          widget.initialReviewQuestion && widget.initialDraft.text.isNotEmpty;
    }
    if (oldWidget.transcript != widget.transcript) {
      final followTranscript = !_transcriptScrollController.hasClients ||
          _transcriptScrollController.position.extentAfter <= 80;
      _scrollTranscriptToLatest(force: followTranscript);
    }
  }

  void _scrollTranscriptToLatest({bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_transcriptScrollController.hasClients) {
        final position = _transcriptScrollController.position;
        if (force || position.extentAfter <= 80) {
          position.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  void _prepareQuestion(String question) {
    if (!mounted) return;
    if (_isSendingPrompt || _composer.text.isNotEmpty || _attachment != null) {
      setState(() => _unsupportedRequest =
          'Finish the current message and clear attachments before drafting a review question.');
      return;
    }
    _reviewQuestion = true;
    widget.onReviewQuestionChanged?.call(true);
    _composer.value = TextEditingValue(
        text: question,
        selection: TextSelection.collapsed(offset: question.length));
    setState(() => _unsupportedRequest = null);
    _composerFocus.requestFocus();
  }

  bool _routesLocally(String text) {
    final prompt = text.trim();
    if (WorkspaceReviewRequest.watch(prompt) ||
        prompt.toLowerCase() == '/review') return true;
    return !_reviewQuestion &&
        !LocalPromptMessage.requestsPublication(prompt) &&
        WorkspaceReviewRequest.matches(prompt);
  }

  Future<void> _sendPrompt() async {
    if (_isSendingPrompt ||
        !widget.canCompose ||
        !_composer.value.composing.isCollapsed) return;
    final prompt = _composer.text.trim();
    if (prompt.isEmpty) return;
    final localReview = _routesLocally(prompt);
    if (_provider.isEmpty && _reviewQuestion && !localReview) {
      // The inline hint follows the draft and disappears when it is cleared.
      _composerFocus.requestFocus();
      return;
    }
    if (localReview && _attachment != null) {
      setState(() => _unsupportedRequest =
          'Local review uses the whole working tree. Remove the attachment to continue.');
      return;
    }
    if (_reviewQuestion && !localReview && _attachment == null) {
      setState(() => _unsupportedRequest =
          'Attach working changes before sending this review question.');
      _composerFocus.requestFocus();
      return;
    }
    final publish = LocalPromptMessage.requestsPublication(prompt);
    if (publish) {
      const response =
          'I can show what is ready and open Publish Review. I will not push, publish, or merge from chat.';
      if (widget.onUnsupportedPublishRequest == null) {
        setState(() => _unsupportedRequest = response);
        _composerFocus.requestFocus();
        return;
      }
    }
    if (RegExp(r'^(please\s+)?(delete|reset)\b', caseSensitive: false)
        .hasMatch(prompt)) {
      setState(() => _unsupportedRequest =
          'That destructive action is not available in chat. No repository changes were made.');
      _composerFocus.requestFocus();
      return;
    }
    _providerChosen = true;
    // Release the native text client before the launcher becomes a session.
    // A focused node can otherwise survive without a Windows input connection.
    _composerFocus.unfocus();
    if (_provider.isNotEmpty && !publish && !localReview) {
      _run = ChatRun(
          attachment: _attachment?.text ?? '',
          onText: (text) {
            if (!mounted || _run?.cancel.isCancelled != false) return;
            setState(() => _partial = text);
          });
      _elapsed
        ..reset()
        ..start();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    setState(() {
      _unsupportedRequest = null;
      _isSendingPrompt = true;
      _pendingMessage = prompt;
    });
    _scrollTranscriptToLatest(force: true);
    try {
      final bool sent;
      if (publish) {
        await widget.onUnsupportedPublishRequest!(prompt);
        sent = true;
      } else if (_provider.isNotEmpty && !localReview) {
        if (!widget.chatProviders.containsKey(_provider)) {
          throw StateError('Provider unavailable');
        }
        sent = await widget.onAskProvider!(prompt, _provider, _run!);
      } else {
        sent = await widget.onSendPrompt(prompt);
      }
      if (!mounted) return;
      if (sent) {
        _attachment = null;
        _composer.clear();
      }
    } on ChatFailure catch (error) {
      if (mounted) setState(() => _unsupportedRequest = error.message);
    } on NetworkException {
      if (mounted)
        setState(() => _unsupportedRequest = _run?.cancel.isCancelled == true
            ? 'Stopped. Your draft is still here.'
            : 'Connection interrupted or timed out. Check the local daemon and retry.');
    } on ClerkAuthException {
      if (mounted)
        setState(() =>
            _unsupportedRequest = 'Access denied. Check your Otto session.');
    } on ServerException catch (error) {
      if (!mounted) return;
      final serverMessage = error.message.trim();
      final reason = switch (error.statusCode) {
        503 when serverMessage.isNotEmpty => serverMessage,
        504 => 'Provider timed out. Retry or send a smaller diff.',
        424 => 'Check your ChatGPT sign-in in Codex CLI and retry.',
        502 when serverMessage.isNotEmpty => serverMessage,
        _ => 'Provider request failed. Retry or choose another provider.',
      };
      setState(() => _unsupportedRequest = reason);
    } catch (_) {
      if (mounted) {
        setState(() => _unsupportedRequest = _provider.isEmpty ||
                publish ||
                localReview
            ? 'Could not save that request. Your draft is still here.'
            : 'No reply from ${widget.chatProviders[_provider] ?? _provider}. Check the connection or choose another provider. Your draft is still here.');
      }
    } finally {
      _timer?.cancel();
      _elapsed.stop();
      if (_run?.cancel.isCancelled == true) {
        _unsupportedRequest = 'Stopped. Your draft is still here.';
      }
      _run = null;
      _partial = '';
      if (mounted) {
        setState(() {
          _pendingMessage = null;
          _isSendingPrompt = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !_isSendingPrompt &&
              _composerFocus.canRequestFocus &&
              ModalRoute.isCurrentOf(context) == true) {
            _composerFocus.requestFocus();
          }
        });
      }
    }
  }

  static const _background = Color(0xff141517);
  static const _surface = Color(0xff222527);
  static const _border = Color(0xff3b4045);
  static const _foreground = Color(0xfff2f5f7);
  static const _muted = Color(0xffa8b0b5);
  static const _cyan = desk.accent;
  static const _conversationMaxWidth = 840.0;

  @override
  Widget build(BuildContext context) => ReviewComposer(
      prepare: _prepareQuestion,
      child: LayoutBuilder(
        builder: (_, constraints) =>
            _workspace(compact: widget.inline || constraints.maxWidth < 900),
      ));

  Widget _workspace({required bool compact}) {
    if (widget.inline && widget.landing == null && widget.prompt.isNotEmpty) {
      return ColoredBox(
          color: _background,
          child: Center(
              child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _conversationMaxWidth),
                  child: _workspaceBody(true))));
    }
    return _workspaceBody(compact);
  }

  Widget _workspaceBody(bool compact) {
    return ColoredBox(
      color: _background,
      child: WorkspaceSplit(
        initialWidth: 280,
        enabled: !compact,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.inline) _header(compact: compact),
                Expanded(
                  child: LayoutBuilder(builder: (context, constraints) {
                    final saved = _visibleTranscript;
                    final transcript = [
                      ...saved,
                      if (_pendingMessage != null)
                        LocalPromptMessage(text: _pendingMessage!)
                    ];
                    if (widget.landing != null && transcript.isEmpty)
                      return widget.landing!;
                    if (transcript.isEmpty && widget.prompt.trim().isEmpty) {
                      return Center(
                          child: _withinComposerWidth(SingleChildScrollView(
                              padding: const EdgeInsets.all(32),
                              child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                      maxWidth: _conversationMaxWidth),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text('What can I help you with?',
                                            style: TextStyle(
                                                fontSize: 24,
                                                fontWeight: FontWeight.w600,
                                                color: _foreground)),
                                        const SizedBox(height: 10),
                                        Text(
                                            _provider.isEmpty
                                                ? 'Ask about the working tree or describe how to group changes into commits.'
                                                : _provider == 'codex-chatgpt'
                                                    ? 'Uses your ChatGPT sign-in through Codex CLI. Attach changes to include code.'
                                                    : 'Share changes with this provider by attaching a reviewed diff.',
                                            style:
                                                const TextStyle(color: _muted)),
                                        if (_provider.isEmpty) ...[
                                          const SizedBox(height: 20),
                                          const Text('Suggested requests',
                                              style: TextStyle(
                                                  color: _foreground)),
                                          const SizedBox(height: 10),
                                          Wrap(
                                              spacing: 8,
                                              runSpacing: 8,
                                              children: [
                                                for (final request in [
                                                  widget.changedFileCount > 0
                                                      ? 'What changed?'
                                                      : 'Explain this workspace',
                                                  if (widget.changedFileCount >
                                                      0)
                                                    'Plan commits for my changes',
                                                  'What can you do?'
                                                ])
                                                  desk.SurfaceAction(
                                                      onPressed: () {
                                                        _composerFocus
                                                            .requestFocus();
                                                        final existing =
                                                            _composer.text;
                                                        final insertion =
                                                            existing.isEmpty
                                                                ? request
                                                                : '\n$request';
                                                        final selection =
                                                            _composer.selection;
                                                        final start = selection
                                                                .isValid
                                                            ? selection.start
                                                            : existing.length;
                                                        final end = selection
                                                                .isValid
                                                            ? selection.end
                                                            : existing.length;
                                                        final value = existing
                                                            .replaceRange(start,
                                                                end, insertion);
                                                        _composer.value =
                                                            TextEditingValue(
                                                          text: value,
                                                          selection: TextSelection
                                                              .collapsed(
                                                                  offset: start +
                                                                      insertion
                                                                          .length),
                                                        );
                                                      },
                                                      child: Text(request))
                                              ]),
                                        ],
                                      ])))));
                    }
                    if (transcript.isEmpty) {
                      return _withinComposerWidth(widget.conversationContent);
                    }
                    final hasPlan = widget.prompt.trim().isNotEmpty;
                    final transcriptHeight = (constraints.maxHeight * .32)
                        .clamp(170.0, 360.0)
                        .toDouble();
                    const inset = EdgeInsets.fromLTRB(20, 20, 20, 4);
                    final messages = hasPlan
                        ? SingleChildScrollView(
                            controller: _transcriptScrollController,
                            padding: inset,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: transcript.map(_messageBubble).toList(),
                            ),
                          )
                        : ListView.builder(
                            controller: _transcriptScrollController,
                            padding: inset,
                            itemCount: transcript.length,
                            itemBuilder: (_, index) =>
                                _messageBubble(transcript[index]),
                          );
                    return Column(children: [
                      if (widget.transcriptReopened)
                        _withinComposerWidth(Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          child: Text(
                            'Saved conversation · Previous checks are historical. No agent was restarted.',
                            style: desk.face(12, color: desk.quiet),
                          ),
                        )),
                      if (hasPlan)
                        ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: transcriptHeight),
                            child: _withinComposerWidth(messages))
                      else
                        Expanded(child: _withinComposerWidth(messages)),
                      if (hasPlan)
                        Expanded(
                            child: _withinComposerWidth(
                                widget.conversationContent)),
                    ]);
                  }),
                ),
                if (_unsupportedRequest != null)
                  _withinComposerWidth(Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xff392426),
                        border: Border.all(color: const Color(0xff71464b)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(children: [
                        Expanded(
                            child: Semantics(
                          liveRegion: true,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              _unsupportedRequest!,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: Color(0xffffb4a9),
                              ),
                            ),
                          ),
                        )),
                        IconButton(
                          tooltip: 'Dismiss message',
                          icon: const Icon(Icons.close,
                              size: 16, color: _foreground),
                          onPressed: () {
                            setState(() => _unsupportedRequest = null);
                            _composerFocus.requestFocus();
                          },
                        ),
                      ]),
                    ),
                  )),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _composer,
                  builder: (_, draft, __) {
                    final local = _routesLocally(draft.text);
                    if (!local && (!_reviewQuestion || _provider.isNotEmpty)) {
                      return const SizedBox.shrink();
                    }
                    return _withinComposerWidth(Semantics(
                      liveRegion: true,
                      child: Text(
                        local
                            ? 'Runs locally in Workspace. No AI request will be sent.'
                            : 'Choose an AI connection below to ask about this review.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ));
                  },
                ),
                if (_partial.isNotEmpty)
                  _withinComposerWidth(ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 128),
                    child: SingleChildScrollView(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: SelectableText(_partial,
                          style: const TextStyle(color: _foreground)),
                    ),
                  )),
                if (_attachment != null)
                  _withinComposerWidth(Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                          padding: const EdgeInsets.only(left: 20),
                          child: InputChip(
                              label: Text('Snapshot · ${_attachment!.summary}'),
                              onDeleted: _isSendingPrompt
                                  ? null
                                  : () =>
                                      setState(() => _attachment = null))))),
                if (_run != null)
                  _withinComposerWidth(Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(children: [
                        Expanded(
                            child: Text(
                                _run!.saving
                                    ? 'Saving reply…'
                                    : '${_partial.isEmpty ? "Waiting for" : "Receiving from"} ${widget.chatProviders[_provider]} · ${_elapsed.elapsed.inSeconds}s',
                                style: const TextStyle(color: _muted))),
                        desk.SurfaceAction(
                            bare: true,
                            onPressed: _run!.saving
                                ? null
                                : () {
                                    if (_run?.saving == false)
                                      _run?.cancel.cancel();
                                  },
                            icon: const Icon(Icons.stop, size: 16),
                            child: const Text('Stop')),
                      ]))),
                if (widget.canCompose) _composerBar(compact),
              ],
            ),
          ),
          if (!compact) ...[
            const VerticalDivider(width: 1, thickness: 1, color: _border),
            SizedBox(width: 280, child: _inspector()),
          ],
        ],
      ),
    );
  }

  /// Aligns conversation content with the centered composer column.
  Widget _withinComposerWidth(Widget child) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _conversationMaxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );

  Widget _messageBubble(LocalPromptMessage message) {
    final isUser = message.role == 'user';
    final isSystem = message.role == 'system';
    if (isUser && widget.inline && message.action == null) {
      return Align(
          alignment: Alignment.centerRight,
          child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: desk.ChoiceMenu(
                  width: 190,
                  entries: [
                    (
                      id: 'copy',
                      label: 'Copy message',
                      icon: Icons.copy_outlined
                    ),
                    if (!_isSendingPrompt)
                      (
                        id: 'edit',
                        label: 'Edit as new prompt',
                        icon: Icons.edit_outlined
                      ),
                  ],
                  onSelected: (value) {
                    if (value == 'copy') {
                      Clipboard.setData(ClipboardData(text: message.text));
                    } else {
                      final text = [_composer.text, message.text]
                          .where((e) => e.isNotEmpty)
                          .join('\n');
                      _composer.value = TextEditingValue(
                          text: text,
                          selection:
                              TextSelection.collapsed(offset: text.length));
                      _composerFocus.requestFocus();
                    }
                  },
                  child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 9),
                      decoration: const BoxDecoration(
                          color: Color(0xff2a2d33),
                          borderRadius: BorderRadius.only(
                              topLeft: Radius.circular(16),
                              topRight: Radius.circular(16),
                              bottomLeft: Radius.circular(16),
                              bottomRight: Radius.circular(4))),
                      child: Text(message.text,
                          style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              color: desk.ink))))));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isUser ? _surface : const Color(0xff202325),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                        child: Text(
                            isUser
                                ? 'You'
                                : (isSystem
                                    ? 'Otto · status'
                                    : message.action?.startsWith('chat:') ==
                                            true
                                        ? widget.chatProviders[
                                                message.action!.substring(5)] ??
                                            message.action!.substring(5)
                                        : 'Otto'),
                            style: const TextStyle(
                                color: _cyan,
                                fontSize: 10,
                                fontWeight: FontWeight.w600))),
                    IconButton(
                        tooltip: 'Copy message',
                        iconSize: 15,
                        constraints: const BoxConstraints.tightFor(
                            width: 32, height: 32),
                        onPressed: () => Clipboard.setData(
                            ClipboardData(text: message.text)),
                        icon: const Icon(Icons.copy_outlined)),
                    if (isUser)
                      IconButton(
                          tooltip: 'Edit as new prompt',
                          iconSize: 15,
                          constraints: const BoxConstraints.tightFor(
                              width: 32, height: 32),
                          onPressed: _isSendingPrompt
                              ? null
                              : () {
                                  final text = [_composer.text, message.text]
                                      .where((s) => s.isNotEmpty)
                                      .join('\n');
                                  _composer.value = TextEditingValue(
                                      text: text,
                                      selection: TextSelection.collapsed(
                                          offset: text.length));
                                  _composerFocus.requestFocus();
                                },
                          icon: const Icon(Icons.edit_outlined)),
                  ]),
                  const SizedBox(height: 5),
                  SelectionArea(
                      child: Text(message.text,
                          style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 13,
                              height: 1.45,
                              color: _foreground))),
                  if (message.action == 'openPublishReview') ...[
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: widget.onOpenPublishReview,
                      child: const Text('Open Publish Review'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header({required bool compact}) => Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _border)),
        ),
        child: Row(
          children: [
            const Text(
              'Agent chat',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _foreground,
              ),
            ),
            if (compact)
              IconButton(
                tooltip: 'Session details',
                icon: const Icon(Icons.info_outline, size: 18, color: _muted),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => Dialog(
                    backgroundColor: _background,
                    insetPadding: const EdgeInsets.all(16),
                    child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: 360,
                          maxHeight:
                              MediaQuery.sizeOf(dialogContext).height - 32,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            CloseButton(
                                color: _foreground,
                                onPressed: () => Navigator.pop(dialogContext)),
                            Flexible(child: _inspector()),
                          ],
                        )),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _picker() => desk.ChoiceMenu(
        key: const ValueKey('provider-menu'),
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Text(widget.chatProviders[_provider] ?? 'Workspace',
                style: desk.face(12.5, color: desk.quiet),
                overflow: TextOverflow.ellipsis)),
        value: _provider,
        entries: [
          (id: '', label: 'Workspace', icon: Icons.folder_outlined),
          for (final entry in widget.chatProviders.entries)
            (id: entry.key, label: entry.value, icon: Icons.hub_outlined),
          if (widget.onManageProviders != null)
            (
              id: 'manage',
              label: 'Manage AI connections',
              icon: Icons.tune_rounded
            ),
        ],
        onSelected: _isSendingPrompt
            ? null
            : (value) async {
                if (value == 'manage') {
                  widget.onManageProviders?.call();
                  return;
                }
                setState(() {
                  _providerChosen = true;
                  _attachment = null;
                  _provider = value;
                  _unsupportedRequest = null;
                });
                _composerFocus.requestFocus();
                try {
                  await widget.saveProvider?.call(_provider);
                } catch (_) {
                  if (mounted)
                    setState(() => _unsupportedRequest =
                        'Could not remember this provider for the project.');
                }
              },
      );
  Widget _composerBar(bool compact) => Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _conversationMaxWidth),
          child: Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, compact ? 10 : 18),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.landing != null &&
                        _attachment == null &&
                        !_isSendingPrompt)
                      ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _composer,
                          builder: (_, draft, __) => draft.text.isNotEmpty
                              ? const SizedBox.shrink()
                              : Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Wrap(spacing: 6, children: [
                                        if (widget.changedFileCount > 0)
                                          desk.SurfaceAction(
                                              bare: true,
                                              onPressed: () {
                                                _composer.text =
                                                    WorkspaceReviewRequest
                                                        .prompt;
                                                _sendPrompt();
                                              },
                                              child: Text(_provider.isEmpty
                                                  ? 'Organize changes and prepare draft PRs'
                                                  : 'Review locally and prepare draft PRs')),
                                        Tooltip(
                                            message:
                                                'Group edits locally as you save · /watch',
                                            child: desk.SurfaceAction(
                                                bare: true,
                                                icon: const Icon(Icons.sync,
                                                    size: 15),
                                                onPressed: () {
                                                  _composer.text = '/watch';
                                                  _sendPrompt();
                                                },
                                                child: const Text(
                                                    'Start live grouping'))),
                                      ])))),
                    AnimatedContainer(
                        key: const ValueKey('otto-chat-composer-surface'),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 120),
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                        decoration: BoxDecoration(
                            color: const Color(0xff202227),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: _focused
                                    ? const Color(0xff788493)
                                    : const Color(0xff404347)),
                            boxShadow: const [
                              BoxShadow(
                                  color: Color(0x25000000),
                                  blurRadius: 16,
                                  offset: Offset(0, 4))
                            ]),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 3),
                              child: Focus(
                                  canRequestFocus: false,
                                  onKeyEvent: (_, event) {
                                    if (event.logicalKey !=
                                            LogicalKeyboardKey.enter &&
                                        event.logicalKey !=
                                            LogicalKeyboardKey.numpadEnter)
                                      return KeyEventResult.ignored;
                                    if (HardwareKeyboard
                                            .instance.isShiftPressed ||
                                        !_composer.value.composing.isCollapsed)
                                      return KeyEventResult.ignored;
                                    if (event is KeyDownEvent) _sendPrompt();
                                    return KeyEventResult.handled;
                                  },
                                  child: TextField(
                                      key: const ValueKey('otto-chat-input'),
                                      controller: _composer,
                                      focusNode: _composerFocus,
                                      readOnly: _isSendingPrompt,
                                      minLines: widget.prompt.isEmpty ? 2 : 1,
                                      maxLines: 5,
                                      keyboardType: TextInputType.multiline,
                                      textInputAction: TextInputAction.newline,
                                      cursorColor: desk.ink,
                                      style: desk.face(14),
                                      decoration: InputDecoration.collapsed(
                                          hintText: _provider.isEmpty
                                              ? 'Ask about this project or describe a change…'
                                              : 'Message ${widget.chatProviders[_provider] ?? _provider}…',
                                          hintStyle: desk.face(14,
                                              color: desk.quiet))))),
                          const SizedBox(height: 8),
                          LayoutBuilder(
                              builder: (_, bounds) => Row(children: [
                                    if (widget.chatProviders
                                        .containsKey(_provider))
                                      Tooltip(
                                          message: 'Attach working changes',
                                          child: desk.SurfaceAction(
                                              bare: true,
                                              onPressed: _isSendingPrompt
                                                  ? null
                                                  : _attach,
                                              child: const Icon(
                                                  Icons.add_rounded,
                                                  size: 19))),
                                    Expanded(
                                        child: Row(children: [
                                      Flexible(flex: 2, child: _picker()),
                                      const SizedBox(width: 10),
                                      if (compact && bounds.maxWidth >= 390)
                                        Flexible(
                                            child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                              const Text('·',
                                                  style: TextStyle(
                                                      color: desk.quiet)),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                  child: Text(widget.branch,
                                                      style: desk.face(12,
                                                          color: desk.quiet),
                                                      overflow: TextOverflow
                                                          .ellipsis))
                                            ])),
                                    ])),
                                    ValueListenableBuilder<TextEditingValue>(
                                      valueListenable: _composer,
                                      builder: (_, draft, __) {
                                        if (draft.text.isEmpty) {
                                          return widget.prompt.isEmpty &&
                                                  bounds.maxWidth >= 630
                                              ? Text(
                                                  'Shift + Enter for a new line',
                                                  style: desk.face(11,
                                                      color: desk.quiet))
                                              : const SizedBox.shrink();
                                        }
                                        return Tooltip(
                                          message: 'Select all (Ctrl+A)',
                                          child: desk.SurfaceAction(
                                            bare: true,
                                            onPressed:
                                                draft.composing.isCollapsed
                                                    ? _selectDraft
                                                    : null,
                                            child: const Icon(
                                                Icons.select_all_rounded,
                                                size: 17),
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 10),
                                    ValueListenableBuilder<TextEditingValue>(
                                        valueListenable: _composer,
                                        builder: (_, value, __) => Tooltip(
                                            message: _isSendingPrompt
                                                ? 'Sending…'
                                                : 'Enter to send · Shift+Enter for a new line',
                                            child: desk.SurfaceAction(
                                                key: const ValueKey(
                                                    'otto-chat-send'),
                                                primary: true,
                                                padding:
                                                    const EdgeInsets.all(8),
                                                onPressed: _isSendingPrompt ||
                                                        !value.composing
                                                            .isCollapsed ||
                                                        value.text
                                                            .trim()
                                                            .isEmpty
                                                    ? null
                                                    : _sendPrompt,
                                                child: Icon(
                                                    _isSendingPrompt
                                                        ? Icons
                                                            .more_horiz_rounded
                                                        : Icons.arrow_upward_rounded,
                                                    size: 18))))
                                  ])),
                        ]))
                  ]))));

  Widget _inspector() => SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.scope case final scope?) ...[
              const Text('COMMIT SELECTION',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 10,
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  )),
              const SizedBox(height: 8),
              _detail('Selected hunks', '${scope.hunkFingerprints.length}'),
              _detail('Base branch', scope.branch),
              const SizedBox(height: 8),
              Text(
                !widget.scopeMatches
                    ? 'Working changes differ from the saved selection. Review the plan again.'
                    : widget.transcriptReopened
                        ? 'Working changes match. Review the saved selection and rerun checks.'
                        : 'Working changes match this selection.',
                style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color:
                        widget.scopeMatches ? _cyan : const Color(0xffffcc66)),
              ),
              const SizedBox(height: 16),
              const Divider(color: _border),
              const SizedBox(height: 12),
            ],
            const Text(
              'REVIEW & APPROVAL',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 10,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w600,
                color: _muted,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Otto groups live working-tree changes and checks the reviewed snapshot. You approve each local commit; publishing gets its own destination review.',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 1.45,
                color: _muted,
              ),
            ),
            const SizedBox(height: 24),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 15, color: _cyan),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Session history is saved on this computer. Reopen a session to review its messages and previous checks.',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 11,
                      height: 1.4,
                      color: _muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _detail(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(label,
                  style: const TextStyle(fontSize: 12, color: _muted)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: _foreground),
              ),
            ),
          ],
        ),
      );
}
