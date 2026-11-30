import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

final navKey = GlobalKey<NavigatorState>();

bool _onTop = false;

/// Показати діалог у вікні поверх усіх інших; після закриття повернути вікно як було.
Future<T?> presentOnTop<T>(Widget Function(BuildContext) builder) async {
  final ctx = navKey.currentState?.overlay?.context;
  if (ctx == null) return null;
  final nested = _onTop; // вже показуємо щось поверх — не чіпаємо стан вікна
  bool wasVisible = true, wasMinimized = false;
  if (!nested) {
    _onTop = true;
    wasVisible = await windowManager.isVisible();
    wasMinimized = await windowManager.isMinimized();
    if (wasMinimized) await windowManager.restore();
    await windowManager.show();
    await windowManager.setAlwaysOnTop(true);
    await windowManager.focus();
  }
  SystemSound.play(SystemSoundType.alert);
  try {
    if (!ctx.mounted) return null;
    return await showDialog<T>(context: ctx, barrierDismissible: false, builder: builder);
  } finally {
    if (!nested) {
      await windowManager.setAlwaysOnTop(false);
      if (!wasVisible) {
        await windowManager.hide();
      } else if (wasMinimized) {
        await windowManager.minimize();
      }
      _onTop = false;
    }
  }
}
