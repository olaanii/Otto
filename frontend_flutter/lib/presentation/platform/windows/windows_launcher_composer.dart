import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'windows_fluent_theme.dart';

/// Bottom prompt composer and metadata bar matching Figma frames 254:181, 254:310, 256:863, 257:1174.
class LauncherComposer extends StatefulWidget {
  final String activeModelName;
  final List<String> availableModels;
  final bool isAutoEnabled;
  final bool showComputerAndFolder;
  final VoidCallback onBrowseFolder;
  final ValueChanged<String>? onSubmitPrompt;
  final ValueChanged<String>? onRefineWithAi;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onToggleAuto;
  final VoidCallback? onStatusRingTap;
  final VoidCallback? onSyncNow;
  final int maxLocPerCommit;
  final bool showSyncPopover;

  const LauncherComposer({
    super.key,
    required this.activeModelName,
    required this.availableModels,
    required this.isAutoEnabled,
    this.showComputerAndFolder = true,
    required this.onBrowseFolder,
    this.onSubmitPrompt,
    this.onRefineWithAi,
    this.onSelectModel,
    this.onToggleAuto,
    this.onStatusRingTap,
    this.onSyncNow,
    this.maxLocPerCommit = 80,
    this.showSyncPopover = false,
  });

  @override
  State<LauncherComposer> createState() => _LauncherComposerState();
}

class _LauncherComposerState extends State<LauncherComposer> {
  final _ctrl = TextEditingController();
  bool _hasText = false;
  bool _refineHovered = false;
  bool _syncHovered = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() {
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

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onSubmitPrompt?.call(text);
    _ctrl.clear();
  }

  void _refine() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    if (widget.onRefineWithAi != null) {
      widget.onRefineWithAi!(text);
    } else {
      widget.onSubmitPrompt?.call(text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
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
                  if (_hasText) ...[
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
                            borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                            border: Border.all(color: OttoColors.border, width: 1),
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
                    const SizedBox(width: 12),
                    Tooltip(
                      message: 'Submit',
                      child: InkWell(
                        onTap: _submit,
                        borderRadius: BorderRadius.circular(4),
                        child: const Icon(
                          Icons.keyboard_return_rounded,
                          size: 14,
                          color: OttoColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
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
                        const SizedBox(width: 16),
                        InkWell(
                          onTap: widget.onBrowseFolder,
                          borderRadius: BorderRadius.circular(4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SvgPicture.asset(
                                'assets/icons/icon_folder.svg',
                                width: 14,
                                height: 14,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Choose folder',
                                style: OttoTypography.inter(
                                  size: 12,
                                  color: OttoColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: PopupMenuButton<String>(
                            color: OttoColors.surface,
                            onSelected: widget.onSelectModel,
                            itemBuilder: (_) => [
                              for (final m in widget.availableModels)
                                PopupMenuItem(
                                  value: m,
                                  child: Text(m, style: const TextStyle(fontSize: 12)),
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
                        const SizedBox(width: 10),
                        Text(
                          'High',
                          style: OttoTypography.inter(
                            size: 12,
                            color: OttoColors.textMuted,
                          ),
                        ),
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
                            borderRadius: BorderRadius.circular(OttoRadii.buttonMd),
                            border: Border.all(color: OttoColors.borderInput, width: 1),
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
