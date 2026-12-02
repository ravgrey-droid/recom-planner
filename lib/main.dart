import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:file_selector/file_selector.dart';
import 'package:window_manager/window_manager.dart';

import 'alert_window.dart';
import 'build_info.dart';
import 'config.dart';
import 'db.dart';
import 'log.dart';
import 'models.dart';
import 'notifier.dart';
import 'ui/format.dart';
import 'ui/home.dart';
import 'ui/topmost.dart';
import 'updater.dart';

const appTitle = 'RECOM Планувальник';

final openTask = ValueNotifier<String?>(null);
final quickAdd = ValueNotifier<int>(0);
final alerts = AlertBridge();
Store? _mainStore;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final isAlerts = args.contains('--alerts');
  await Log.init(isAlerts ? 'alerts' : 'main');
  installErrorHandlers();
  // Окремий процес — вікно нагадувань поверх усіх.
  if (isAlerts) return runAlertsApp(args);
  final startHidden = args.contains('--hidden');

  // Якщо програма вже запущена — попросити її показати вікно і вийти.
  ServerSocket? server;
  // Після оновлення стара версія ще може завершуватися — чекаємо, поки звільнить порт.
  final afterUpdate = args.contains('--after-update');
  for (var i = 0; afterUpdate && i < 30 && server == null; i++) {
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, mainPort);
    } catch (_) {
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }
  try {
    server ??= await ServerSocket.bind(InternetAddress.loopbackIPv4, mainPort);
  } catch (_) {
    Log.i('Програма вже запущена — показую її вікно і виходжу');
    try {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, mainPort,
          timeout: const Duration(seconds: 2));
      s.write('show');
      await s.flush();
      await s.close();
    } catch (_) {}
    exit(0);
  }
  server.listen((sock) {
    sock.cast<List<int>>().transform(utf8.decoder).listen((msg) {
      Log.d('сокет: ${msg.trim()}');
      if (msg.trim() == 'reload') {
        _mainStore?.reload(); // вікно нагадувань змінило задачі
      } else {
        showWindow();
      }
    }, onDone: sock.destroy, onError: (_) => sock.destroy());
  });

  await initializeDateFormatting('uk');

  await config.load();
  Log.debugOn = config.debug || args.contains('--debug');
  Log.i('Старт $appVersion (збірка $appBuild), args=$args, налагодження=${Log.debugOn}');
  if (afterUpdate) Log.i('Запущено після оновлення');
  final brokenSession = await CrashGuard.start();
  overdueRepeat = Duration(minutes: config.overdueRepeatMin);
  final store = Store();
  try {
    await store.open(config.dbPath);
  } catch (e, st) {
    // вказана база недоступна (напр. диск не підключено) — відкриваємо стандартну
    Log.e('Не вдалося відкрити базу ${config.dbPath}, відкриваю стандартну', e, st);
    await store.open(config.defaultDbPath);
  }
  Log.i('База: ${store.dbPath}, задач: ${store.tasks.length}');

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(980, 700),
      minimumSize: Size(640, 480),
      center: true,
      title: '$appTitle  $appVersion (збірка $appBuild)',
    ),
    () async {
      await windowManager.setPreventClose(true);
      if (!startHidden) {
        await windowManager.show();
        await windowManager.focus();
      }
    },
  );

  launchAtStartup.setup(
    appName: appTitle,
    appPath: Platform.resolvedExecutable,
    args: ['--hidden'],
  );

  _mainStore = store;
  final notifier = Notifier(store, onAlert: alerts.push);

  runApp(PlannerApp(store: store));

  await Tray.init(store);
  notifier.start();
  updater = Updater(onFound: _askUpdate);
  updater.restart();
  final backupPrompt = BackupPrompt(store);
  Timer.periodic(const Duration(seconds: 30), (_) => backupPrompt.check());
  Future.delayed(const Duration(seconds: 5), backupPrompt.check);

  // Пульс у журналі: за ним видно, коли саме процес перестав працювати.
  Timer.periodic(const Duration(minutes: 1), (_) {
    Log.d('пульс: пам\'ять ${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} МБ, '
        'задач ${store.tasks.length}');
  });

  if (brokenSession != null) {
    Future.delayed(const Duration(seconds: 3), () => _reportBrokenSession(brokenSession));
  }
}

