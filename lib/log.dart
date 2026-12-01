import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Журнал у файлі %APPDATA%\ua.recom\recom_planner\logs\recom-YYYY-MM-DD.log.
/// I/E (інформація, помилки) пишуться завжди, D (деталі) — лише в режимі налагодження.
/// Кожен запис одразу скидається на диск, щоб нічого не загубилося при аварійному завершенні.
class Log {
  static String dir = '';
  static String tag = 'main';
  static bool debugOn = false;
  static const keepDays = 14;

  static Future<void> init(String processTag) async {
    tag = processTag;
    final base = await getApplicationSupportDirectory();
    dir = p.join(base.path, 'logs');
    await Directory(dir).create(recursive: true);
    // прибрати старі журнали
    final cutoff = DateTime.now().subtract(const Duration(days: keepDays));
    for (final f in Directory(dir).listSync().whereType<File>()) {
      try {
        if (f.lastModifiedSync().isBefore(cutoff)) f.deleteSync();
      } catch (_) {}
    }
  }

  static String get todayFile {
    final n = DateTime.now();
    return p.join(dir, 'recom-${n.year}-${_2(n.month)}-${_2(n.day)}.log');
  }

  static String _2(int v) => v.toString().padLeft(2, '0');

  static void d(String m) {
    if (debugOn) _write('D', m);
  }

  static void i(String m) => _write('I', m);

  static void e(String m, [Object? err, StackTrace? st]) =>
      _write('E', [m, if (err != null) '$err', if (st != null) '$st'].join('\n'));

  static void _write(String level, String m) {
    if (dir.isEmpty) return;
    final n = DateTime.now();
    final ts = '${_2(n.hour)}:${_2(n.minute)}:${_2(n.second)}.${n.millisecond.toString().padLeft(3, '0')}';
    try {
      File(todayFile).writeAsStringSync('$ts $level [$tag:$pid] $m\n',
          mode: FileMode.append, encoding: utf8, flush: true);
    } catch (_) {}
  }
}

/// Відстежує, чи програма минулого разу завершилася нормально.
/// На старті створюється session.json; при нормальному виході він видаляється.
/// Якщо на старті файл є — минулий сеанс обірвався (збій, знято процес, вимкнення Windows).
class CrashGuard {
  static late File _file;

  /// Повертає час старту обірваного сеансу або null.
  static Future<DateTime?> start() async {
    final base = await getApplicationSupportDirectory();
    _file = File(p.join(base.path, 'session.json'));
    DateTime? broken;
    if (_file.existsSync()) {
      try {
        final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
        broken = DateTime.fromMillisecondsSinceEpoch((j['started'] as num).toInt());
        Log.i('Попередній сеанс (pid ${j['pid']}, старт $broken) завершився не штатно');
      } catch (_) {
        broken = DateTime.now();
      }
    }
    _file.writeAsStringSync(jsonEncode({'pid': pid, 'started': DateTime.now().millisecondsSinceEpoch}),
        flush: true);
    return broken;
  }

  static void markClean(String why) {
    Log.i('Штатне завершення: $why');
    try {
      if (_file.existsSync()) _file.deleteSync();
    } catch (_) {}
  }

  /// Зібрати з журналу Windows записи про збої recom_planner.exe і час завантаження системи.
  static Future<String> windowsReport(DateTime since) async {
    final start = since.subtract(const Duration(minutes: 1)).toIso8601String();
    final script = '''
\$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
\$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
"BOOT=" + \$boot.ToString('s')
Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=[datetime]'$start'} |
  Where-Object { \$_.ProviderName -in @('Application Error','Windows Error Reporting','.NET Runtime') -and \$_.Message -like '*recom_planner*' } |
  Select-Object -First 5 |
  ForEach-Object { "---- " + \$_.TimeCreated.ToString('s') + " " + \$_.ProviderName + " (ID " + \$_.Id + ")"; \$_.Message }
''';
    try {
      final r = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 30));
      return '${r.stdout}'.trim();
    } catch (e) {
      return 'Не вдалося прочитати журнал Windows: $e';
    }
  }
}
