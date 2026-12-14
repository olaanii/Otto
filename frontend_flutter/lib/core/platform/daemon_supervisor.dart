import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../constants/api_endpoints.dart';

/// Parsed contents of `%LOCALAPPDATA%\Otto\daemon.json`.
class DaemonLockfile {
  final String? url;
  final int? port;
  final String? nonce;
  final int? pid;

  const DaemonLockfile({
    this.url,
    this.port,
    this.nonce,
    this.pid,
  });

  factory DaemonLockfile.fromJson(Map<String, dynamic> json) {
    final rawUrl = json['url']?.toString().trim();

    int? parsedPort;
    final rawPort = json['port'];
    if (rawPort is int) {
      parsedPort = rawPort;
    } else if (rawPort is num) {
      parsedPort = rawPort.toInt();
    } else if (rawPort is String) {
      parsedPort = int.tryParse(rawPort.trim());
    }

    int? parsedPid;
    final rawPid = json['pid'];
    if (rawPid is int) {
      parsedPid = rawPid;
    } else if (rawPid is num) {
      parsedPid = rawPid.toInt();
    } else if (rawPid is String) {
      parsedPid = int.tryParse(rawPid.trim());
    }

    final rawNonce = json['nonce']?.toString().trim();

    return DaemonLockfile(
      url: (rawUrl != null && rawUrl.isNotEmpty) ? rawUrl : null,
      port: (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535)
          ? parsedPort
          : null,
      nonce: (rawNonce != null && rawNonce.isNotEmpty) ? rawNonce : null,
      pid: (parsedPid != null && parsedPid > 0) ? parsedPid : null,
    );
  }

  /// Returns a validated loopback base URL or `null` if rejected.
  String? get safeBaseUrl {
    final sanitized = ApiEndpoints.sanitizeLoopbackUrl(url);
    if (sanitized != null) {
      return sanitized;
    }
    if (port != null && port! >= 1 && port! <= 65535) {
      return 'http://127.0.0.1:$port';
    }
    return null;
  }