/// Перехоплення всіх помилок Dart/Flutter у журнал.
void installErrorHandlers() {
  FlutterError.onError = (details) {
    Log.e('Помилка Flutter: ${details.exceptionAsString()}', null, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Log.e('Неперехоплена помилка', error, stack);
    return true; // не завершувати програму
  };
}

/// Минулий сеанс обірвався: дописати в журнал дані Windows і показати повідомлення.
Future<void> _reportBrokenSession(DateTime started) async {
  final report = await CrashGuard.windowsReport(started);
  Log.i('Звіт Windows про попередній сеанс:\n$report');
  DateTime? boot;
  final m = RegExp(r'BOOT=(\S+)').firstMatch(report);
  if (m != null) boot = DateTime.tryParse(m.group(1)!);
  final rebooted = boot != null && boot.isAfter(started);
  final crashed = report.contains('----');
  if (rebooted && !crashed) {
    Log.i('Схоже, комп\'ютер перезавантажувався/вимикався — не збій');
    return;
  }
  final answer = await presentOnTop<String>((c) => AlertDialog(
        icon: const Icon(Icons.warning_amber, size: 40, color: Colors.orange),
        title: const Text('Програма минулого разу аварійно закрилась'),
        content: Text('Сеанс від ${started.toString().substring(0, 16)} завершився не штатно.\n'
            '${crashed ? 'Windows зафіксувала збій програми — деталі в журналі.' : 'Windows не має запису про збій (можливо, процес зняли або вимкнули живлення).'}\n\n'
            'Журнал: ${Log.todayFile}\n\n'
            '${Log.debugOn ? '' : 'Щоб наступного разу зібрати більше даних, увімкніть детальні логи.'}'),
        actions: [
          if (!Log.debugOn)
            OutlinedButton(
                onPressed: () => Navigator.pop(c, 'debug'), child: const Text('Увімкнути детальні логи')),
          OutlinedButton(onPressed: () => Navigator.pop(c, 'open'), child: const Text('Відкрити теку логів')),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
        ],
      ));
  if (answer == 'debug') {
    config.debug = true;
    Log.debugOn = true;
    await config.save();
    Log.i('Детальні логи увімкнено');
  } else if (answer == 'open') {
    await Process.start('explorer.exe', [Log.dir]);
  }
}

Future<void> _askUpdate(UpdateInfo u) async {
  final answer = await presentOnTop<String>((c) => AlertDialog(
        icon: const Icon(Icons.system_update, size: 40),
        title: const Text('Доступне оновлення'),
        content: Text('Встановлено: $appVersion (збірка $appBuild)\n'
            'Нова: ${u.version} (збірка ${u.build})\n\n${u.name}\n\n'
            'Програма закриється, оновиться і запуститься знову.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'no'), child: const Text('НІ')),
          OutlinedButton(onPressed: () => Navigator.pop(c, 'later'), child: const Text('ВІДКЛАСТИ')),
          FilledButton(
              autofocus: true, onPressed: () => Navigator.pop(c, 'ok'), child: const Text('ОК')),
        ],
      ));
  switch (answer) {
    case 'ok':
      Log.i('Оновлення до ${u.name}');
      try {
        final prepared = await Updater.prepare(u);
        await AlertBridge.closeWindow();
        await Updater.launch(prepared);
      } catch (e, st) {
        Log.e('Оновлення не вдалося', e, st);
        await presentOnTop<void>((c) => AlertDialog(
              icon: const Icon(Icons.error_outline, size: 40, color: Colors.red),
              title: const Text('Не вдалося оновити'),
              content: SelectableText('$e\n\nДеталі — у журналі: ${Log.todayFile}'),
              actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
            ));
        updater.postpone(u, const Duration(hours: 1));
        return;
      }
      CrashGuard.markClean('оновлення');
      // не чекати на трей довше 2 с — програма має завершитися, щоб скрипт замінив файли
      await trayManager.destroy().timeout(const Duration(seconds: 2), onTimeout: () {});
      exit(0);
    case 'no':
      config.skippedBuild = u.build;
      await config.save();
      break;
    default: // «Відкласти» — спитати знову через годину
      updater.postpone(u, const Duration(hours: 1));
  }
}

Future<void> quitApp() async {
  CrashGuard.markClean('вихід');
  await trayManager.destroy();
  await windowManager.setPreventClose(false);
  await windowManager.destroy();
  exit(0);
}

/// Щодня в заданий час (за замовчуванням 17:55) пропонує зробити резервну копію.
/// Якщо комп був вимкнений — запитає після запуску того ж дня.
class BackupPrompt {
  final Store store;
  BackupPrompt(this.store);
  bool _busy = false;
  DateTime? _snoozedUntil;

  static String dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> check() async {
    if (_busy || !config.backupPrompt) return;
    final now = DateTime.now();
    final parts = config.backupPromptTime.split(':');
    final at = DateTime(now.year, now.month, now.day, int.parse(parts[0]), int.parse(parts[1]));
    if (now.isBefore(at)) return;
    if (config.backupPromptDone == dayKey(now)) return;
    if (_snoozedUntil != null && now.isBefore(_snoozedUntil!)) return;
    final last = await store.lastBackup();
    if (last != null && !last.isBefore(at)) return; // уже зробили після часу пропозиції

    _busy = true;
    try {
      final folder = await store.getSetting('backup_folder') ?? '';
      final answer = await presentOnTop<String>((c) => AlertDialog(
            icon: const Icon(Icons.backup_outlined, size: 40),
            title: const Text('Резервна копія'),
            content: Text('Зробити резервну копію задач?\n\n'
                '${folder.isEmpty ? 'Теку ще не вибрано — програма запитає її.' : 'Тека: $folder'}'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, 'no'), child: const Text('НІ')),
              OutlinedButton(
                  onPressed: () => Navigator.pop(c, 'later'), child: const Text('ЧЕРЕЗ 30 ХВ')),
              FilledButton(
                  autofocus: true, onPressed: () => Navigator.pop(c, 'ok'), child: const Text('ОК')),
            ],
          ));
      switch (answer) {
        case 'ok':
          var f = folder;
          if (f.isEmpty || !Directory(f).existsSync()) {
            f = await getDirectoryPath(confirmButtonText: 'Вибрати') ?? '';
            if (f.isEmpty) {
              _snoozedUntil = DateTime.now().add(const Duration(minutes: 30));
              return;
            }
            await store.setSetting('backup_folder', f);
          }
          try {
            final path = await store.backupToFolder(f);
            config.backupPromptDone = dayKey(DateTime.now());
            await config.save();
            await presentOnTop<void>((c) => AlertDialog(
                  title: const Text('Готово'),
                  content: Text('Копію збережено:\n$path'),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
                ));
          } catch (e) {
            await presentOnTop<void>((c) => AlertDialog(
                  title: const Text('Не вдалося зробити копію'),
                  content: Text('$e'),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
                ));
            _snoozedUntil = DateTime.now().add(const Duration(minutes: 30));
          }
          break;
        case 'no':
          config.backupPromptDone = dayKey(DateTime.now());
          await config.save();
          break;
        default:
          _snoozedUntil = DateTime.now().add(const Duration(minutes: 30));
      }
    } finally {
      _busy = false;
    }
  }
}

