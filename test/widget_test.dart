import 'package:flutter_test/flutter_test.dart';
import 'package:recom_planner/backup_rotation.dart';
import 'package:recom_planner/checklist_markdown.dart';
import 'package:recom_planner/db.dart';
import 'package:recom_planner/models.dart';

void main() {
  test('щомісячний повтор не виходить за межі місяця', () {
    final now = DateTime.now();
    final t = Task(
      id: '1',
      spaceId: 'personal',
      title: 'x',
      due: DateTime(now.year - 1, 1, 31, 10),
      repeat: Repeat.monthly,
      createdAt: now,
      updatedAt: now,
    );
    final next = t.nextOccurrence()!;
    expect(next.isAfter(now), true);
    expect(next.hour, 10);
  });

  test('етапи нагадувань: показується лише останній пропущений', () {
    final now = DateTime(2026, 12, 1, 17, 40);
    final t = Task(
      id: '2',
      spaceId: 'personal',
      title: 'Starlink',
      due: DateTime(2026, 12, 1, 18, 0),
      stages: List.of(defaultStages),
      createdAt: now,
      updatedAt: now,
    );
    expect(t.pendingFire(now), DateTime(2026, 12, 1, 17, 30));
    t.notifiedAt = now;
    expect(t.pendingFire(now), null);
    expect(t.pendingFire(DateTime(2026, 12, 1, 17, 46)), DateTime(2026, 12, 1, 17, 45));
    expect(t.nextFire(now), DateTime(2026, 12, 1, 17, 45));
  });

  test('прострочена задача нагадує кожні 5 хв, «відкласти» глушить', () {
    final due = DateTime(2026, 12, 1, 18, 0);
    final t = Task(
      id: '3',
      spaceId: 'personal',
      title: 'x',
      due: due,
      stages: [0],
      createdAt: due,
      updatedAt: due,
    );
    t.notifiedAt = DateTime(2026, 12, 1, 18, 0, 10);
    expect(t.pendingFire(DateTime(2026, 12, 1, 18, 3)), null);
    expect(t.pendingFire(DateTime(2026, 12, 1, 18, 6)), DateTime(2026, 12, 1, 18, 5));
    t.snoozeUntil = DateTime(2026, 12, 1, 18, 30);
    expect(t.pendingFire(DateTime(2026, 12, 1, 18, 20)), null);
    expect(t.pendingFire(DateTime(2026, 12, 1, 18, 31)), DateTime(2026, 12, 1, 18, 30));
  });

  test('подія не прострочується і минає', () {
    final due = DateTime(2026, 12, 2, 12, 30);
    final t = Task(
      id: '4',
      spaceId: 'personal',
      title: 'Зустріч з БТІ',
      due: due,
      kind: Kind.event,
      stages: [60, 15],
      createdAt: due,
      updatedAt: due,
    );
    expect(t.isOverdue(DateTime(2026, 12, 2, 13)), false);
    expect(t.pendingFire(DateTime(2026, 12, 2, 11, 31)), DateTime(2026, 12, 2, 11, 30));
    t.notifiedAt = DateTime(2026, 12, 2, 12, 16);
    expect(t.pendingFire(DateTime(2026, 12, 2, 12, 40)), null); // без повторів після початку
    expect(t.eventPassed(DateTime(2026, 12, 2, 13, 0)), false);
    expect(t.eventPassed(DateTime(2026, 12, 2, 13, 31)), true);
    expect(keyForStages([1440, 0]), 'ev_day');
  });

  test('період завдання і прогрес', () {
    expect(const Progress(1, 3, 2, 4).ratio, 3 / 7);
    expect(const Progress(0, 0, 0, 0).isEmpty, true);
    final t = Task(id: '5', spaceId: 'home', title: 'Генератор', kind: Kind.project, parentId: null,
        createdAt: DateTime(2026), updatedAt: DateTime(2026));
    expect(t.isProject, true);
    expect(t.isSubtask, false);
  });

  test('рівень пункту зберігається', () {
    final it = ChecklistItem(id: 'a', taskId: 't', text: 'БІНи', level: 1, updatedAt: DateTime(2026));
    expect(ChecklistItem.fromRow(it.toRow()).level, 1);
  });

  test('ISO-тиждень і назва архіву', () {
    expect(BackupRotation.isoWeek(DateTime(2026, 12, 4)), (2026, 49));
    expect(BackupRotation.isoWeek(DateTime(2027, 1, 1)), (2026, 53));
    expect(BackupRotation.weekStart(2026, 49), DateTime(2026, 11, 30));
    expect(BackupRotation.archiveName(2026, 9), 'recom-planner-week-2026-W09.zip');
  });

  test('пункти ↔ markdown', () {
    final lines = ChecklistMarkdown.parse(
        '- [x] Гаспаров:\n  - [x] БІНи\n      - [ ] глибоко\n\nпросто текст\n  - [X] вкладений');
    expect(lines.map((l) => l.level).toList(), [0, 1, 2, 0, 1]);
    expect(lines[0].done, false); // не все вкладене виконано
    expect(lines[3].text, 'просто текст');
    expect(lines[3].done, true); // усе вкладене виконано
    final items = [
      ChecklistItem(id: '1', taskId: 't', text: 'А', level: 0, done: true, updatedAt: DateTime(2026)),
      ChecklistItem(id: '2', taskId: 't', text: 'Б', level: 1, updatedAt: DateTime(2026)),
    ];
    expect(ChecklistMarkdown.toText(items), '- [x] А\n  - [ ] Б');
  });

  test('день клону: завтра, для роботи — наступний робочий', () {
    Task t(String space) => Task(id: '1', spaceId: space, title: 'x', createdAt: DateTime(2026), updatedAt: DateTime(2026));
    final fri = DateTime(2026, 12, 11, 18); // пʼятниця
    expect(Store.defaultCloneDay(t('work'), fri), DateTime(2026, 12, 14));
    expect(Store.defaultCloneDay(t('home'), fri), DateTime(2026, 12, 12));
    expect(Store.defaultCloneDay(t('work'), DateTime(2026, 12, 9)), DateTime(2026, 12, 10));
  });
}
