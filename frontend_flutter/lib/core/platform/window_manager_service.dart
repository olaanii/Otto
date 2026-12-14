import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'daemon_supervisor.dart';
import 'hotkey_service.dart';
import 'tray_service.dart';

/// Platform desktop window manager controlling frameless window decoration,
/// HUD popover geometry, hide-to-tray lifecycle, and titlebar controls.
class WindowManagerService with WindowListener {
  WindowManagerService._();
  static final WindowManagerService instance = WindowManagerService._();

  static const Color _windowBaseColor = Color(0xFF202020);

  bool _listenerRegistered = false;
  bool _isQuitting = false;
  bool _confirmingQuit = false;
  bool get closesToTray =>
      hideToTrayOnClose && TrayService.instance.isInitialized;
  Future<bool> Function()? _quitConfirmation;
  bool hideToTrayOnClose = true;

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<void> initializeDesktopWindow() async {
    if (!isDesktop) return;

    try {
      await windowManager.ensureInitialized();
      if (!_listenerRegistered) {
        windowManager.addListener(this);
        _listenerRegistered = true;
      }

      const windowOptions = WindowOptions(
        size: Size(1380, 880),
        minimumSize: Size(960, 600),
        center: true,
        // Use solid Fluent Mica dark base instead of Colors.transparent so Win32
        // frameless windows do not suffer DWM/layered transparency glitches.
        backgroundColor: _windowBaseColor,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.hidden,
      );

      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.setPreventClose(true);
        await windowManager.show();
        await windowManager.focus();
      });
    } catch (e) {
      debugPrint('WindowManager initialization skipped or failed: $e');
    }
  }

  @override
  void onWindowClose() {
    if (_confirmingQuit || _isQuitting) return;
    if (closesToTray) {
      unawaited(hide());
      return;
    }
    unawaited(requestQuit());
  }

  /// Registers the active workspace's close confirmation.
  void setQuitConfirmation(Future<bool> Function()? confirmation) {
    _quitConfirmation = confirmation;
  }

  Future<bool> confirmQuit() async {
    if (_isQuitting) return true;
    if (_confirmingQuit) return false;
    final confirmation = _quitConfirmation;
    if (confirmation == null) return true;
    _confirmingQuit = true;
    try {
      return await confirmation();
    } catch (e) {
      debugPrint('Quit confirmation failed: $e');
      return false;
    } finally {
      _confirmingQuit = false;
    }
  }

  /// Requests a quit and honors any current work-in-progress confirmation.
  Future<void> requestQuit() async {
    if (_isQuitting || !await confirmQuit()) return;
    await quitApplication();
  }

  /// Restores a minimized or hidden desktop window and focuses it in the foreground.
  Future<void> showAndFocus() async {
    if (!isDesktop) return;
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      debugPrint('Failed to show and focus window: $e');
    }
  }

  /// Hides the window (typically to the system tray).
  Future<void> hide() async {
    if (!isDesktop) return;
    try {
      await windowManager.hide();
    } catch (e) {
      debugPrint('Failed to hide window: $e');
    }
  }

  /// Reconfigures window into a floating HUD overlay (for quick commit/slicing).
  Future<void> setHudOverlayMode({required bool enabled}) async {
    if (!isDesktop) return;

    try {
      if (enabled) {
        await showAndFocus();
        await windowManager.setSize(const Size(580, 480));
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setAlignment(Alignment.topRight);
      } else {
        await windowManager.setAlwaysOnTop(false);
        await windowManager.setSize(const Size(1380, 880));
        await windowManager.center();
      }
    } catch (e) {
      debugPrint('Failed to set HUD overlay mode: $e');
    }
  }

  Future<void> minimize() async {
    if (!isDesktop) return;
    try {
      await windowManager.minimize();
    } catch (e) {
      debugPrint('Failed to minimize window: $e');
    }
  }

  Future<void> maximizeOrRestore() async {
    if (!isDesktop) return;
    try {
      final isMax = await windowManager.isMaximized();
      if (isMax) {
        await windowManager.restore();
      } else {
        await windowManager.maximize();
      }
    } catch (e) {
      debugPrint('Failed to toggle maximize: $e');
    }
  }

  /// Triggers window close (hides to tray when tray is active, otherwise quits).
  Future<void> close() async {
    if (!isDesktop) return;
    try {
      await windowManager.close();
    } catch (e) {
      debugPrint('Failed to close window: $e');
    }
  }

  /// Performs clean shutdown of hotkeys, tray, managed daemon, and destroys the window.
  Future<void> quitApplication() async {
    if (_isQuitting) return;
    _isQuitting = true;

    await HotkeyService.instance.dispose();
    await TrayService.instance.dispose();
    await DaemonSupervisor.instance.stopManagedDaemon();

    if (!isDesktop) return;
    try {
      if (_listenerRegistered) {
        windowManager.removeListener(this);
        _listenerRegistered = false;
      }
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (e) {
      debugPrint('Failed destroying desktop window during quit: $e');
    }
  }

  Future<void> startDragging() async {
    if (!isDesktop) return;
    try {
      await windowManager.startDragging();
    } catch (e) {
      debugPrint('Failed starting window drag: $e');
    }
  }
}
