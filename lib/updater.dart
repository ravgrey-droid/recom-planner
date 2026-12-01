import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'build_info.dart';
import 'config.dart';
import 'log.dart';

class PreparedUpdate {
  final String script, staging, appDir, exe;
  PreparedUpdate(this.script, this.staging, this.appDir, this.exe);
}

class UpdateInfo {
  final File file;
  final String version;
  final int build;
  UpdateInfo(this.file, this.version, this.build);
  String get name => p.basename(file.path);
}

/// Стежить за текою оновлень: шукає recom-planner-windows-vX.Y.Z-buildN.zip з номером збірки,
/// більшим за поточний. Вважає файл готовим, коли його розмір не змінився між двома перевірками
/// (Google Диск може ще докачувати).
class Updater {
  final Future<void> Function(UpdateInfo) onFound;
  Timer? _timer;
  bool _busy = false;
  DateTime? _postponedUntil;
  int? _postponedBuild;
  final Map<String, int> _lastSize = {};

  Updater({required this.onFound});

  static final _re = RegExp(r'^recom-planner-windows-v([0-9.]+)-build(\d+)\.zip$', caseSensitive: false);

  void restart() {
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: config.updateIntervalSec), (_) => check());
  }

  void postpone(UpdateInfo u, Duration d) {
    _postponedBuild = u.build;
    _postponedUntil = DateTime.now().add(d);
  }

  /// Знайти найновішу збірку в теці (null — нічого нового).
  UpdateInfo? scan() {
    final folder = config.updateFolder.trim();
    if (folder.isEmpty) return null;
    final dir = Directory(folder);
    if (!dir.existsSync()) return null;
    UpdateInfo? best;
    for (final f in dir.listSync().whereType<File>()) {
      final m = _re.firstMatch(p.basename(f.path));
      if (m == null) continue;
      final b = int.parse(m.group(2)!);
      if (b <= appBuild || b <= config.skippedBuild) continue;
      if (best == null || b > best.build) best = UpdateInfo(f, m.group(1)!, b);
    }
    return best;
  }

  Future<void> check() async {
    if (_busy || appBuild == 0) return; // у dev-збірці оновлення вимкнені
    final u = scan();
    if (u == null) return;
    if (_postponedBuild == u.build && _postponedUntil != null && DateTime.now().isBefore(_postponedUntil!)) {
      return;
    }
    final size = u.file.lengthSync();
    final prev = _lastSize[u.file.path];
    _lastSize[u.file.path] = size;
    if (prev != size || size == 0) return; // ще копіюється — перевіримо наступного разу
    _busy = true;
    try {
      await onFound(u);
    } finally {
      _busy = false;
    }
  }

  /// Готує оновлення: копіює архів локально, розпаковує в тимчасову теку і перевіряє вміст.
  /// Усі помилки на цьому кроці — винятки з поясненням (показуються користувачу).
  static Future<PreparedUpdate> prepare(UpdateInfo u) async {
    final exe = Platform.resolvedExecutable;
    final appDir = File(exe).parent.path;
    Log.i('Оновлення: підготовка ${u.name}, тека програми $appDir');
    final tmp = await Directory.systemTemp.createTemp('recom-update-');
    final zip = await u.file.copy(p.join(tmp.path, u.name));
    final staging = Directory(p.join(tmp.path, 'files'));
    await staging.create();

    // Розпакування: вбудований у Windows tar, запасний варіант — PowerShell.
    // саме системний tar (Git/MSYS tar на PATH не вміє zip)
    final sysTar = p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe');
    var r = await Process.run(File(sysTar).existsSync() ? sysTar : 'tar', ['-xf', zip.path, '-C', staging.path]);
    Log.d('tar: код ${r.exitCode} ${r.stderr}');
    if (r.exitCode != 0 || !File(p.join(staging.path, p.basename(exe))).existsSync()) {
      r = await Process.run('powershell.exe', [
        '-NoProfile', '-NonInteractive', '-Command',
        'Expand-Archive -LiteralPath \$args[0] -DestinationPath \$args[1] -Force',
        zip.path, staging.path,
      ]);
      Log.d('Expand-Archive: код ${r.exitCode} ${r.stderr}');
    }
    final newExe = File(p.join(staging.path, p.basename(exe)));
    if (!newExe.existsSync()) {
      throw 'В архіві не знайдено ${p.basename(exe)} — архів пошкоджений або ще не докачався.\n'
          'tar/PowerShell: ${r.stderr}';
    }

    // Скрипт заміни файлів: лише ASCII, усі шляхи — аргументами (кирилиця в шляхах не страшна).
    final script = File(p.join(tmp.path, 'update.cmd'));
    await script.writeAsString(r'''@echo off
set "APPPID=%~1"
set "SRC=%~2"
set "DST=%~3"
set "EXE=%~4"
set "LOG=%~5"
echo %date% %time% update: waiting for pid %APPPID% >> "%LOG%"
for /L %%i in (1,1,60) do (
  tasklist /FI "PID eq %APPPID%" 2>nul | find " %APPPID% " >nul || goto copy
  ping -n 2 127.0.0.1 >nul
)
echo %date% %time% update: process still running, copying anyway >> "%LOG%"
:copy
robocopy "%SRC%" "%DST%" /E /R:20 /W:1 /NP /NFL /NDL >> "%LOG%"
echo %date% %time% update: robocopy exit code %ERRORLEVEL% >> "%LOG%"
start "" "%EXE%" --after-update
echo %date% %time% update: started new version >> "%LOG%"
'''.replaceAll('\n', '\r\n')); // cmd потребує CRLF, інакше goto може не знайти мітку
    return PreparedUpdate(script.path, staging.path, appDir, exe);
  }

  /// Запустити заміну файлів. Після виклику програма має одразу завершитися.
  static Future<void> launch(PreparedUpdate u) async {
    final log = p.join(Log.dir, 'update.log');
    Log.i('Оновлення: запуск скрипта, журнал $log');
    await Process.start(
      'cmd.exe',
      ['/c', u.script, '$pid', u.staging, u.appDir, u.exe, log],
      mode: ProcessStartMode.detached,
    );
  }
}
Start-Process -FilePath $Exe
''';
    // BOM — щоб PowerShell 5 правильно прочитав UTF-8.
    await script.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(ps)]);
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', script.path,
        '-Zip', zip.path,
        '-Dest', appDir,
        '-Exe', Platform.resolvedExecutable,
        '-AppPid', '$pid',
      ],
      mode: ProcessStartMode.detached,
    );
  }
}

/// Створюється в main().
late final Updater updater;
