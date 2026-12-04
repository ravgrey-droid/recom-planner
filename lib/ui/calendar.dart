import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config.dart';
import '../db.dart';
import '../models.dart';
import 'format.dart';

enum CalMode { day, week, month, year }

const _modeLabels = {CalMode.day: 'День', CalMode.week: 'Тиждень', CalMode.month: 'Місяць', CalMode.year: 'Рік'};
const _eventColor = Color(0xFF1E88E5);
const _hourH = 48.0;

/// Календар: день / тиждень / місяць / рік.
/// Клік по запису — відкрити; по порожньому місцю — створити справу на цю дату (і час).
class CalendarView extends StatefulWidget {
  final Store store;
  final String? spaceId; // null — усі простори
  final void Function(Task) onOpen;
  final void Function(DateTime day, {int? hour}) onCreate;
  const CalendarView({
    super.key,
    required this.store,
    required this.spaceId,
    required this.onOpen,
    required this.onCreate,
  });

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  CalMode _mode = CalMode.month;
  DateTime _anchor = dayOf(DateTime.now());
  bool _showDone = config.calShowDone;

  Store get store => widget.store;

  // ---------- дані ----------

  bool _visible(Task t) =>
      !t.deleted && (widget.spaceId == null || t.spaceId == widget.spaceId) && (_showDone || !t.done);

  /// Записи з датою: справи, події, підзадачі (без завдань — вони окремо періодами).
  List<Task> get _dated => store.tasks.where((t) => _visible(t) && !t.isProject && t.due != null).toList();

  List<Task> get _projects =>
      store.tasks.where((t) => _visible(t) && t.isProject && (t.start != null || t.due != null)).toList();

  List<Task> _onDay(DateTime d) {
    final l = _dated.where((t) => dayOf(t.due!) == d).toList()
      ..sort((a, b) {
        if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
        return a.due!.compareTo(b.due!);
      });
    return l;
  }

  (DateTime, DateTime) _span(Task p) {
    final s = dayOf(p.start ?? p.due!);
    final e = dayOf(p.due ?? p.start!);
    return e.isBefore(s) ? (e, s) : (s, e);
  }

  List<Task> _projectsOn(DateTime d) => _projects.where((p) {
        final (s, e) = _span(p);
        return !d.isBefore(s) && !d.isAfter(e);
      }).toList();

  Color _color(Task t) => t.isEvent ? _eventColor : Color(priorityColors[t.priority]!);

  String _label(Task t) {
    final parent = store.parentOf(t);
    final title = parent == null ? t.title : '${parent.title} › ${t.title}';
    return t.allDay || t.due == null ? title : '${formatTime(t.due!)} $title';
  }

  // ---------- навігація ----------