  /// Parses raw JSON text into a [DaemonLockfile], returning `null` if invalid.
  static DaemonLockfile? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return DaemonLockfile.fromJson(decoded);
      }
      if (decoded is Map) {
        return DaemonLockfile.fromJson(Map<String, dynamic>.from(decoded));
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

typedef _StartOttoDaemonNative = ffi.Int32 Function();
typedef _StartOttoDaemonDart = int Function();
typedef _StopOttoDaemonNative = ffi.Void Function();
typedef _StopOttoDaemonDart = void Function();

/// Supervises the local Otto daemon lifecycle (in-process `otto_daemon.dll`
/// via `dart:ffi` or fallback external binary), dynamic port/nonce lockfile
/// discovery, and clean shutdown on desktop platforms.
class DaemonSupervisor {
  DaemonSupervisor._({
    String? lockfilePathOverride,
    String? logFilePathOverride,
  })  : _lockfilePathOverride = lockfilePathOverride,
        _logFilePathOverride = logFilePathOverride;

  @visibleForTesting
  factory DaemonSupervisor.forTesting({
    String? lockfilePath,
    String? logFilePath,
  }) {
    return DaemonSupervisor._(
      lockfilePathOverride: lockfilePath,
      logFilePathOverride: logFilePath,
    );
  }

  static final DaemonSupervisor instance = DaemonSupervisor._();

  final String? _lockfilePathOverride;
  final String? _logFilePathOverride;

  Process? _managedProcess;
  ffi.DynamicLibrary? _daemonLib;
  _StopOttoDaemonDart? _stopDaemonFfi;
  bool _inProcessDaemonActive = false;
  IOSink? _logSink;
  StreamSubscription<List<int>>? _stdoutSub;
  StreamSubscription<List<int>>? _stderrSub;
  Future<bool>? _startupInFlight;

  bool get hasManagedProcess =>
      _managedProcess != null || _inProcessDaemonActive;
  int? get managedPid => _managedProcess?.pid;

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// Joins path segments cleanly using [separator] without introducing
  /// duplicate separators.
  static String _joinPath(List<String> segments, {required String separator}) {
    final nonEmpty = segments.where((s) => s.trim().isNotEmpty).toList();
    if (nonEmpty.isEmpty) return '';

    final buffer = StringBuffer(
      nonEmpty.first.replaceAll(RegExp(r'[/\\]+$'), ''),
    );
    // Preserve bare drive root such as "C:" -> "C:\" when joined below.
    for (var i = 1; i < nonEmpty.length; i++) {
      final cleaned = nonEmpty[i]
          .replaceAll(RegExp(r'^[/\\]+'), '')
          .replaceAll(RegExp(r'[/\\]+$'), '');
      if (cleaned.isEmpty) continue;
      if (buffer.isNotEmpty) {
        buffer.write(separator);
      }
      buffer.write(cleaned);
    }
    return buffer.toString();
  }

  static String _dirname(String filePath, {required String separator}) {
    final trimmed = filePath.replaceAll(RegExp(r'[/\\]+$'), '');
    final lastIdx = trimmed.lastIndexOf(RegExp(r'[/\\]'));
    if (lastIdx <= 0) return '';
    final dir = trimmed.substring(0, lastIdx);
    // Keep Windows drive letter root like "C:\".
    if (separator == r'\' && dir.length == 2 && dir[1] == ':') {
      return '$dir\\';
    }
    return dir;
  }

  /// Resolves the platform-specific Otto application state directory, matching
  /// `ide_extension/src/daemonClient.ts`.
  static String resolveAppDataDir({
    Map<String, String>? environment,
    String? operatingSystem,
    String? homeDirectory,
  }) {
    final env = environment ?? Platform.environment;
    final os = (operatingSystem ?? Platform.operatingSystem).toLowerCase();
    final sep = os == 'windows' ? r'\' : '/';

    if (os == 'windows') {
      final localAppData = env['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        return _joinPath([localAppData, 'Otto'], separator: sep);
      }
      final home = homeDirectory ??
          env['USERPROFILE']?.trim() ??
          env['HOME']?.trim() ??
          '';
      return _joinPath([home, 'AppData', 'Local', 'Otto'], separator: sep);
    }

    final home = homeDirectory ??
        env['HOME']?.trim() ??
        env['USERPROFILE']?.trim() ??
        '';
    if (os == 'macos') {
      return _joinPath(
        [home, 'Library', 'Application Support', 'Otto'],
        separator: sep,
      );
    }

    final stateDir = env['XDG_RUNTIME_DIR']?.trim().isNotEmpty == true
        ? env['XDG_RUNTIME_DIR']!.trim()
        : (env['XDG_STATE_HOME']?.trim().isNotEmpty == true
            ? env['XDG_STATE_HOME']!.trim()
            : _joinPath([home, '.local', 'state'], separator: sep));
    return _joinPath([stateDir, 'otto'], separator: sep);
  }

  /// Resolves `%LOCALAPPDATA%\Otto\daemon.json` on Windows (or platform equivalent).
  static String resolveLockfilePath({
    Map<String, String>? environment,
    String? operatingSystem,
    String? homeDirectory,
  }) {
    final os = (operatingSystem ?? Platform.operatingSystem).toLowerCase();
    final sep = os == 'windows' ? r'\' : '/';
    final appDir = resolveAppDataDir(
      environment: environment,
      operatingSystem: operatingSystem,
      homeDirectory: homeDirectory,
    );
    return _joinPath([appDir, 'daemon.json'], separator: sep);
  }

  /// Resolves `%LOCALAPPDATA%\Otto\logs\daemon.log` on Windows (or platform equivalent).
  static String resolveLogFilePath({
    Map<String, String>? environment,
    String? operatingSystem,
    String? homeDirectory,
  }) {
    final os = (operatingSystem ?? Platform.operatingSystem).toLowerCase();
    final sep = os == 'windows' ? r'\' : '/';
    final appDir = resolveAppDataDir(
      environment: environment,
      operatingSystem: operatingSystem,
      homeDirectory: homeDirectory,
    );
    return _joinPath([appDir, 'logs', 'daemon.log'], separator: sep);
  }

  /// Computes ordered candidate daemon executable paths relative to the running
  /// Flutter binary and working directory without any hardcoded user paths.
  static List<String> candidateExecutablePaths({
    String? executablePath,
    String? workingDirectory,
    String? operatingSystem,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final os = (operatingSystem ?? Platform.operatingSystem).toLowerCase();
    final isWindows = os == 'windows';
    final sep = isWindows ? r'\' : '/';
    final binaries = isWindows
        ? const ['Otto.exe', 'otto-daemon.exe']
        : const ['otto-daemon', 'otto'];

    final exePath = executablePath ?? Platform.resolvedExecutable;
    final cwd = workingDirectory ?? Directory.current.path;

    final candidates = <String>[];
    final seen = <String>{};

    void addCandidate(String candidate) {
      if (candidate.isEmpty) return;
      final normalized = isWindows ? candidate.toLowerCase() : candidate;
      final selfNormalized = isWindows ? exePath.toLowerCase() : exePath;
      if (normalized == selfNormalized) return;
      if (seen.add(normalized)) {
        candidates.add(candidate);
      }
    }

    final envOverride = env['OTTO_DAEMON_PATH']?.trim();
    if (envOverride != null && envOverride.isNotEmpty) {
      addCandidate(envOverride);
    }

    // 1. Co-located bundled executable directories first (production installer layout)
    var currentExeDir = _dirname(exePath, separator: sep);
    if (currentExeDir.isNotEmpty) {
      for (final bin in binaries) {
        addCandidate(_joinPath([currentExeDir, bin], separator: sep));
      }
      for (final sub in const ['daemon', 'resources']) {
        for (final bin in binaries) {
          addCandidate(_joinPath([currentExeDir, sub, bin], separator: sep));
        }
      }

      // 2. Walk ancestor directories for local dev builds (e.g. build/windows/x64/runner/Release)
      for (var depth = 0; depth < 7; depth++) {
        final parent = _dirname(currentExeDir, separator: sep);
        if (parent.isEmpty || parent == currentExeDir) break;
        currentExeDir = parent;
        for (final bin in binaries) {
          addCandidate(_joinPath([currentExeDir, bin], separator: sep));
          addCandidate(_joinPath([currentExeDir, 'bin', bin], separator: sep));
          addCandidate(_joinPath([currentExeDir, 'dist', bin], separator: sep));
        }
      }
    }

    // 3. Working directory fallbacks
    var currentCwd = cwd;
    for (var depth = 0; depth < 4 && currentCwd.isNotEmpty; depth++) {
      for (final bin in binaries) {
        addCandidate(_joinPath([currentCwd, bin], separator: sep));
        addCandidate(_joinPath([currentCwd, 'bin', bin], separator: sep));
        addCandidate(_joinPath([currentCwd, 'dist', bin], separator: sep));
      }
      final parent = _dirname(currentCwd, separator: sep);
      if (parent.isEmpty || parent == currentCwd) break;
      currentCwd = parent;
    }

    return candidates;
  }

  String get lockfilePath => _lockfilePathOverride ?? resolveLockfilePath();
  String get logFilePath => _logFilePathOverride ?? resolveLogFilePath();

  /// Reads and parses the daemon lockfile if present and valid.
  DaemonLockfile? readLockfile() {
    try {
      final file = File(lockfilePath);
      if (!file.existsSync()) return null;
      return DaemonLockfile.tryParse(file.readAsStringSync());
    } catch (e) {
      debugPrint('Failed to read daemon lockfile: $e');
      return null;
    }
  }

  /// Refreshes [ApiEndpoints] runtime `baseUrl`, `sseStreamUrl`, and
  /// `daemonNonce` from the daemon lockfile. Returns the parsed lockfile if
  /// a valid loopback connection was applied.
  Future<DaemonLockfile?> refreshEndpointsFromLockfile() async {
    final lockfile = readLockfile();
    if (lockfile == null) return null;

    final applied = ApiEndpoints.configureFromLockfile(
      url: lockfile.url,
      port: lockfile.port,
      nonce: lockfile.nonce,
    );
    return applied ? lockfile : null;
  }

  /// Locates the first existing `otto_daemon.dll` (or platform shared library) on disk.
  String? findLibraryPath({String? executablePath, String? workingDirectory}) {
    if (!Platform.isWindows) return null;
    const sep = r'\';
    const libName = 'otto_daemon.dll';
    final exePath = executablePath ?? Platform.resolvedExecutable;
    final candidates = <String>[];
    final seen = <String>{};

    void addPath(String p) {
      if (p.isEmpty) return;
      if (seen.add(p.toLowerCase())) {
        candidates.add(p);
      }
    }

    var currentDir = _dirname(exePath, separator: sep);
    if (currentDir.isNotEmpty) {
      addPath(_joinPath([currentDir, libName], separator: sep));
      for (var depth = 0; depth < 7; depth++) {
        final parent = _dirname(currentDir, separator: sep);
        if (parent.isEmpty || parent == currentDir) break;
        currentDir = parent;
        addPath(_joinPath([currentDir, libName], separator: sep));
        addPath(_joinPath([currentDir, 'build', 'windows', libName],
            separator: sep));
      }
    }

    var cwd = workingDirectory ?? Directory.current.path;
    for (var depth = 0; depth < 4 && cwd.isNotEmpty; depth++) {
      addPath(_joinPath([cwd, libName], separator: sep));
      addPath(_joinPath([cwd, 'build', 'windows', libName], separator: sep));
      final parent = _dirname(cwd, separator: sep);
      if (parent.isEmpty || parent == cwd) break;
      cwd = parent;
    }

    for (final candidate in candidates) {
      try {
        if (File(candidate).existsSync()) {
          return candidate;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Locates the first existing `Otto.exe` / daemon binary on disk.
  String? findExecutablePath() {
    for (final candidate in candidateExecutablePaths()) {
      try {
        if (File(candidate).existsSync()) {
          return candidate;
        }
      } catch (e) {
        debugPrint('Error checking daemon candidate "$candidate": $e');
      }
    }
    return null;
  }

  /// Use the lightweight endpoint first. Older daemons may only expose status.
  Future<bool> isHealthy({
    Duration timeout = const Duration(milliseconds: 500),
    String? baseUrlOverride,
  }) async {
    final baseUrl = baseUrlOverride ?? ApiEndpoints.baseUrl;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      for (final path in [
        ApiEndpoints.health,
        ApiEndpoints.antigravityStatus
      ]) {
        try {
          final uri = Uri.parse('$baseUrl$path');
          final req = await client.getUrl(uri).timeout(timeout);
          if (ApiEndpoints.daemonNonce.isNotEmpty) {
            req.headers.set('X-Otto-Nonce', ApiEndpoints.daemonNonce);
          }
          final resp = await req.close().timeout(timeout);
          if (path == ApiEndpoints.health && resp.statusCode == 200) {
            final body = await utf8.decoder.bind(resp).join().timeout(timeout);
            final data = jsonDecode(body);
            return data is Map &&
                data['service'] == 'otto-daemon' &&
                data['ok'] == true;
          }
          await resp.drain<void>().timeout(timeout);
          if (resp.statusCode >= 200 && resp.statusCode < 300) {
            return true;
          }
          if (resp.statusCode != 404) {
            return false;
          }
        } catch (e) {
          debugPrint('Daemon health probe failed for $baseUrl$path: $e');
          return false;
        }
      }
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Ensures a healthy local Otto daemon is reachable. Reuses an already-running
  /// daemon on the lockfile/default port if healthy, otherwise launches `Otto.exe`
  /// cleanly and polls health until ready or [startupTimeout] expires.
  Future<bool> ensureRunning({
    Duration startupTimeout = const Duration(seconds: 4),
    Duration pollInterval = const Duration(milliseconds: 150),
  }) {
    final inFlight = _startupInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _ensureRunningInternal(
      startupTimeout: startupTimeout,
      pollInterval: pollInterval,
    );
    _startupInFlight = future.whenComplete(() {
      _startupInFlight = null;
    });
    return _startupInFlight!;
  }

  // Windows can retain the old lockfile after an abrupt quit. Probe only
  // live owners. When access is denied we still try HTTP before launching.
  bool _ownerExited(int? owner) {
    if (!Platform.isWindows || owner == null) return false;
    final kernel = ffi.DynamicLibrary.open('kernel32.dll');
    final open = kernel.lookupFunction<
        ffi.IntPtr Function(ffi.Uint32, ffi.Int32, ffi.Uint32),
        int Function(int, int, int)>('OpenProcess');
    final close = kernel.lookupFunction<ffi.Int32 Function(ffi.IntPtr),
        int Function(int)>('CloseHandle');
    final error = kernel
        .lookupFunction<ffi.Uint32 Function(), int Function()>('GetLastError');
    const synchronize = 0x00100000;
    const invalidParameter = 87;
    final handle = open(synchronize, 0, owner);
    if (handle == 0) return error() == invalidParameter;
    try {
      final wait = kernel.lookupFunction<
          ffi.Uint32 Function(ffi.IntPtr, ffi.Uint32),
          int Function(int, int)>('WaitForSingleObject');
      return wait(handle, 0) == 0;
    } finally {
      close(handle);
    }
  }

  Future<bool> _ensureRunningInternal({
    required Duration startupTimeout,
    required Duration pollInterval,
  }) async {
    final previous = await refreshEndpointsFromLockfile();
    if (previous != null && !_ownerExited(previous.pid) && await isHealthy()) {
      return true;
    }

    if (!isDesktop) {
      return false;
    }

    // Prefer in-process Go daemon DLL (`otto_daemon.dll`) for single-EXE mode.
    final dllPath = findLibraryPath();
    if (dllPath != null) {
      try {
        _daemonLib ??= ffi.DynamicLibrary.open(dllPath);
        final startFn = _daemonLib!
            .lookupFunction<_StartOttoDaemonNative, _StartOttoDaemonDart>(
                'StartOttoDaemon');
        _stopDaemonFfi ??= _daemonLib!
            .lookupFunction<_StopOttoDaemonNative, _StopOttoDaemonDart>(
                'StopOttoDaemon');
        final rc = startFn();
        if (rc == 0) {
          _inProcessDaemonActive = true;
          final deadline = DateTime.now().add(startupTimeout);
          while (DateTime.now().isBefore(deadline)) {
            final active = await refreshEndpointsFromLockfile();
            if (active?.pid == pid && await isHealthy()) {
              return true;
            }
            await Future<void>.delayed(pollInterval);
          }
        }
      } catch (e) {
        debugPrint('Failed starting in-process otto_daemon.dll ($dllPath): $e');
        _inProcessDaemonActive = false;
      }
    }

    final exePath = findExecutablePath();
    if (exePath == null) {
      debugPrint('Otto daemon binary not found in candidate paths.');
      return false;
    }

    try {
      await _openLogSink();
      final process = await Process.start(
        exePath,
        const ['--daemon-only'],
        mode: ProcessStartMode.normal,
        workingDirectory: File(exePath).parent.path,
      );
      _managedProcess = process;

      var exitedEarly = false;
      _stdoutSub = process.stdout.listen((chunk) {
        _logSink?.add(chunk);
      });
      _stderrSub = process.stderr.listen((chunk) {
        _logSink?.add(chunk);
      });
      unawaited(
        process.exitCode.then((_) async {
          exitedEarly = true;
          if (identical(_managedProcess, process)) {
            _managedProcess = null;
            await _closeLogResources();
          }
        }),
      );

      final deadline = DateTime.now().add(startupTimeout);
      while (!exitedEarly && DateTime.now().isBefore(deadline)) {
        final active = await refreshEndpointsFromLockfile();
        if (active?.pid == process.pid && await isHealthy()) {
          return true;
        }
        await Future<void>.delayed(pollInterval);
      }
    } catch (e) {
      debugPrint('Failed to launch Otto daemon ($exePath): $e');
      await _closeLogResources();
      _managedProcess = null;
    }

    return false;
  }

  /// Terminates the managed daemon child process (if owned by this app) and
  /// launches a fresh instance.
  Future<bool> restartDaemon() async {
    await stopManagedDaemon();
    return ensureRunning();
  }

  /// Gracefully terminates the managed daemon (in-process DLL or child process).
  Future<void> stopManagedDaemon() async {
    if (_inProcessDaemonActive) {
      _inProcessDaemonActive = false;
      try {
        _stopDaemonFfi?.call();
      } catch (e) {
        debugPrint('Error stopping in-process Otto daemon: $e');
      }
    }

    final process = _managedProcess;
    _managedProcess = null;

    if (process != null) {
      try {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () {
            process.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
      } catch (e) {
        debugPrint('Error stopping managed Otto daemon: $e');
      }
    }

    await _closeLogResources();
  }

  Future<void> _openLogSink() async {
    await _closeLogResources();
    try {
      final logFile = File(logFilePath);
      await logFile.parent.create(recursive: true);
      _logSink = logFile.openWrite(mode: FileMode.append);
    } catch (e) {
      debugPrint('Unable to open daemon log file "$logFilePath": $e');
      _logSink = null;
    }
  }

  Future<void> _closeLogResources() async {
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    await _stderrSub?.cancel();
    _stderrSub = null;

    final sink = _logSink;
    _logSink = null;
    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } catch (e) {
        debugPrint('Failed closing daemon log sink: $e');
      }
    }
  }
}
