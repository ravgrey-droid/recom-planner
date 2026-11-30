# RECOM Планувальник

Задачі для дому, роботи, родини й команди з нагадуваннями. Flutter; зараз — Windows, далі Android.

**Завантажити:** [останній реліз](../../releases/latest) → `recom-planner-windows-….zip`, розпакувати в будь-яку папку, запустити `recom_planner.exe`.

- Хрестик ховає вікно в трей — нагадування працюють далі. Повний вихід — через меню іконки в треї.
- Налаштування (шестерня внизу ліворуч): автозапуск з Windows, папка резервних копій.
- Ctrl+N — нова задача, Ctrl+F — швидке додавання.

База: `%APPDATA%\ua.recom\recom_planner\planner.db`.

Збірка: GitHub Actions (`.github/workflows/build.yml`) на кожен push у `main`. Платформні папки (`windows/`) генеруються в CI командою `flutter create`.
