import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'build_info.dart';
import 'config.dart';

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

  /// Запускає PowerShell-скрипт, який дочекається закриття програми, розпакує архів поверх
  /// теки програми і запустить її знову. Після виклику програма має завершитися.
  static Future<void> install(UpdateInfo u) async {
    final appDir = File(Platform.resolvedExecutable).parent.path;
    final tmp = await Directory.systemTemp.createTemp('recom-update-');
    // Копіюємо архів локально — щоб не залежати від синхронізації Диска під час розпакування.
    final zip = await u.file.copy(p.join(tmp.path, u.name));
    final script = File(p.join(tmp.path, 'update.ps1'));
    const ps = r'''
param([string]$Zip, [string]$Dest, [string]$Exe, [int]$AppPid)
$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $AppPid -Timeout 30 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 500
$ok = $false
for ($i = 0; $i -lt 10 -and -not $ok; $i++) {
  try { Expand-Archive -LiteralPath $Zip -DestinationPath $Dest -Force; $ok = $true }
  catch { Start-Sleep -Seconds 1 }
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
