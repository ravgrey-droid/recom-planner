import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:launch_at_startup/launch_at_startup.dart';

import '../build_info.dart';
import '../config.dart';
import '../db.dart';
import '../log.dart';
import '../models.dart';
import '../updater.dart';
import 'changelog_dialog.dart';

/// Налаштування у стилі «групи ліворуч — параметри праворуч».
class SettingsDialog extends StatefulWidget {
  final Store store;
  const SettingsDialog({super.key, required this.store});

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _Group {
  final String title;
  final IconData icon;
  const _Group(this.title, this.icon);
}

const _groups = [
  _Group('Загальні', Icons.tune),
  _Group('Нагадування', Icons.notifications_none),
  _Group('Резервні копії', Icons.backup_outlined),
  _Group('База задач', Icons.storage_outlined),
  _Group('Оновлення', Icons.system_update_alt),
  _Group('Діагностика', Icons.bug_report_outlined),
  _Group('Про програму', Icons.info_outline),
];

class _SettingsDialogState extends State<SettingsDialog> {
  Store get store => widget.store;
  int _group = 0;

  bool _autostart = false;
  String _backupFolder = '';
  DateTime? _lastBackup;
  final _db = TextEditingController(text: config.dbPath);
  final _updInterval = TextEditingController(text: '${config.updateIntervalSec}');
  final _overdue = TextEditingController(text: '${config.overdueRepeatMin}');
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _db.dispose();
    _updInterval.dispose();
    _overdue.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final a = await launchAtStartup.isEnabled();
    final f = await store.getSetting('backup_folder') ?? '';
    final l = await store.lastBackup();
    if (!mounted) return;
    setState(() {
      _autostart = a;
      _backupFolder = f;
      _lastBackup = l;
    });
  }

  void _say(String s) => setState(() => _status = s);

  Future<String?> _pickFolder(String current) => getDirectoryPath(
        initialDirectory: current.isNotEmpty && Directory(current).existsSync() ? current : null,
        confirmButtonText: 'Вибрати',
      );

  Future<void> _saveConfig() => config.save();

  // ---------- дії ----------

  Future<void> _chooseBackupFolder() async {
    final f = await _pickFolder(_backupFolder);
    if (f == null) return;
    await store.setSetting('backup_folder', f);
    setState(() => _backupFolder = f);
  }

  Future<void> _backupNow() async {
    if (_backupFolder.isEmpty || !Directory(_backupFolder).existsSync()) {
      await _chooseBackupFolder();
      if (_backupFolder.isEmpty) return;
    }
    try {
      final path = await store.backupToFolder(_backupFolder);
      final l = await store.lastBackup();
      setState(() {
        _lastBackup = l;
        _status = 'Копію збережено: $path';
      });
    } catch (e) {
      _say('Не вдалося: $e');
    }
  }

