import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
import 'format.dart';
import 'memo_dialog.dart';
import 'menu_field.dart';

/// Діалог створення/редагування задачі. Повертає true, якщо збережено.
Future<bool> showTaskDialog(BuildContext context, Store store, Task task, {bool isNew = false}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (_) => _TaskDialog(store: store, task: task, isNew: isNew),
  );
  return res ?? false;
}

class _TaskDialog extends StatefulWidget {
  final Store store;
  final Task task;
  final bool isNew;
  const _TaskDialog({required this.store, required this.task, required this.isNew});

  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  late final TextEditingController _title = TextEditingController(text: widget.task.title);
  late final TextEditingController _note = TextEditingController(text: widget.task.note);
  late String _spaceId = widget.task.spaceId;
  late DateTime? _date = widget.task.due == null ? null : dayOf(widget.task.due!);
  late TimeOfDay? _time = widget.task.due == null || widget.task.allDay
      ? null
      : TimeOfDay.fromDateTime(widget.task.due!);
  late String _remind = widget.isNew || (widget.task.due == null && widget.task.stages.isEmpty)
      ? 'stages'
      : keyForStages(widget.task.stages);
  late Repeat _repeat = widget.task.repeat;
  late Priority _priority = widget.task.priority;
  late Kind _kind = widget.task.kind;
  late DateTime? _start = widget.task.start;
  bool get _isEvent => _kind == Kind.event;
  bool get _isProject => _kind == Kind.project;
  bool get _isSub => widget.task.parentId != null;

  /// Вид можна змінити лише для нової справи/події/завдання (не для підзадачі й не для наявного завдання).
  bool get _canChangeKind => !_isSub && (widget.isNew || !widget.task.isProject);

