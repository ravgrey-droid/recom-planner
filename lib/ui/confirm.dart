import 'package:flutter/material.dart';

import '../models.dart';

/// Підтвердження перед позначкою «виконано».
Future<bool> confirmComplete(BuildContext context, Task t) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Позначити виконаною?'),
      content: Text(t.repeat == Repeat.none
          ? t.title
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
