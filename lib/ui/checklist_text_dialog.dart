import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../checklist_markdown.dart';
import '../db.dart';

/// Редагування пунктів текстом: рядок — пункт, 2 пробіли на початку — рівень.
/// Відмітки «виконано» — окремою колонкою квадратиків ліворуч від тексту (у самому тексті їх немає).
/// Tab / Shift+Tab — рівень рядка, Alt+C — виконано, Enter — новий пункт того ж рівня, Ctrl+Enter — зберегти.
Future<void> showChecklistTextDialog(BuildContext context, Store store, String taskId, String title) async {
  final items = store.itemsOf(taskId);
  final c = _ListController(
    text: items.map((it) => '${'  ' * it.level}${it.text}').join('\n'),
    done: items.isEmpty ? [false] : items.map((it) => it.done).toList(),
  );
  c.selection = TextSelection.collapsed(offset: c.text.length);

  Future<void> save(BuildContext ctx) async {
    final lines = ChecklistMarkdown.parse(c.toMarkdown());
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
              'Рядок — пункт. 2 пробіли на початку — вкладений пункт, Tab / Shift+Tab — рівень рядка.\n'
              'Квадратик ліворуч або Alt+C — виконано. Enter — новий пункт, Ctrl+Enter — зберегти.',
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
                // Alt+C — за фізичною клавішею, щоб працювало й на українській розкладці (Alt+С)
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (node, e) {
                    if (e is KeyDownEvent &&
                        e.physicalKey == PhysicalKeyboardKey.keyC &&
                        HardwareKeyboard.instance.isAltPressed &&
                        !HardwareKeyboard.instance.isControlPressed) {
                      c.toggleAtCursor();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: _Editor(controller: c),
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

const _style = TextStyle(fontFamily: 'Consolas', fontSize: 14, height: 1.5);
const _pad = EdgeInsets.fromLTRB(8, 10, 8, 10);
const _gutterW = 34.0;

/// Текст + колонка відміток, що прокручуються разом.
class _Editor extends StatelessWidget {
  final _ListController controller;
  const _Editor({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge!.merge(_style);
    final scaler = MediaQuery.textScalerOf(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(4),
      ),
      child: LayoutBuilder(builder: (context, box) {
        // ширина, на якій TextField переносить рядки (мінус відступи й місце під курсор)
        final textW = box.maxWidth - _gutterW - _pad.horizontal - 3;
        return SingleChildScrollView(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final lines = controller.text.split('\n');
                return Container(
                  width: _gutterW,
                  padding: EdgeInsets.only(top: _pad.top, bottom: _pad.bottom),
                  color: theme.colorScheme.surfaceContainerHighest.withAlpha(120),
                  child: Column(children: [
                    for (var i = 0; i < lines.length; i++)
                      _Mark(
                        height: _lineHeight(lines[i], style, scaler, textW),
                        rowHeight: _lineHeight('', style, scaler, textW),
                        visible: lines[i].trim().isNotEmpty,
                        done: controller.doneAt(i),
                        onTap: () => controller.toggle(i),
                      ),
                  ]),
                );
              },
            ),
            Expanded(
              child: TextField(
                controller: controller,
                autofocus: true,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                style: _style,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: _pad,
                ),
              ),
            ),
          ]),
        );
      }),
    );
  }

  static double _lineHeight(String line, TextStyle style, TextScaler scaler, double width) {
    final tp = TextPainter(
      text: TextSpan(text: line.isEmpty ? ' ' : line, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width < 50 ? 50 : width);
    final h = tp.height;
    tp.dispose();
    return h;
  }
}

