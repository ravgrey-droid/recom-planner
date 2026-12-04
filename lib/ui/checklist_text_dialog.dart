import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../checklist_markdown.dart';
import '../db.dart';

/// Редагування пунктів текстом (markdown-список).
/// Tab / Shift+Tab — рівень рядка, Enter — новий пункт того ж рівня, [x] — виконано.
Future<void> showChecklistTextDialog(BuildContext context, Store store, String taskId, String title) async {
  final initial = ChecklistMarkdown.toText(store.itemsOf(taskId));
  final c = _ListController(text: initial.isEmpty ? '- [ ] ' : '$initial\n');
  c.selection = TextSelection.collapsed(offset: c.text.length);

  Future<void> save(BuildContext ctx) async {
    final lines = ChecklistMarkdown.parse(c.text);
    final removed = store.itemsRemovedBy(taskId, lines);
    if (removed.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: ctx,
        builder: (d) => AlertDialog(
          title: Text('Видалити пункти (${removed.length})?'),
          content: SizedBox(
            width: 480,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Цих рядків більше немає в тексті:'),
                  const SizedBox(height: 8),
                  for (final it in removed)
                    Padding(
                      padding: EdgeInsets.only(left: 16.0 * it.level, bottom: 4),
                      child: Text('•  ${it.text}'),
                    ),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Назад')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Видалити і зберегти'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await store.syncItemsFromText(taskId, lines);
    if (ctx.mounted) Navigator.pop(ctx);
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.of(ctx).size;
      return AlertDialog(
        title: Text('Пункти текстом — $title', maxLines: 1, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: size.width * 0.8,
          height: size.height * 0.65,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              '- [ ] пункт     - [x] виконаний     2 пробіли на початку — вкладений пункт.\n'
              'Tab / Shift+Tab — рівень рядка, Enter — новий пункт, Ctrl+Enter — зберегти.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.tab): () => c.shiftLines(1),
                  const SingleActivator(LogicalKeyboardKey.tab, shift: true): () => c.shiftLines(-1),
                  const SingleActivator(LogicalKeyboardKey.enter, control: true): () => save(ctx),
                },
                child: TextField(
                  controller: c,
                  autofocus: true,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 14, height: 1.5),
                  decoration: const InputDecoration(border: OutlineInputBorder()),
                ),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Скасувати')),
          FilledButton(onPressed: () => save(ctx), child: const Text('Зберегти')),
        ],
      );
    },
  );
}

/// Контролер із «розумним» Enter і зсувом рядків на 2 пробіли.
class _ListController extends TextEditingController {
  _ListController({super.text}) {
    _prev = text;
    addListener(_onChange);
  }

  late String _prev;
  bool _busy = false;
  static final _item = RegExp(r'^([ ]*)[-*+] \[[ xXхХ]\] ?(.*)$');

  void _onChange() {
    if (_busy) return;
    final t = text, sel = selection;
    final inserted = t.length == _prev.length + 1 && sel.isCollapsed && sel.baseOffset > 0 &&
        t[sel.baseOffset - 1] == '\n';
    _prev = t;
    if (!inserted) return;
    // попередній рядок
    final end = sel.baseOffset - 1;
    final start = t.lastIndexOf('\n', end - 1) + 1;
    final m = _item.firstMatch(t.substring(start, end));
    if (m == null) return;
    _busy = true;
    if (m.group(2)!.trim().isEmpty) {
      // Enter на порожньому пункті — прибрати його (кінець списку)
      final nt = t.substring(0, start) + t.substring(sel.baseOffset);
      value = TextEditingValue(text: nt, selection: TextSelection.collapsed(offset: start));
    } else {
      final prefix = '${m.group(1)}- [ ] ';
      final nt = t.substring(0, sel.baseOffset) + prefix + t.substring(sel.baseOffset);
      value = TextEditingValue(
          text: nt, selection: TextSelection.collapsed(offset: sel.baseOffset + prefix.length));
    }
    _prev = text;
    _busy = false;
  }

  /// Зсунути рядки з виділенням (або поточний рядок) на рівень.
  void shiftLines(int delta) {
    final t = text;
    final sel = selection.isValid ? selection : TextSelection.collapsed(offset: t.length);
    final a = t.lastIndexOf('\n', (sel.start - 1).clamp(-1, t.length)) + 1;
    var b = t.indexOf('\n', sel.end);
    if (b < 0) b = t.length;
    final lines = t.substring(a, b).split('\n');
    var shiftStart = 0, shiftTotal = 0;
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      var l = lines[i];
      var d = 0;
      if (delta > 0) {
        l = '  $l';
        d = 2;
      } else if (l.startsWith('  ')) {
        l = l.substring(2);
        d = -2;
      } else if (l.startsWith(' ')) {
        l = l.substring(1);
        d = -1;
      }
      if (i == 0) shiftStart = d;
      shiftTotal += d;
      out.add(l);
    }
    _busy = true;
    final nt = t.substring(0, a) + out.join('\n') + t.substring(b);
    value = TextEditingValue(
      text: nt,
      selection: TextSelection(
        baseOffset: (sel.start + shiftStart).clamp(a, nt.length),
        extentOffset: (sel.end + shiftTotal).clamp(a, nt.length),
      ),
    );
    _prev = text;
    _busy = false;
  }
}
