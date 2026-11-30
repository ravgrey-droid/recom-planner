import 'dart:io';

import 'package:flutter/material.dart';
import 'package:launch_at_startup/launch_at_startup.dart';

import '../build_info.dart';
import '../config.dart';
import '../db.dart';
import '../models.dart';
import '../updater.dart';

class SettingsDialog extends StatefulWidget {
  final Store store;
  const SettingsDialog({super.key, required this.store});

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  Store get store => widget.store;
  bool _autostart = false;
  final _backup = TextEditingController();
  final _db = TextEditingController(text: config.dbPath);
  final _updFolder = TextEditingController(text: config.updateFolder);
  final _updInterval = TextEditingController(text: '${config.updateIntervalSec}');
  final _overdue = TextEditingController(text: '${config.overdueRepeatMin}');
  String _backupStatus = '';
  String _dbStatus = '';
  String _updStatus = '';
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final c in [_backup, _db, _updFolder, _updInterval, _overdue]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final a = await launchAtStartup.isEnabled();
    final f = await store.getSetting('backup_folder') ?? '';
    if (!mounted) return;
    setState(() {
      _autostart = a;
      _backup.text = f;
    });
  }

  Future<void> _backupNow() async {
    final f = _backup.text.trim();
    if (f.isEmpty || !Directory(f).existsSync()) {
      setState(() => _backupStatus = 'Теку не знайдено');
      return;
    }
    await store.setSetting('backup_folder', f);
    try {
      final path = await store.backupTo(f);
      await store.setSetting('backup_last', '${DateTime.now().millisecondsSinceEpoch}');
      setState(() => _backupStatus = 'Збережено: $path');
    } catch (e) {
      setState(() => _backupStatus = 'Помилка: $e');
    }
  }

  Future<void> _applyDb() async {
    var path = _db.text.trim();
    if (path.isEmpty) path = config.defaultDbPath;
    // якщо вказали теку — кладемо в неї planner.db
    if (Directory(path).existsSync()) path = '$path${Platform.pathSeparator}planner.db';
    if (path == store.dbPath) {
      setState(() => _dbStatus = 'Ця база вже відкрита');
      return;
    }
    try {
      final existed = await store.switchTo(path);
      config.dbPath = path;
      await config.save();
      setState(() {
        _db.text = path;
        _dbStatus = existed
            ? 'Відкрито існуючу базу'
            : 'Поточні задачі скопійовано в нову базу і відкрито її';
      });
    } catch (e) {
      setState(() => _dbStatus = 'Не вдалося: $e');
    }
  }

  Future<void> _saveUpdates() async {
    config.updateFolder = _updFolder.text.trim();
    config.updateIntervalSec = int.tryParse(_updInterval.text.trim()) ?? 10;
    await config.save();
    updater.restart();
    final u = updater.scan();
    setState(() {
      _updInterval.text = '${config.updateIntervalSec}';
      _updStatus = config.updateFolder.isEmpty
          ? 'Перевірку вимкнено'
          : !Directory(config.updateFolder).existsSync()
              ? 'Теку не знайдено'
              : u == null
                  ? 'Нових збірок немає'
                  : 'Знайдено: ${u.name} — запит з\'явиться за кілька секунд';
    });
  }

  Future<void> _saveOverdue(String v) async {
    final n = int.tryParse(v.trim());
    if (n == null || n < 1) return;
    config.overdueRepeatMin = n;
    overdueRepeat = Duration(minutes: config.overdueRepeatMin);
    await config.save();
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: const Text('Налаштування'),
      content: SizedBox(
        width: 600,
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.only(right: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Запускати разом з Windows'),
                subtitle: const Text('Щоб нагадування приходили без ручного запуску'),
                value: _autostart,
                onChanged: (v) async {
                  v ? await launchAtStartup.enable() : await launchAtStartup.disable();
                  setState(() => _autostart = v);
                },
              ),

              _section('Оновлення'),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _updFolder,
                    decoration: const InputDecoration(
                      labelText: 'Тека з оновленнями, напр. G:\\Мій диск\\RECOM\\updates',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _updInterval,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'кожні, с', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Text('Покладіть у теку архів recom-planner-windows-vX.Y.Z-buildN.zip з релізу — '
                  'програма запропонує оновитися.', style: small),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.save_outlined),
                label: const Text('Зберегти і перевірити'),
                onPressed: _saveUpdates,
              ),
              if (_updStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_updStatus)),

              _section('Нагадування'),
              Row(children: [
                const Expanded(child: Text('Повторювати нагадування про прострочені задачі кожні')),
                SizedBox(
                  width: 70,
                  child: TextField(
                    controller: _overdue,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                    onChanged: _saveOverdue,
                  ),
                ),
                const SizedBox(width: 8),
                const Text('хв'),
              ]),

              _section('База задач'),
              TextField(
                controller: _db,
                decoration: const InputDecoration(
                  labelText: 'Шлях до файлу бази (.db) або теки',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Якщо файлу ще немає — поточні задачі скопіюються туди. Якщо є — відкриється він.\n'
                'Не відкривайте одну базу з двох комп\'ютерів одночасно: для цього буде синхронізація.',
                style: small,
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.storage),
                  label: const Text('Застосувати'),
                  onPressed: _applyDb,
                ),
                TextButton(
                  onPressed: () => setState(() => _db.text = config.defaultDbPath),
                  child: const Text('Стандартний шлях'),
                ),
              ]),
              if (_dbStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_dbStatus)),
              const SizedBox(height: 4),
              SelectableText('Зараз відкрито: ${store.dbPath}', style: small),

              _section('Резервні копії (раз на добу, зберігаються 14 останніх)'),
              TextField(
                controller: _backup,
                decoration: const InputDecoration(
                  labelText: 'Тека, напр. G:\\Мій диск\\RECOM\\backup',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => store.setSetting('backup_folder', v.trim()),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.backup_outlined),
                label: const Text('Зробити копію зараз'),
                onPressed: _backupNow,
              ),
              if (_backupStatus.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText(_backupStatus)),

              const Divider(height: 32),
              SelectableText('Версія $appVersion, збірка $appBuild\nНалаштування: ${config.configPath}',
                  style: small),
            ],
          ),
        ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрити')),
      ],
    );
  }
}
