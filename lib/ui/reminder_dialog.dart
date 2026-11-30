import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'confirm.dart';
import 'format.dart';

/// Вікно-нагадування: показується поверх усіх вікон.
class ReminderDialog extends StatelessWidget {
  final Store store;
  final Task task;
  const ReminderDialog({super.key, required this.store, required this.task});

  String _status(DateTime now) {
    final due = task.due;
    if (due == null) return '';
    if (task.allDay) return formatDue(due, true);
    final left = due.difference(now);
    if (left.inSeconds.abs() < 60) return 'Час настав';
    // до задачі — округлюємо вгору (59:45 → 1 год), прострочення — вниз
    final total = left.isNegative ? left.abs().inMinutes : (left.inSeconds + 59) ~/ 60;
    final h = total ~/ 60;
    final m = total % 60;
    final text = [if (h > 0) '$h год', if (m > 0) '$m хв'].join(' ');
    return left.isNegative ? 'Прострочено на $text' : 'Залишилось $text';
  }

  @override
  Widget build(BuildContext context) {
    final space = store.spaceById(task.spaceId);
    final scheme = Theme.of(context).colorScheme;
    final status = _status(DateTime.now());
    final late = status.startsWith('Прострочено') || status == 'Час настав';
    return AlertDialog(
      icon: Icon(Icons.notifications_active, size: 40, color: late ? Colors.red : scheme.primary),
      title: Text(task.title, textAlign: TextAlign.center),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (status.isNotEmpty)
            Text(status,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: late ? Colors.red.shade700 : scheme.primary,
                    fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (task.due != null) Text(formatDue(task.due!, task.allDay)),
          if (space != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.circle, size: 10, color: Color(space.color)),
                const SizedBox(width: 6),
                Text(space.name),
              ]),
            ),
          if (task.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(task.note, textAlign: TextAlign.center),
            ),
        ]),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton.icon(
          icon: const Icon(Icons.check),
          label: const Text('Виконати'),
          onPressed: () async {
            if (await confirmComplete(context, task)) {
              await store.complete(task);
              if (context.mounted) Navigator.pop(context);
            }
          },
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text('OK'),
          ),
        ),
      ],
    );
  }
}
