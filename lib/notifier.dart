import 'dart:async';

import 'db.dart';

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
    final now = DateTime.now();
    for (final t in store.dueReminders(now)) {
      await store.markNotified(t);
      onAlert(t.id);
    }
  }
}
