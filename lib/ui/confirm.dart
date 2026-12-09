import 'package:flutter/material.dart';

import '../models.dart';

/// Підтвердження перед позначкою «виконано».
Future<bool> confirmComplete(BuildContext context, Task t, {int openItems = 0}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Позначити виконаною?'),
      content: Text(t.repeat == Repeat.none
          ? (openItems > 0 ? '${t.title}\n\nНевиконані пункти ($openItems) теж буде позначено виконаними.' : t.title)
          : '${t.title}\n\nЗадача повторюється — вона перейде на наступну дату.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Так, виконано'),
        ),
      ],
    ),
  );
  return res ?? false;
}

/// Підтвердження перед зняттям позначки «виконано».
Future<bool> confirmReopen(BuildContext context, Task t) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Перевести в невиконані?'),
      content: Text(t.title),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Так, повернути'),
        ),
      ],
    ),
  );
  return res ?? false;
}

/// Підтвердження видалення (без «Повернути» — видалення остаточне).
Future<bool> confirmDelete(BuildContext context, Task t, int items) async {
  final what = t.isProject ? 'завдання' : t.isSubtask ? 'підзадачу' : t.isEvent ? 'подію' : 'справу';
  final res = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Видалити $what?'),
      content: Text([
        t.title,
        if (items > 0) 'Разом із пунктами ($items).',
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Скасувати')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Видалити'),
        ),
      ],
    ),
  );
  return res ?? false;
}
