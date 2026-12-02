import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// «Що нового»: CHANGELOG.md, вбудований у програму при кожній збірці.
Future<void> showChangelog(BuildContext context) async {
  String text;
  try {
    text = await rootBundle.loadString('CHANGELOG.md');
  } catch (_) {
    text = 'Журнал змін недоступний у цій збірці.';
  }
  if (!context.mounted) return;
  final size = MediaQuery.of(context).size;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Що нового'),
      content: SizedBox(
        width: size.width.clamp(400, 760).toDouble(),
        height: size.height * 0.7,
        child: SingleChildScrollView(child: _MarkdownLite(text)),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Закрити'))],
    ),
  );
}

/// Простий показ markdown: заголовки «#», «##», списки «- », **жирний** текст.
class _MarkdownLite extends StatelessWidget {
  final String text;
  const _MarkdownLite(this.text);

  List<TextSpan> _inline(String s, TextStyle? base) {
    final spans = <TextSpan>[];
    final parts = s.split('**');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isEmpty) continue;
      spans.add(TextSpan(
          text: parts[i].replaceAll('`', ''),
          style: i.isOdd ? base?.copyWith(fontWeight: FontWeight.w700) : base));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final out = <Widget>[];
    String? bullet; // поточний пункт списку (може тягнутися на кілька рядків)

    void flush() {
      if (bullet == null) return;
      out.add(Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('•  '),
          Expanded(child: SelectableText.rich(TextSpan(children: _inline(bullet!, theme.bodyMedium)))),
        ]),
      ));
      bullet = null;
    }

    for (final raw in text.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('## ')) {
        flush();
        out.add(Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(line.substring(3), style: theme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ));
      } else if (line.startsWith('# ')) {
        flush();
      } else if (line.startsWith('- ')) {
        flush();
        bullet = line.substring(2);
      } else if (line.startsWith('  ') && bullet != null) {
        bullet = '${bullet!} ${line.trim()}';
      } else if (line.trim().isEmpty) {
        flush();
      } else {
        flush();
        out.add(SelectableText.rich(TextSpan(children: _inline(line, theme.bodyMedium))));
      }
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }
}
