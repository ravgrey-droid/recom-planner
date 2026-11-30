import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:launch_at_startup/launch_at_startup.dart';

import '../db.dart';
import '../models.dart';
import 'confirm.dart';
import 'format.dart';
import 'task_dialog.dart';

class HomePage extends StatefulWidget {
  final Store store;
  final ValueNotifier<String?> openTask; // id задачі, яку треба відкрити (з тосту/трею)
  final ValueNotifier<int> quickAdd; // сигнал «швидко додати» з трею
  const HomePage({super.key, required this.store, required this.openTask, required this.quickAdd});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Store get store => widget.store;
  String? _space; // null — усі простори
  bool _showDone = false;
  final _quick = TextEditingController();
  final _quickFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.openTask.addListener(_onOpenTask);
    widget.quickAdd.addListener(_onQuickAdd);
  }

  @override
  void dispose() {
    widget.openTask.removeListener(_onOpenTask);
    widget.quickAdd.removeListener(_onQuickAdd);
    _quick.dispose();
    _quickFocus.dispose();
    super.dispose();
  }

  void _onOpenTask() {
    final id = widget.openTask.value;
    widget.openTask.value = null;
    if (id == null || id.isEmpty) return;
    final t = store.taskById(id);
    if (t != null) showTaskDialog(context, store, t);
  }

  void _onQuickAdd() => _quickFocus.requestFocus();

  Future<void> _addQuick() async {
    final text = _quick.text.trim();
    if (text.isEmpty) return;
    final t = store.newTask(spaceId: _space ?? 'personal', title: text);
    _quick.clear();
    await store.save(t);
    _quickFocus.requestFocus();
  }

  Future<void> _addFull() async {
    final t = store.newTask(spaceId: _space ?? 'personal', title: _quick.text.trim());
    t.due = dayOf(DateTime.now());
    t.allDay = true;
    if (await showTaskDialog(context, store, t, isNew: true)) _quick.clear();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final spaces = store.spaces;
        final selIndex = _space == null ? 0 : spaces.indexWhere((s) => s.id == _space) + 1;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyN, control: true): _addFull,
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): _onQuickAdd,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
          body: Row(children: [
            NavigationRail(
              selectedIndex: selIndex < 0 ? 0 : selIndex,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (i) =>
                  setState(() => _space = i == 0 ? null : spaces[i - 1].id),
              leading: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: FloatingActionButton(
                  tooltip: 'Нова задача (Ctrl+N)',
                  onPressed: _addFull,
                  child: const Icon(Icons.add),
                ),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: IconButton(
                      tooltip: 'Налаштування',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => showDialog(
                          context: context, builder: (_) => _SettingsDialog(store: store)),
                    ),
                  ),
                ),
              ),
              destinations: [
                NavigationRailDestination(
                  icon: Badge(
                    isLabelVisible: _count(null) > 0,
                    label: Text('${_count(null)}'),
                    child: const Icon(Icons.inbox_outlined),
                  ),
                  label: const Text('Усі'),
                ),
                for (final s in spaces)
                  NavigationRailDestination(
                    icon: Badge(
                      isLabelVisible: _count(s.id) > 0,
                      label: Text('${_count(s.id)}'),
                      child: Icon(Icons.folder_outlined, color: Color(s.color)),
                    ),
                    label: SizedBox(
                      width: 80,
                      child: Text(s.name, textAlign: TextAlign.center, maxLines: 2),
                    ),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: _buildList(context)),
          ]),
            ),
          ),
        );
      },
    );
  }

  /// Кількість відкритих задач на сьогодні + прострочених.
  int _count(String? spaceId) {
    final end = dayOf(DateTime.now()).add(const Duration(days: 1));
    return store.tasks
        .where((t) =>
            !t.done &&
            (spaceId == null || t.spaceId == spaceId) &&
            t.due != null &&
            t.due!.isBefore(end))
        .length;
  }

  Widget _buildList(BuildContext context) {
    final now = DateTime.now();
    final today = dayOf(now);
    final tomorrow = today.add(const Duration(days: 1));
    final after = today.add(const Duration(days: 2));
    final visible = store.tasks.where((t) => _space == null || t.spaceId == _space).toList();
    final open = visible.where((t) => !t.done).toList()
      ..sort((a, b) {
        if (a.due == null && b.due == null) return a.createdAt.compareTo(b.createdAt);
        if (a.due == null) return 1;
        if (b.due == null) return -1;
        final c = a.due!.compareTo(b.due!);
        if (c != 0) return c;
        // у межах дня задачі «на день» — після задач з часом
        return (a.allDay ? 1 : 0) - (b.allDay ? 1 : 0);
      });
    bool overdue(Task t) =>
        t.due != null && (t.allDay ? t.due!.isBefore(today) : t.due!.isBefore(now));

    final groups = <String, List<Task>>{
      'Прострочені': open.where(overdue).toList(),
      'Сьогодні': open
          .where((t) => !overdue(t) && t.due != null && t.due!.isBefore(tomorrow))
          .toList(),
      'Завтра': open
          .where((t) => t.due != null && !t.due!.isBefore(tomorrow) && t.due!.isBefore(after))
          .toList(),
      'Пізніше': open.where((t) => t.due != null && !t.due!.isBefore(after)).toList(),
      'Без дати': open.where((t) => t.due == null).toList(),
    };
    final done = visible.where((t) => t.done).toList()
      ..sort((a, b) => (b.doneAt ?? b.updatedAt).compareTo(a.doneAt ?? a.updatedAt));

    final title = _space == null ? 'Усі задачі' : store.spaceById(_space!)?.name ?? '';
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        child: Row(children: [
          Text(title, style: Theme.of(context).textTheme.headlineSmall),
          const Spacer(),
          Text(formatDue(now, true), style: Theme.of(context).textTheme.titleSmall),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        child: TextField(
          controller: _quick,
          focusNode: _quickFocus,
          decoration: InputDecoration(
            hintText: 'Додати задачу і натиснути Enter…',
            prefixIcon: const Icon(Icons.add_task),
            suffixIcon: IconButton(
              tooltip: 'Детальніше (дата, нагадування)',
              icon: const Icon(Icons.tune),
              onPressed: _addFull,
            ),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (_) => _addQuick(),
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            for (final g in groups.entries)
              if (g.value.isNotEmpty) ...[
                _header(context, g.key, g.value.length,
                    color: g.key == 'Прострочені' ? Colors.red.shade700 : null),
                for (final t in g.value) _tile(context, t, overdue: overdue(t)),
              ],
            if (groups.values.every((l) => l.isEmpty))
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: Text('Задач немає 🎉')),
              ),
            if (done.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                icon: Icon(_showDone ? Icons.expand_less : Icons.expand_more),
                label: Text('Виконані (${done.length})'),
                onPressed: () => setState(() => _showDone = !_showDone),
              ),
              if (_showDone) for (final t in done.take(50)) _tile(context, t),
            ],
          ],
        ),
      ),
    ]);
  }

  Widget _header(BuildContext context, String text, int n, {Color? color}) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
        child: Text('$text  $n',
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600)),
      );

  Widget _tile(BuildContext context, Task t, {bool overdue = false}) {
    final space = store.spaceById(t.spaceId);
    final sub = <Widget>[];
    if (t.due != null) {
      sub.add(Text(formatDue(t.due!, t.allDay),
          style: TextStyle(color: overdue ? Colors.red.shade700 : null)));
    }
    final nextFire = t.nextFire(DateTime.now());
    if (nextFire != null) {
      sub.add(Tooltip(
        message: 'Наступне нагадування: ${formatDue(nextFire, false)}',
        child: const Icon(Icons.notifications_none, size: 16),
      ));
    }
    if (t.repeat != Repeat.none) {
      sub.add(Tooltip(
        message: repeatLabels[t.repeat]!,
        child: const Icon(Icons.repeat, size: 16),
      ));
    }
    if (_space == null && space != null) {
      sub.add(Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 9, color: Color(space.color)),
        const SizedBox(width: 4),
        Text(space.name),
      ]));
    }
    if (t.note.isNotEmpty) {
      sub.add(Flexible(
        child: Text(t.note, maxLines: 1, overflow: TextOverflow.ellipsis),
      ));
    }

    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        leading: Checkbox(
          value: t.done,
          shape: const CircleBorder(),
          onChanged: (v) async {
            if (v == true) {
              if (!await confirmComplete(context, t)) return;
              final next = await store.complete(t);
              if (next != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Виконано. Наступного разу: ${formatDue(next, t.allDay)}')));
              }
            } else {
              await store.reopen(t);
            }
          },
        ),
        title: Text(
          t.title,
          style: t.done
              ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
              : null,
        ),
        subtitle: sub.isEmpty
            ? null
            : DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.bodySmall,
                child: Row(children: [
                  for (final w in sub) ...[w, const SizedBox(width: 12)],
                ]),
              ),
        onTap: () => showTaskDialog(context, store, t),
        trailing: t.done ? null : _postponeMenu(context, t),
      ),
    );
  }

  Widget _postponeMenu(BuildContext context, Task t) {
    final now = DateTime.now();
    final today = dayOf(now);
    DateTime at(DateTime day, int h, [int m = 0]) => DateTime(day.year, day.month, day.day, h, m);
    // Наступний понеділок
    final monday = today.add(Duration(days: (8 - today.weekday) % 7 == 0 ? 7 : (8 - today.weekday) % 7));
    final keepHour = t.due != null && !t.allDay ? t.due!.hour : 9;
    final keepMin = t.due != null && !t.allDay ? t.due!.minute : 0;

    final options = <String, Future<void> Function()>{
      '+1 година': () => store.reschedule(t, now.add(const Duration(hours: 1)), allDay: false),
      '+3 години': () => store.reschedule(t, now.add(const Duration(hours: 3)), allDay: false),
      'Сьогодні ввечері (19:00)': () => store.reschedule(t, at(today, 19), allDay: false),
      'Завтра': () => store.reschedule(
          t, t.allDay || t.due == null ? today.add(const Duration(days: 1)) : at(today.add(const Duration(days: 1)), keepHour, keepMin)),
      'Завтра о 9:00': () =>
          store.reschedule(t, at(today.add(const Duration(days: 1)), 9), allDay: false),
      'Наступного понеділка': () => store.reschedule(t, at(monday, keepHour, keepMin),
          allDay: t.allDay || t.due == null),
      'Вибрати дату…': () async {
        final d = await showDatePicker(
          context: context,
          initialDate: t.due ?? today,
          firstDate: DateTime(now.year - 1),
          lastDate: DateTime(now.year + 10),
        );
        if (d == null || !context.mounted) return;
        final tm = await showTimePicker(
          context: context,
          initialTime: TimeOfDay(hour: keepHour, minute: keepMin),
          helpText: 'Час (Скасувати — без часу)',
        );
        if (tm == null) {
          await store.reschedule(t, d, allDay: true);
        } else {
          await store.reschedule(t, at(d, tm.hour, tm.minute), allDay: false);
        }
      },
      'Прибрати дату': () async {
        t.due = null;
        t.allDay = false;
        t.repeat = Repeat.none;
        t.recomputeReminder();
        await store.save(t);
      },
    };

    return PopupMenuButton<String>(
      tooltip: 'Перенести / дії',
      icon: const Icon(Icons.more_time),
      itemBuilder: (_) => [
        for (final k in options.keys) PopupMenuItem(value: k, child: Text(k)),
        const PopupMenuDivider(),
        const PopupMenuItem(value: '__delete', child: Text('Видалити')),
      ],
      onSelected: (k) async {
        if (k == '__delete') {
          await store.delete(t);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Видалено: ${t.title}'),
              action: SnackBarAction(
                label: 'Повернути',
                onPressed: () {
                  t.deleted = false;
                  store.save(t);
                },
              ),
            ));
          }
          return;
        }
        await options[k]!();
      },
    );
  }
}