  /// Типове нагадування для виду і наявності часу.
  String _defaultRemind() => _isProject
      ? '0'
      : _isEvent ? (_time == null ? 'ev_day' : 'ev_time') : (_time == null ? '0' : 'stages');

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _time ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (t != null) {
      setState(() {
        final hadTime = _time != null;
        _time = t;
        if (!hadTime && _remind != 'none') _remind = _defaultRemind();
        _date ??= dayOf(DateTime.now());
      });
    }
  }

  /// Варіанти нагадувань залежно від виду і наявності часу.
  Map<String, String> _remindOptions() {
    if (_isProject) {
      return const {
        'none': 'Без нагадування',
        '0': 'У день кінця, о $allDayReminderHour:00',
        '1440': 'За день до кінця, о $allDayReminderHour:00',
      };
    }
    if (_isEvent) {
      return _time == null
          ? const {
              'none': 'Без нагадування',
              'ev_day': 'За день і в день, о $allDayReminderHour:00',
              '0': 'У день події, о $allDayReminderHour:00',
              '1440': 'За день, о $allDayReminderHour:00',
            }
          : const {
              'none': 'Без нагадування',
              'ev_time': 'За 1 год і за 15 хв',
              '0': 'У час події',
              '15': 'За 15 хв',
              '30': 'За 30 хв',
              '60': 'За 1 год',
              '180': 'За 3 год',
              '1440': 'За 1 день',
            };
    }
    return _time != null
        ? timedReminderOptions
        : const {
            'none': 'Без нагадування',
            '0': 'О $allDayReminderHour:00 цього дня',
            '1440': 'За день, о $allDayReminderHour:00',
          };
  }

  String _remindValue() {
    final o = _remindOptions();
    if (o.containsKey(_remind)) return _remind;
    return _defaultRemind();
  }

  void _setKind(Kind k) => setState(() {
        if (k == _kind) return;
        _kind = k;
        if (_remind != 'none') _remind = _defaultRemind();
        if (k == Kind.event) {
          _date ??= dayOf(DateTime.now());
        }
        if (k == Kind.project) {
          _time = null; // завдання — по днях, без часу
          _start ??= dayOf(DateTime.now());
          if (_date != null && _date == _start) _date = null;
        }
      });

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _start ?? _date ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
      helpText: 'Початок',
    );
    if (d != null) setState(() => _start = d);
  }

  Future<void> _save() async {
    _remind = _remindValue();
    final title = _title.text.trim();
    if (title.isEmpty) return;
    final t = widget.task;
    t.title = title;
    t.note = _note.text.trim();
    t.spaceId = _spaceId;
    t.kind = _kind;
    t.priority = _isEvent ? Priority.wish : _priority;
    if (_isEvent) _date ??= dayOf(DateTime.now()); // подія завжди має дату
    if (_isProject) {
      t.start = _start;
      t.due = _date;
      t.allDay = true;
      t.stages = t.due == null ? [] : stagesForKey(_remind);
      t.repeat = Repeat.none;
      t.recomputeReminder();
      await widget.store.save(t);
      if (mounted) Navigator.pop(context, true);
      return;
    }
    if (_date == null) {
      t.due = null;
      t.allDay = false;
    } else if (_time == null) {
      t.due = _date;
      t.allDay = true;
    } else {
      t.due = DateTime(_date!.year, _date!.month, _date!.day, _time!.hour, _time!.minute);
      t.allDay = false;
    }
    t.stages = t.due == null ? [] : stagesForKey(_remind);
    t.repeat = t.due == null ? Repeat.none : _repeat;
    t.recomputeReminder();
    await widget.store.save(t);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return AlertDialog(
      title: Text(_isSub
          ? (widget.isNew ? 'Нова підзадача' : 'Підзадача')
          : widget.isNew
              ? (_isEvent ? 'Нова подія' : _isProject ? 'Нове завдання' : 'Нова справа')
              : kindLabels[_kind]!),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isSub)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('Завдання: ${widget.store.parentOf(widget.task)?.title ?? ''}',
                      style: TextStyle(color: Theme.of(context).colorScheme.primary)),
                ),
              if (_canChangeKind) SegmentedButton<Kind>(
                segments: const [
                  ButtonSegment(
                      value: Kind.todo,
                      label: Text('Справа'),
                      icon: Icon(Icons.check_circle_outline),
                      tooltip: 'Одна дія з відміткою «виконано»'),
                  ButtonSegment(
                      value: Kind.event,
                      label: Text('Подія'),
                      icon: Icon(Icons.event),
                      tooltip: 'День народження, свято, зустріч — лише нагадує'),
                  ButtonSegment(
                      value: Kind.project,
                      label: Text('Завдання'),
                      icon: Icon(Icons.folder_special_outlined),
                      tooltip: 'Справа на кілька днів: пункти й підзадачі'),
                ],
                selected: {_kind},
                showSelectedIcon: false,
                onSelectionChanged: (v) => _setKind(v.first),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _title,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Що зробити'),
                onSubmitted: (_) => _save(),
                textInputAction: TextInputAction.done,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                minLines: 3,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  labelText: 'Нотатка',
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'Відкрити у великому вікні',
                    icon: const Icon(Icons.open_in_full),
                    onPressed: () async {
                      final r = await showMemoDialog(context, _title.text.trim(), _note.text);
                      if (r != null) setState(() => _note.text = r);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _spaceId,
                decoration: const InputDecoration(labelText: 'Простір'),
                items: [
                  for (final s in store.spaces)
                    DropdownMenuItem(
                      value: s.id,
                      child: Row(children: [
                        Icon(Icons.circle, size: 12, color: Color(s.color)),
                        const SizedBox(width: 8),
                        Text(s.name),
                      ]),
                    ),
                ],
                onChanged: (v) => setState(() => _spaceId = v ?? _spaceId),
              ),
              const SizedBox(height: 12),
              if (!_isEvent) SegmentedButton<Priority>(
                segments: [
                  for (final p in Priority.values)
                    ButtonSegment(
                      value: p,
                      label: Text(priorityLabels[p]!),
                      icon: Icon(Icons.flag, color: Color(priorityColors[p]!)),
                    ),
                ],
                selected: {_priority},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _priority = v.first),
              ),
              const SizedBox(height: 16),
              if (_isProject) Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.flag_outlined),
                    label: Text(_start == null ? 'Початок: —' : 'Початок: ${formatDue(_start!, true)}'),
                    onPressed: _pickStart,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.sports_score),
                    label: Text(_date == null ? 'Кінець: —' : 'Кінець: ${formatDue(_date!, true)}'),
                    onPressed: _pickDate,
                  ),
                ),
                if (_date != null || _start != null)
                  IconButton(
                    tooltip: 'Прибрати дати',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _date = null;
                      _start = null;
                    }),
                  ),
              ]),
              if (!_isProject) Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event),
                    label: Text(_date == null ? 'Без дати' : formatDue(_date!, true)),
                    onPressed: _pickDate,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.schedule),
                    label: Text(_time == null ? 'Без часу' : _time!.format(context)),
                    onPressed: _pickTime,
                  ),
                ),
                if (_date != null)
                  IconButton(
                    tooltip: 'Прибрати дату',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _date = null;
                      _time = null;
                    }),
                  ),
              ]),
              const SizedBox(height: 8),
              if (!_isProject) Wrap(spacing: 6, children: [
                ActionChip(
                  label: const Text('Сьогодні'),
                  onPressed: () => setState(() => _date = dayOf(DateTime.now())),
                ),
                ActionChip(
                  label: const Text('Завтра'),
                  onPressed: () => setState(
                      () => _date = dayOf(DateTime.now().add(const Duration(days: 1)))),
                ),
                ActionChip(
                  label: const Text('Через годину'),
                  onPressed: () => setState(() {
                    final d = DateTime.now().add(const Duration(hours: 1));
                    final hadTime = _time != null;
                    _date = dayOf(d);
                    _time = TimeOfDay(hour: d.hour, minute: d.minute);
                    if (!hadTime && _remind != 'none') _remind = _defaultRemind();
                  }),
                ),
              ]),
              const SizedBox(height: 12),
              if (_date != null) ...[
                MenuSelectField<String>(
                  label: 'Нагадування',
                  icon: Icons.notifications_none,
                  value: _remindValue(),
                  options: _remindOptions(),
                  onChanged: (v) => setState(() => _remind = v),
                ),
                if (!_isProject) const SizedBox(height: 12),
                if (!_isProject) MenuSelectField<Repeat>(
                  label: 'Повтор',
                  icon: Icons.repeat,
                  value: _repeat,
                  options: repeatLabels,
                  onChanged: (v) => setState(() => _repeat = v),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Скасувати')),
        FilledButton(onPressed: _save, child: Text(widget.isNew && _isProject ? 'Створити' : 'Зберегти')),
      ],
    );
  }
}
