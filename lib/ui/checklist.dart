import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'checklist_text_dialog.dart';
import 'format.dart';

/// Чернетка пункту в режимі редагування: зміни застосовуються лише після «Зберегти».
class _Draft {
  final ChecklistItem item;
  int level;
  bool done;
  bool del = false;
  _Draft(this.item)
      : level = item.level,
        done = item.done;
}

/// Пункти задачі з рівнями вкладеності.
/// Звичайний режим: відмітка, перетягування, при наведенні — «Винести», «Вкласти», олівець.
/// Режим редагування («Вибрати»): галки вибору, «Винести», «Вкласти», «Видалити» — лише в чернетці;
/// «Зберегти» застосовує (видалення — з підтвердженням), «Відмінити» — скасовує все.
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
  List<_Draft>? _draft; // не null — режим редагування
  final Set<String> _selected = {};

  Store get store => widget.store;
  bool get _editing => _draft != null;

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

  // ---------- чернетка ----------

  void _startEdit(List<ChecklistItem> items) => setState(() {
        _draft = items.map(_Draft.new).toList();
        _selected.clear();
      });

  void _cancelEdit() => setState(() {
        _draft = null;
        _selected.clear();
      });

  bool get _dirty => _draft!.any((d) => d.del || d.level != d.item.level || d.done != d.item.done);

  List<int> _branch(List<_Draft> l, int i) {
    final out = [i];
    for (var j = i + 1; j < l.length && l[j].level > l[i].level; j++) {
      out.add(j);
    }
    return out;
  }

  void _shift(int delta) => setState(() {
        final l = _draft!;
        final seen = <int>{};
        for (var i = 0; i < l.length; i++) {
          if (!_selected.contains(l[i].item.id) || seen.contains(i)) continue;
          final br = _branch(l, i);
          seen.addAll(br);
          final nl = l[i].level + delta;
          final max = i == 0 ? 0 : l[i - 1].level + 1;
          if (nl < 0 || nl > max || nl > 5) continue;
          for (final j in br) {
            l[j].level += delta;
          }
        }
      });

  void _markDelete() => setState(() {
        final l = _draft!;
        for (var i = 0; i < l.length; i++) {
          if (_selected.contains(l[i].item.id)) {
            for (final j in _branch(l, i)) {
              l[j].del = true;
            }
          }
        }
        _selected.clear();
      });

  /// Позначити вибрані (разом із вкладеними) виконаними / невиконаними — у чернетці.
  void _markDone(bool v) {
    final l = _draft!;
    setState(() {
      for (var i = 0; i < l.length; i++) {
        if (!_selected.contains(l[i].item.id) || l[i].del) continue;
        for (final j in _branch(l, i)) {
          l[j].done = v;
        }
      }
    });
  }

  Future<void> _save() async {
    final l = _draft!;
    final doomed = l.where((d) => d.del).toList();
    if (doomed.isNotEmpty) {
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
                  for (final d in doomed)
                    Padding(
                      padding: EdgeInsets.only(left: 16.0 * d.item.level, bottom: 4),
                      child: Text('•  ${d.item.text}'),
                    ),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Назад')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Видалити і зберегти'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await store.applyItemEdits(
      widget.taskId,
      {for (final d in l) if (!d.del && d.level != d.item.level) d.item.id: d.level},
      {for (final d in doomed) d.item.id},
      done: {for (final d in l) if (!d.del && d.done != d.item.done) d.item.id: d.done},
    );
    _cancelEdit();
  }

  Widget _toolbar(List<ChecklistItem> items) {
    if (items.isEmpty && _editing) return const SizedBox.shrink();
    if (!_editing) {
      return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton.icon(
          icon: const Icon(Icons.edit_note, size: 20),
          label: const Text('Текстом'),
          onPressed: () => showChecklistTextDialog(
              context, store, widget.taskId, store.taskById(widget.taskId)?.title ?? ''),
        ),
        if (items.isNotEmpty)
          TextButton.icon(
            icon: const Icon(Icons.checklist_rtl, size: 18),
            label: const Text('Вибрати'),
            onPressed: () => _startEdit(items),
          ),
      ]);
    }
    final live = _draft!.where((d) => !d.del).toList();
    final n = _selected.length;
    final all = n > 0 && n == live.length;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(10)),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 4,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(
              tristate: true,
              value: all ? true : (n == 0 ? false : null),
              onChanged: (_) => setState(() {
                if (all) {
                  _selected.clear();
                } else {
                  _selected.addAll(live.map((d) => d.item.id));
                }
              }),
            ),
            SizedBox(width: 96, child: Text(n == 0 ? 'Вибрати всі' : (all ? 'Вибрано всі' : 'Вибрано: $n'))),
            TextButton.icon(
              icon: const Icon(Icons.check_box_outlined),
              label: const Text('Виконано'),
              onPressed: n == 0 ? null : () => _markDone(true),
            ),
            TextButton.icon(
              icon: const Icon(Icons.check_box_outline_blank),
              label: const Text('Не виконано'),
              onPressed: n == 0 ? null : () => _markDone(false),
            ),
            TextButton.icon(
              icon: const Icon(Icons.format_indent_decrease),
              label: const Text('Винести'),
              onPressed: n == 0 ? null : () => _shift(-1),
            ),
            TextButton.icon(
              icon: const Icon(Icons.format_indent_increase),
              label: const Text('Вкласти'),
              onPressed: n == 0 ? null : () => _shift(1),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Видалити'),
              onPressed: n == 0 ? null : _markDelete,
            ),
          ]),
          // «Відмінити» / «Зберегти» — окремо праворуч, далеко від «Видалити»
          Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 24),
            OutlinedButton(onPressed: _cancelEdit, child: const Text('Відмінити')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _dirty ? _save : _cancelEdit, child: const Text('Зберегти')),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.itemsOf(widget.taskId);
        if (_editing) {
          // пункти, що зникли ззовні, прибираємо з чернетки
          _draft!.removeWhere((d) => !items.any((e) => e.id == d.item.id));
        }
        final rows = _editing ? _draft! : items.map(_Draft.new).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _toolbar(items),
          // порядок пунктів змінюється в режимі «Текстом»; перетягування прибрано
          ...List.generate(rows.length, (i) {
              final d = rows[i];
              final it = d.item;
              return _ItemRow(
                key: ValueKey(it.id),
                index: i,
                item: it,
                level: d.level,
                pendingDelete: d.del,
                done: d.done,
                dense: widget.dense,
                selecting: _editing,
                selected: _selected.contains(it.id),
                onToggleDone: () => store.toggleItem(it),
                onToggleSelect: () => setState(() {
                  if (d.del) return;
                  if (!_selected.remove(it.id)) _selected.add(it.id);
                }),
                onRename: () => _rename(it),
                onShift: (delta) => store.shiftItems(widget.taskId, {it.id}, delta),
                canOutdent: d.level > 0,
                canIndent: i > 0 && d.level <= rows[i - 1].level,
              );
          }),
          if (!_editing)
            Padding(
              padding: const EdgeInsets.only(left: 0, right: 8),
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
  final int level;
  final bool pendingDelete;
  final bool done;
  final bool dense, selecting, selected;
  final VoidCallback onToggleDone, onToggleSelect, onRename;
  final void Function(int delta) onShift;
  final bool canIndent, canOutdent;
  const _ItemRow({
    super.key,
    required this.index,
    required this.item,
    required this.level,
    required this.pendingDelete,
    required this.done,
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

  Widget _mini(String tip, IconData icon, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        icon: Icon(icon, size: 16),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        onPressed: onTap,
      );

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
          SizedBox(width: 8 + 24.0 * widget.level),
          // у режимі вибору — галка вибору зліва
          if (sel && widget.pendingDelete)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.delete_outline, size: 18, color: Colors.red.shade700),
            )
          else if (sel)
            Checkbox(
              value: widget.selected,
              visualDensity: VisualDensity.compact,
              activeColor: Colors.red.shade700,
              onChanged: (_) => widget.onToggleSelect(),
            ),
          Expanded(
            child: InkWell(
              onTap: sel ? widget.onToggleSelect : null,
              onDoubleTap: sel ? null : widget.onRename,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: widget.dense ? 3 : 5),
                child: Text(
                  widget.pendingDelete ? '${it.text}   (буде видалено)' : it.text,
                  style: (widget.pendingDelete
                          ? TextStyle(decoration: TextDecoration.lineThrough, color: Colors.red.shade700)
                          : widget.done
                              ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
                              : const TextStyle())
                      .copyWith(fontSize: 13.5, height: 1.25),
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
            width: 96,
            child: !sel && _hover
                ? Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    _mini('Винести (рівень вище)', Icons.format_indent_decrease,
                        widget.canOutdent ? () => widget.onShift(-1) : null),
                    _mini('Вкласти під пункт вище', Icons.format_indent_increase,
                        widget.canIndent ? () => widget.onShift(1) : null),
                    _mini('Перейменувати', Icons.edit_outlined, widget.onRename),
                  ])
                : null,
          ),
          // відмітка «виконано» — праворуч, після олівця
          if (!sel)
            Checkbox(
              value: it.done,
              visualDensity: VisualDensity.compact,
              onChanged: (_) => widget.onToggleDone(),
            )
          else
            SizedBox(
              width: 40,
              child: widget.done ? Icon(Icons.check, size: 18, color: scheme.primary) : null,
            ),
        ]),
      ),
    );
  }
}
