// Моделі даних. Поля id/updated_at/deleted закладені під майбутню синхронізацію з Supabase.

class Space {
  final String id;
  final String name;
  final int color; // ARGB
  final int sort;

  const Space({required this.id, required this.name, required this.color, this.sort = 0});

  factory Space.fromRow(Map<String, Object?> r) => Space(
        id: r['id'] as String,
        name: r['name'] as String,
        color: r['color'] as int,
        sort: (r['sort'] as int?) ?? 0,
      );
}

/// Повтор задачі.
enum Repeat { none, daily, weekdays, weekly, monthly, yearly }

const repeatLabels = {
  Repeat.none: 'Не повторювати',
  Repeat.daily: 'Щодня',
  Repeat.weekdays: 'По буднях',
  Repeat.weekly: 'Щотижня',
  Repeat.monthly: 'Щомісяця',
  Repeat.yearly: 'Щороку',
};

/// Варіанти «нагадати за N хвилин до». null — без нагадування.
const reminderOptions = <int?, String>{
  null: 'Без нагадування',
  0: 'У час задачі',
  5: 'За 5 хв',
  15: 'За 15 хв',
  30: 'За 30 хв',
  60: 'За 1 год',
  180: 'За 3 год',
  1440: 'За 1 день',
};

/// Для задач без часу нагадування рахується від цієї години дня.
const allDayReminderHour = 9;

class Task {
  final String id;
  String spaceId;
  String title;
  String note;
  DateTime? due; // локальний час
  bool allDay; // true — задача на день без конкретного часу
  int? remindOffset; // хвилин до due; null — без нагадування
  DateTime? remindAt; // коли показати сповіщення (з урахуванням відкладення)
  DateTime? notifiedAt;
  Repeat repeat;
  bool done;
  DateTime? doneAt;
  DateTime createdAt;
  DateTime updatedAt;
  bool deleted;

  Task({
    required this.id,
    required this.spaceId,
    required this.title,
    this.note = '',
    this.due,
    this.allDay = false,
    this.remindOffset,
    this.remindAt,
    this.notifiedAt,
    this.repeat = Repeat.none,
    this.done = false,
    this.doneAt,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  /// Перерахувати час нагадування після зміни дати чи налаштувань.
  void recomputeReminder() {
    notifiedAt = null;
    if (due == null || remindOffset == null) {
      remindAt = null;
      return;
    }
    final base = allDay
        ? DateTime(due!.year, due!.month, due!.day, allDayReminderHour)
        : due!;
    remindAt = allDay && remindOffset! < 1440
        ? base // для задач на день — просто о 9:00
        : base.subtract(Duration(minutes: remindOffset!));
  }

  /// Наступна дата для повторюваної задачі.
  DateTime? nextOccurrence() {
    if (due == null || repeat == Repeat.none) return null;
    var d = due!;
    final now = DateTime.now();
    // Крокуємо вперед, поки дата не стане майбутньою (щоб пропущені повтори не накопичувались).
    do {
      d = _step(d);
    } while (!d.isAfter(now) && d.difference(now).inDays.abs() < 3650);
    return d;
  }

  DateTime _step(DateTime d) {
    switch (repeat) {
      case Repeat.daily:
        return _addDays(d, 1);
      case Repeat.weekdays:
        var n = _addDays(d, 1);
        while (n.weekday == DateTime.saturday || n.weekday == DateTime.sunday) {
          n = _addDays(n, 1);
        }
        return n;
      case Repeat.weekly:
        return _addDays(d, 7);
      case Repeat.monthly:
        return _addMonths(d, 1);
      case Repeat.yearly:
        return _addMonths(d, 12);
      case Repeat.none:
        return d;
    }
  }

  static DateTime _addDays(DateTime d, int n) =>
      DateTime(d.year, d.month, d.day + n, d.hour, d.minute);

  static DateTime _addMonths(DateTime d, int n) {
    final m = d.month + n;
    final y = d.year + (m - 1) ~/ 12;
    final mm = (m - 1) % 12 + 1;
    final lastDay = DateTime(y, mm + 1, 0).day;
    return DateTime(y, mm, d.day > lastDay ? lastDay : d.day, d.hour, d.minute);
  }

  Map<String, Object?> toRow() => {
        'id': id,
        'space_id': spaceId,
        'title': title,
        'note': note,
        'due': due?.millisecondsSinceEpoch,
        'all_day': allDay ? 1 : 0,
        'remind_offset': remindOffset,
        'remind_at': remindAt?.millisecondsSinceEpoch,
        'notified_at': notifiedAt?.millisecondsSinceEpoch,
        'repeat': repeat.name,
        'done': done ? 1 : 0,
        'done_at': doneAt?.millisecondsSinceEpoch,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'deleted': deleted ? 1 : 0,
      };

  factory Task.fromRow(Map<String, Object?> r) {
    DateTime? t(String k) {
      final v = r[k] as int?;
      return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
    }

    return Task(
      id: r['id'] as String,
      spaceId: r['space_id'] as String,
      title: r['title'] as String,
      note: (r['note'] as String?) ?? '',
      due: t('due'),
      allDay: (r['all_day'] as int? ?? 0) == 1,
      remindOffset: r['remind_offset'] as int?,
      remindAt: t('remind_at'),
      notifiedAt: t('notified_at'),
      repeat: Repeat.values.firstWhere((e) => e.name == r['repeat'], orElse: () => Repeat.none),
      done: (r['done'] as int? ?? 0) == 1,
      doneAt: t('done_at'),
      createdAt: t('created_at')!,
      updatedAt: t('updated_at')!,
      deleted: (r['deleted'] as int? ?? 0) == 1,
    );
  }
}