class _SettingsDialog extends StatefulWidget {
  final Store store;
  const _SettingsDialog({required this.store});

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  bool _autostart = false;
  final _folder = TextEditingController();
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await launchAtStartup.isEnabled();
    final f = await widget.store.getSetting('backup_folder') ?? '';
    if (!mounted) return;
    setState(() {
      _autostart = a;
      _folder.text = f;
    });
  }

  Future<void> _backupNow() async {
    final f = _folder.text.trim();
    if (f.isEmpty || !Directory(f).existsSync()) {
      setState(() => _status = 'Папку не знайдено');
      return;
    }
    await widget.store.setSetting('backup_folder', f);
    try {
      final path = await widget.store.backupTo(f);
      await widget.store
          .setSetting('backup_last', '${DateTime.now().millisecondsSinceEpoch}');
      setState(() => _status = 'Збережено: $path');
    } catch (e) {
      setState(() => _status = 'Помилка: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Налаштування'),
      content: SizedBox(
        width: 520,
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
            const Divider(),
            const Text('Резервні копії (раз на добу, зберігаються 14 останніх)'),
            const SizedBox(height: 8),
            TextField(
              controller: _folder,
              decoration: const InputDecoration(
                labelText: 'Папка, напр. G:\\Мій диск\\RECOM',
                helperText: 'Папка Google Диска для комп\'ютера — копії підуть у хмару',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => widget.store.setSetting('backup_folder', v.trim()),
            ),
            const SizedBox(height: 8),
            Row(children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.backup_outlined),
                label: const Text('Зробити копію зараз'),
                onPressed: _backupNow,
              ),
            ]),
            if (_status.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(_status)),
            const Divider(),
            SelectableText('База: ${widget.store.dbPath}',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрити')),
      ],
    );
  }
}
