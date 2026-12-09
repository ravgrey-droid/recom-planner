import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'backup_rotation.dart';
import 'checklist_markdown.dart';
import 'log.dart';
import 'models.dart';
import 'ui/format.dart' show dayOf;

const _uuid = Uuid();

/// Локальне сховище (SQLite) + сповіщення UI про зміни.
class Store extends ChangeNotifier {
  late Database _db;
  late String dbPath;
  List<Space> spaces = [];
  List<Task> tasks = [];
  Map<String, List<ChecklistItem>> items = {};

  Future<void> open(String path) async {
    sqfliteFfiInit();
    await Directory(p.dirname(path)).create(recursive: true);
    dbPath = path;
    _db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 7,
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 2) {
            await db.execute('ALTER TABLE tasks ADD COLUMN remind_stages TEXT');
            await db.execute(
                'UPDATE tasks SET remind_stages = CAST(remind_offset AS TEXT) WHERE remind_offset IS NOT NULL');
          }
          if (oldV < 3) {
            await db.execute('ALTER TABLE tasks ADD COLUMN priority INTEGER NOT NULL DEFAULT 0');
            await db.execute('ALTER TABLE tasks ADD COLUMN snooze_until INTEGER');
          }
          if (oldV < 4) {
            await db.execute("ALTER TABLE tasks ADD COLUMN kind TEXT NOT NULL DEFAULT 'todo'");
          }
          if (oldV < 5) {
            await db.execute('ALTER TABLE tasks ADD COLUMN parent_id TEXT');
            await db.execute('ALTER TABLE tasks ADD COLUMN start INTEGER');
            await db.execute('''
              CREATE TABLE checklist_items(
                id TEXT PRIMARY KEY,
                task_id TEXT NOT NULL,
                text TEXT NOT NULL,
                done INTEGER NOT NULL DEFAULT 0,
                done_at INTEGER,
                sort INTEGER NOT NULL DEFAULT 0,
                level INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
              )''');
            await db.execute('CREATE INDEX items_task ON checklist_items(task_id)');
          }
          if (oldV == 5) {
            await db.execute('ALTER TABLE checklist_items ADD COLUMN level INTEGER NOT NULL DEFAULT 0');
          }
          if (oldV < 7) {
            await db.execute('ALTER TABLE tasks ADD COLUMN cloned_from TEXT');
          }
        },
        onCreate: (db, v) async {
          await db.execute('''
            CREATE TABLE spaces(
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              color INTEGER NOT NULL,
              sort INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL,
              deleted INTEGER NOT NULL DEFAULT 0
            )''');
          await db.execute('''
            CREATE TABLE tasks(
              id TEXT PRIMARY KEY,
              space_id TEXT NOT NULL,
              title TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT '',
              due INTEGER,
              all_day INTEGER NOT NULL DEFAULT 0,
              remind_offset INTEGER,
              remind_stages TEXT,
              priority INTEGER NOT NULL DEFAULT 0,
              snooze_until INTEGER,
              kind TEXT NOT NULL DEFAULT 'todo',
              parent_id TEXT,
              start INTEGER,
              cloned_from TEXT,
              remind_at INTEGER,
              notified_at INTEGER,
              repeat TEXT NOT NULL DEFAULT 'none',
              done INTEGER NOT NULL DEFAULT 0,
              done_at INTEGER,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              deleted INTEGER NOT NULL DEFAULT 0
            )''');
          await db.execute('CREATE INDEX tasks_remind ON tasks(remind_at)');
          await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
          await db.execute('''
              CREATE TABLE checklist_items(
                id TEXT PRIMARY KEY,
                task_id TEXT NOT NULL,
                text TEXT NOT NULL,
                done INTEGER NOT NULL DEFAULT 0,
                done_at INTEGER,
                sort INTEGER NOT NULL DEFAULT 0,
                level INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
              )''');
            await db.execute('CREATE INDEX items_task ON checklist_items(task_id)');
          final now = DateTime.now().millisecondsSinceEpoch;
          final seed = [
            ['personal', 'Особисте', 0xFF1976D2, 0],
            ['home', 'Дім / Родина', 0xFF2E7D32, 1],
            ['work', 'Робота / Команда', 0xFFEF6C00, 2],
          ];
          for (final s in seed) {
            await db.insert('spaces', {
              'id': s[0],
              'name': s[1],
              'color': s[2],
              'sort': s[3],
              'updated_at': now,
            });
          }
        },
      ),
    );
    // Базу можуть одночасно писати основна програма і вікно нагадувань — чекати, а не падати.
    await _db.rawQuery('PRAGMA busy_timeout = 5000');
    await reload();
  }

  /// Перейти на іншу базу. Якщо файлу ще немає — туди копіюється поточна.
  /// Повертає true, якщо відкрито існуючу базу, false — якщо скопійовано поточну.
  Future<bool> switchTo(String newPath) async {
    final existed = File(newPath).existsSync();
    if (!existed) {
      await Directory(p.dirname(newPath)).create(recursive: true);
      await _db.execute('VACUUM INTO ?', [newPath]);
    }
    final old = _db;
    try {
      await open(newPath);
    } catch (e) {
      _db = old;
      rethrow;
    }
    await old.close();
    return existed;
  }

  Future<void> reload() async {
    final sRows = await _db.query('spaces', where: 'deleted = 0', orderBy: 'sort');
    spaces = sRows.map(Space.fromRow).toList();
    final tRows = await _db.query('tasks', where: 'deleted = 0');
    tasks = tRows.map(Task.fromRow).toList();
    final iRows = await _db.query('checklist_items', where: 'deleted = 0', orderBy: 'sort, rowid');
    items = {};
    for (final r in iRows) {
      final it = ChecklistItem.fromRow(r);
      (items[it.taskId] ??= []).add(it);
    }
    notifyListeners();
  }

  Space? spaceById(String id) {
    for (final s in spaces) {
      if (s.id == id) return s;
    }
    return null;
  }

  Task? taskById(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  Task newTask({required String spaceId, String title = ''}) {
    final now = DateTime.now();
    return Task(id: _uuid.v4(), spaceId: spaceId, title: title, createdAt: now, updatedAt: now);
  }

  Future<void> save(Task t) async {
    Log.d('зберегти: "${t.title}" due=${t.due} done=${t.done} del=${t.deleted} snooze=${t.snoozeUntil}');
    t.updatedAt = DateTime.now();
    await _db.insert('tasks', t.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    await reload();
  }

  /// Позначити виконаною. Для повторюваної — переносить на наступний раз.
  /// Повертає нову дату, якщо задача повторюється.
  Future<DateTime?> complete(Task t) async {
    final next = t.nextOccurrence();
    if (next != null) {
      t.due = next;
      t.doneAt = DateTime.now();
      t.recomputeReminder();
    } else {
      t.done = true;
      t.doneAt = DateTime.now();
      // завдання виконане — невиконані пункти теж закриваються
      for (final it in itemsOf(t.id).where((i) => !i.done)) {
        it.done = true;
        it.doneAt = t.doneAt;
        await _saveItem(it);
      }
    }
    if (next != null) {
      // повторювана задача: пункти знову невідмічені на наступний раз
      for (final it in itemsOf(t.id)) {
        it.done = false;
        it.doneAt = null;
        await _saveItem(it);
      }
    }
    await save(t);
    await _checkParent(t);
    return next;
  }

  Future<void> reopen(Task t) async {
    t.done = false;
    t.doneAt = null;
    t.recomputeReminder();
    await save(t);
    await _checkParent(t);
  }

  // ---------- завдання, підзадачі, пункти ----------

  List<ChecklistItem> itemsOf(String taskId) => items[taskId] ?? const [];

  List<Task> subtasksOf(String projectId) => tasks
      .where((t) => t.parentId == projectId && !t.deleted)
      .toList()
    ..sort((a, b) {
      if (a.due == null && b.due == null) return a.createdAt.compareTo(b.createdAt);
      if (a.due == null) return 1;
      if (b.due == null) return -1;
      return a.due!.compareTo(b.due!);
    });

  Task? parentOf(Task t) => t.parentId == null ? null : taskById(t.parentId!);

  Progress progressOf(Task t) {
    var itemDone = 0, itemTotal = 0, subDone = 0, subTotal = 0;
    void addItems(String id) {
      for (final it in itemsOf(id)) {
        itemTotal++;
        if (it.done) itemDone++;
      }
    }

    addItems(t.id);
    if (t.isProject) {
      for (final s in subtasksOf(t.id)) {
        subTotal++;
        if (s.done) subDone++;
        addItems(s.id);
      }
    }
    return Progress(subDone, subTotal, itemDone, itemTotal);
  }

  Future<void> _saveItem(ChecklistItem it) async {
    it.updatedAt = DateTime.now();
    await _db.insert('checklist_items', it.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------- клонування ----------

  static final _datePrefix = RegExp(r'^\d{4}-\d{2}-\d{2}');

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// День клону за замовчуванням: завтра; для простору «Робота» — наступний робочий день.
  static DateTime defaultCloneDay(Task src, DateTime now) {
    var d = DateTime(now.year, now.month, now.day + 1);
    if (src.spaceId == 'work') {
      while (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
        d = DateTime(d.year, d.month, d.day + 1);
      }
    }
    return d;
  }

  /// Назва клону: дата на початку назви замінюється датою клону.
  static String cloneTitle(String title, DateTime today) =>
      _datePrefix.hasMatch(title) ? title.replaceFirst(_datePrefix, _ymd(today)) : title;

  /// Невиконані пункти з виправленими рівнями (жоден не глибше, ніж на рівень під попереднім).
  List<ChecklistItem> _openItems(String taskId) {
    final out = <ChecklistItem>[];
    for (final it in itemsOf(taskId)) {
      if (it.done) continue;
      final max = out.isEmpty ? 0 : out.last.level + 1;
      out.add(ChecklistItem(
        id: _uuid.v4(),
        taskId: '',
        text: it.text,
        level: it.level > max ? max : it.level,
        updatedAt: DateTime.now(),
      ));
    }
    return out;
  }

  /// Скільки увійде в клон: невиконані пункти й підзадачі.
  ({int items, int subtasks}) cloneSize(Task src) {
    var items = _openItems(src.id).length;
    var subs = 0;
    for (final s in subtasksOf(src.id).where((s) => !s.done)) {
      subs++;
      items += _openItems(s.id).length;
    }
    return (items: items, subtasks: subs);
  }

  /// Клон завдання на вибраний день: лише невиконані пункти й підзадачі. Повертає id нового завдання.
  Future<String> cloneProject(Task src, DateTime day) async {
    final now = DateTime.now();
    final today = dayOf(day);
    final anchor = src.start ?? src.due;
    final shift = anchor == null ? Duration.zero : today.difference(dayOf(anchor));
    DateTime? moved(DateTime? d) => d == null
        ? null
        : DateTime(d.year, d.month, d.day + shift.inDays, d.hour, d.minute);

    final c = newTask(spaceId: src.spaceId, title: cloneTitle(src.title, today))
      ..kind = Kind.project
      ..note = src.note
      ..priority = src.priority
      ..allDay = true
      ..start = src.start == null ? (src.due == null ? today : null) : today
      ..due = moved(src.due)
      ..stages = List.of(src.stages)
      ..clonedFrom = src.id;
    c.recomputeReminder();
    await _db.insert('tasks', c.toRow());
    var sort = 0;
    for (final it in _openItems(src.id)) {
      await _db.insert('checklist_items', (ChecklistItem(
              id: it.id, taskId: c.id, text: it.text, level: it.level, sort: sort++, updatedAt: now))
          .toRow());
    }
    for (final s in subtasksOf(src.id).where((s) => !s.done)) {
      final cs = newTask(spaceId: s.spaceId, title: s.title)
        ..parentId = c.id
        ..note = s.note
        ..priority = s.priority
        ..allDay = s.allDay
        ..due = moved(s.due)
        ..repeat = s.repeat
        ..stages = List.of(s.stages);
      cs.recomputeReminder();
      await _db.insert('tasks', cs.toRow());
      var ss = 0;
      for (final it in _openItems(s.id)) {
        await _db.insert('checklist_items', (ChecklistItem(
                id: it.id, taskId: cs.id, text: it.text, level: it.level, sort: ss++, updatedAt: now))
            .toRow());
      }
    }
    Log.i('Клон завдання "${src.title}" → "${c.title}"');
    await reload();
    return c.id;
  }

  Future<void> addItem(String taskId, String text) async {
    final list = itemsOf(taskId);
    final sort = list.isEmpty ? 0 : list.map((e) => e.sort).reduce((a, b) => a > b ? a : b) + 1;
    await _saveItem(ChecklistItem(
        id: _uuid.v4(), taskId: taskId, text: text, sort: sort, updatedAt: DateTime.now()));
    Log.d('пункт +: "$text"');
    await reload();
    final t = taskById(taskId);
    if (t != null && t.done) await reopen(t); // новий пункт — задача знову не виконана
  }

  /// Індекси «гілки»: пункт і всі наступні з глибшим рівнем (його вкладені пункти).
  static List<int> _branch(List<ChecklistItem> list, int i) {
    final out = [i];
    for (var j = i + 1; j < list.length && list[j].level > list[i].level; j++) {
      out.add(j);
    }
    return out;
  }

  /// Пункт і всі вкладені в нього.
  List<ChecklistItem> branchOf(ChecklistItem it) {
    final list = itemsOf(it.taskId);
    final i = list.indexWhere((e) => e.id == it.id);
    if (i < 0) return [it];
    return _branch(list, i).map((j) => list[j]).toList();
  }

  /// Відмітка пункту: вкладені пункти отримують ту саму відмітку,
  /// пункт-«батько» відмічається сам, коли відмічено все вкладене в нього.
  Future<void> toggleItem(ChecklistItem it) async {
    final list = itemsOf(it.taskId);
    final i = list.indexWhere((e) => e.id == it.id);
    if (i < 0) return;
    final v = !it.done;
    final now = DateTime.now();
    final changed = <ChecklistItem>{};
    for (final j in _branch(list, i)) {
      if (list[j].done != v) {
        list[j].done = v;
        list[j].doneAt = v ? now : null;
        changed.add(list[j]);
      }
    }
    // батьки знизу вгору
    var lvl = list[i].level;
    for (var k = i - 1; k >= 0 && lvl > 0; k--) {
      if (list[k].level < lvl) {
        lvl = list[k].level;
        final kids = _branch(list, k).skip(1);
        final all = kids.every((j) => list[j].done);
        if (list[k].done != all) {
          list[k].done = all;
          list[k].doneAt = all ? now : null;
          changed.add(list[k]);
        }
      }
    }
    Log.d('пункт ${v ? '✓' : '○'}: "${it.text}" (змінено ${changed.length})');
    for (final c in changed) {
      await _saveItem(c);
    }
    await reload();
    final t = taskById(it.taskId);
    if (t != null) await _autoState(t);
  }

  Future<void> renameItem(ChecklistItem it, String text) async {
    it.text = text;
    await _saveItem(it);
    await reload();
  }

  /// Видалити вибрані пункти разом з усім, що в них вкладено.
  Future<void> deleteItems(String taskId, Set<String> ids) async {
    final list = itemsOf(taskId);
    final kill = <int>{};
    for (var i = 0; i < list.length; i++) {
      if (ids.contains(list[i].id)) kill.addAll(_branch(list, i));
    }
    for (final i in kill) {
      list[i].deleted = true;
      await _saveItem(list[i]);
    }
    Log.i('Видалено пунктів: ${kill.length}');
    await reload();
    final t = taskById(taskId);
    if (t != null) await _autoState(t);
  }

  /// Що зміниться, якщо застосувати markdown-текст: які пункти буде видалено.
  List<ChecklistItem> itemsRemovedBy(String taskId, List<MdLine> lines) {
    final pool = List.of(itemsOf(taskId));
    for (final l in lines) {
      final i = pool.indexWhere((e) => e.text == l.text);
      if (i >= 0) pool.removeAt(i);
    }
    return pool;
  }

  /// Замінити пункти текстом: однакові за текстом пункти зберігаються (з часом виконання),
  /// нові додаються, зниклі — видаляються.
  Future<void> syncItemsFromText(String taskId, List<MdLine> lines) async {
    final old = List.of(itemsOf(taskId));
    final used = <String>{};
    final now = DateTime.now();
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      var it = old.where((e) => !used.contains(e.id) && e.text == l.text).firstOrNull;
      it ??= ChecklistItem(id: _uuid.v4(), taskId: taskId, text: l.text, updatedAt: now);
      used.add(it.id);
      if (it.done != l.done) {
        it.done = l.done;
        it.doneAt = l.done ? now : null;
      }
      it.level = l.level;
      it.sort = i;
      await _saveItem(it);
    }
    var removed = 0;
    for (final o in old.where((e) => !used.contains(e.id))) {
      o.deleted = true;
      await _saveItem(o);
      removed++;
    }
    Log.i('Пункти з тексту: ${lines.length} рядків, видалено $removed');
    await reload();
    final t = taskById(taskId);
    if (t != null) await _autoState(t);
  }

  /// Застосувати зміни з режиму редагування: нові рівні й видалені пункти.
  Future<void> applyItemEdits(String taskId, Map<String, int> levels, Set<String> deleted,
      {Map<String, bool> done = const {}}) async {
    final now = DateTime.now();
    for (final it in itemsOf(taskId)) {
      if (deleted.contains(it.id)) {
        it.deleted = true;
        await _saveItem(it);
        continue;
      }
      var changed = false;
      if (levels[it.id] != null && levels[it.id] != it.level) {
        it.level = levels[it.id]!;
        changed = true;
      }
      final d = done[it.id];
      if (d != null && d != it.done) {
        it.done = d;
        it.doneAt = d ? now : null;
        changed = true;
      }
      if (changed) await _saveItem(it);
    }
    Log.i('Пункти: змінено рівнів ${levels.length}, відміток ${done.length}, видалено ${deleted.length}');
    await reload();
    final t = taskById(taskId);
    if (t != null) await _autoState(t);
  }

  /// Змінити рівень вибраних пунктів (delta +1 — вкласти, -1 — винести) разом з їхніми гілками.
  /// Вкласти можна не глибше, ніж на рівень під попереднім пунктом.
  Future<void> shiftItems(String taskId, Set<String> ids, int delta) async {
    final list = itemsOf(taskId);
    final done = <int>{};
    for (var i = 0; i < list.length; i++) {
      if (!ids.contains(list[i].id) || done.contains(i)) continue;
      final br = _branch(list, i);
      done.addAll(br);
      final newLevel = list[i].level + delta;
      final maxLevel = i == 0 ? 0 : list[i - 1].level + 1;
      if (newLevel < 0 || newLevel > maxLevel || newLevel > 5) continue;
      for (final j in br) {
        list[j].level += delta;
        await _saveItem(list[j]);
      }
    }
    await reload();
  }

  /// Перетягування: пункт переїжджає разом із вкладеними в нього.
  Future<void> moveItem(String taskId, int oldIndex, int newIndex) async {
    final list = List.of(itemsOf(taskId));
    final br = _branch(list, oldIndex);
    final block = br.map((j) => list[j]).toList();
    if (newIndex > oldIndex && newIndex <= br.last + 1) return; // усередину власної гілки
    list.removeRange(br.first, br.last + 1);
    var at = newIndex > oldIndex ? newIndex - block.length : newIndex;
    at = at.clamp(0, list.length);
    list.insertAll(at, block);
    // перший пункт гілки не може бути глибше, ніж на рівень під попереднім
    final maxLevel = at == 0 ? 0 : list[at - 1].level + 1;
    final shift = block.first.level > maxLevel ? maxLevel - block.first.level : 0;
    for (var i = 0; i < list.length; i++) {
      list[i].sort = i;
      if (shift != 0 && i >= at && i < at + block.length) list[i].level += shift;
      await _saveItem(list[i]);
    }
    await reload();
  }

  /// Підзадача/завдання стає виконаним, коли все в ньому виконано, і навпаки.
  Future<void> _autoState(Task t) async {
    if (!(t.isProject || t.isSubtask)) return;
    final p = progressOf(t);
    if (p.isEmpty) return;
    final allDone = p.itemDone == p.itemTotal && p.subDone == p.subTotal;
    if (allDone && !t.done) {
      Log.d('усе виконано → "${t.title}" виконано');
      await complete(t);
    } else if (!allDone && t.done) {
      await reopen(t);
    } else {
      await _checkParent(t);
    }
  }

  Future<void> _checkParent(Task t) async {
    final fresh = taskById(t.id) ?? t;
    final parent = parentOf(fresh);
    if (parent != null) await _autoState(parent);
  }

  /// Перенести задачу на нову дату/час.
  Future<void> reschedule(Task t, DateTime due, {bool? allDay}) async {
    final hadDue = t.due != null;
    t.due = due;
    if (allDay != null) t.allDay = allDay;
    // задача без дати отримала дату — вмикаємо нагадування за замовчуванням
    if (!hadDue && t.stages.isEmpty) t.stages = t.allDay ? [0] : List.of(defaultStages);
    t.recomputeReminder();
    await save(t);
  }

  /// «Відкласти»: не нагадувати до вказаного моменту (дата задачі не змінюється).
  Future<void> snooze(Task t, Duration d) async {
    t.snoozeUntil = DateTime.now().add(d);
    await save(t);
  }

  /// Минулі події: повторювані переходять на наступну дату, разові — в «Минулі».
  Future<void> rollEvents(DateTime now) async {
    for (final t in tasks.where((t) => t.eventPassed(now)).toList()) {
      final next = t.nextOccurrence();
      if (next != null) {
        Log.d('подія "${t.title}" → наступна $next');
        t.due = next;
        t.recomputeReminder();
      } else {
        Log.d('подія "${t.title}" минула');
        t.done = true;
        t.doneAt = t.due;
      }
      await save(t);
    }
  }

  Future<void> markNotified(Task t) async {
    t.notifiedAt = DateTime.now();
    t.updatedAt = DateTime.now();
    await _db.update('tasks', {'notified_at': t.notifiedAt!.millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: [t.id]);
  }

  Future<void> delete(Task t) async {
    Log.i('Видалення: "${t.title}" (${t.kind.name}${t.isSubtask ? ', підзадача' : ''})');
    t.deleted = true;
    if (t.isProject) {
      for (final s in subtasksOf(t.id)) {
        s.deleted = true;
        await _db.insert('tasks', s.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    await save(t);
    await _checkParent(t);
  }

  /// Задачі, для яких настав час нагадування і воно ще не показане.
  List<Task> dueReminders(DateTime now) =>
      tasks.where((t) => t.pendingFire(now) != null).toList();

  /// Найближче майбутнє нагадування (для підказки в треї).
  (Task, DateTime)? nextReminder(DateTime now) {
    (Task, DateTime)? best;
    for (final t in tasks) {
      final f = t.nextFire(now);
      if (f == null) continue;
      if (best == null || f.isBefore(best.$2)) best = (t, f);
    }
    return best;
  }

  Future<String?> getSetting(String key) async {
    final r = await _db.query('settings', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Future<void> setSetting(String key, String? value) async {
    if (value == null) {
      await _db.delete('settings', where: 'key = ?', whereArgs: [key]);
    } else {
      await _db.insert('settings', {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Копія в теку + прибирання старих (лишаємо 14) + запам'ятати час.
  Future<String> backupToFolder(String folder) async {
    final path = await backupTo(folder);
    await setSetting('backup_last', '${DateTime.now().millisecondsSinceEpoch}');
    // старі копії — у тижневі архіви, архіви старші ~3 місяців — видалити
    try {
      await BackupRotation.run(folder);
    } catch (e, st) {
      Log.e('Ротація резервних копій', e, st);
    }
    return path;
  }

  Future<DateTime?> lastBackup() async {
    final v = int.tryParse(await getSetting('backup_last') ?? '');
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  /// Копія бази у вказану папку (для резервних копій, напр. у папку Google Диска).
  Future<String> backupTo(String folder) async {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final target = p.join(folder, 'recom-planner-$stamp.db');
    await _db.execute('VACUUM INTO ?', [target]);
    return target;
  }
}
