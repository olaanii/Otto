import 'package:flutter/material.dart';
import '../../../domain/models/diff_hunk.dart';

class ChatAttachment {
  const ChatAttachment(this.files);
  final List<FileDiff> files;

  String get summary => '${files.length} files · ${files.fold<int>(0, (sum, file) => sum + file.hunks.length)} hunks';

  String get text => files.map((file) {
    final patch = StringBuffer('File: ${file.filePath}\n');
    for (final hunk in file.hunks) {
      if (hunk.diffSnippet?.isNotEmpty == true) {
        patch.writeln(hunk.diffSnippet);
      } else {
        patch.writeln(hunk.header);
        for (final line in hunk.lines) {
          final prefix = switch (line.type) {
            DiffLineType.addition => '+',
            DiffLineType.deletion => '-',
            _ => ' ',
          };
          patch.writeln('$prefix${line.content}');
        }
      }
    }
    return patch.toString();
  }).join('\n');
}

Future<ChatAttachment?> reviewChatDiff(BuildContext context,
    List<FileDiff> changes, String provider, ChatAttachment? previous) {
  final files = changes.where((f) => !f.isBinary && f.hunks.isNotEmpty).toList();
  final selected = files.where((f) => previous?.files.contains(f) == true).toSet();
  var preview = false;
  var filter = '';
  return showDialog<ChatAttachment>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, update) {
      final snapshot = ChatAttachment(selected.toList());
      final visible = files.where((f) => f.filePath.toLowerCase().contains(filter)).toList();
      final viewport = MediaQuery.sizeOf(context);
      final contentWidth = (viewport.width - 48).clamp(0.0, 680.0).toDouble();
      final contentHeight =
          (viewport.height - 160).clamp(0.0, 420.0).toDouble();
      return AlertDialog(
        title: Text(preview ? 'Review attachment for $provider' : 'Attach working changes'),
        content: SizedBox(width: contentWidth, height: contentHeight, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${snapshot.summary} · Sent once to $provider with your next message.'),
          const SizedBox(height: 12),
          if (preview)
            Expanded(child: SingleChildScrollView(child: SelectableText(snapshot.text,
              style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 13))))
          else ...[
            TextFormField(initialValue: filter,
              decoration: const InputDecoration(hintText: 'Filter by file or folder', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => update(() => filter = value.toLowerCase())),
            if (visible.isEmpty) const Text('No matching text changes.'),
            Expanded(child: ListView.builder(itemCount: visible.length, itemBuilder: (_, index) {
              final file = visible[index];
              return CheckboxListTile(
                title: Text(file.filePath), subtitle: Text('+${file.additions}  −${file.deletions}'),
                value: selected.contains(file),
                onChanged: (checked) => update(() {
                  if (checked == true) { selected.add(file); } else { selected.remove(file); }
                }),
              );
            })),
          ],
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          if (preview) TextButton(onPressed: () => update(() => preview = false), child: const Text('Back')),
          FilledButton(onPressed: selected.isEmpty ? null : () {
            if (preview) { Navigator.pop(context, snapshot); } else { update(() => preview = true); }
          }, child: Text(preview ? 'Attach snapshot' : 'Preview diff')),
        ],
      );
    }),
  );
}
