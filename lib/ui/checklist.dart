import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'format.dart';

/// Пункти задачі: відмітка, перетягування, перейменування, видалення, додавання.
class ChecklistView extends StatefulWidget {
  final Store store;
  final String taskId;
  final bool dense;
  const ChecklistView({super.key, required this.store, required this.taskId, this.dense = false});

  @override
  State<ChecklistView> createState() => _ChecklistViewState();
}

class _ChecklistViewState extends State<ChecklistView> {
  final _add = TextEditingController();
  final _addFocus = FocusNode();

  @override
  void dispose() {
    _add.dispose();
    _addFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _add.text.trim();
    if (text.isEmpty) return;
    _add.clear();
    await widget.store.addItem(widget.taskId, text);
    _addFocus.requestFocus();
  }

  Future<void> _rename(ChecklistItem it) async {
    final c = TextEditingController(text: it.text);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Пункт'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: c,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Скасувати')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Зберегти')),
        ],
      ),
    );
    if (r != null && r.trim().isNotEmpty) await widget.store.renameItem(it, r.trim());
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.itemsOf(widget.taskId);
        final small = Theme.of(context).textTheme.bodySmall;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: items.length,
            onReorder: (a, b) => store.moveItem(widget.taskId, a, b),
            itemBuilder: (context, i) {
              final it = items[i];
              return Material(
                key: ValueKey(it.id),
                color: Colors.transparent,
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(Icons.drag_indicator, size: 18, color: Colors.grey),
                      ),
                    ),
                  ),
                  Checkbox(value: it.done, onChanged: (_) => store.toggleItem(it)),
                  Expanded(
                    child: InkWell(
                      onTap: () => store.toggleItem(it),
                      onDoubleTap: () => _rename(it),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: widget.dense ? 6 : 10),
                        child: Text(
                          it.text,
                          style: it.done
                              ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
                              : null,
                        ),
                      ),
                    ),
                  ),
                  if (it.done && it.doneAt != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(formatDue(it.doneAt!, false), style: small),
                    ),
                  IconButton(
                    tooltip: 'Перейменувати',
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _rename(it),
                  ),
                  IconButton(
                    tooltip: 'Видалити пункт',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => store.deleteItem(it),
                  ),
                ]),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(left: 30, right: 8),
            child: TextField(
              controller: _add,
              focusNode: _addFocus,
              decoration: const InputDecoration(
                hintText: 'Додати пункт і натиснути Enter',
                prefixIcon: Icon(Icons.add, size: 20),
                isDense: true,
                border: InputBorder.none,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ]);
      },
    );
  }
}
