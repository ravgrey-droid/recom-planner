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

/// Важливість задачі.
/// Вид запису: справа (з відміткою «виконано») або подія (лише нагадує).
enum Kind { todo, event, project }

const kindLabels = {Kind.todo: 'Справа', Kind.event: 'Подія', Kind.project: 'Завдання'};

/// Нагадування для нової події за замовчуванням.
const eventStagesAllDay = [1440, 0]; // за день і в день о 9:00
const eventStagesTimed = [60, 15]; // за 1 год і за 15 хв

/// Минула подія з часом вважається завершеною через стільки після початку.
const eventGrace = Duration(hours: 1);

enum Priority { wish, important, critical, blocking }

const priorityLabels = {
  Priority.wish: 'Бажане',
  Priority.important: 'Важливе',
  Priority.critical: 'Критичне',
  Priority.blocking: 'Блокуюче',
};

const priorityColors = {
  Priority.wish: 0xFF43A047, // зелений
  Priority.important: 0xFFFB8C00, // помаранчевий
  Priority.critical: 0xFFE53935, // червоний
  Priority.blocking: 0xFF6A1B9A, // фіолетовий
};

/// Інтервал повтору нагадувань для простроченої задачі.
Duration overdueRepeat = const Duration(minutes: 5); // задається в налаштуваннях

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

/// Етапи нагадувань за замовчуванням: за 1 год, 30, 15, 5 хв і в час задачі.
const defaultStages = [60, 30, 15, 5, 0];

/// Варіанти нагадування для задачі з часом (ключ → етапи у хвилинах до задачі).
const timedReminderOptions = <String, String>{
  'none': 'Без нагадування',
  'stages': 'За 1 год, 30, 15, 5 хв і в час',
  '0': 'Лише в час задачі',
  '5': 'Лише за 5 хв',
  '15': 'Лише за 15 хв',
  '30': 'Лише за 30 хв',
  '60': 'Лише за 1 год',
  '1440': 'Лише за 1 день',
};

List<int> stagesForKey(String key) => switch (key) {
      'none' => <int>[],
      'stages' => List.of(defaultStages),
      'ev_day' => List.of(eventStagesAllDay),
      'ev_time' => List.of(eventStagesTimed),
      _ => [int.parse(key)],
    };

String keyForStages(List<int> s) {
  if (s.isEmpty) return 'none';
  if (s.length == 1) return '${s.first}';
  final sorted = (List.of(s)..sort()).join(',');
  if (sorted == (List.of(eventStagesAllDay)..sort()).join(',')) return 'ev_day';
  if (sorted == (List.of(eventStagesTimed)..sort()).join(',')) return 'ev_time';
  return 'stages';
}

/// Для задач без часу нагадування рахується від цієї години дня.
const allDayReminderHour = 9;

