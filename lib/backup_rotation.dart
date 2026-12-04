import 'dart:io';

import 'package:path/path.dart' as p;

import 'log.dart';

/// Ротація резервних копій у теці:
/// - копії за останні [keepDays] днів лежать окремими файлами;
/// - коли окремих копій більше [maxLoose], старші за [keepDays] днів переносяться
///   в тижневі архіви `recom-planner-week-YYYY-Www.zip` (дописуються до архіву свого тижня);
/// - тижневі архіви, старші за [archiveDays] днів, видаляються.
class BackupRotation {
  static const keepDays = 14;
  static const maxLoose = 12;
  static const archiveDays = 92; // ~3 місяці

  static final _copyRe = RegExp(r'^recom-planner-(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})\.db$');
  static final _weekRe = RegExp(r'^recom-planner-week-(\d{4})-W(\d{2})\.zip$');

  /// Дата копії з імені файлу (запасний варіант — час зміни файлу).
  static DateTime copyDate(File f) {
    final m = _copyRe.firstMatch(p.basename(f.path));
    if (m == null) return f.lastModifiedSync();
    final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    return DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
  }

  /// ISO-тиждень: (рік, номер).
  static (int, int) isoWeek(DateTime d) {
    // UTC — щоб перехід на літній/зимовий час не зсував різницю днів
    final thursday = DateTime.utc(d.year, d.month, d.day + 4 - d.weekday); // четвер цього тижня
    final firstJan = DateTime.utc(thursday.year, 1, 1);
    final week = thursday.difference(firstJan).inDays ~/ 7 + 1;
    return (thursday.year, week);
  }

  /// Понеділок ISO-тижня.
  static DateTime weekStart(int year, int week) {
    final jan4 = DateTime(year, 1, 4);
    return DateTime(year, 1, 4 - (jan4.weekday - 1) + (week - 1) * 7);
  }

  static String archiveName(int year, int week) =>
      'recom-planner-week-$year-W${week.toString().padLeft(2, '0')}.zip';

  static String get _tar {
    final sys = p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe');
    return File(sys).existsSync() ? sys : 'tar';
  }

  static Future<void> run(String folder, {DateTime? now}) async {
    now ??= DateTime.now();
    final dir = Directory(folder);
    if (!dir.existsSync()) return;
    final copies = dir
        .listSync()
        .whereType<File>()
        .where((f) => _copyRe.hasMatch(p.basename(f.path)))
        .toList();

    // 1. у тижневі архіви — лише якщо окремих копій більше maxLoose
    if (copies.length > maxLoose) {
      final cutoff = now.subtract(const Duration(days: keepDays));
      final byWeek = <(int, int), List<File>>{};
      for (final f in copies) {
        if (copyDate(f).isBefore(cutoff)) (byWeek[isoWeek(copyDate(f))] ??= []).add(f);
      }
      for (final e in byWeek.entries) {
        try {
          await _addToArchive(folder, e.key, e.value);
        } catch (err, st) {
          Log.e('Архів тижня ${archiveName(e.key.$1, e.key.$2)} не створено', err, st);
        }
      }
    }

    // 2. тижневі архіви старші за ~3 місяці — видалити
    final oldest = now.subtract(const Duration(days: archiveDays));
    for (final f in dir.listSync().whereType<File>()) {
      final m = _weekRe.firstMatch(p.basename(f.path));
      if (m == null) continue;
      final end = weekStart(int.parse(m.group(1)!), int.parse(m.group(2)!)).add(const Duration(days: 7));
      if (end.isBefore(oldest)) {
        try {
          f.deleteSync();
          Log.i('Видалено старий архів ${p.basename(f.path)}');
        } catch (_) {}
      }
    }
  }

  /// Дописати файли в архів тижня: розпакувати наявний, додати, запакувати заново, видалити оригінали.
  static Future<void> _addToArchive(String folder, (int, int) week, List<File> files) async {
    final name = archiveName(week.$1, week.$2);
    final archive = File(p.join(folder, name));
    final tmp = await Directory.systemTemp.createTemp('recom-week-');
    try {
      if (archive.existsSync()) {
        final r = await Process.run(_tar, ['-xf', archive.path, '-C', tmp.path]);
        if (r.exitCode != 0) throw 'tar -x: ${r.stderr}';
      }
      for (final f in files) {
        await f.copy(p.join(tmp.path, p.basename(f.path)));
      }
      final names = tmp.listSync().whereType<File>().map((f) => p.basename(f.path)).toList()..sort();
      final out = p.join(tmp.path, '..', '${p.basename(tmp.path)}.zip');
      final r = await Process.run(_tar, ['-a', '-c', '-f', out, '-C', tmp.path, ...names]);
      if (r.exitCode != 0 || !File(out).existsSync()) throw 'tar -c: ${r.stderr}';
      await File(out).copy(archive.path);
      await File(out).delete();
      for (final f in files) {
        f.deleteSync();
      }
      Log.i('Архів $name: додано ${files.length}, усього ${names.length}');
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }
}
