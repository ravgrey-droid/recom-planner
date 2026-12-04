import 'models.dart';

/// Рядок пункту з markdown-тексту.
class MdLine {
  final String text;
  final int level;
  final bool done;
  const MdLine(this.text, this.level, this.done);
}

/// Пункти ↔ markdown-список:
/// ```
/// - [x] Гаспаров:
///   - [x] БІНи, проговорити
/// - [ ] Тестування мобстор
/// ```
/// Рівень — 2 пробіли (або табуляція) на рівень.
class ChecklistMarkdown {
  static String toText(List<ChecklistItem> items) => items
      .map((it) => '${'  ' * it.level}- [${it.done ? 'x' : ' '}] ${it.text}')
      .join('\n');

  static final _line = RegExp(r'^([ \t]*)(?:[-*+]\s+)?(?:\[([ xXхХ])\]\s*)?(.*)$');

  /// Розбір тексту. Порожні рядки пропускаються; рівень не глибше, ніж на 1 під попереднім.
  static List<MdLine> parse(String text) {
    final out = <MdLine>[];
    for (final raw in text.replaceAll('\r', '').split('\n')) {
      if (raw.trim().isEmpty) continue;
      final m = _line.firstMatch(raw)!;
      final indent = m.group(1)!.replaceAll('\t', '  ').length;
      final body = m.group(3)!.trim();
      if (body.isEmpty) continue;
      var level = indent ~/ 2;
      final max = out.isEmpty ? 0 : out.last.level + 1;
      if (level > max) level = max;
      final mark = m.group(2);
      out.add(MdLine(body, level, mark != null && mark.trim().isNotEmpty));
    }
    // «батько» виконаний, лише коли виконано все вкладене в нього
    final fixed = List.of(out);
    for (var i = fixed.length - 1; i >= 0; i--) {
      var j = i + 1;
      var hasKids = false, allDone = true;
      while (j < fixed.length && fixed[j].level > fixed[i].level) {
        hasKids = true;
        if (!fixed[j].done) allDone = false;
        j++;
      }
      if (hasKids && fixed[i].done != allDone) fixed[i] = MdLine(fixed[i].text, fixed[i].level, allDone);
    }
    return fixed;
  }
}
