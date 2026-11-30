import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'db.dart';
import 'models.dart';
import 'notifier.dart';
import 'ui/format.dart';
import 'ui/home.dart';
import 'ui/reminder_dialog.dart';

const appTitle = 'RECOM Планувальник';
const _instancePort = 47831; // локальний порт: лише один екземпляр програми

final openTask = ValueNotifier<String?>(null);
final quickAdd = ValueNotifier<int>(0);
final navKey = GlobalKey<NavigatorState>();
late final AlertCenter alerts;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final startHidden = args.contains('--hidden');

  // Якщо програма вже запущена — попросити її показати вікно і вийти.
  ServerSocket? server;
  try {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, _instancePort);
  } catch (_) {
    try {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, _instancePort,
          timeout: const Duration(seconds: 2));
      s.write('show');
      await s.flush();
      await s.close();
    } catch (_) {}
    exit(0);
  }
  server.listen((sock) {
    sock.listen((_) => showWindow(), onDone: sock.destroy, onError: (_) => sock.destroy());
  });

  await initializeDateFormatting('uk');

  final store = Store();
  await store.open();

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(980, 700),
      minimumSize: Size(640, 480),
      center: true,
      title: appTitle,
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

  alerts = AlertCenter(store);
  final notifier = Notifier(store, onAlert: alerts.push);

  runApp(PlannerApp(store: store));

  await Tray.init(store);
  notifier.start();
  unawaited(store.autoBackup().catchError((_) {}));
  Timer.periodic(const Duration(hours: 1), (_) => store.autoBackup().catchError((_) {}));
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

  /// Хрестик ховає вікно в трей — нагадування працюють далі.
  @override
  void onWindowClose() async {
    await windowManager.hide();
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

/// Показує нагадування по черзі у вікні поверх усіх інших, потім повертає вікно як було.
class AlertCenter {
  final Store store;
  final List<String> _queue = [];
  bool _busy = false;
  String? _current;
  AlertCenter(this.store);

  void push(String taskId) {
    if (taskId == _current) return; // це нагадування вже на екрані
    if (!_queue.contains(taskId)) _queue.add(taskId);
    _pump();
  }

  Future<void> _pump() async {
    if (_busy || _queue.isEmpty) return;
    _busy = true;
    try {
      final wasVisible = await windowManager.isVisible();
      final wasMinimized = await windowManager.isMinimized();
      if (wasMinimized) await windowManager.restore();
      await windowManager.show();
      await windowManager.setAlwaysOnTop(true);
      await windowManager.focus();
      while (_queue.isNotEmpty) {
        final t = store.taskById(_queue.removeAt(0));
        final ctx = navKey.currentState?.overlay?.context;
        if (t == null || t.done || ctx == null || !ctx.mounted) continue;
        SystemSound.play(SystemSoundType.alert);
        _current = t.id;
        await showDialog<void>(
          context: ctx,
          barrierDismissible: false,
          builder: (_) => ReminderDialog(store: store, task: t),
        );
        _current = null;
        // нагадування, що настало, поки вікно було відкрите, вважаємо показаним
        await store.markNotified(t);
      }
      await windowManager.setAlwaysOnTop(false);
      if (!wasVisible) {
        await windowManager.hide();
      } else if (wasMinimized) {
        await windowManager.minimize();
      }
    } finally {
      _busy = false;
    }
    if (_queue.isNotEmpty) _pump();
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
    Priority.wish: '🟢',
    Priority.important: '🟠',
    Priority.critical: '🔴',
    Priority.blocking: '🟣',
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
      return '${t.isOverdue(now) ? '⚠ ' : ''}${_priorityMark[t.priority]} $when  $title';
    }

    await trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'show', label: 'Відкрити'),
      MenuItem(key: 'add', label: 'Нова задача'),
      MenuItem.separator(),
      MenuItem(
        key: 'hdr',
        label: today.isEmpty ? 'На сьогодні задач немає' : 'Сьогодні (${today.length}):',
        disabled: true,
      ),
      for (final t in today.take(12)) MenuItem(key: 'task:${t.id}', label: label(t)),
      if (today.length > 12) MenuItem(key: 'show', label: '… ще ${today.length - 12}'),
      MenuItem.separator(),
      MenuItem(key: 'exit', label: 'Вийти (нагадування зупиняться)'),
    ]));
  }

  @override
  void onTrayIconMouseDown() => showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'show':
        await showWindow();
        break;
      case 'add':
        await showWindow();
        quickAdd.value++;
        break;
      case 'exit':
        await trayManager.destroy();
        await windowManager.setPreventClose(false);
        await windowManager.destroy();
        exit(0);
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
