import 'package:flutter/material.dart';

/// Bottom prompt composer and metadata bar for [WindowsSessionLauncher].
class LauncherComposer extends StatefulWidget {
  final String activeModelName;
  final List<String> availableModels;
  final bool isAutoEnabled;
  final VoidCallback onBrowseFolder;
  final ValueChanged<String>? onSubmitPrompt;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onToggleAuto;

  const LauncherComposer({
    super.key,
    required this.activeModelName,
    required this.availableModels,
    required this.isAutoEnabled,
    required this.onBrowseFolder,
    this.onSubmitPrompt,
    this.onSelectModel,
    this.onToggleAuto,
  });

  @override
  State<LauncherComposer> createState() => _LauncherComposerState();
}

class _LauncherComposerState extends State<LauncherComposer> {
  final _ctrl = TextEditingController();
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }
  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onSubmitPrompt?.call(text);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        height: 48, padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: const Color(0xFF2B2B2B), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF3A3A3A))),
        child: Row(children: [
          IconButton(icon: const Icon(Icons.add_rounded, size: 16, color: Color(0xFFB3B3B3)), onPressed: widget.onBrowseFolder, tooltip: 'Choose folder', padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 24, minHeight: 24)),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _ctrl, onSubmitted: (_) => _submit(), style: const TextStyle(color: Colors.white, fontSize: 13), decoration: const InputDecoration(hintText: 'Describe how to slice, rebase, or sync', hintStyle: TextStyle(color: Color(0xFF8A8A8A), fontSize: 13), border: InputBorder.none, isDense: true))),
        ]),
      ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 6, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.laptop_mac_rounded, size: 14, color: Color(0xFFB3B3B3)),
            const SizedBox(width: 6),
            const Text('This computer', style: TextStyle(color: Colors.white, fontSize: 12)),
            const SizedBox(width: 16),
            InkWell(onTap: widget.onBrowseFolder, child: const Row(children: [Icon(Icons.folder_outlined, size: 14, color: Color(0xFFB3B3B3)), SizedBox(width: 6), Text('Choose folder', style: TextStyle(color: Colors.white, fontSize: 12))])),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: PopupMenuButton<String>(color: const Color(0xFF2B2B2B), onSelected: widget.onSelectModel, itemBuilder: (_) => [for (final m in widget.availableModels) PopupMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12)))], child: Text(widget.activeModelName, style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis, maxLines: 1))),
            const SizedBox(width: 10),
            const Text('High', style: TextStyle(color: Color(0xFF8A8A8A), fontSize: 12)),
            const SizedBox(width: 10),
            InkWell(onTap: widget.onToggleAuto, child: Text('Auto', style: TextStyle(color: widget.isAutoEnabled ? Colors.white : const Color(0xFF8A8A8A), fontSize: 12))),
            const SizedBox(width: 10),
            Container(width: 12, height: 12, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: widget.isAutoEnabled ? const Color(0xFF6CCB5F) : const Color(0xFF8A8A8A), width: 1.5))),
          ]),
        ]),
      ),
    ]);
  }
}
