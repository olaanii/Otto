import 'desktop_controls.dart' as desk;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';
import '../../../domain/usecases/workspace_review_request.dart';

/// Bottom prompt composer and metadata bar matching Figma frames 254:181, 254:310, 256:863, 257:1174.
class LauncherComposer extends StatefulWidget {
  final String activeModelName;
  final List<String> availableModels;
  final bool isAutoEnabled;
  final bool showComputerAndFolder;
  final VoidCallback? onBrowseFolder;
  final ValueChanged<String>? onSubmitPrompt;
  final Future<bool> Function(String)? onStartSession;
  final TextEditingValue initialDraft;
  final ValueChanged<TextEditingValue>? onDraftChanged;
  final ValueChanged<String>? onRefineWithAi;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onToggleAuto;
  final VoidCallback? onStatusRingTap;
  final VoidCallback? onSyncNow;
  final int maxLocPerCommit;
  final bool showSyncPopover;
  final bool offerReview;

  const LauncherComposer({
    super.key,
    required this.activeModelName,
    required this.availableModels,
    required this.isAutoEnabled,
    this.showComputerAndFolder = true,
    this.onBrowseFolder,
    this.onSubmitPrompt,
    this.onStartSession,
    this.initialDraft = const TextEditingValue(),
    this.onDraftChanged,
    this.onRefineWithAi,
    this.onSelectModel,
    this.onToggleAuto,
    this.onStatusRingTap,
    this.onSyncNow,
    this.maxLocPerCommit = 80,
    this.showSyncPopover = false,
    this.offerReview = false,
  });

  @override
  State<LauncherComposer> createState() => _LauncherComposerState();
}

class _LauncherComposerState extends State<LauncherComposer> {
  final _ctrl = TextEditingController();
  bool _hasText = false;
  bool _saving = false;
  bool _refineHovered = false;
  bool _syncHovered = false;

