import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'checklist.dart';
import 'confirm.dart';
import 'format.dart';
import 'task_dialog.dart';

/// Сторінка завдання: період, прогрес, власні пункти й підзадачі з пунктами.
class ProjectPage extends StatelessWidget {
  final Store store;
  final String projectId;
  final String? focusSubtaskId;
  const ProjectPage({super.key, required this.store, required this.projectId, this.focusSubtaskId});

  static Future<void> open(BuildContext context, Store store, String projectId, {String? focus}) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ProjectPage(store: store, projectId: projectId, focusSubtaskId: focus)));

  Future<void> _addSubtask(BuildContext context, Task p) async {
    final t = store.newTask(spaceId: p.spaceId);
    t.parentId = p.id;
    t.priority = p.priority;
    await showTaskDialog(context, store, t, isNew: true);
  }

  Future<void> _clone(BuildContext context, Task p) async {
    final now = DateTime.now();
    var day = Store.defaultCloneDay(p, now);
    final size = store.cloneSize(p);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          icon: const Icon(Icons.copy_all_outlined, size: 36),
          title: const Text('Клонувати завдання?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('На дату:  '),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(formatDue(day, true)),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: c,
                    initialDate: day,
                    firstDate: DateTime(now.year - 1),
                    lastDate: DateTime(now.year + 10),
                  );
                  if (d != null) setD(() => day = d);
                },
              ),
            ]),
            const SizedBox(height: 12),
            Text('Буде створено «${Store.cloneTitle(p.title, day)}».\n\n'
                'Увійдуть лише невиконані: пунктів — ${size.items}'
                '${size.subtasks > 0 ? ', підзадач — ${size.subtasks}' : ''}.\n'
                'Виконане лишиться в «${p.title}».'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Клонувати')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final id = await store.cloneProject(p, day);
    if (!context.mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => ProjectPage(store: store, projectId: id)));
  }

  Future<void> _toggleTask(BuildContext context, Task t) async {
    if (!t.done) {
      if (!await confirmComplete(context, t, openItems: store.itemsOf(t.id).where((i) => !i.done).length)) return;
      await store.complete(t);
    } else {
      if (!await confirmReopen(context, t)) return;
      await store.reopen(t);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final p = store.taskById(projectId);
        if (p == null || p.deleted) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Завдання видалено')),
          );
        }
        final theme = Theme.of(context);
        final prog = store.progressOf(p);
        final subs = store.subtasksOf(p.id);
        final space = store.spaceById(p.spaceId);
        final srcT = p.clonedFrom == null ? null : store.taskById(p.clonedFrom!);
        final src = srcT == null || srcT.deleted ? null : srcT;
        final pColor = Color(priorityColors[p.priority]!);
        final now = DateTime.now();

        return Scaffold(
          appBar: AppBar(
            title: Text(
              p.title,
              style: p.done
                  ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
                  : null,
            ),
            actions: [
              IconButton(
                tooltip: 'Клонувати (без виконаного)',
                icon: const Icon(Icons.copy_all_outlined),
                onPressed: () => _clone(context, p),
              ),
              IconButton(
                tooltip: 'Редагувати завдання',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => showTaskDialog(context, store, p),
              ),
              IconButton(
                tooltip: 'Видалити завдання',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Видалити завдання?'),
                      content: Text('${p.title}\n\nРазом із підзадачами (${subs.length}) і пунктами.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
                        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Видалити')),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await store.delete(p);
                    if (context.mounted) Navigator.pop(context);
                  }
                },
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
            children: [
              Row(children: [
                Checkbox(
                  value: p.done,
                  shape: const CircleBorder(),
                  onChanged: (_) => _toggleTask(context, p),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: pColor.withAlpha(40), borderRadius: BorderRadius.circular(4)),
                      child: Text(priorityLabels[p.priority]!,
                          style: TextStyle(color: pColor, fontWeight: FontWeight.w600)),
                    ),
                    Text(formatPeriod(p.start, p.due),
                        style: TextStyle(color: p.isOverdue(now) ? Colors.red.shade700 : null)),
                    if (space != null)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.circle, size: 9, color: Color(space.color)),
                        const SizedBox(width: 4),
                        Text(space.name),
                      ]),
                    if (p.done) const Text('Виконано', style: TextStyle(color: Colors.green)),
                    if (src != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ProjectPage(store: store, projectId: src.id))),
                        child: Text('Клон з «${src.title}»',
                            style: TextStyle(color: theme.colorScheme.primary, decoration: TextDecoration.underline)),
                      ),
                  ]),
                ),
                if (!prog.isEmpty)
                  SizedBox(
                    width: 220,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (prog.subTotal > 0)
                        Row(children: [
                          const Expanded(child: Text('Підзадачі')),
                          Text('${prog.subDone}/${prog.subTotal}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ]),
                      if (prog.itemTotal > 0)
                        Row(children: [
                          const Expanded(child: Text('Пункти')),
                          Text('${prog.itemDone}/${prog.itemTotal}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ]),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: prog.ratio, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                    ]),
                  ),
              ]),
              if (p.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 8),
                  child: SelectableText(p.note, style: theme.textTheme.bodyMedium),
                ),
              const SizedBox(height: 16),
              Text('Пункти', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              Card(
                elevation: 0,
                color: theme.colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ChecklistView(store: store, taskId: p.id),
                ),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Text('Підзадачі', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                const Spacer(),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.add),
                  label: const Text('Підзадача'),
                  onPressed: () => _addSubtask(context, p),
                ),
              ]),
              const SizedBox(height: 8),
              if (subs.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('Підзадач немає. Розбийте завдання на частини, якщо їх кілька.',
                      style: theme.textTheme.bodySmall),
                ),
              for (final s in subs) _SubtaskCard(
                key: ValueKey(s.id),
                store: store,
                task: s,
                initiallyExpanded: focusSubtaskId == null || focusSubtaskId == s.id,
                onToggle: () => _toggleTask(context, s),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SubtaskCard extends StatelessWidget {
  final Store store;
  final Task task;
  final bool initiallyExpanded;
  final VoidCallback onToggle;
  const _SubtaskCard({
    super.key,
    required this.store,
    required this.task,
    required this.initiallyExpanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final t = task;
    final now = DateTime.now();
    final overdue = t.isOverdue(now);
    final pColor = Color(priorityColors[t.priority]!);
    final prog = store.progressOf(t);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final meta = <String>[
      if (t.due != null) formatDue(t.due!, t.allDay),
      priorityLabels[t.priority]!,
      if (prog.itemTotal > 0) 'пункти ${prog.itemDone}/${prog.itemTotal}',
    ].join(' · ');

    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: overdue
          ? (dark ? const Color(0xFF4A1F1F) : const Color(0xFFFFE3E3))
          : Theme.of(context).colorScheme.surfaceContainerLow,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: t.done ? Colors.transparent : pColor, width: 5)),
        ),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Checkbox(value: t.done, shape: const CircleBorder(), onChanged: (_) => onToggle()),
          title: Text(
            t.title,
            style: t.done ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey) : null,
          ),
          subtitle: Text(meta,
              style: TextStyle(fontSize: 12, color: overdue ? Colors.red.shade700 : null)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Редагувати підзадачу',
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: () => showTaskDialog(context, store, t),
            ),
            IconButton(
              tooltip: 'Видалити підзадачу',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () async {
                if (!await confirmDelete(context, t, store.itemsOf(t.id).length)) return;
                await store.delete(t);
              },
            ),
            const Icon(Icons.expand_more),
          ]),
          childrenPadding: const EdgeInsets.only(left: 24, right: 8, bottom: 8),
          children: [ChecklistView(store: store, taskId: t.id, dense: true)],
        ),
      ),
    );
  }
}
