import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Налаштування цього комп'ютера (не в базі, бо тут же лежить шлях до бази).
/// Файл: %APPDATA%\ua.recom\recom_planner\config.json
class Config {
  late String _file;
  late String defaultDbPath;
  Map<String, dynamic> _data = {};

  Future<void> load() async {
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    _file = p.join(dir.path, 'config.json');
    defaultDbPath = p.join(dir.path, 'planner.db');
    try {
      final f = File(_file);
      if (f.existsSync()) _data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      _data = {};
    }
  }

  Future<void> save() async {
    await File(_file).writeAsString(const JsonEncoder.withIndent('  ').convert(_data));
  }

  String get configPath => _file;

  String get dbPath => (_data['db_path'] as String?)?.trim().isNotEmpty == true
      ? _data['db_path'] as String
      : defaultDbPath;
  set dbPath(String v) => _data['db_path'] = v;

  String get updateFolder => (_data['update_folder'] as String?) ?? '';
  set updateFolder(String v) => _data['update_folder'] = v;

  int get updateIntervalSec => ((_data['update_interval_sec'] as num?) ?? 10).toInt().clamp(5, 86400);
  set updateIntervalSec(int v) => _data['update_interval_sec'] = v;

  int get overdueRepeatMin => ((_data['overdue_repeat_min'] as num?) ?? 5).toInt().clamp(1, 1440);
  set overdueRepeatMin(int v) => _data['overdue_repeat_min'] = v;

  /// Збірка, від якої користувач відмовився («Ні»).
  int get skippedBuild => ((_data['skipped_build'] as num?) ?? 0).toInt();
  set skippedBuild(int v) => _data['skipped_build'] = v;
}

final config = Config();