Future<void> showWindow() async {
  await windowManager.show();
  if (await windowManager.isMinimized()) await windowManager.restore();
  await windowManager.focus();
}

class PlannerApp extends StatefulWidget {
  final Store store;
  const PlannerApp({super.key, required this.store});

  @override
  State<PlannerApp> createState() => _PlannerAppState();
}

class _PlannerAppState extends State<PlannerApp> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  /// Хрестик: ховає в трей (нагадування працюють далі) або закриває програму — за налаштуванням.
  @override
  void onWindowClose() async {
    Log.d('вікно: закрити (в трей=${config.closeToTray})');
    if (config.closeToTray) {
      await windowManager.hide();
    } else {
      await quitApp();
    }
  }

  /// «Згорнути» — в трей, якщо так вибрано в налаштуваннях.
  @override
  void onWindowMinimize() async {
    Log.d('вікно: згорнути (в трей=${config.minimizeToTray})');
    if (config.minimizeToTray) await windowManager.hide();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appTitle,
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      locale: const Locale('uk'),
      supportedLocales: const [Locale('uk'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1976D2), useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1976D2),
          brightness: Brightness.dark,
          useMaterial3: true),
      home: HomePage(store: widget.store, openTask: openTask, quickAdd: quickAdd),
    );
  }
}

