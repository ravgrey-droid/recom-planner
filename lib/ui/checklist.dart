import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'format.dart';

/// Пункти задачі з рівнями вкладеності.
/// Звичайний режим: відмітка, перетягування за ручку, олівець при наведенні (або подвійний клік).
/// Режим вибору: галки вибору, зверху — «Вкласти», «Винести», «Видалити» (з підтвердженням).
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
  bool _selecting = false;
  final Set<String> _selected = {};

  Store get store => widget.store;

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
    await store.addItem(widget.taskId, text);
    _addFocus.requestFocus();
  }

  Future<void> _rename(ChecklistItem it) async {
    final c = TextEditingController(text: it.text);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Пункт'),
        content: SizedBox(
          width: 480,
          child: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Скасувати')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Зберегти')),
        ],
      ),
    );
    if (r != null && r.trim().isNotEmpty) await store.renameItem(it, r.trim());
  }

  void _exitSelect() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  Future<void> _deleteSelected(List<ChecklistItem> items) async {
    // разом із вкладеними пунктами
    final ids = <String>{};
    for (final it in items.where((e) => _selected.contains(e.id))) {
      ids.addAll(store.branchOf(it).map((e) => e.id));
    }
    final doomed = items.where((e) => ids.contains(e.id)).toList();
    if (doomed.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Видалити пункти (${doomed.length})?'),
        content: SizedBox(
          width: 480,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final it in doomed)
                  Padding(
                    padding: EdgeInsets.only(left: 16.0 * it.level, bottom: 4),
                    child: Text('•  ${it.text}'),
                  ),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Видалити'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await store.deleteItems(widget.taskId, _selected);
    _exitSelect();
  }

  Widget _toolbar(List<ChecklistItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    if (!_selecting) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          icon: const Icon(Icons.checklist_rtl, size: 18),
          label: const Text('Вибрати'),
          onPressed: () => setState(() => _selecting = true),
        ),
      );
    }
    final n = _selected.length;
    final all = n == items.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        Checkbox(
          tristate: true,
          value: all ? true : (n == 0 ? false : null),
          onChanged: (_) => setState(() {
            if (all) {
              _selected.clear();
            } else {
              _selected.addAll(items.map((e) => e.id));
            }
          }),
        ),
        Text(n == 0 ? 'Виберіть пункти' : 'Вибрано: $n'),
        const Spacer(),
        TextButton.icon(
          icon: const Icon(Icons.format_indent_decrease),
          label: const Text('Винести'),
          onPressed: n == 0 ? null : () => store.shiftItems(widget.taskId, _selected, -1),
        ),
        TextButton.icon(
          icon: const Icon(Icons.format_indent_increase),
          label: const Text('Вкласти'),
          onPressed: n == 0 ? null : () => store.shiftItems(widget.taskId, _selected, 1),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('Видалити'),
          onPressed: n == 0 ? null : () => _deleteSelected(items),
        ),
        const SizedBox(width: 4),
        IconButton(tooltip: 'Готово', icon: const Icon(Icons.close), onPressed: _exitSelect),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.itemsOf(widget.taskId);
        _selected.removeWhere((id) => !items.any((e) => e.id == id));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _toolbar(items),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: items.length,
            onReorder: (a, b) => store.moveItem(widget.taskId, a, b),
            itemBuilder: (context, i) {
              final it = items[i];
              return _ItemRow(
                key: ValueKey(it.id),
                index: i,
                item: it,
                dense: widget.dense,
                selecting: _selecting,
                selected: _selected.contains(it.id),
                onToggleDone: () => store.toggleItem(it),
                onToggleSelect: () => setState(() {
                  if (!_selected.remove(it.id)) _selected.add(it.id);
                }),
                onRename: () => _rename(it),
                onShift: (d) => store.shiftItems(widget.taskId, {it.id}, d),
                canOutdent: it.level > 0,
                canIndent: i > 0 && it.level <= items[i - 1].level,
              );
            },
          ),
          if (!_selecting)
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

class _ItemRow extends StatefulWidget {
  final int index;
  final ChecklistItem item;
  final bool dense, selecting, selected;
  final VoidCallback onToggleDone, onToggleSelect, onRename;
  final void Function(int delta) onShift;
  final bool canIndent, canOutdent;
  const _ItemRow({
    super.key,
    required this.index,
    required this.item,
    required this.dense,
    required this.selecting,
    required this.selected,
    required this.onToggleDone,
    required this.onToggleSelect,
    required this.onRename,
    required this.onShift,
    required this.canIndent,
    required this.canOutdent,
  });

  @override
  State<_ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<_ItemRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final sel = widget.selecting;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: sel && widget.selected ? scheme.secondaryContainer.withAlpha(140) : Colors.transparent,
        child: Row(children: [
          ReorderableDragStartListener(
            index: widget.index,
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.drag_indicator, size: 18, color: Colors.grey),
              ),
            ),
          ),
          SizedBox(width: 28.0 * it.level),
          if (sel)
            Checkbox(
              value: widget.selected,
              activeColor: Colors.red.shade700,
              onChanged: (_) => widget.onToggleSelect(),
            )
          else
            Checkbox(value: it.done, onChanged: (_) => widget.onToggleDone()),
          Expanded(
            child: InkWell(
              onTap: sel ? widget.onToggleSelect : widget.onToggleDone,
              onDoubleTap: sel ? null : widget.onRename,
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
          if (it.done && it.doneAt != null && !sel)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 4),
              child: Text(formatDue(it.doneAt!, false), style: small),
            ),
          // кнопки лише при наведенні — менше візуального шуму
          SizedBox(
            width: 120,
            child: !sel && _hover
                ? Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    IconButton(
                      tooltip: 'Винести (рівень вище)',
                      icon: const Icon(Icons.format_indent_decrease, size: 18),
                      onPressed: widget.canOutdent ? () => widget.onShift(-1) : null,
                    ),
                    IconButton(
                      tooltip: 'Вкласти під пункт вище',
                      icon: const Icon(Icons.format_indent_increase, size: 18),
                      onPressed: widget.canIndent ? () => widget.onShift(1) : null,
                    ),
                    IconButton(
                      tooltip: 'Перейменувати',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: widget.onRename,
                    ),
                  ])
                : null,
          ),
        ]),
      ),
    );
  }
}
