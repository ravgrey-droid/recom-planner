import 'package:flutter/material.dart';

/// Велике вікно для редагування нотатки. Повертає новий текст або null («Відмовитися»).
Future<String?> showMemoDialog(BuildContext context, String title, String text) {
  final c = TextEditingController(text: text);
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.of(ctx).size;
      return AlertDialog(
        title: Text(title.isEmpty ? 'Нотатка' : 'Нотатка: $title',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: size.width * 0.8,
          height: size.height * 0.6,
          child: TextField(
            controller: c,
            autofocus: true,
            expands: true,
            maxLines: null,
            minLines: null,
            keyboardType: TextInputType.multiline,
            textAlignVertical: TextAlignVertical.top,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Текст нотатки…',
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Відмовитися')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Зберегти')),
        ],
      );
    },
  ); // контролер не звільняємо одразу: діалог ще анімується після закриття
}