  Future<void> _pickPromptTime() async {
    final parts = config.backupPromptTime.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
    );
    if (t == null) return;
    config.backupPromptTime =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    config.backupPromptDone = '';
    await _saveConfig();
    setState(() {});
  }

  Future<void> _applyDb([String? picked]) async {
    var path = (picked ?? _db.text).trim();
    if (path.isEmpty) path = config.defaultDbPath;
    if (Directory(path).existsSync()) path = '$path${Platform.pathSeparator}planner.db';
    if (path == store.dbPath) {
      _say('Ця база вже відкрита');
      return;
    }
    try {
      final existed = await store.switchTo(path);
      config.dbPath = path;
      await _saveConfig();
      setState(() {
        _db.text = path;
        _status = existed
            ? 'Відкрито існуючу базу: $path'
            : 'Поточні задачі скопійовано в нову базу: $path';
      });
      await _load();
    } catch (e) {
      _say('Не вдалося: $e');
    }
  }

  Future<void> _chooseUpdateFolder() async {
    final f = await _pickFolder(config.updateFolder);
    if (f == null) return;
    config.updateFolder = f;
    await _saveConfig();
    updater.restart();
    setState(() {});
    _checkUpdates();
  }

  void _checkUpdates() {
    final u = updater.scan();
    _say(config.updateFolder.isEmpty
        ? 'Теку оновлень не вибрано'
        : !Directory(config.updateFolder).existsSync()
            ? 'Теку не знайдено'
            : u == null
                ? 'Нових збірок немає (встановлено збірку $appBuild)'
                : 'Знайдено ${u.name} — запит на оновлення з\'явиться за кілька секунд');
  }

  // ---------- розмітка ----------

  /// Рядок параметра: назва й опис ліворуч, елемент керування праворуч.
  Widget _row(String title, String? subtitle, Widget control) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.bodyLarge),
              if (subtitle != null && subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(subtitle,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ),
            ]),
          ),
          const SizedBox(width: 24),
          control,
        ]),
      );

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
      );

  Widget _numberField(TextEditingController c, String suffix, ValueChanged<String> onChanged) =>
      SizedBox(
        width: 110,
        child: TextField(
          controller: c,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
              isDense: true, suffixText: suffix, border: const OutlineInputBorder()),
          onChanged: onChanged,
        ),
      );

  Widget _pathBox(String path, {String empty = 'Не вибрано'}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: SelectableText(path.isEmpty ? empty : path,
            style: Theme.of(context).textTheme.bodySmall),
      );

  List<Widget> _withDividers(List<Widget> items) => [
        for (var i = 0; i < items.length; i++) ...[
          items[i],
          if (i < items.length - 1) const Divider(height: 1),
        ],
      ];

  List<Widget> _page() {
    switch (_group) {
      case 0:
        return [
          _header('Загальні'),
          ..._withDividers([
            _row('Запускати разом з Windows', 'Щоб нагадування приходили без ручного запуску',
                Switch(
                  value: _autostart,
                  onChanged: (v) async {
                    v ? await launchAtStartup.enable() : await launchAtStartup.disable();
                    setState(() => _autostart = v);
                  },
                )),
            _row('Згортати в трей', 'Кнопка «Згорнути» ховає вікно в трей, без кнопки на панелі завдань',
                Switch(
                  value: config.minimizeToTray,
                  onChanged: (v) async {
                    config.minimizeToTray = v;
                    await _saveConfig();
                    setState(() {});
                  },
                )),
            _row('Закривати в трей',
                'Хрестик ховає вікно в трей, нагадування працюють далі. Вимкнено — хрестик закриває програму',
                Switch(
                  value: config.closeToTray,
                  onChanged: (v) async {
                    config.closeToTray = v;
                    await _saveConfig();
                    setState(() {});
                  },
                )),
          ]),
        ];
      case 1:
        return [
          _header('Нагадування'),
          ..._withDividers([
            _row('Повтор для прострочених задач',
                'Як часто знову показувати нагадування, поки задачу не виконано чи не відкладено',
                _numberField(_overdue, 'хв', (v) async {
                  final n = int.tryParse(v.trim());
                  if (n == null || n < 1) return;
                  config.overdueRepeatMin = n;
                  overdueRepeat = Duration(minutes: config.overdueRepeatMin);
                  await _saveConfig();
                })),
          ]),
        ];
      case 2:
        final last = _lastBackup == null
            ? 'ще не було'
            : _lastBackup.toString().substring(0, 16);
        return [
          _header('Резервні копії'),
          ..._withDividers([
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _row('Тека для копій',
                    'Копії за 14 днів — окремими файлами. Коли копій більше 12, старші за 14 днів '
                        'переносяться в тижневі архіви (.zip); архіви зберігаються 3 місяці',
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Вибрати…'),
                      onPressed: _chooseBackupFolder,
                    )),
                _pathBox(_backupFolder),
              ]),
            ),
            _row('Пропонувати копію щодня', 'Вікно «Зробити резервну копію?» з кнопками ОК / Через 30 хв / Ні',
                Switch(
                  value: config.backupPrompt,
                  onChanged: (v) async {
                    config.backupPrompt = v;
                    await _saveConfig();
                    setState(() {});
                  },
                )),
            _row('Час пропозиції', 'Якщо комп\'ютер був вимкнений — запитає після запуску',
                OutlinedButton.icon(
                  icon: const Icon(Icons.schedule),
                  label: Text(config.backupPromptTime),
                  onPressed: config.backupPrompt ? _pickPromptTime : null,
                )),
            _row('Зробити копію зараз', 'Остання копія: $last',
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.backup_outlined),
                  label: const Text('Зробити'),
                  onPressed: _backupNow,
                )),
          ]),
        ];
      case 3:
        return [
          _header('База задач'),
          ..._withDividers([
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _row('Зараз відкрито', null,
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Вибрати теку…'),
                      onPressed: () async {
                        final f = await _pickFolder(File(store.dbPath).parent.path);
                        if (f != null) await _applyDb(f);
                      },
                    )),
                _pathBox(store.dbPath),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Або вкажіть шлях до файлу вручну', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _db,
                      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(onPressed: () => _applyDb(), child: const Text('Застосувати')),
                ]),
                const SizedBox(height: 8),
                Text(
                  'Якщо файлу ще немає — поточні задачі скопіюються туди. Якщо є — відкриється він.\n'
                  'Не відкривайте одну базу з двох комп\'ютерів одночасно.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ]),
            ),
            _row('Стандартне розташування', config.defaultDbPath,
                TextButton(onPressed: () => _applyDb(config.defaultDbPath), child: const Text('Повернути'))),
          ]),
        ];
      case 4:
        return [
          _header('Оновлення'),
          ..._withDividers([
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _row('Тека з оновленнями',
                    'Покладіть туди архів recom-planner-windows-vX.Y.Z-buildN.zip — програма запропонує оновитися',
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Вибрати…'),
                      onPressed: _chooseUpdateFolder,
                    )),
                _pathBox(config.updateFolder, empty: 'Не вибрано — перевірка вимкнена'),
              ]),
            ),
            _row('Перевіряти кожні', 'Секунд між перевірками теки',
                _numberField(_updInterval, 'с', (v) async {
                  final n = int.tryParse(v.trim());
                  if (n == null || n < 5) return;
                  config.updateIntervalSec = n;
                  await _saveConfig();
                  updater.restart();
                })),
            _row('Перевірити зараз', 'Встановлено: версія $appVersion, збірка $appBuild',
                FilledButton.tonal(onPressed: _checkUpdates, child: const Text('Перевірити'))),
          ]),
        ];
      case 5:
        return [
          _header('Діагностика'),
          ..._withDividers([
            _row('Режим налагодження',
                'Детальні логи: нагадування, трей, вікна, збереження задач, пульс щохвилини. '
                    'Помилки і збої пишуться завжди',
                Switch(
                  value: config.debug,
                  onChanged: (v) async {
                    config.debug = v;
                    Log.debugOn = v;
                    await _saveConfig();
                    Log.i('Режим налагодження: $v');
                    setState(() {});
                  },
                )),
            _row('Журнали', 'Зберігаються ${Log.keepDays} днів. Сьогоднішній: ${Log.todayFile}',
                OutlinedButton.icon(
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Відкрити теку'),
                  onPressed: () => Process.start('explorer.exe', [Log.dir]),
                )),
            _row('Перевірити журнал', 'Записати тестове повідомлення і відкрити сьогоднішній журнал',
                FilledButton.tonal(
                  onPressed: () {
                    Log.i('Тест журналу з налаштувань');
                    Process.start('notepad.exe', [Log.todayFile]);
                  },
                  child: const Text('Відкрити журнал'),
                )),
          ]),
        ];
      default:
        return [
          _header('Про програму'),
          ..._withDividers([
            _row('RECOM Планувальник', 'Версія $appVersion, збірка $appBuild',
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.history),
                  label: const Text('Що нового'),
                  onPressed: () => showChangelog(context),
                )),
            _row('Файл налаштувань', config.configPath, const SizedBox()),
            _row('База задач', store.dbPath, const SizedBox()),
          ]),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.of(context).size;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: size.width.clamp(600, 960).toDouble(),
        height: size.height.clamp(400, 680).toDouble(),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
            child: Row(children: [
              Text('Налаштування', style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              IconButton(
                tooltip: 'Закрити',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 220,
                child: ListView(padding: const EdgeInsets.all(8), children: [
                  for (var i = 0; i < _groups.length; i++) ...[
                    if (i == 4 || i == 6) const Divider(height: 16),
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      selected: _group == i,
                      selectedTileColor: scheme.secondaryContainer,
                      selectedColor: scheme.onSecondaryContainer,
                      leading: Icon(_groups[i].icon, size: 20),
                      title: Text(_groups[i].title),
                      onTap: () => setState(() {
                        _group = i;
                        _status = '';
                      }),
                    ),
                  ],
                ]),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                      children: _page(),
                    ),
                  ),
                  if (_status.isNotEmpty)
                    Container(
                      width: double.infinity,
                      color: scheme.secondaryContainer,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                      child: SelectableText(_status),
                    ),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
