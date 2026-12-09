import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'confirm.dart';
import 'format.dart';
import 'postpone.dart';

/// Вміст вікна нагадувань: список задач, у кожної свої «Відкласти» і «Виконати»;
/// загальна кнопка «OK» закриває вікно. Нові нагадування додаються в цей самий список.
class ReminderPanel extends StatelessWidget {
  final Store store;
  final ValueNotifier<List<String>> ids;
  final VoidCallback onClose;
  const ReminderPanel({super.key, required this.store, required this.ids, required this.onClose});

  void _remove(String id) {
    ids.value = [...ids.value]..remove(id);
    if (ids.value.isEmpty) onClose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ids, store]),
      builder: (context, _) {
        final now = DateTime.now();
        final tasks = ids.value
            .map(store.taskById)
            .whereType<Task>()
            .where((t) => !t.done && !t.deleted)
            .toList()
          ..sort((a, b) {
            final o = (b.isOverdue(now) ? 1 : 0) - (a.isOverdue(now) ? 1 : 0);
            return o != 0 ? o : b.priority.index - a.priority.index;
          });
        final anyLate = tasks.any((t) => t.isOverdue(now));
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(children: [
            Row(children: [
              Icon(Icons.notifications_active,
                  size: 32, color: anyLate ? Colors.red : Theme.of(context).colorScheme.primary),
              const SizedBox(width: 12),
              Text(tasks.length > 1 ? 'Нагадування (${tasks.length})' : 'Нагадування',
                  style: Theme.of(context).textTheme.titleLarge),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: tasks.isEmpty
                  ? const Center(child: Text('Нагадувань немає'))
                  : ListView(children: [
                      for (final t in tasks)
                        _ReminderRow(
                          key: ValueKey(t.id),
                          store: store,
                          task: t,
                          onHandled: () => _remove(t.id),
                        ),
                    ]),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                autofocus: true,
                onPressed: onClose,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24),
                  child: Text('OK'),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _ReminderRow extends StatelessWidget {
  final Store store;
  final Task task;
  final VoidCallback onHandled;
  const _ReminderRow({super.key, required this.store, required this.task, required this.onHandled});

  String _status(DateTime now) {
    final due = task.due;
    if (due == null) return '';
    if (task.allDay) return task.isOverdue(now) ? 'Прострочено' : formatDue(due, true);
    final left = due.difference(now);
    if (left.inSeconds.abs() < 60) return task.isEvent ? 'Починається зараз' : 'Час настав';
    // до задачі — округлюємо вгору (59:45 → 1 год), прострочення — вниз
    final total = left.isNegative ? left.abs().inMinutes : (left.inSeconds + 59) ~/ 60;
    final h = total ~/ 60;
    final m = total % 60;
    final text = [if (h > 0) '$h год', if (m > 0) '$m хв'].join(' ');
    if (task.isEvent) return left.isNegative ? 'Почалась $text тому' : 'Через $text';
    return left.isNegative ? 'Прострочено на $text' : 'Залишилось $text';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final late = task.isOverdue(now);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pColor = Color(priorityColors[task.priority]!);
    final space = store.spaceById(task.spaceId);
    final status = _status(now);
    final statusColor = late || status == 'Час настав'
        ? Colors.red.shade700
        : Theme.of(context).colorScheme.primary;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: late
            ? (dark ? const Color(0xFF4A1F1F) : const Color(0xFFFFE3E3))
            : Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: pColor, width: 5)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (store.parentOf(task) != null)
              Text('${store.parentOf(task)!.title}  ›',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)),
            Text(task.title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (status.isNotEmpty)
                Text(status, style: TextStyle(color: statusColor, fontWeight: FontWeight.w600)),
              if (task.due != null) Text(formatDue(task.due!, task.allDay)),
              if (store.progressOf(task).itemTotal > 0)
                Text('пункти ${store.progressOf(task).itemDone}/${store.progressOf(task).itemTotal}'),
              if (task.isEvent)
                Text('Подія', style: TextStyle(color: Colors.blue.shade800, fontWeight: FontWeight.w600))
              else Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                    color: pColor.withAlpha(40), borderRadius: BorderRadius.circular(4)),
                child: Text(priorityLabels[task.priority]!,
                    style: TextStyle(color: pColor, fontWeight: FontWeight.w600)),
              ),
              if (space != null)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.circle, size: 9, color: Color(space.color)),
                  const SizedBox(width: 4),
                  Text(space.name),
                ]),
            ]),
            if (task.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(task.note, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
          ]),
        ),
        const SizedBox(width: 8),
        PostponeButton(store: store, task: task, onDone: onHandled),
        if (!task.isEvent) const SizedBox(width: 6),
        if (!task.isEvent) OutlinedButton.icon(
          icon: const Icon(Icons.check),
          label: const Text('Виконати'),
          onPressed: () async {
            if (await confirmComplete(context, task, openItems: store.itemsOf(task.id).where((i) => !i.done).length)) {
              await store.complete(task);
              onHandled();
            }
          },
        ),
      ]),
    );
  }
}
