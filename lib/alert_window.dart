import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:window_manager/window_manager.dart';

import 'config.dart';
import 'db.dart';
import 'log.dart';
import 'models.dart';
import 'ui/reminder_dialog.dart';

/// Порт основної програми (один екземпляр; команди show / reload).
const mainPort = 47831;

/// Порт окремого вікна нагадувань (команди ids:… / quit).
const alertPort = 47832;

Future<bool> _send(int port, String msg) async {
  try {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port,
        timeout: const Duration(seconds: 1));
    s.write(msg);
    await s.flush();
    await s.close();
    return true;
  } catch (_) {
    return false;
  }
}

// ======================= сторона основної програми =======================

/// Збирає задачі для нагадування і передає їх окремому вікну
/// (запускає його як окремий процес, якщо ще не відкрите).
class AlertBridge {
  final List<String> _pending = [];
  Timer? _debounce;

  void push(String taskId) {
    if (!_pending.contains(taskId)) _pending.add(taskId);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _flush);
  }

  Future<void> _flush() async {
    if (_pending.isEmpty) return;
    final ids = List.of(_pending);
    _pending.clear();
    if (await _send(alertPort, 'ids:${ids.join(',')}')) {
      Log.d('нагадування: додано у відкрите вікно ${ids.length}');
      return;
    }
    Log.d('нагадування: запуск вікна для ${ids.length}');
    await Process.start(
      Platform.resolvedExecutable,
      ['--alerts', ...ids],
      mode: ProcessStartMode.detached,
    );
  }

  /// Закрити вікно нагадувань (напр. перед оновленням програми).
  static Future<void> closeWindow() => _send(alertPort, 'quit');
}

// ======================= окреме вікно нагадувань =======================

/// Точка входу для процесу `recom_planner.exe --alerts id1 id2 …`.
Future<void> runAlertsApp(List<String> args) async {
  final initial = args.where((a) => !a.startsWith('--')).toList();

  // Вікно вже відкрите — передати йому задачі і вийти.
  ServerSocket server;
  try {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, alertPort);
  } catch (_) {
    await _send(alertPort, 'ids:${initial.join(',')}');
    exit(0);
  }

  await initializeDateFormatting('uk');
  await config.load();
  Log.debugOn = config.debug;
  Log.i('Вікно нагадувань: $initial');
  overdueRepeat = Duration(minutes: config.overdueRepeatMin);
  final store = Store();
  try {
    await store.open(config.dbPath);
  } catch (_) {
    await store.open(config.defaultDbPath);
  }

  final ids = ValueNotifier<List<String>>(initial);

  server.listen((sock) {
    sock.cast<List<int>>().transform(utf8.decoder).listen((msg) async {
      msg = msg.trim();
      if (msg == 'quit') exit(0);
      if (msg.startsWith('ids:')) {
        await store.reload();
        final add = msg.substring(4).split(',').where((s) => s.isNotEmpty);
        final cur = List.of(ids.value);
        var added = false;
        for (final id in add) {
          if (!cur.contains(id)) {
            cur.add(id);
            added = true;
          }
        }
        ids.value = cur;
        if (added) {
          SystemSound.play(SystemSoundType.alert);
          await _fitAndFocus(cur.length);
        }
      }
    }, onDone: sock.destroy, onError: (_) => sock.destroy());
  });

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: _sizeFor(initial.length),
      minimumSize: const Size(560, 380),
      center: true,
      title: 'RECOM — Нагадування',
      alwaysOnTop: true,
    ),
    () async {
      await windowManager.setPreventClose(true);
      await windowManager.show();
      await windowManager.focus();
    },
  );
  SystemSound.play(SystemSoundType.alert);

  runApp(_AlertsApp(store: store, ids: ids));
}

Size _sizeFor(int n) => Size(720, (230 + 110 * n).clamp(380, 680).toDouble());

Future<void> _fitAndFocus(int n) async {
  final cur = await windowManager.getSize();
  final want = _sizeFor(n);
  if (want.height > cur.height) await windowManager.setSize(Size(cur.width, want.height));
  await windowManager.show();
  await windowManager.setAlwaysOnTop(true);
  await windowManager.focus();
}

/// Закрити вікно: позначити показані нагадування і сказати основній програмі оновитися.
Future<void> _closeAlerts(Store store, List<String> shown) async {
  Log.d('вікно нагадувань закрито');
  for (final id in shown) {
    final t = store.taskById(id);
    if (t != null) await store.markNotified(t);
  }
  await _send(mainPort, 'reload');
  await windowManager.setPreventClose(false);
  await windowManager.destroy();
  exit(0);
}

class _AlertsApp extends StatefulWidget {
  final Store store;
  final ValueNotifier<List<String>> ids;
  const _AlertsApp({required this.store, required this.ids});

  @override
  State<_AlertsApp> createState() => _AlertsAppState();
}

class _AlertsAppState extends State<_AlertsApp> with WindowListener {
  final Set<String> _shown = {};

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    widget.store.addListener(_changed);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    widget.store.removeListener(_changed);
    super.dispose();
  }

  /// Після дії над задачею — повідомити основну програму.
  void _changed() => _send(mainPort, 'reload');

  @override
  void onWindowClose() => _closeAlerts(widget.store, [..._shown, ...widget.ids.value]);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('uk'),
      supportedLocales: const [Locale('uk'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1976D2), useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1976D2), brightness: Brightness.dark, useMaterial3: true),
      home: Scaffold(
        body: ValueListenableBuilder<List<String>>(
          valueListenable: widget.ids,
          builder: (context, list, _) {
            _shown.addAll(list);
            return ReminderPanel(
              store: widget.store,
              ids: widget.ids,
              onClose: () => _closeAlerts(widget.store, [..._shown, ...widget.ids.value]),
            );
          },
        ),
      ),
    );
  }
}
