import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'window_manager_service.dart';

/// Global hotkey service listening for desktop keyboard shortcuts
/// (e.g. `Ctrl+Shift+K` / `Cmd+Shift+K`) to restore focus and toggle the Otto HUD overlay.
class HotkeyService {
  HotkeyService._();
  static final HotkeyService instance = HotkeyService._();

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  HotKey? _hudHotKey;
  VoidCallback? _onHudTriggered;

  Future<void> initialize({required VoidCallback onHudToggle}) async {
    if (!isDesktop) return;

    _onHudTriggered = onHudToggle;

    try {
      await hotKeyManager.unregisterAll();

      final modifier =
          Platform.isMacOS ? HotKeyModifier.meta : HotKeyModifier.control;
      _hudHotKey = HotKey(
        key: PhysicalKeyboardKey.keyK,
        modifiers: [modifier, HotKeyModifier.shift],
        scope: HotKeyScope.system,
      );

      await hotKeyManager.register(
        _hudHotKey!,
        keyDownHandler: (hotKey) async {
          await WindowManagerService.instance.showAndFocus();
          _onHudTriggered?.call();
        },
      );
    } catch (e) {
      debugPrint('Hotkey registration failure: $e');
    }
  }

  Future<void> dispose() async {
    final hotKey = _hudHotKey;
    _hudHotKey = null;
    _onHudTriggered = null;

    if (isDesktop && hotKey != null) {
      try {
        await hotKeyManager.unregister(hotKey);
      } catch (e) {
        debugPrint('Hotkey unregistration skipped: $e');
      }
    }
  }
}
