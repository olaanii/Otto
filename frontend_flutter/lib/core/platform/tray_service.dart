import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart' as tray;

/// Callback signature used by [TrayService] actions.
typedef TrayActionCallback = FutureOr<void> Function();

/// Desktop system tray service built on `tray_manager`.
/// Exposes `Open Otto`, `Toggle HUD`, `Restart Daemon`, and `Quit` actions
/// and degrades cleanly in headless tests or when tray assets are absent.
class TrayService {
  TrayService._();

  static final TrayService instance = TrayService._();

  static const List<String> menuItemLabels = [
    'Open Otto',
    'Toggle HUD',
    'Restart Daemon',
    'Quit',
  ];

  tray.TrayIcon? _trayIcon;
  tray.Menu? _menu;
  tray.Image? _trayImage;
  tray.ListenerId? _trayListenerId;
  final List<tray.MenuItem> _menuItems = <tray.MenuItem>[];
  final List<tray.ListenerId> _menuListenerIds = <tray.ListenerId>[];

  TrayActionCallback? _onOpenOtto;
  TrayActionCallback? _onToggleHud;
  TrayActionCallback? _onRestartDaemon;
  TrayActionCallback? _onQuit;

  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  bool get _isHeadlessTestRunner {
    final exe = Platform.resolvedExecutable.toLowerCase();
    return exe.endsWith('flutter_tester.exe') ||
        exe.endsWith('flutter_tester') ||
        exe.endsWith('dart.exe') ||
        exe.endsWith('dart');
  }

  /// Registers or updates action handlers wired into the tray menu.
  void setCallbacks({
    TrayActionCallback? onOpenOtto,
    TrayActionCallback? onToggleHud,
    TrayActionCallback? onRestartDaemon,
    TrayActionCallback? onQuit,
  }) {
    if (onOpenOtto != null) _onOpenOtto = onOpenOtto;
    if (onToggleHud != null) _onToggleHud = onToggleHud;
    if (onRestartDaemon != null) _onRestartDaemon = onRestartDaemon;
    if (onQuit != null) _onQuit = onQuit;
  }

  /// Initializes the native system tray icon and context menu on desktop.
  /// Safe to call in headless tests or environments without icon assets.
  Future<void> initialize({
    TrayActionCallback? onOpenOtto,
    TrayActionCallback? onToggleHud,
    TrayActionCallback? onRestartDaemon,
    TrayActionCallback? onQuit,
  }) async {
    setCallbacks(
      onOpenOtto: onOpenOtto,
      onToggleHud: onToggleHud,
      onRestartDaemon: onRestartDaemon,
      onQuit: onQuit,
    );

    if (!isDesktop || _isHeadlessTestRunner || _isInitialized) {
      return;
    }

    try {
      if (!tray.TrayManager.instance.isSupported()) {
        return;
      }

      final iconImage = _loadTrayIcon();
      if (iconImage == null) {
        debugPrint('TrayService: tray icon asset not found; skipping tray setup.');
        return;
      }

      final trayIcon = tray.TrayIcon.create();
      if (trayIcon == null) {
        iconImage.dispose();
        return;
      }

      final menu = tray.Menu.create();
      if (menu == null) {
        trayIcon.dispose();
        iconImage.dispose();
        return;
      }

      _addMenuItem(menu, 'Open Otto', () => _onOpenOtto?.call());
      _addMenuItem(menu, 'Toggle HUD', () => _onToggleHud?.call());
      menu.addSeparator();
      _addMenuItem(menu, 'Restart Daemon', () => _onRestartDaemon?.call());
      menu.addSeparator();
      _addMenuItem(menu, 'Quit', () => _onQuit?.call());

      trayIcon.icon = iconImage;
      trayIcon.setTooltip('Otto — Atomic PR & Git Stacking');
      trayIcon.setContextMenu(menu);
      trayIcon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
      _trayListenerId = trayIcon.addListener((event) {
        if (event is tray.TrayIconClickedEvent ||
            event is tray.TrayIconDoubleClickedEvent) {
          _invokeCallback(_onOpenOtto);
        }
      });
      trayIcon.setVisible(true);

      _trayIcon = trayIcon;
      _menu = menu;
      _trayImage = iconImage;
      _isInitialized = true;
    } catch (e) {
      debugPrint('TrayService initialization skipped or failed: $e');
      await dispose();
    }
  }

  void _addMenuItem(
    tray.Menu menu,
    String label,
    TrayActionCallback action,
  ) {
    final item = tray.MenuItem.createWithLabelAndType(
      label,
      tray.MenuItemType.normal,
    );
    if (item == null) return;
    final listenerId = item.addListener((event) {
      if (event is tray.MenuItemClickedEvent) {
        _invokeCallback(action);
      }
    });
    _menuItems.add(item);
    _menuListenerIds.add(listenerId);
    menu.addItem(item);
  }

  void _invokeCallback(TrayActionCallback? callback) {
    if (callback == null) return;
    try {
      final result = callback();
      if (result is Future<void>) {
        unawaited(result);
      }
    } catch (e) {
      debugPrint('TrayService action failed: $e');
    }
  }

  tray.Image? _loadTrayIcon() {
    try {
      final assetImg = tray.ImageAsset.fromAsset('assets/images/otto_logo.png');
      if (assetImg != null) {
        return assetImg;
      }
    } catch (e) {
      debugPrint('TrayService failed loading bundled asset icon: $e');
    }

    final sep = Platform.pathSeparator;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final cwd = Directory.current.path;
    final fallbackPaths = <String>[
      '$exeDir${sep}data${sep}flutter_assets${sep}assets${sep}images${sep}otto_logo.png',
      '$exeDir${sep}assets${sep}images${sep}otto_logo.png',
      '$cwd${sep}assets${sep}images${sep}otto_logo.png',
      '$cwd${sep}windows${sep}runner${sep}resources${sep}app_icon.ico',
    ];

    for (final path in fallbackPaths) {
      try {
        if (File(path).existsSync()) {
          final loaded = tray.Image.fromFile(path);
          if (loaded != null) {
            return loaded;
          }
        }
      } catch (e) {
        debugPrint('TrayService failed loading icon file "$path": $e');
      }
    }
    return null;
  }

  /// Releases native tray icon and menu resources.
  Future<void> dispose() async {
    _isInitialized = false;
    try {
      if (_trayIcon != null && _trayListenerId != null) {
        _trayIcon!.removeListener(_trayListenerId!);
      }
    } catch (e) {
      debugPrint('TrayService failed removing tray listener: $e');
    }
    _trayListenerId = null;

    for (var i = 0; i < _menuItems.length; i++) {
      try {
        if (i < _menuListenerIds.length) {
          _menuItems[i].removeListener(_menuListenerIds[i]);
        }
        _menuItems[i].dispose();
      } catch (e) {
        debugPrint('TrayService failed disposing menu item: $e');
      }
    }
    _menuItems.clear();
    _menuListenerIds.clear();

    try {
      _menu?.dispose();
    } catch (e) {
      debugPrint('TrayService failed disposing menu: $e');
    }
    _menu = null;

    try {
      _trayIcon?.dispose();
    } catch (e) {
      debugPrint('TrayService failed disposing tray icon: $e');
    }
    _trayIcon = null;

    try {
      _trayImage?.dispose();
    } catch (e) {
      debugPrint('TrayService failed disposing tray image: $e');
    }
    _trayImage = null;
  }
}
