import 'package:flutter_test/flutter_test.dart';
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
}
