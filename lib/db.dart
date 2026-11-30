import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'models.dart';

const _uuid = Uuid();

/// Локальне сховище (SQLite) + сповіщення UI про зміни.
class Store extends ChangeNotifier {
  late Database _db;
  late String dbPath;
  List<Space> spaces = [];
  List<Task> tasks = [];

  Future<void> open() async {
    sqfliteFfiInit();
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    dbPath = p.join(dir.path, 'planner.db');
    _db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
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
    await reload();
  }

  Future<void> reload() async {
    final sRows = await _db.query('spaces', where: 'deleted = 0', orderBy: 'sort');
    spaces = sRows.map(Space.fromRow).toList();
    final tRows = await _db.query('tasks', where: 'deleted = 0');
    tasks = tRows.map(Task.fromRow).toList();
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
    }
    await save(t);
    return next;
  }

  Future<void> reopen(Task t) async {
    t.done = false;
    t.doneAt = null;
    t.recomputeReminder();
    await save(t);
  }

  /// Перенести задачу на нову дату/час.
  Future<void> reschedule(Task t, DateTime due, {bool? allDay}) async {
    t.due = due;
    if (allDay != null) t.allDay = allDay;
    t.remindOffset ??= 0; // перенесена задача з часом — нагадаємо в цей час
    t.recomputeReminder();
    await save(t);
  }

  /// Відкласти лише нагадування (дата задачі не змінюється).
  Future<void> snooze(Task t, Duration d) async {
    t.remindAt = DateTime.now().add(d);
    t.notifiedAt = null;
    await save(t);
  }

  Future<void> markNotified(Task t) async {
    t.notifiedAt = DateTime.now();
    t.updatedAt = DateTime.now();
    await _db.update('tasks', {'notified_at': t.notifiedAt!.millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: [t.id]);
  }

  Future<void> delete(Task t) async {
    t.deleted = true;
    await save(t);
  }

  /// Задачі, для яких настав час нагадування і ще не показано сповіщення.
  List<Task> dueReminders(DateTime now) => tasks
      .where((t) =>
          !t.done &&
          !t.deleted &&
          t.remindAt != null &&
          !t.remindAt!.isAfter(now) &&
          (t.notifiedAt == null || t.notifiedAt!.isBefore(t.remindAt!)))
      .toList();

  /// Найближче майбутнє нагадування (для підказки в треї).
  Task? nextReminder(DateTime now) {
    Task? best;
    for (final t in tasks) {
      if (t.done || t.remindAt == null || !t.remindAt!.isAfter(now)) continue;
      if (best == null || t.remindAt!.isBefore(best.remindAt!)) best = t;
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

  /// Автоматична копія раз на добу, якщо задано папку.
  Future<void> autoBackup() async {
    final folder = await getSetting('backup_folder');
    if (folder == null || folder.isEmpty || !Directory(folder).existsSync()) return;
    final last = int.tryParse(await getSetting('backup_last') ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < const Duration(hours: 24).inMilliseconds) return;
    await backupTo(folder);
    await setSetting('backup_last', '$now');
    // Лишаємо 14 останніх копій.
    final files = Directory(folder)
        .listSync()
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith('recom-planner-') && f.path.endsWith('.db'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (var i = 0; i < files.length - 14; i++) {
      try {
        files[i].deleteSync();
      } catch (_) {}
    }
  }

  /// Копія бази у вказану папку (для резервних копій, напр. у папку Google Диска).
  Future<String> backupTo(String folder) async {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final target = p.join(folder, 'recom-planner-$stamp.db');
    await _db.execute('VACUUM INTO ?', [target]);
    return target;
  }
}