  DateTime _monday(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));

  void _move(int dir) => setState(() {
        final a = _anchor;
        _anchor = switch (_mode) {
          CalMode.day => DateTime(a.year, a.month, a.day + dir),
          CalMode.week => DateTime(a.year, a.month, a.day + 7 * dir),
          CalMode.month => DateTime(a.year, a.month + dir, 1),
          CalMode.year => DateTime(a.year + dir, a.month, 1),
        };
      });

  String _title() {
    final a = _anchor;
    switch (_mode) {
      case CalMode.day:
        final s = DateFormat('EEEE, d MMMM y', 'uk').format(a);
        return s[0].toUpperCase() + s.substring(1);
      case CalMode.week:
        final m = _monday(a);
        final e = m.add(const Duration(days: 6));
        return '${formatPeriod(m, e)} ${e.year}';
      case CalMode.month:
        final s = DateFormat('LLLL y', 'uk').format(a);
        return s[0].toUpperCase() + s.substring(1);
      case CalMode.year:
        return '${a.year}';
    }
  }

  void _goDay(DateTime d) => setState(() {
        _anchor = d;
        _mode = CalMode.day;
      });

  // ---------- розмітка ----------

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => setState(() => _anchor = dayOf(DateTime.now())),
                child: const Text('Сьогодні'),
              ),
              IconButton(tooltip: 'Назад', icon: const Icon(Icons.chevron_left), onPressed: () => _move(-1)),
              IconButton(tooltip: 'Вперед', icon: const Icon(Icons.chevron_right), onPressed: () => _move(1)),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 260),
                child: Text(_title(), style: Theme.of(context).textTheme.titleLarge),
              ),
              SegmentedButton<CalMode>(
                segments: [
                  for (final m in CalMode.values) ButtonSegment(value: m, label: Text(_modeLabels[m]!)),
                ],
                selected: {_mode},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
              FilterChip(
                label: const Text('Показувати виконане'),
                selected: _showDone,
                onSelected: (v) async {
                  setState(() => _showDone = v);
                  config.calShowDone = v;
                  await config.save();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_mode) {
            CalMode.month => _month(context),
            CalMode.week => _timeGrid(context, _monday(_anchor), 7),
            CalMode.day => _timeGrid(context, _anchor, 1),
            CalMode.year => _year(context),
          },
        ),
      ]),
    );
  }

  /// Мітка запису (місяць, «весь день»).
  Widget _chip(Task t, {bool project = false}) {
    final c = project ? Color(priorityColors[t.priority]!) : _color(t);
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: _label(t),
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        onTap: () => widget.onOpen(t),
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: project ? c.withAlpha(50) : (t.isEvent ? const Color(0xFFE3ECFD) : scheme.surface),
            border: Border(left: BorderSide(color: c, width: 3)),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(
            project ? '▬ ${t.title}' : _label(t),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: t.done ? Colors.grey : null,
              decoration: t.done ? TextDecoration.lineThrough : null,
            ),
          ),
        ),
      ),
    );
  }

  // ---------- місяць ----------

  Widget _month(BuildContext context) {
    final first = DateTime(_anchor.year, _anchor.month, 1);
    final start = _monday(first);
    final today = dayOf(DateTime.now());
    final scheme = Theme.of(context).colorScheme;
    const names = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Нд'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Column(children: [
        Row(children: [
          for (final n in names)
            Expanded(child: Padding(padding: const EdgeInsets.all(4), child: Text(n, style: Theme.of(context).textTheme.bodySmall))),
        ]),
        Expanded(
          child: Column(children: [
            for (var w = 0; w < 6; w++)
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(child: _monthCell(DateTime(start.year, start.month, start.day + w * 7 + i), first, today, scheme)),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _monthCell(DateTime d, DateTime first, DateTime today, ColorScheme scheme) {
    final inMonth = d.month == first.month;
    final entries = <Widget>[
      for (final p in _projectsOn(d)) _chip(p, project: true),
      for (final t in _onDay(d)) _chip(t),
    ];
    final isToday = d == today;
    return InkWell(
      onTap: () => widget.onCreate(d),
      child: Container(
        decoration: BoxDecoration(
          color: inMonth ? (d.weekday >= 6 ? scheme.surfaceContainerLow : scheme.surface) : scheme.surfaceContainerHighest,
          border: Border.all(color: scheme.outlineVariant, width: 0.5),
        ),
        padding: const EdgeInsets.all(3),
        child: LayoutBuilder(builder: (context, box) {
          final fit = ((box.maxHeight - 24) / 18).floor().clamp(0, 99);
          final shown = entries.length > fit ? entries.take((fit - 1).clamp(0, 99)).toList() : entries;
          final more = entries.length - shown.length;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                onTap: () => _goDay(d),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: isToday ? scheme.primary : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('${d.day}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isToday ? FontWeight.w700 : null,
                        color: isToday ? scheme.onPrimary : (inMonth ? null : Colors.grey),
                      )),
                ),
              ),
            ),
            const SizedBox(height: 2),
            ...shown,
            if (more > 0)
              InkWell(
                onTap: () => _goDay(d),
                child: Text('+$more ще', style: TextStyle(fontSize: 11, color: scheme.primary)),
              ),
          ]);
        }),
      ),
    );
  }

  // ---------- тиждень / день ----------

  Widget _timeGrid(BuildContext context, DateTime from, int days) {
    final scheme = Theme.of(context).colorScheme;
    final today = dayOf(DateTime.now());
    final dates = [for (var i = 0; i < days; i++) DateTime(from.year, from.month, from.day + i)];
    final side = days == 1;

    // «Весь день»: завдання-періоди смугами, справи/події без часу — по днях
    final allDay = <Widget>[];
    final lanes = <List<(int, int)>>[];
    int laneFor(int a, int b) {
      for (var i = 0; i < lanes.length; i++) {
        if (lanes[i].every((r) => b < r.$1 || a > r.$2)) {
          lanes[i].add((a, b));
          return i;
        }
      }
      lanes.add([(a, b)]);
      return lanes.length - 1;
    }

    final placed = <(Task, int, int, int, bool)>[]; // задача, від, до, ряд, період
    for (final p in _projects) {
      final (s, e) = _span(p);
      if (e.isBefore(dates.first) || s.isAfter(dates.last)) continue;
      final a = s.isBefore(dates.first) ? 0 : s.difference(dates.first).inDays;
      final b = e.isAfter(dates.last) ? days - 1 : e.difference(dates.first).inDays;
      if (side) continue; // у дні завдання — у правій панелі
      placed.add((p, a, b, laneFor(a, b), true));
    }
    for (var i = 0; i < days; i++) {
      for (final t in _onDay(dates[i]).where((t) => t.allDay)) {
        if (side) continue;
        placed.add((t, i, i, laneFor(i, i), false));
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const SizedBox(width: 52),
          for (final d in dates)
            Expanded(
              child: InkWell(
                onTap: () => _goDay(d),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    color: d == today ? scheme.primary : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${DateFormat('EE', 'uk').format(d)} ${d.day}',
                    style: TextStyle(
                        color: d == today ? scheme.onPrimary : null, fontWeight: d == today ? FontWeight.w600 : null),
                  ),
                ),
              ),
            ),
          if (side) const SizedBox(width: 280),
        ]),
        if (placed.isNotEmpty)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 52, child: Text('Весь день', style: Theme.of(context).textTheme.bodySmall)),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final colW = box.maxWidth / days;
                return SizedBox(
                  height: lanes.length * 20.0 + 2,
                  child: Stack(children: [
                    for (final (t, a, b, lane, proj) in placed)
                      Positioned(
                        left: a * colW + 2,
                        width: (b - a + 1) * colW - 4,
                        top: lane * 20.0,
                        height: 18,
                        child: _chip(t, project: proj),
                      ),
                  ]),
                );
              }),
            ),
          ]),
        const SizedBox(height: 4),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _hours(context, dates, today)),
            if (side) SizedBox(width: 280, child: _daySide(context, dates.first)),
          ]),
        ),
      ]),
    );
  }

  final _scroll = ScrollController(initialScrollOffset: 7 * _hourH);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _hours(BuildContext context, List<DateTime> dates, DateTime today) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    return SingleChildScrollView(
      controller: _scroll,
      child: SizedBox(
        height: 24 * _hourH,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 52,
            child: Column(children: [
              for (var h = 0; h < 24; h++)
                SizedBox(
                  height: _hourH,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Text('${h.toString().padLeft(2, '0')}:00',
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                  ),
                ),
            ]),
          ),
          for (final d in dates)
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final timed = _onDay(d).where((t) => !t.allDay).toList();
                // перекриття: записи, що накладаються, ділять ширину
                final cols = <Task, (int, int)>{};
                final groups = <List<Task>>[];
                for (final t in timed) {
                  final s = t.due!;
                  if (groups.isNotEmpty &&
                      groups.last.any((o) => s.isBefore(o.due!.add(const Duration(minutes: 45))))) {
                    groups.last.add(t);
                  } else {
                    groups.add([t]);
                  }
                }
                for (final g in groups) {
                  for (var i = 0; i < g.length; i++) {
                    cols[g[i]] = (i, g.length);
                  }
                }
                return Container(
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: scheme.outlineVariant))),
                  child: Stack(children: [
                    // клітинки годин — клік створює справу на цю годину
                    Column(children: [
                      for (var h = 0; h < 24; h++)
                        SizedBox(
                          height: _hourH,
                          child: InkWell(
                            onTap: () => widget.onCreate(d, hour: h),
                            child: Container(
                              decoration: BoxDecoration(
                                  border: Border(top: BorderSide(color: scheme.outlineVariant, width: 0.5))),
                            ),
                          ),
                        ),
                    ]),
                    for (final t in timed)
                      Positioned(
                        top: (t.due!.hour + t.due!.minute / 60) * _hourH,
                        height: _hourH * 0.75,
                        left: box.maxWidth / cols[t]!.$2 * cols[t]!.$1 + 2,
                        width: box.maxWidth / cols[t]!.$2 - 4,
                        child: _block(t),
                      ),
                    if (d == today)
                      Positioned(
                        top: (now.hour + now.minute / 60) * _hourH,
                        left: 0,
                        right: 0,
                        height: 2,
                        child: Container(color: Colors.red),
                      ),
                  ]),
                );
              }),
            ),
        ]),
      ),
    );
  }

  Widget _block(Task t) {
    final c = _color(t);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 1,
      borderRadius: BorderRadius.circular(4),
      color: t.isEvent ? const Color(0xFFE3ECFD) : scheme.surface,
      child: InkWell(
        onTap: () => widget.onOpen(t),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: c, width: 4))),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            _label(t),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: t.done ? Colors.grey : (t.isOverdue(DateTime.now()) ? Colors.red.shade700 : null),
              decoration: t.done ? TextDecoration.lineThrough : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _daySide(BuildContext context, DateTime d) {
    final projects = _projectsOn(d);
    final noTime = _onDay(d).where((t) => t.allDay).toList();
    final small = Theme.of(context).textTheme.bodySmall;
    Widget card(Task t, String sub, {double? progress}) => Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: InkWell(
            onTap: () => widget.onOpen(t),
            child: Container(
              decoration: BoxDecoration(border: Border(left: BorderSide(color: _color(t), width: 4))),
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_label(t),
                    style: TextStyle(decoration: t.done ? TextDecoration.lineThrough : null, color: t.done ? Colors.grey : null)),
                if (sub.isNotEmpty) Text(sub, style: small),
                if (progress != null) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: progress, minHeight: 5),
                ],
              ]),
            ),
          ),
        );
    return ListView(padding: const EdgeInsets.only(left: 12), children: [
      Text('Завдання на цей день', style: Theme.of(context).textTheme.titleSmall),
      if (projects.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('—', style: small)),
      for (final p in projects)
        card(p, formatPeriod(p.start, p.due), progress: store.progressOf(p).isEmpty ? null : store.progressOf(p).ratio),
      const SizedBox(height: 12),
      Text('Без часу', style: Theme.of(context).textTheme.titleSmall),
      if (noTime.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('—', style: small)),
      for (final t in noTime) card(t, t.isEvent ? 'Подія' : priorityLabels[t.priority]!),
    ]);
  }

  // ---------- рік ----------

  Widget _year(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final today = dayOf(DateTime.now());
    final counts = <DateTime, int>{};
    for (final t in _dated) {
      final d = dayOf(t.due!);
      counts[d] = (counts[d] ?? 0) + 1;
    }
    for (final p in _projects) {
      final (s, e) = _span(p);
      for (var d = s; !d.isAfter(e); d = DateTime(d.year, d.month, d.day + 1)) {
        counts[d] = (counts[d] ?? 0) + 1;
      }
    }
    return LayoutBuilder(builder: (context, box) {
      final perRow = box.maxWidth > 1100 ? 4 : (box.maxWidth > 760 ? 3 : 2);
      return GridView.count(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        crossAxisCount: perRow,
        mainAxisSpacing: 12,
        crossAxisSpacing: 20,
        childAspectRatio: 1.15,
        children: [
          for (var m = 1; m <= 12; m++) _miniMonth(DateTime(_anchor.year, m, 1), counts, today, scheme),
        ],
      );
    });
  }

  Widget _miniMonth(DateTime first, Map<DateTime, int> counts, DateTime today, ColorScheme scheme) {
    final lead = first.weekday - 1;
    final len = DateTime(first.year, first.month + 1, 0).day;
    final name = DateFormat('LLLL', 'uk').format(first);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InkWell(
        onTap: () => setState(() {
          _anchor = first;
          _mode = CalMode.month;
        }),
        child: Text(name[0].toUpperCase() + name.substring(1),
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: first.year == today.year && first.month == today.month ? scheme.primary : null)),
      ),
      const SizedBox(height: 4),
      Expanded(
        child: GridView.count(
          crossAxisCount: 7,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < lead; i++) const SizedBox(),
            for (var d = 1; d <= len; d++)
              Builder(builder: (context) {
                final day = DateTime(first.year, first.month, d);
                final n = counts[day] ?? 0;
                final isToday = day == today;
                return InkWell(
                  onTap: () => _goDay(day),
                  customBorder: const CircleBorder(),
                  child: Container(
                    margin: const EdgeInsets.all(1),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isToday
                          ? scheme.primary
                          : n >= 3
                              ? const Color(0xFF90B4F0)
                              : n > 0
                                  ? const Color(0xFFD6E3FF)
                                  : null,
                    ),
                    alignment: Alignment.center,
                    child: Text('$d',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: n > 0 || isToday ? FontWeight.w600 : null,
                          color: isToday ? scheme.onPrimary : null,
                        )),
                  ),
                );
              }),
          ],
        ),
      ),
    ]);
  }
}
