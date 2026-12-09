import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db.dart';
import '../models.dart';
import 'calendar.dart';
import 'confirm.dart';
import 'settings.dart';
import 'format.dart';
import 'postpone.dart';
import 'project_page.dart';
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
  int _tab = 0; // 0 — «Усі задачі», 1 — «Календар»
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
    if (await showTaskDialog(context, store, t, isNew: true)) {
      _quick.clear();
      final saved = store.taskById(t.id);
      if (saved != null && saved.isProject && mounted) {
        await ProjectPage.open(context, store, saved.id);
      }
    }
  }

  Widget _tabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget tab(int i, String label, IconData icon) {
      final on = _tab == i;
      return InkWell(
        onTap: () => setState(() => _tab = i),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: on ? scheme.primary : Colors.transparent, width: 3)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: on ? scheme.primary : scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(label,
                style: TextStyle(
                    fontSize: 15,
                    color: on ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
          ]),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
      child: Row(children: [
        tab(0, 'Усі задачі', Icons.list_alt),
        tab(1, 'Календар', Icons.calendar_month),
      ]),
    );
  }

  /// Нова справа з календаря: на день (без часу) або на конкретну годину.
  Future<void> _createAt(DateTime day, {int? hour}) async {
    final t = store.newTask(spaceId: _space ?? 'personal');
    t.due = hour == null ? day : DateTime(day.year, day.month, day.day, hour);
    t.allDay = hour == null;
    await showTaskDialog(context, store, t, isNew: true);
  }

  /// Відкрити запис: завдання і підзадачі — сторінкою завдання, решту — діалогом.
  void _open(Task t) {
    if (t.isProject) {
      ProjectPage.open(context, store, t.id);
    } else if (t.isSubtask) {
      ProjectPage.open(context, store, t.parentId!, focus: t.id);
    } else {
      showTaskDialog(context, store, t);
    }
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
                          context: context, builder: (_) => SettingsDialog(store: store)),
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
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _tabs(context),
                Expanded(
                  child: _tab == 0
                      ? _buildList(context)
                      : CalendarView(
                          store: store,
                          spaceId: _space,
                          onOpen: _open,
                          onCreate: _createAt,
                        ),
                ),
              ]),
            ),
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
            !t.isProject &&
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
    final inSpace = store.tasks.where((t) => _space == null || t.spaceId == _space).toList();
    // у загальному списку: справи, події та підзадачі з датою; завдання — окремою групою
    final visible = inSpace.where((t) => !t.isProject && (!t.isSubtask || t.due != null)).toList();
    // завдання — від найновішого до найстарішого за датою (початок, інакше кінець, інакше створення)
    DateTime projDate(Task t) => t.start ?? t.due ?? t.createdAt;
    final projects = inSpace.where((t) => t.isProject && !t.done).toList()
      ..sort((a, b) {
        final c = projDate(b).compareTo(projDate(a));
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      });
    final open = visible.where((t) => !t.done).toList()
      ..sort((a, b) {
        if (a.due == null && b.due == null) {
          final p = b.priority.index - a.priority.index;
          return p != 0 ? p : a.createdAt.compareTo(b.createdAt);
        }
        if (a.due == null) return 1;
        if (b.due == null) return -1;
        final c = a.due!.compareTo(b.due!);
        if (c != 0) return c;
        // у межах дня задачі «на день» — після задач з часом; далі — важливіші вище
        final d = (a.allDay ? 1 : 0) - (b.allDay ? 1 : 0);
        return d != 0 ? d : b.priority.index - a.priority.index;
      });
    bool overdue(Task t) =>
        !t.isEvent &&
        t.due != null &&
        (t.allDay ? t.due!.isBefore(today) : t.due!.isBefore(now));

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
    final done = [...visible, ...inSpace.where((t) => t.isProject)].where((t) => t.done).toList()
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
            if (projects.isNotEmpty) ...[
              _header(context, 'Завдання', projects.length),
              for (final p in projects) _projectTile(context, p),
            ],
            for (final g in groups.entries)
              if (g.value.isNotEmpty) ...[
                _header(context, g.key, g.value.length,
                    color: g.key == 'Прострочені' ? Colors.red.shade700 : null),
                for (final t in g.value) _tile(context, t, overdue: overdue(t)),
              ],
            if (groups.values.every((l) => l.isEmpty) && projects.isEmpty)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: Text('Задач немає 🎉')),
              ),
            if (done.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                icon: Icon(_showDone ? Icons.expand_less : Icons.expand_more),
                label: Text('Виконані та минулі (${done.length})'),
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
    final pColor = Color(priorityColors[t.priority]!);
    if (t.isEvent) {
      sub.add(Text('Подія', style: TextStyle(color: Colors.blue.shade800, fontWeight: FontWeight.w600)));
    } else if (!t.done) {
      sub.add(Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: pColor.withAlpha(40),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(priorityLabels[t.priority]!,
            style: TextStyle(color: pColor, fontWeight: FontWeight.w600)),
      ));
    }
    if (t.due != null) {
      sub.add(Text(formatDue(t.due!, t.allDay),
          style: TextStyle(color: overdue ? Colors.red.shade700 : null)));
    }
    final now = DateTime.now();
    if (t.snoozeUntil != null && t.snoozeUntil!.isAfter(now) && !t.done) {
      sub.add(Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.snooze, size: 16),
        const SizedBox(width: 2),
        Text('до ${formatTime(t.snoozeUntil!)}'),
      ]));
    }
    final nextFire = t.nextFire(now);
    if (nextFire != null && t.stages.isNotEmpty) {
      sub.add(Tooltip(
        message: 'Наступне нагадування: ${formatDue(nextFire, false)}',
        child: const Icon(Icons.notifications_none, size: 16),
      ));
    }
    final prog = store.progressOf(t);
    if (prog.itemTotal > 0) {
      sub.add(Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.checklist, size: 16),
        const SizedBox(width: 2),
        Text('${prog.itemDone}/${prog.itemTotal}'),
      ]));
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

    final dark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: overdue
          ? (dark ? const Color(0xFF4A1F1F) : const Color(0xFFFFE3E3))
          : t.isEvent && !t.done
              ? (dark ? const Color(0xFF1E2A44) : const Color(0xFFE8F0FE))
              : Theme.of(context).colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: overdue ? BorderSide(color: Colors.red.shade300) : BorderSide.none,
      ),
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
              left: BorderSide(
                  color: t.done ? Colors.transparent : (t.isEvent ? Colors.blue.shade600 : pColor),
                  width: 5)),
        ),
        child: ListTile(
        leading: t.isEvent
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(t.allDay ? Icons.event : Icons.schedule,
                    color: t.done ? Colors.grey : Colors.blue.shade700),
              )
            : Checkbox(
          value: t.done,
          shape: const CircleBorder(),
          onChanged: (v) async {
            if (v == true) {
              if (!await confirmComplete(context, t, openItems: store.itemsOf(t.id).where((i) => !i.done).length)) return;
              final next = await store.complete(t);
              if (next != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Виконано. Наступного разу: ${formatDue(next, t.allDay)}')));
              }
            } else {
              if (!await confirmReopen(context, t)) return;
              await store.reopen(t);
            }
          },
        ),
        title: _titleWithParent(t, Text(
          t.title,
          style: t.done
              ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
              : null,
        )),
        subtitle: sub.isEmpty
            ? null
            : DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.bodySmall,
                child: Row(children: [
                  for (final w in sub) ...[w, const SizedBox(width: 12)],
                ]),
              ),
        onTap: () => _open(t),
        trailing: t.done ? null : _postponeMenu(context, t),
        ),
      ),
    );
  }

  /// Для підзадачі — назва завдання над заголовком.
  Widget _titleWithParent(Task t, Widget title) {
    final parent = store.parentOf(t);
    if (parent == null) return title;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${parent.title}  ›',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)),
      title,
    ]);
  }

  /// Картка завдання: період, важливість, прогрес.
  Widget _projectTile(BuildContext context, Task p) {
    final now = DateTime.now();
    final prog = store.progressOf(p);
    final pColor = Color(priorityColors[p.priority]!);
    final overdue = p.isOverdue(now);
    final space = store.spaceById(p.spaceId);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final counts = [
      if (prog.subTotal > 0) 'підзадачі ${prog.subDone}/${prog.subTotal}',
      if (prog.itemTotal > 0) 'пункти ${prog.itemDone}/${prog.itemTotal}',
    ].join(' · ');
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(vertical: 3),
      color: overdue
          ? (dark ? const Color(0xFF4A1F1F) : const Color(0xFFFFE3E3))
          : Theme.of(context).colorScheme.surfaceContainerLow,
      child: InkWell(
        onTap: () => _open(p),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: pColor, width: 5))),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            const Icon(Icons.folder_special_outlined),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.bodySmall,
                  child: Wrap(spacing: 12, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: pColor.withAlpha(40), borderRadius: BorderRadius.circular(4)),
                      child: Text(priorityLabels[p.priority]!,
                          style: TextStyle(color: pColor, fontWeight: FontWeight.w600)),
                    ),
                    Text(formatPeriod(p.start, p.due),
                        style: TextStyle(color: overdue ? Colors.red.shade700 : null)),
                    if (_space == null && space != null)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.circle, size: 9, color: Color(space.color)),
                        const SizedBox(width: 4),
                        Text(space.name),
                      ]),
                    if (counts.isNotEmpty) Text(counts),
                  ]),
                ),
                if (!prog.isEmpty) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: prog.ratio, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                ],
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }

  Widget _postponeMenu(BuildContext context, Task t) {
    final opts = <String, Future<void> Function()>{
      for (final o in rescheduleOptions(context, store, t)) o.label: o.run!,
      'Прибрати дату': () async {
        t.due = null;
        t.allDay = false;
        t.repeat = Repeat.none;
        t.recomputeReminder();
        await store.save(t);
      },
    };
    final options = opts;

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
          if (await confirmDelete(context, t, store.itemsOf(t.id).length)) await store.delete(t);
          return;
        }
        await options[k]!();
      },
    );
  }
}