class _Mark extends StatelessWidget {
  final double height, rowHeight;
  final bool visible, done;
  final VoidCallback onTap;
  const _Mark({
    required this.height,
    required this.rowHeight,
    required this.visible,
    required this.done,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Align(
        alignment: Alignment.topCenter,
        child: !visible
            ? null
            : SizedBox(
                height: rowHeight,
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: onTap,
                  child: Tooltip(
                    message: done ? 'Виконано — зняти' : 'Позначити виконаним',
                    waitDuration: const Duration(milliseconds: 600),
                    child: Icon(
                      done ? Icons.check_box : Icons.check_box_outline_blank,
                      size: 18,
                      color: done ? Theme.of(context).colorScheme.primary : Colors.grey.shade600,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Контролер: «розумний» Enter, зсув рядків на 2 пробіли і відмітки, привʼязані до рядків.
class _ListController extends TextEditingController {
  _ListController({super.text, required List<bool> done}) {
    _prevLines = text.split('\n');
    _done = List.of(done);
    while (_done.length < _prevLines.length) {
      _done.add(false);
    }
    addListener(_onChange);
  }

  late List<String> _prevLines;
  late List<bool> _done;
  bool _busy = false;
  static final _mark = RegExp(r'^(?:[-*+]\s+)?\[([ xXхХ])\]\s*');

  bool doneAt(int i) => i < _done.length && _done[i];

  static int _indent(String l) => l.length - l.trimLeft().length;

  void _onChange() {
    if (_busy) return;
    final t = text, sel = selection;
    final inserted = t.length == _prevLines.join('\n').length + 1 &&
        sel.isCollapsed &&
        sel.baseOffset > 0 &&
        t[sel.baseOffset - 1] == '\n';
    if (inserted) {
      // новий рядок — з тим самим відступом, що й попередній
      final end = sel.baseOffset - 1;
      final start = t.lastIndexOf('\n', end - 1) + 1;
      final prev = t.substring(start, end);
      final ind = prev.trim().isEmpty ? '' : ' ' * _indent(prev);
      if (ind.isNotEmpty) {
        _busy = true;
        value = TextEditingValue(
          text: t.substring(0, sel.baseOffset) + ind + t.substring(sel.baseOffset),
          selection: TextSelection.collapsed(offset: sel.baseOffset + ind.length),
        );
        _busy = false;
      }
    }
    _syncDone();
  }

  /// Відмітки йдуть за рядками: незмінені рядки зберігають свої, нові — невиконані.
  void _syncDone() {
    final now = text.split('\n');
    final old = _prevLines;
    var p = 0;
    while (p < old.length && p < now.length && old[p] == now[p]) {
      p++;
    }
    var s = 0;
    while (s < old.length - p && s < now.length - p && old[old.length - 1 - s] == now[now.length - 1 - s]) {
      s++;
    }
    final oldMid = old.length - p - s, newMid = now.length - p - s;
    final mid = <bool>[
      for (var k = 0; k < newMid; k++) k < oldMid ? doneAt(p + k) : false,
    ];
    _done = [
      for (var k = 0; k < p; k++) doneAt(k),
      ...mid,
      for (var k = old.length - s; k < old.length; k++) doneAt(k),
    ];
    _prevLines = now;
  }

  /// Alt+C: рядок під курсором (або всі рядки виділення) — виконано / не виконано.
  void toggleAtCursor() {
    final t = text;
    final sel = selection.isValid ? selection : TextSelection.collapsed(offset: t.length);
    final first = '\n'.allMatches(t.substring(0, sel.start)).length;
    final last = '\n'.allMatches(t.substring(0, sel.end)).length;
    final lines = t.split('\n');
    int? head;
    for (var i = first; i <= last && i < lines.length; i++) {
      if (lines[i].trim().isNotEmpty) {
        head = i;
        break;
      }
    }
    if (head == null) return;
    final v = !doneAt(head);
    for (var i = first; i <= last && i < lines.length; i++) {
      if (lines[i].trim().isNotEmpty) toggle(i, to: v);
    }
  }

  /// Відмітити / зняти рядок разом із вкладеними; «батько» виконаний, коли виконане все вкладене.
  void toggle(int i, {bool? to}) {
    final lines = text.split('\n');
    if (i >= lines.length || lines[i].trim().isEmpty) return;
    final v = to ?? !doneAt(i);
    final base = _indent(lines[i]);
    _done[i] = v;
    for (var j = i + 1; j < lines.length; j++) {
      if (lines[j].trim().isEmpty) continue;
      if (_indent(lines[j]) <= base) break;
      _done[j] = v;
    }
    _fixParents(lines);
    notifyListeners();
  }

  void _fixParents(List<String> lines) {
    for (var i = lines.length - 1; i >= 0; i--) {
      if (lines[i].trim().isEmpty) continue;
      final base = _indent(lines[i]);
      var hasKids = false, all = true;
      for (var j = i + 1; j < lines.length; j++) {
        if (lines[j].trim().isEmpty) continue;
        if (_indent(lines[j]) <= base) break;
        hasKids = true;
        if (!doneAt(j)) all = false;
      }
      if (hasKids) _done[i] = all;
    }
  }

  /// Markdown для збереження: «- [x] текст» з відступом. Позначка, вписана в текст вручну, теж враховується.
  String toMarkdown() {
    final lines = text.replaceAll('\t', '  ').split('\n');
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l.trim().isEmpty) continue;
      var body = l.trimLeft();
      var d = doneAt(i);
      final m = _mark.firstMatch(body);
      if (m != null) {
        if (m.group(1)!.trim().isNotEmpty) d = true;
        body = body.substring(m.end);
      }
      out.add('${' ' * _indent(l)}- [${d ? 'x' : ' '}] $body');
    }
    return out.join('\n');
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
    final nt = t.substring(0, a) + out.join('\n') + t.substring(b);
    _busy = true;
    value = TextEditingValue(
      text: nt,
      selection: TextSelection(
        baseOffset: (sel.start + shiftStart).clamp(a, nt.length),
        extentOffset: (sel.end + shiftTotal).clamp(a, nt.length),
      ),
    );
    _busy = false;
    // кількість рядків не змінилась — відмітки лишаються на своїх рядках
    _prevLines = text.split('\n');
    _fixParents(_prevLines);
    notifyListeners();
  }
}
