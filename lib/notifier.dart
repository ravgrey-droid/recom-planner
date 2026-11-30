import 'dart:async';

import 'package:local_notifier/local_notifier.dart';

import 'db.dart';
import 'models.dart';
import 'ui/format.dart';

/// Перевіряє нагадування кожні 15 с і показує системні сповіщення Windows
/// з кнопками «Виконано», «+15 хв», «Завтра».
class Notifier {
  final Store store;
  final void Function(String taskId) onOpen;
  Timer? _timer;
  final Map<String, LocalNotification> _shown = {};

  Notifier(this.store, {required this.onOpen});

  Future<void> start() async {
    await localNotifier.setup(
      appName: 'RECOM Планувальник',
      shortcutPolicy: ShortcutPolicy.requireCreate,
    );
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => check());
    await check();
  }

  void dispose() => _timer?.cancel();

  Future<void> check() async {
    final now = DateTime.now();
    final due = store.dueReminders(now);
    // Якщо накопичилось багато пропущених (комп був вимкнений) — одне зведене сповіщення.
    if (due.length > 4) {
      for (final t in due) {
        await store.markNotified(t);
      }
      final n = LocalNotification(
        identifier: 'summary-${now.millisecondsSinceEpoch}',
        title: 'Пропущені нагадування: ${due.length}',
        body: due.take(5).map((t) => '• ${t.title}').join('\n'),
      );
      n.onClick = () => onOpen('');
      await n.show();
      return;
    }
    for (final t in due) {
      await store.markNotified(t);
      await _show(t);
    }
  }

  Future<void> _show(Task t) async {
    _shown.remove(t.id)?.close();
    final space = store.spaceById(t.spaceId)?.name ?? '';
    final when = t.due == null ? '' : formatDue(t.due!, t.allDay);
    final n = LocalNotification(
      identifier: '${t.id}-${DateTime.now().millisecondsSinceEpoch}',
      title: t.title,
      body: [when, space, if (t.note.isNotEmpty) t.note].where((s) => s.isNotEmpty).join(' · '),
      actions: [
        LocalNotificationAction(text: 'Виконано'),
        LocalNotificationAction(text: '+15 хв'),
        LocalNotificationAction(text: 'Завтра'),
      ],
    );
    n.onClick = () => onOpen(t.id);
    n.onClickAction = (index) async {
      final task = store.taskById(t.id);
      if (task == null) return;
      switch (index) {
        case 0:
          await store.complete(task);
          break;
        case 1:
          await store.snooze(task, const Duration(minutes: 15));
          break;
        case 2:
          final base = task.due ?? DateTime.now();
          final now = DateTime.now();
          final tomorrow = DateTime(now.year, now.month, now.day + 1,
              task.allDay ? 0 : base.hour, task.allDay ? 0 : base.minute);
          await store.reschedule(task, tomorrow);
          break;
      }
    };
    _shown[t.id] = n;
    await n.show();
  }
}