  @override
  void initState() {
    super.initState();
    _ctrl.value = widget.initialDraft;
    _hasText = _ctrl.text.trim().isNotEmpty;
    _ctrl.addListener(() {
      widget.onDraftChanged?.call(_ctrl.value);
      final nonEmpty = _ctrl.text.trim().isNotEmpty;
      if (nonEmpty != _hasText) {
        setState(() => _hasText = nonEmpty);
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _saving) return;
    final start = widget.onStartSession;
    if (start == null) {
      if (widget.onSubmitPrompt == null) return;
      widget.onSubmitPrompt!(text);
      _ctrl.clear();
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await start(text);
      if (mounted && saved && _ctrl.text.trim() == text) _ctrl.clear();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _refine() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onRefineWithAi?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.offerReview &&
                !_hasText &&
                widget.onStartSession != null)
              Align(
                alignment: Alignment.centerLeft,
                child: desk.SurfaceAction(
                  bare: true,
                  icon: const Icon(Icons.fact_check_outlined, size: 17),
                  child: const Text('Organize changes and prepare draft PRs'),
                  onPressed: _saving
                      ? null
                      : () {
                          _ctrl.text = WorkspaceReviewRequest.prompt;
                          _submit();
                        },
                ),
              ),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: OttoColors.surface,
                borderRadius: BorderRadius.circular(OttoRadii.composer),
                border: Border.all(color: OttoColors.border, width: 1),
              ),
              child: Row(
                children: [
                  if (widget.onBrowseFolder != null) ...[
                    Tooltip(
                      message: 'Choose folder',
                      child: InkWell(
                        onTap: widget.onBrowseFolder,
                        borderRadius: BorderRadius.circular(4),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: Center(
                            child: SvgPicture.asset(
                              'assets/icons/icon_plus.svg',
                              width: 16,
                              height: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      readOnly: _saving,
                      onSubmitted: (_) => _submit(),
                      style: OttoTypography.inter(
                        size: 13,
                        weight: _hasText ? FontWeight.w600 : FontWeight.w400,
                        color: _hasText
                            ? OttoColors.textComposerActive
                            : OttoColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Describe how to slice, rebase, or sync',
                        hintStyle: OttoTypography.inter(
                          size: 13,
                          weight: FontWeight.w400,
                          color: OttoColors.textMuted,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_hasText && widget.onRefineWithAi != null) ...[
                    const SizedBox(width: 8),
                    MouseRegion(
                      onEnter: (_) => setState(() => _refineHovered = true),
                      onExit: (_) => setState(() => _refineHovered = false),
                      child: InkWell(
                        onTap: _refine,
                        borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                        child: Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            color: _refineHovered
                                ? OttoColors.hoverSurface
                                : OttoColors.raisedRow,
                            borderRadius:
                                BorderRadius.circular(OttoRadii.buttonMd),
                            border:
                                Border.all(color: OttoColors.border, width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SvgPicture.asset(
                                'assets/icons/icon_refine_sparkle.svg',
                                width: 14,
                                height: 14,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Refine with AI',
                                style: OttoTypography.inter(
                                  size: 13,
                                  weight: FontWeight.w600,
                                  color: OttoColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_hasText)
                    IconButton(
                      tooltip: _saving ? 'Saving session' : 'Submit',
                      onPressed: _saving ? null : _submit,
                      color: OttoColors.textSecondary,
                      icon: _saving
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.keyboard_return_rounded, size: 18),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 15),
            SizedBox(
              width: double.infinity,
              child: Row(
                mainAxisAlignment: widget.showComputerAndFolder
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.end,
                children: [
                  if (widget.showComputerAndFolder)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SvgPicture.asset(
                          'assets/icons/icon_laptop.svg',
                          width: 14,
                          height: 14,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'This computer',
                          style: OttoTypography.inter(
                            size: 12,
                            color: OttoColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: desk.ChoiceMenu(
                            value: widget.activeModelName,
                            onSelected: widget.onSelectModel,
                            entries: [
                              for (final m in widget.availableModels)
                                (
                                  id: m,
                                  label: m,
                                  icon: Icons.auto_awesome_outlined
                                ),
                            ],
                            child: Text(
                              widget.activeModelName,
                              style: OttoTypography.inter(
                                size: 12,
                                color: OttoColors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ),
                        if (widget.onToggleAuto != null) ...[
                          const SizedBox(width: 10),
                          InkWell(
                            onTap: widget.onToggleAuto,
                            borderRadius: BorderRadius.circular(4),
                            child: Text(
                              'Auto',
                              style: OttoTypography.inter(
                                size: 12,
                                color: widget.isAutoEnabled
                                    ? OttoColors.textPrimary
                                    : OttoColors.textMuted,
                              ),
                            ),
                          ),
                        ],
                        if (widget.onStatusRingTap != null) ...[
                          const SizedBox(width: 10),
                          Tooltip(
                            message: 'Sync & Guardrail Status',
                            child: InkWell(
                              onTap: widget.onStatusRingTap,
                              borderRadius: BorderRadius.circular(999),
                              child: SvgPicture.asset(
                                'assets/icons/status_ring.svg',
                                width: 12,
                                height: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (widget.showSyncPopover)
          Positioned(
            right: -8,
            bottom: 46,
            child: Container(
              width: 229,
              height: 80,
              padding: const EdgeInsets.fromLTRB(7, 5, 5, 8),
              decoration: BoxDecoration(
                color: OttoColors.surface,
                borderRadius: BorderRadius.circular(OttoRadii.popover),
                border: Border.all(color: OttoColors.border, width: 1),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x52000000),
                    blurRadius: 16,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.topRight,
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _syncHovered = true),
                      onExit: (_) => setState(() => _syncHovered = false),
                      child: InkWell(
                        onTap: widget.onSyncNow,
                        borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                        child: Container(
                          width: 66,
                          height: 21,
                          decoration: BoxDecoration(
                            color: _syncHovered
                                ? OttoColors.hoverSurface
                                : OttoColors.buttonBg,
                            borderRadius:
                                BorderRadius.circular(OttoRadii.buttonMd),
                            border: Border.all(
                                color: OttoColors.borderInput, width: 1),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Sync now',
                            style: OttoTypography.inter(
                              size: 12,
                              color: OttoColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          '\$0 token cost',
                          style: OttoTypography.mono(
                            size: 11.5,
                            weight: FontWeight.w500,
                            color: OttoColors.statusGreen,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Guardrail: ≤${widget.maxLocPerCommit} LOC',
                          style: OttoTypography.inter(
                            size: 12,
                            color: OttoColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