/// Іконка в системному треї з меню.
class Tray with TrayListener {
  static final _inst = Tray._();
  Tray._();
  late Store _store;

  static Future<void> init(Store store) async {
    _inst._store = store;
    await trayManager.setIcon('assets/tray.ico');
    await _inst._refresh();
    trayManager.addListener(_inst);
    store.addListener(_inst._refresh);
    // прострочення змінюється з часом — оновлюємо меню щохвилини
    Timer.periodic(const Duration(minutes: 1), (_) => _inst._refresh());
  }

  static const _priorityMark = {
    Priority.wish: '',
    Priority.important: '! ',
    Priority.critical: '!! ',
    Priority.blocking: '!!! ',
  };

  Future<void> _refresh() async {
    final now = DateTime.now();
    final endOfDay = dayOf(now).add(const Duration(days: 1));
    final today = _store.tasks
        .where((t) => !t.done && t.due != null && t.due!.isBefore(endOfDay))
        .toList()
      ..sort((a, b) {
        final o = (b.isOverdue(now) ? 1 : 0) - (a.isOverdue(now) ? 1 : 0);
        if (o != 0) return o;
        final p = b.priority.index - a.priority.index;
        return p != 0 ? p : a.due!.compareTo(b.due!);
      });
    final overdue = today.where((t) => t.isOverdue(now)).length;

    final next = _store.nextReminder(now);
    var tip = appTitle;
    if (overdue > 0) tip += '\nПрострочено: $overdue';
    if (next != null) tip += '\nДалі: ${next.$1.title} — ${formatDue(next.$2, false)}';
    await trayManager.setToolTip(tip.length > 120 ? tip.substring(0, 120) : tip);

    String label(Task t) {
      final when = t.allDay ? 'день' : formatTime(t.due!);
      final title = t.title.length > 45 ? '${t.title.substring(0, 45)}…' : t.title;
      if (t.isEvent) return '◇ $when  $title';
      return '${t.isOverdue(now) ? '⚠ ' : ''}${_priorityMark[t.priority]}$when  $title';
    }

    await trayManager.setContextMenu(Menu(items: [
      MenuItem(
        key: 'hdr',
        label: today.isEmpty ? 'На сьогодні задач немає' : 'Сьогодні (${today.length}):',
        disabled: true,
      ),
      for (final t in today.take(12)) MenuItem(key: 'task:${t.id}', label: label(t)),
      if (today.length > 12) MenuItem(key: 'show', label: '… ще ${today.length - 12}'),
      MenuItem.separator(),
      MenuItem(key: 'show', label: 'Відкрити'),
      MenuItem(key: 'add', label: 'Нова задача'),
      MenuItem.separator(),
      MenuItem(key: 'exit', label: 'Вийти (нагадування зупиняться)'),
    ]));
  }

  @override
  void onTrayIconMouseDown() {
    Log.d('трей: клік');
    showWindow();
  }

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    Log.d('трей: меню ${menuItem.key}');
    switch (menuItem.key) {
      case 'show':
        await showWindow();
        break;
      case 'add':
        await showWindow();
        quickAdd.value++;
        break;
      case 'exit':
        await AlertBridge.closeWindow();
        await quitApp();
      default:
        final key = menuItem.key ?? '';
        if (key.startsWith('task:')) {
          await showWindow();
          openTask.value = key.substring(5);
        }
        break;
    }
  }
}