class Task {
  final String id;
  String spaceId;
  String title;
  String note;
  DateTime? due; // локальний час
  bool allDay; // true — задача на день без конкретного часу
  List<int> stages; // за скільки хвилин до due нагадувати; порожньо — без нагадувань
  DateTime? remindAt; // наступне нагадування (для підказки й індексу)
  DateTime? notifiedAt;
  DateTime? snoozeUntil; // «відкласти»: до цього моменту не нагадувати
  Priority priority;
  Kind kind;
  String? parentId; // підзадача → id завдання
  DateTime? start; // початок періоду завдання
  String? clonedFrom; // клон → id завдання, з якого клоновано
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
    List<int>? stages,
    this.remindAt,
    this.notifiedAt,
    this.snoozeUntil,
    this.priority = Priority.wish,
    this.kind = Kind.todo,
    this.parentId,
    this.start,
    this.clonedFrom,
    this.repeat = Repeat.none,
    this.done = false,
    this.doneAt,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  }) : stages = stages ?? [];

  /// Усі моменти нагадувань, за зростанням.
  List<DateTime> fireTimes() {
    if (due == null || stages.isEmpty) return [];
    final out = <DateTime>{};
    for (final st in stages) {
      if (allDay) {
        final base = DateTime(due!.year, due!.month, due!.day, allDayReminderHour);
        out.add(st >= 1440 ? base.subtract(Duration(days: st ~/ 1440)) : base);
      } else {
        out.add(due!.subtract(Duration(minutes: st)));
      }
    }
    return out.toList()..sort();
  }

  /// Момент, з якого задача вважається простроченою.
  DateTime? overdueFrom() {
    if (due == null) return null;
    return allDay
        ? DateTime(due!.year, due!.month, due!.day + 1, allDayReminderHour)
        : due;
  }

  bool get isEvent => kind == Kind.event;
  bool get isProject => kind == Kind.project;
  bool get isSubtask => parentId != null;

  bool isOverdue(DateTime now) {
    if (isEvent) return false; // подія не прострочується
    final o = overdueFrom();
    return !done && o != null && !now.isBefore(o);
  }

  /// Нагадування, яке настало і ще не показане (якщо кілька пропущено — лише останнє).
  /// Прострочена задача з нагадуваннями повторюється кожні 5 хв; «відкласти» глушить до snoozeUntil.
  DateTime? pendingFire(DateTime now) {
    if (done || deleted || stages.isEmpty) return null;
    if (snoozeUntil != null && now.isBefore(snoozeUntil!)) return null;
    DateTime? last;
    for (final f in fireTimes()) {
      if (!f.isAfter(now)) last = f;
    }
    final o = isEvent ? null : overdueFrom(); // подія не повторює нагадування після початку
    if (o != null && !now.isBefore(o)) {
      final n = now.difference(o).inSeconds ~/ overdueRepeat.inSeconds;
      final rep = o.add(overdueRepeat * n);
      if (last == null || rep.isAfter(last)) last = rep;
    }
    if (snoozeUntil != null && (last == null || snoozeUntil!.isAfter(last))) last = snoozeUntil;
    if (last == null) return null;
    if (notifiedAt != null && !notifiedAt!.isBefore(last)) return null;
    return last;
  }

  DateTime? nextFire(DateTime now) {
    if (done || deleted) return null;
    if (snoozeUntil != null && snoozeUntil!.isAfter(now)) return snoozeUntil;
    for (final f in fireTimes()) {
      if (f.isAfter(now)) return f;
    }
    return null;
  }

  /// Перерахувати після зміни дати чи налаштувань нагадувань.
  void recomputeReminder() {
    notifiedAt = null;
    snoozeUntil = null;
    remindAt = nextFire(DateTime.now());
  }

  /// Подія вже минула (на весь день — наступного дня; з часом — через годину після початку).
  bool eventPassed(DateTime now) {
    if (!isEvent || due == null || done) return false;
    if (allDay) return !now.isBefore(DateTime(due!.year, due!.month, due!.day + 1));
    return now.isAfter(due!.add(eventGrace));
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
        'remind_offset': null,
        'remind_stages': stages.join(','),
        'remind_at': remindAt?.millisecondsSinceEpoch,
        'notified_at': notifiedAt?.millisecondsSinceEpoch,
        'repeat': repeat.name,
        'done': done ? 1 : 0,
        'done_at': doneAt?.millisecondsSinceEpoch,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'deleted': deleted ? 1 : 0,
        'priority': priority.index,
        'kind': kind.name,
        'parent_id': parentId,
        'start': start?.millisecondsSinceEpoch,
        'cloned_from': clonedFrom,
        'snooze_until': snoozeUntil?.millisecondsSinceEpoch,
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
      stages: _parseStages(r['remind_stages'] as String?, r['remind_offset'] as int?),
      remindAt: t('remind_at'),
      notifiedAt: t('notified_at'),
      repeat: Repeat.values.firstWhere((e) => e.name == r['repeat'], orElse: () => Repeat.none),
      done: (r['done'] as int? ?? 0) == 1,
      doneAt: t('done_at'),
      createdAt: t('created_at')!,
      updatedAt: t('updated_at')!,
      deleted: (r['deleted'] as int? ?? 0) == 1,
      kind: Kind.values.firstWhere((e) => e.name == r['kind'], orElse: () => Kind.todo),
      parentId: r['parent_id'] as String?,
      start: t('start'),
      clonedFrom: r['cloned_from'] as String?,
      priority: Priority.values[((r['priority'] as int?) ?? 0).clamp(0, Priority.values.length - 1)],
      snoozeUntil: t('snooze_until'),
    );
  }

  static List<int> _parseStages(String? s, int? legacy) {
    if (s == null) return legacy == null ? [] : [legacy];
    return s.split(',').map((e) => int.tryParse(e.trim())).whereType<int>().toList();
  }
}

/// Пункт чекліста в завданні чи підзадачі.
class ChecklistItem {
  final String id;
  final String taskId;
  String text;
  bool done;
  DateTime? doneAt;
  int sort;
  int level; // рівень вкладеності: 0 — верхній
  DateTime updatedAt;
  bool deleted;

  ChecklistItem({
    required this.id,
    required this.taskId,
    required this.text,
    this.done = false,
    this.doneAt,
    this.sort = 0,
    this.level = 0,
    required this.updatedAt,
    this.deleted = false,
  });

  Map<String, Object?> toRow() => {
        'id': id,
        'task_id': taskId,
        'text': text,
        'done': done ? 1 : 0,
        'done_at': doneAt?.millisecondsSinceEpoch,
        'sort': sort,
        'level': level,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'deleted': deleted ? 1 : 0,
      };

  factory ChecklistItem.fromRow(Map<String, Object?> r) => ChecklistItem(
        id: r['id'] as String,
        taskId: r['task_id'] as String,
        text: r['text'] as String,
        done: (r['done'] as int? ?? 0) == 1,
        doneAt: r['done_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['done_at'] as int),
        sort: (r['sort'] as int?) ?? 0,
        level: (r['level'] as int?) ?? 0,
        updatedAt: DateTime.fromMillisecondsSinceEpoch((r['updated_at'] as int?) ?? 0),
        deleted: (r['deleted'] as int? ?? 0) == 1,
      );
}

/// Прогрес завдання: підзадачі й пункти (свої + підзадач).
class Progress {
  final int subDone, subTotal, itemDone, itemTotal;
  const Progress(this.subDone, this.subTotal, this.itemDone, this.itemTotal);
  bool get isEmpty => subTotal == 0 && itemTotal == 0;
  double get ratio {
    final total = subTotal + itemTotal;
    return total == 0 ? 0 : (subDone + itemDone) / total;
  }
}
