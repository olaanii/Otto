import 'dart:async';

import 'package:flutter/material.dart';
import 'workspace_split.dart';
import '../../../core/storage/local_prompt_session_history.dart';

/// Figma-aligned agent conversation frame around the real planning workflow.
/// Conversation copy is limited to the user's saved prompt; proposal and
/// commit state remain owned by [conversationContent].
class WindowsAgentChatWorkspace extends StatefulWidget {
  const WindowsAgentChatWorkspace({
    super.key,
    required this.prompt,
    required this.repository,
    required this.branch,
    required this.changedFileCount,
    this.scope,
    this.scopeMatches = false,
    required this.conversationContent,
    required this.onSendPrompt,
    this.chatProviders = const {},
    this.onAskProvider,
    this.initialDraft = const TextEditingValue(),
    this.onDraftChanged,
    this.transcript = const [],
    this.conversationPrompts = const [],
    this.transcriptReopened = false,
    this.onUnsupportedPublishRequest,
    this.onOpenPublishReview,
  });

  final String prompt;
  final String repository;
  final String branch;
  final int changedFileCount;
  final LocalPromptSelectedScopeSnapshot? scope;
  final bool scopeMatches;
  final Widget conversationContent;
  final FutureOr<bool> Function(String prompt) onSendPrompt;
  final Map<String, String> chatProviders;
  final Future<bool> Function(String prompt, String provider)? onAskProvider;
  final TextEditingValue initialDraft;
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
    _composer.value = widget.initialDraft;
    _composer.addListener(_notifyDraftChanged);
  }

  void _notifyDraftChanged() => widget.onDraftChanged?.call(_composer.value);

  List<LocalPromptMessage> get _visibleTranscript =>
      widget.transcript.isNotEmpty
          ? widget.transcript
          : widget.conversationPrompts
              .map((prompt) => LocalPromptMessage(text: prompt))
              .toList(growable: false);

  @override
  void dispose() {
    _composer.removeListener(_notifyDraftChanged);
    _composer.dispose();
    _composerFocus.dispose();
    _transcriptScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitialTranscriptScroll) {
      _didInitialTranscriptScroll = true;
      _scrollTranscriptToLatest();
    }
  }

  @override
  void didUpdateWidget(covariant WindowsAgentChatWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transcript != widget.transcript) {
      _scrollTranscriptToLatest();
    }
  }

  void _scrollTranscriptToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_transcriptScrollController.hasClients) {
        _transcriptScrollController.jumpTo(
          _transcriptScrollController.position.maxScrollExtent,
        );
      }
    });
  }

  Future<void> _sendPrompt() async {
    if (_isSendingPrompt) return;
    final prompt = _composer.text.trim();
    if (prompt.isEmpty) return;
    final publish = LocalPromptMessage.requestsPublication(prompt);
    if (publish) {
      const response =
          'I can show what is ready and open Publish Review. I will not push, publish, or merge from chat.';
      if (widget.onUnsupportedPublishRequest == null) {
        setState(() => _unsupportedRequest = response);
        _composer.clear();
        _composerFocus.requestFocus();
        return;
      }
    }
    if (RegExp(r'^(please\s+)?(delete|reset)\b', caseSensitive: false)
        .hasMatch(prompt)) {
      setState(() => _unsupportedRequest =
          'That destructive action is not available in chat. No repository changes were made.');
      _composer.clear();
      _composerFocus.requestFocus();
      return;
    }
    setState(() {
      _unsupportedRequest = null;
      _isSendingPrompt = true;
    });
    try {
      final bool sent;
      if (publish) {
        await widget.onUnsupportedPublishRequest!(prompt);
        sent = true;
      } else if (_provider.isNotEmpty) {
        if (!widget.chatProviders.containsKey(_provider)) {
          throw StateError('Provider unavailable');
        }
        sent = await widget.onAskProvider!(prompt, _provider);
      } else {
        sent = await widget.onSendPrompt(prompt);
      }
      if (!mounted) return;
      if (sent) {
        _composer.clear();
      } else {
        setState(() => _unsupportedRequest =
            'Could not save that request. Your draft is still here.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _unsupportedRequest = _provider.isEmpty || publish
            ? 'Could not save that request. Your draft is still here.'
            : 'No reply from ${widget.chatProviders[_provider] ?? _provider}. Check the connection or choose another provider. Your draft is still here.');
      }
    } finally {
      if (mounted) {
        setState(() => _isSendingPrompt = false);
        _composerFocus.requestFocus();
      }
    }
  }

  static const _background = Color(0xff16181a);
  static const _surface = Color(0xff222527);
  static const _border = Color(0xff3b4045);
  static const _foreground = Color(0xfff2f5f7);
  static const _muted = Color(0xffa8b0b5);
  static const _cyan = Color(0xff60cdff);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, constraints) =>
            _workspace(compact: constraints.maxWidth < 800),
      );

  Widget _workspace({required bool compact}) {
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
                _header(compact: compact),
                Expanded(
                  child: LayoutBuilder(builder: (context, constraints) {
                    final transcript = _visibleTranscript;
                    if (transcript.isEmpty && widget.prompt.trim().isEmpty) {
                      return Center(
                          child: SingleChildScrollView(
                              padding: const EdgeInsets.all(32),
                              child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 600),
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
                                                : 'Only messages sent to this provider are shared. Files and local workspace summaries stay on this computer.',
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
                                                  OutlinedButton(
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
                                      ]))));
                    }
                    if (transcript.isEmpty) {
                      return widget.conversationContent;
                    }
                    final hasPlan = widget.prompt.trim().isNotEmpty;
                    final transcriptHeight = (constraints.maxHeight * .38)
                        .clamp(170.0, 360.0)
                        .toDouble();
                    return Column(children: [
                      if (widget.transcriptReopened)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          color: const Color(0xff292922),
                          child: const Text(
                            'Saved Otto transcript · prior results are historical. Current proposals and checks require a fresh repository and hunk match; no host process is resumed.',
                            style: TextStyle(
                                color: Color(0xffe8c259), fontSize: 11),
                          ),
                        ),
                      Flexible(
                        fit: hasPlan ? FlexFit.loose : FlexFit.tight,
                        flex: hasPlan ? 2 : 1,
                        child: ConstrainedBox(
                            constraints: BoxConstraints(
                                maxHeight: hasPlan
                                    ? transcriptHeight
                                    : double.infinity),
                            child: ListView(
                              controller: _transcriptScrollController,
                              padding:
                                  const EdgeInsets.fromLTRB(28, 18, 28, 10),
                              children: [
                                for (final message in transcript)
                                  _messageBubble(message)
                              ],
                            )),
                      ),
                      if (hasPlan)
                        Expanded(flex: 3, child: widget.conversationContent),
                    ]);
                  }),
                ),
                if (_unsupportedRequest != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xff392426),
                        border: Border.all(color: const Color(0xff71464b)),
                        borderRadius: BorderRadius.circular(8),
                      ),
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
                    ),
                  ),
                _composerBar(),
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

  Widget _messageBubble(LocalPromptMessage message) {
    final isUser = message.role == 'user';
    final isSystem = message.role == 'system';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isUser ? _surface : const Color(0xff202325),
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      isUser
                          ? 'You'
                          : (isSystem
                              ? 'Otto · status'
                              : message.action?.startsWith('chat:') == true
                                  ? widget.chatProviders[
                                          message.action!.substring(5)] ??
                                      message.action!.substring(5)
                                  : 'Otto'),
                      style: const TextStyle(
                          color: _cyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w600)),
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
            const Icon(Icons.auto_awesome, size: 17, color: _cyan),
            const SizedBox(width: 9),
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
                    child: SizedBox(
                        width: 360,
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
            if (widget.chatProviders.isNotEmpty || _provider.isNotEmpty)
              Expanded(
                  child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: SizedBox(
                        width: 220,
                        child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                          isExpanded: true,
                          alignment: Alignment.centerRight,
                          value: _provider,
                          dropdownColor: _surface,
                          style:
                              const TextStyle(fontSize: 13, color: _foreground),
                          items: [
                            const DropdownMenuItem(
                                value: '', child: Text('Workspace')),
                            for (final entry in widget.chatProviders.entries)
                              DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(entry.value,
                                      overflow: TextOverflow.ellipsis)),
                            if (_provider.isNotEmpty &&
                                !widget.chatProviders.containsKey(_provider))
                              DropdownMenuItem(
                                  value: _provider,
                                  enabled: false,
                                  child: const Text('Unavailable')),
                          ],
                          onChanged: _isSendingPrompt
                              ? null
                              : (value) {
                                  setState(() {
                                    _provider = value ?? '';
                                    _unsupportedRequest = null;
                                  });
                                  _composerFocus.requestFocus();
                                },
                        )))),
              )),
          ],
        ),
      );

  Widget _composerBar() => Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _composer,
                focusNode: _composerFocus,
                readOnly: _isSendingPrompt,
                minLines: 1,
                maxLines: 3,
                onSubmitted: (_) => _sendPrompt(),
                style: const TextStyle(fontSize: 13, color: _foreground),
                decoration: InputDecoration(
                  hintText: _provider.isEmpty
                      ? 'Ask Otto to review the current workspace…'
                      : 'Message ${widget.chatProviders[_provider] ?? _provider}…',
                  hintStyle: const TextStyle(fontSize: 12, color: _muted),
                  filled: true,
                  fillColor: _surface,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: _border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: _border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: _cyan),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _composer,
              builder: (context, value, _) => IconButton.filled(
                tooltip: _isSendingPrompt ? 'Saving prompt' : 'Send prompt',
                onPressed: _isSendingPrompt || value.text.trim().isEmpty
                    ? null
                    : _sendPrompt,
                style: IconButton.styleFrom(
                  backgroundColor: _cyan,
                  foregroundColor: const Color(0xff17232a),
                ),
                icon: _isSendingPrompt
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xff17232a),
                        ),
                      )
                    : const Icon(Icons.arrow_upward, size: 18),
              ),
            ),
          ],
        ),
      );

  Widget _inspector() => SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SESSION',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 10,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w600,
                color: _muted,
              ),
            ),
            const SizedBox(height: 14),
            _detail('Repository',
                widget.repository.isEmpty ? 'Not selected' : widget.repository),
            _detail('Branch',
                widget.branch.isEmpty ? 'Not verified' : widget.branch),
            _detail('Changed files', '${widget.changedFileCount}'),
            if (widget.scope case final scope?) ...[
              const SizedBox(height: 16),
              const Divider(color: _border),
              const SizedBox(height: 12),
              const Text('Commit selection',
                  style: TextStyle(
                    color: _foreground,
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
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
            ],
            const SizedBox(height: 16),
            const Divider(color: _border),
            const SizedBox(height: 12),
            const Text(
              'LOCAL COMMITS',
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
              'Review the selected hunks before approving a local commit. Publishing requires a separate review.',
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
