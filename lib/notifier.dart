import 'dart:async';

import 'db.dart';
import 'log.dart';

/// Кожні 15 с перевіряє, чи настав час якогось нагадування, і передає задачу на показ.
class Notifier {
  final Store store;
  final void Function(String taskId) onAlert;
  Timer? _timer;

  Notifier(this.store, {required this.onAlert});

  void start() {
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => check());
    check();
  }

  void dispose() => _timer?.cancel();

  Future<void> check() async {
    try {
      await _check();
    } catch (e, st) {
      Log.e('Помилка перевірки нагадувань', e, st);
    }
  }

  Future<void> _check() async {
    final now = DateTime.now();
    await store.rollEvents(now);
    final due = store.dueReminders(now);
    if (due.isNotEmpty) Log.d('нагадування: ${due.map((t) => t.title).join(' | ')}');
    for (final t in due) {
      await store.markNotified(t);
      onAlert(t.id);
    }
  }
}
