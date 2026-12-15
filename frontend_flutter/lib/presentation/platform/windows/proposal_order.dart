import 'desktop_controls.dart' as desk;
import 'package:flutter/material.dart';

import '../../../domain/models/atomic_commit_unit.dart';

/// Edit a private copy. The caller verifies the current snapshot before apply.
Future<List<String>?> editProposalOrder(
    BuildContext context, List<AtomicCommitUnit> proposals) {
  final order = List.of(proposals);
  return showDialog<List<String>>(
    context: context,
    builder: (dialog) => StatefulBuilder(builder: (context, update) {
      void move(int from, int to) {
        if (from == to || to < 0 || to >= order.length) return;
        update(() => order.insert(to, order.removeAt(from)));
      }

      return desk.DialogKeys(
          child: Center(
              child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Container(
                      constraints:
                          const BoxConstraints(maxWidth: 670, maxHeight: 540),
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                          color: desk.panel,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: desk.rule)),
                      child: DefaultTextStyle(
                          style: desk.face(12, color: desk.quiet),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Order proposed commits',
                                    style:
                                        desk.face(17, weight: FontWeight.w600)),
                                const SizedBox(height: 6),
                                const Text(
                                    'Drag the handles or use the arrows. Applying an order turns off live grouping. Git history stays unchanged.'),
                                const SizedBox(height: 12),
                                Expanded(
                                    child: ReorderableListView.builder(
                                  itemCount: order.length,
                                  proxyDecorator: (child, _, __) => ColoredBox(
                                      color: desk.rule, child: child),
                                  buildDefaultDragHandles: false,
                                  onReorderItem: move,
                                  itemBuilder: (context, index) {
                                    final item = order[index];
                                    return ColoredBox(
                                      key: ValueKey(item.id),
                                      color: index.isEven
                                          ? const Color(0xff222427)
                                          : desk.panel,
                                      child: Row(children: [
                                        ReorderableDragStartListener(
                                            index: index,
                                            child: const MouseRegion(
                                                cursor: SystemMouseCursors.grab,
                                                child: Padding(
                                                    padding: EdgeInsets.all(10),
                                                    child: Icon(
                                                        Icons.drag_indicator,
                                                        color: desk.quiet,
                                                        size: 16)))),
                                        Text('${index + 1}. '),
                                        Expanded(
                                            child: Text(item.conventionalTitle,
                                                style: desk.face(13),
                                                maxLines: 2,
                                                overflow:
                                                    TextOverflow.ellipsis)),
                                        Tooltip(
                                            message:
                                                'Move proposal ${index + 1} up',
                                            child: desk.SurfaceAction(
                                                bare: true,
                                                onPressed: index == 0
                                                    ? null
                                                    : () =>
                                                        move(index, index - 1),
                                                child: const Icon(
                                                    Icons.keyboard_arrow_up,
                                                    size: 17))),
                                        Tooltip(
                                            message:
                                                'Move proposal ${index + 1} down',
                                            child: desk.SurfaceAction(
                                                bare: true,
                                                onPressed: index ==
                                                        order.length - 1
                                                    ? null
                                                    : () =>
                                                        move(index, index + 1),
                                                child: const Icon(
                                                    Icons.keyboard_arrow_down,
                                                    size: 17))),
                                      ]),
                                    );
                                  },
                                )),
                                const desk.Hairline(height: 20),
                                Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      desk.SurfaceAction(
                                          bare: true,
                                          onPressed: () =>
                                              Navigator.pop(dialog),
                                          child: const Text('Cancel')),
                                      const SizedBox(width: 8),
                                      desk.SurfaceAction(
                                          primary: true,
                                          onPressed: () => Navigator.pop(dialog,
                                              [for (final c in order) c.id]),
                                          child: const Text('Apply order')),
                                    ]),
                              ]))))));
    }),
  );
}
