import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'format.dart';

/// Пункт меню «відкласти / перенести». null у [run] — роздільник.
class PostponeOption {
  final String label;
  final Future<void> Function()? run;
  const PostponeOption(this.label, this.run);
  const PostponeOption.divider()
      : label = '',
        run = null;
}

/// «Нагадати пізніше» — задача лишається на своїй даті, нагадування мовчать до вказаного часу.
List<PostponeOption> snoozeOptions(Store store, Task t) => [
      PostponeOption('Нагадати через 10 хв', () => store.snooze(t, const Duration(minutes: 10))),
      PostponeOption('Нагадати через 30 хв', () => store.snooze(t, const Duration(minutes: 30))),
      PostponeOption('Нагадати через 1 год', () => store.snooze(t, const Duration(hours: 1))),
      PostponeOption('Нагадати через 3 год', () => store.snooze(t, const Duration(hours: 3))),
    ];

/// «Перенести» — змінює дату/час задачі.
List<PostponeOption> rescheduleOptions(BuildContext context, Store store, Task t) {
  final now = DateTime.now();
  final today = dayOf(now);
  final tomorrow = today.add(const Duration(days: 1));
  DateTime at(DateTime day, int h, [int m = 0]) => DateTime(day.year, day.month, day.day, h, m);
  final shift = (8 - today.weekday) % 7;
  final monday = today.add(Duration(days: shift == 0 ? 7 : shift));
  final keepHour = t.due != null && !t.allDay ? t.due!.hour : 9;
  final keepMin = t.due != null && !t.allDay ? t.due!.minute : 0;
  final dateOnly = t.allDay || t.due == null;

  return [
    PostponeOption('На +1 годину', () => store.reschedule(t, now.add(const Duration(hours: 1)), allDay: false)),
    PostponeOption('На +3 години', () => store.reschedule(t, now.add(const Duration(hours: 3)), allDay: false)),
    PostponeOption('Сьогодні о 19:00', () => store.reschedule(t, at(today, 19), allDay: false)),
    PostponeOption(
        dateOnly ? 'На завтра' : 'На завтра о ${formatTime(at(today, keepHour, keepMin))}',
        () => store.reschedule(t, dateOnly ? tomorrow : at(tomorrow, keepHour, keepMin))),
    PostponeOption('На завтра о 9:00', () => store.reschedule(t, at(tomorrow, 9), allDay: false)),
    PostponeOption('На понеділок', () => store.reschedule(t, dateOnly ? monday : at(monday, keepHour, keepMin))),
    PostponeOption('Вибрати дату і час…', () async {
      final d = await showDatePicker(
        context: context,
        initialDate: t.due != null && t.due!.isAfter(today) ? t.due! : today,
        firstDate: DateTime(now.year - 1),
        lastDate: DateTime(now.year + 10),
      );
      if (d == null || !context.mounted) return;
      final tm = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: keepHour, minute: keepMin),
        helpText: 'Час (Скасувати — без часу)',
      );
      if (tm == null) {
        await store.reschedule(t, d, allDay: true);
      } else {
        await store.reschedule(t, at(d, tm.hour, tm.minute), allDay: false);
      }
    }),
  ];
}

/// Кнопка-меню «Відкласти» для вікна-нагадування. Після вибору викликає [onDone].
class PostponeButton extends StatelessWidget {
  final Store store;
  final Task task;
  final VoidCallback onDone;
  const PostponeButton({super.key, required this.store, required this.task, required this.onDone});

  @override
  Widget build(BuildContext context) {
    final opts = [
      ...snoozeOptions(store, task),
      const PostponeOption.divider(),
      ...rescheduleOptions(context, store, task),
    ];
    return MenuAnchor(
      menuChildren: [
        for (final o in opts)
          if (o.run == null)
            const Divider(height: 8)
          else
            MenuItemButton(
              onPressed: () async {
                await o.run!();
                onDone();
              },
              child: Text(o.label),
            ),
      ],
      builder: (context, controller, _) => OutlinedButton.icon(
        icon: const Icon(Icons.snooze),
        label: const Text('Відкласти'),
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
